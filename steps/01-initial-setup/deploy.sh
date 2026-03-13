#!/usr/bin/env bash
# =============================================================================
# Step 1 – Build DEFRA images, deploy NGINX Ingress Controller and the app
# =============================================================================
# Pre-requisites:
#   - Azure CLI logged in  (az login)
#   - kubectl configured   (az aks get-credentials ...)
#   - Helm 3 installed
#   - envsubst available   (part of gettext; brew install gettext on macOS)
#
# Run this script from the repository root:
#   bash steps/01-initial-setup/deploy.sh
# =============================================================================
set -euo pipefail

# ---- Resolve script location so we can use relative paths reliably ----------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# ---- Colour helpers ---------------------------------------------------------
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }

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
: "${AZURE_CONTAINER_REGISTRY_ENDPOINT:?AZURE_CONTAINER_REGISTRY_ENDPOINT is not set.}"

# Derive the bare ACR name from the login server (strip .azurecr.io)
ACR_NAME="${AZURE_CONTAINER_REGISTRY_ENDPOINT%.azurecr.io}"

# ---- Fetch AKS credentials --------------------------------------------------
info "Fetching AKS credentials for cluster '$AZURE_AKS_CLUSTER_NAME'..."
az aks get-credentials \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name           "$AZURE_AKS_CLUSTER_NAME" \
  --overwrite-existing

ok "kubectl context updated."

# ---- Build and push container images via ACR Tasks --------------------------
info "Building defra-frontend image (az acr build)..."
az acr build \
  --registry    "$ACR_NAME" \
  --image       "defra-frontend:latest" \
  "$REPO_ROOT/src/frontend"

ok "defra-frontend image pushed to ${AZURE_CONTAINER_REGISTRY_ENDPOINT}."

info "Building defra-api image (az acr build)..."
az acr build \
  --registry    "$ACR_NAME" \
  --image       "defra-api:latest" \
  "$REPO_ROOT/src/api"

ok "defra-api image pushed to ${AZURE_CONTAINER_REGISTRY_ENDPOINT}."

# ---- Install NGINX Ingress Controller via Helm ------------------------------
info "Adding ingress-nginx Helm repository..."
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update

info "Installing ingress-nginx (namespace: ingress-nginx)..."
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
  --namespace ingress-nginx \
  --create-namespace \
  --set controller.replicaCount=2 \
  --set controller.nodeSelector."kubernetes\.io/os"=linux \
  --set defaultBackend.nodeSelector."kubernetes\.io/os"=linux \
  --wait

ok "NGINX Ingress Controller installed."

# ---- Deploy the DEFRA demo application --------------------------------------
info "Deploying DEFRA demo application (namespace: defra)..."
kubectl apply -f "$REPO_ROOT/app/namespace.yaml"

# envsubst replaces ${AZURE_CONTAINER_REGISTRY_ENDPOINT} in deployment.yaml
envsubst < "$REPO_ROOT/app/deployment.yaml" | kubectl apply -f -

kubectl apply -f "$REPO_ROOT/app/service.yaml"

info "Waiting for deployments to be ready..."
kubectl rollout status deployment/defra-frontend -n defra --timeout=120s
kubectl rollout status deployment/defra-api      -n defra --timeout=120s
ok "DEFRA application deployed."

# ---- Apply the NGINX Ingress resource ---------------------------------------
info "Applying NGINX Ingress resource..."
kubectl apply -f "$SCRIPT_DIR/nginx-ingress.yaml"

# ---- Wait for the external IP -----------------------------------------------
info "Waiting for NGINX LoadBalancer external IP (this may take ~2 minutes)..."
EXTERNAL_IP=""
for i in $(seq 1 30); do
  EXTERNAL_IP=$(kubectl get svc ingress-nginx-controller -n ingress-nginx \
                  -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
  if [[ -n "$EXTERNAL_IP" ]]; then break; fi
  sleep 10
done

if [[ -z "$EXTERNAL_IP" ]]; then
  warn "External IP not yet assigned. Run: kubectl get svc -n ingress-nginx"
else
  # Resolve the Azure DNS label attached to this public IP (if any)
  FQDN=$(az network public-ip list -g "$(az aks show \
            --resource-group "$AZURE_RESOURCE_GROUP" \
            --name "$AZURE_AKS_CLUSTER_NAME" \
            --query nodeResourceGroup -o tsv)" \
          --query "[?ipAddress=='${EXTERNAL_IP}'].dnsSettings.fqdn | [0]" \
          -o tsv 2>/dev/null || true)

  DISPLAY_URL="${FQDN:-$EXTERNAL_IP}"

  ok "NGINX Ingress external IP  : ${GREEN}${EXTERNAL_IP}${NC}"
  [[ -n "$FQDN" ]] && ok "NGINX Ingress hostname     : ${GREEN}${FQDN}${NC}"
  echo ""
  echo "  Access the DEFRA Digital Services Portal:"
  echo -e "    Portal   : ${CYAN}http://${DISPLAY_URL}/${NC}"
  echo -e "    Services : ${CYAN}http://${DISPLAY_URL}/api/services${NC}"
  echo ""
  echo "  These routes are defined by path-based Ingress rules."
fi

ok "Step 1 complete – DEFRA app is running behind NGINX Ingress."
