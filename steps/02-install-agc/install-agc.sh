#!/usr/bin/env bash
# =============================================================================
# Step 2 – Install Azure Application Load Balancer (ALB) Controller
#           and provision an App Gateway for Containers frontend
# =============================================================================
# This step installs the ALB controller into the AKS cluster using the
# Workload Identity credentials provisioned by Bicep in Step 1.
#
# Run from the repository root:
#   bash steps/02-install-agc/install-agc.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
section() { echo ""; echo -e "${GREEN}━━━ $* ━━━${NC}"; echo ""; }

# ---- Load azd environment values if available -------------------------------
if command -v azd &>/dev/null; then
  info "Loading azd environment variables..."
  set -a
  eval "$(azd env get-values 2>/dev/null || true)"
  set +a
fi

# ---- Require variables ------------------------------------------------------
: "${AZURE_RESOURCE_GROUP:?AZURE_RESOURCE_GROUP is not set. Run 'azd up' first or export the variable.}"
: "${AZURE_AKS_CLUSTER_NAME:?AZURE_AKS_CLUSTER_NAME is not set.}"
: "${ALB_IDENTITY_CLIENT_ID:?ALB_IDENTITY_CLIENT_ID is not set.}"
: "${AZURE_LOCATION:?AZURE_LOCATION is not set.}"

# ---- Optional: derive AGC resource name from cluster name -------------------
AGC_NAME="${AGC_NAME:-agc-defra}"
AGC_FRONTEND_NAME="${AGC_FRONTEND_NAME:-defra-frontend}"
AGC_ASSOCIATION_NAME="${AGC_ASSOCIATION_NAME:-agc-association}"

# ---- Ensure kubeconfig is current -------------------------------------------
section "Configuring kubectl"
az aks get-credentials \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name           "$AZURE_AKS_CLUSTER_NAME" \
  --overwrite-existing
ok "kubectl context updated."

# ---- Install Gateway API CRDs -----------------------------------------------
section "Installing Kubernetes Gateway API CRDs"
# Standard channel (v1 GA resources: GatewayClass, Gateway, HTTPRoute, etc.)
GATEWAY_API_VERSION="v1.2.0"
info "Applying Gateway API CRDs (${GATEWAY_API_VERSION})..."
kubectl apply -f \
  "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"
ok "Gateway API CRDs installed."

# ---- Install the ALB Controller via Helm ------------------------------------
section "Installing ALB Controller"
info "Adding Azure ALB Helm repository..."
helm repo add aad-pod-identity    https://raw.githubusercontent.com/Azure/aad-pod-identity/master/charts || true
helm repo add azure-alb           https://azure.github.io/AgentBaker/pkg/agent/
# The official ALB controller chart is hosted in the MCR OCI registry
ALB_CHART="oci://mcr.microsoft.com/application-lb/charts/azure-alb-controller"
ALB_CHART_VERSION="$(helm show chart "${ALB_CHART}" 2>/dev/null | grep '^version:' | awk '{print $2}' || echo 'latest')"

info "Installing azure-alb-controller (version: ${ALB_CHART_VERSION})..."
helm upgrade --install alb-controller "${ALB_CHART}" \
  --namespace azure-alb-system \
  --create-namespace \
  --set albController.namespace=azure-alb-system \
  --set albController.podIdentity.clientID="${ALB_IDENTITY_CLIENT_ID}" \
  --wait \
  --timeout 5m

ok "ALB Controller installed."

# ---- Verify the controller is healthy ---------------------------------------
section "Verifying ALB Controller"
info "Waiting for ALB controller pods to be ready..."
kubectl rollout status deployment/alb-controller -n azure-alb-system --timeout=120s
kubectl get pods -n azure-alb-system
ok "ALB Controller is running."

# ---- Create the ApplicationLoadBalancer resource ----------------------------
section "Creating App Gateway for Containers (ApplicationLoadBalancer)"
info "Applying ApplicationLoadBalancer resource '${AGC_NAME}'..."

# Determine the AGC subnet ID
AGC_SUBNET_ID=$(az network vnet subnet show \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --vnet-name      "$(az network vnet list -g "$AZURE_RESOURCE_GROUP" --query '[0].name' -o tsv)" \
  --name           "${AGC_SUBNET_NAME:-agc-subnet}" \
  --query id -o tsv)

info "AGC subnet ID: ${AGC_SUBNET_ID}"

kubectl apply -f - <<EOF
apiVersion: alb.networking.azure.io/v1
kind: ApplicationLoadBalancer
metadata:
  name: ${AGC_NAME}
  namespace: azure-alb-system
spec:
  associations:
    - ${AGC_SUBNET_ID}
EOF

ok "ApplicationLoadBalancer resource created."

# ---- Wait for the App Gateway for Containers to be provisioned --------------
section "Waiting for App Gateway for Containers provisioning"
info "This may take 3–5 minutes while Azure provisions the AGC resource..."

for i in $(seq 1 30); do
  STATUS=$(kubectl get applicationloadbalancer "${AGC_NAME}" -n azure-alb-system \
            -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || echo "")
  if [[ "$STATUS" == "True" ]]; then
    ok "App Gateway for Containers is provisioned and accepted."
    break
  fi
  if [[ $i -eq 30 ]]; then
    warn "Timed out waiting for AGC to be accepted. Check status:"
    warn "  kubectl describe applicationloadbalancer/${AGC_NAME} -n azure-alb-system"
  fi
  info "  Still provisioning... (attempt $i/30)"
  sleep 10
done

# ---- Summary ----------------------------------------------------------------
section "Summary"
echo "App Gateway for Containers is installed."
echo ""
echo "  ApplicationLoadBalancer resource : ${AGC_NAME} (namespace: azure-alb-system)"
echo "  ALB subnet                       : ${AGC_SUBNET_ID}"
echo ""
echo "  Next step :"
echo -e "    ${CYAN}bash steps/03-migration/migrate.sh${NC}"
echo ""
ok "Step 2 complete."
