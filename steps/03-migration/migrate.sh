#!/usr/bin/env bash
# =============================================================================
# Step 3 – Migrate DEFRA app from NGINX Ingress to App Gateway for Containers
# =============================================================================
# Migration strategy (zero-downtime):
#   1. Apply GatewayClass + Gateway + HTTPRoute  (AGC begins serving traffic)
#   2. Verify the app is reachable via the new AGC IP
#   3. Remove the NGINX Ingress resources  (DNS cut-over point)
#
# In a real production scenario you would update your DNS record between
# steps 2 and 3, allowing time for TTL expiry before removing NGINX.
#
# Run from the repository root:
#   bash steps/03-migration/migrate.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; RED='\033[0;31m'; NC='\033[0m'
info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()      { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; }
section() { echo ""; echo -e "${GREEN}━━━ $* ━━━${NC}"; echo ""; }

# ---- Load azd environment values if available -------------------------------
if command -v azd &>/dev/null; then
  info "Loading azd environment variables..."
  set -a
  eval "$(azd env get-values 2>/dev/null || true)"
  set +a
fi

: "${AZURE_RESOURCE_GROUP:?AZURE_RESOURCE_GROUP is not set.}"
: "${AZURE_AKS_CLUSTER_NAME:?AZURE_AKS_CLUSTER_NAME is not set.}"

# ---- Ensure kubeconfig is current -------------------------------------------
az aks get-credentials \
  --resource-group "$AZURE_RESOURCE_GROUP" \
  --name           "$AZURE_AKS_CLUSTER_NAME" \
  --overwrite-existing

# =============================================================================
# Phase 1 – Show the current state (NGINX still active)
# =============================================================================
section "Phase 1 – Current state (NGINX Ingress active)"

NGINX_IP=$(kubectl get svc ingress-nginx-controller -n ingress-nginx \
             -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || echo "unknown")
info "NGINX Ingress external IP : ${NGINX_IP}"

# Resolve the Azure DNS label (FQDN) pointing at the NGINX IP
NODE_RG=$(az aks show --resource-group "$AZURE_RESOURCE_GROUP" \
            --name "$AZURE_AKS_CLUSTER_NAME" --query nodeResourceGroup -o tsv)
NGINX_FQDN=$(az network public-ip list -g "$NODE_RG" \
               --query "[?ipAddress=='${NGINX_IP}'].dnsSettings.fqdn | [0]" \
               -o tsv 2>/dev/null || true)
NGINX_URL="${NGINX_FQDN:-$NGINX_IP}"
info "NGINX Ingress URL         : http://${NGINX_URL}/"

kubectl get ingress defra-ingress-frontend -n defra 2>/dev/null \
  && info "NGINX Ingress resources are present." \
  || warn "NGINX Ingress resources not found – have they already been removed?"

# =============================================================================
# Phase 2 – Deploy Gateway API resources (App Gateway for Containers)
# =============================================================================
section "Phase 2 – Creating Gateway API resources"

info "Applying GatewayClass and Gateway..."
kubectl apply -f "$SCRIPT_DIR/gateway.yaml"

info "Applying HTTPRoute..."
kubectl apply -f "$SCRIPT_DIR/httproute.yaml"

# ---- Wait for Gateway to receive an address ---------------------------------
section "Waiting for App Gateway for Containers to assign a frontend IP"
info "The ALB controller will provision a frontend IP – this may take ~2 minutes..."

AGC_IP=""
for i in $(seq 1 24); do
  AGC_IP=$(kubectl get gateway defra-gateway -n defra \
             -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
  if [[ -n "$AGC_IP" ]]; then break; fi
  info "  Waiting... (attempt $i/24)"
  sleep 10
done

if [[ -z "$AGC_IP" ]]; then
  error "Gateway did not receive an address within 4 minutes."
  error "Debug commands:"
  error "  kubectl describe gateway defra-gateway -n defra"
  error "  kubectl get applicationloadbalancer agc-defra -n azure-alb-system -o yaml"
  exit 1
fi

ok "App Gateway for Containers frontend IP: ${GREEN}${AGC_IP}${NC}"

# =============================================================================
# Phase 3 – Verify the app via the new AGC IP
# =============================================================================
section "Phase 3 – Smoke test via App Gateway for Containers"

# Test using the Host header so the HTTPRoute hostname rule is matched,
# even before DNS has been re-pointed at the AGC IP.
info "Testing portal (/) via AGC (Host: ${NGINX_URL:-$AGC_IP}) ..."
if curl -sf --max-time 10 -H "Host: ${NGINX_URL}" "http://${AGC_IP}/" -o /dev/null; then
  ok "  Portal returned 200 OK via AGC"
else
  warn "  Portal did not respond. It may still be propagating – try again in 30s."
fi

info "Testing services API (/api/services) via AGC ..."
if curl -sf --max-time 10 -H "Host: ${NGINX_URL}" "http://${AGC_IP}/api/services" -o /dev/null; then
  ok "  /api/services returned 200 OK via AGC"
else
  warn "  /api/services did not respond. It may still be propagating – try again in 30s."
fi

echo ""
echo "  ┌──────────────────────────────────────────────────────────────┐"
echo "  │  DNS cut-over point                                          │"
echo "  │                                                              │"
echo "  │  Re-point the Azure DNS label to the AGC IP:                 │"
echo "  │                                                              │"
echo "  │  1. Find the public IP resource for the NGINX LB:            │"
echo -e "  │     az network public-ip list -g ${NODE_RG}"
echo "  │                                                              │"
echo "  │  2. Remove the DNS label from the NGINX public IP:           │"
echo -e "  │     az network public-ip update -g ${NODE_RG} \\"
echo "  │       --name <nginx-pip-name> --dns-name \"\"                  │"
echo "  │                                                              │"
echo "  │  3. Assign it to the AGC public IP instead:                  │"
echo "  │     az network public-ip update -g <agc-pip-rg> \\           │"
echo "  │       --name <agc-pip-name> --dns-name defra-demo            │"
echo "  │                                                              │"
echo -e "  │  Old (NGINX) IP  : ${NGINX_IP}"
echo -e "  │  New (AGC)  IP   : ${AGC_IP}"
echo -e "  │  Hostname        : ${NGINX_URL}"
echo "  │                                                              │"
echo "  │  After updating DNS, verify with:                            │"
echo -e "  │    curl http://${NGINX_URL}/                                  │"
echo "  └──────────────────────────────────────────────────────────────┘"
echo ""

read -rp "  Proceed to remove the NGINX Ingress resources? [y/N] " CONFIRM
if [[ "${CONFIRM,,}" != "y" ]]; then
  warn "Skipping NGINX Ingress removal. Run the following when ready:"
  warn "  kubectl delete ingress defra-ingress-frontend defra-ingress-api -n defra"
  exit 0
fi

# =============================================================================
# Phase 4 – Remove NGINX Ingress resources (complete the cut-over)
# =============================================================================
section "Phase 4 – Removing NGINX Ingress resources"

info "Deleting defra-ingress-frontend and defra-ingress-api (NGINX)..."
kubectl delete ingress defra-ingress-frontend defra-ingress-api -n defra --ignore-not-found

ok "NGINX Ingress resources removed. Traffic now flows exclusively through App Gateway for Containers."

# ---- Optional: uninstall NGINX controller -----------------------------------
echo ""
read -rp "  Uninstall the NGINX Ingress Controller entirely? [y/N] " UNINSTALL_NGINX
if [[ "${UNINSTALL_NGINX,,}" == "y" ]]; then
  info "Uninstalling ingress-nginx Helm release..."
  helm uninstall ingress-nginx -n ingress-nginx || true
  kubectl delete namespace ingress-nginx --ignore-not-found
  ok "NGINX Ingress Controller removed."
fi

# =============================================================================
# Summary
# =============================================================================
section "Migration Complete"
echo "  The DEFRA Digital Services Portal is now served by App Gateway for Containers."
echo ""
echo "  Once DNS has been re-pointed (defra-demo label moved to AGC public IP):"
echo -e "    Portal   : ${CYAN}http://${NGINX_URL}/${NC}"
echo -e "    Services : ${CYAN}http://${NGINX_URL}/api/services${NC}"
echo ""
echo "  Until DNS is updated, access via AGC IP directly:"
echo -e "    Portal   : ${CYAN}http://${AGC_IP}/${NC}  (with Host: ${NGINX_URL})"
echo ""
echo "  Kubernetes resources:"
echo "    kubectl get gateway,httproute -n defra"
echo "    kubectl get applicationloadbalancer -n azure-alb-system"
echo ""
ok "Step 3 complete."
