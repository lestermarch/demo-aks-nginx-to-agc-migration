# Step 1 – Initial Setup: AKS + NGINX Ingress + DEFRA Demo App

This step provisions an AKS cluster (via Bicep/azd) and deploys the DEFRA
Digital Services demo application behind an **NGINX Ingress Controller**.

---

## Architecture

```
Internet
   │
   ▼
Azure Load Balancer (public IP)
   │
   ▼
NGINX Ingress Controller  (namespace: ingress-nginx)
   │
   ├── /       → defra-frontend service  (port 80)
   └── /api    → defra-api service       (port 80)

Both services run in the 'defra' namespace.
```

---

## Pre-requisites

| Tool | Version |
|------|---------|
| Azure CLI | ≥ 2.60 |
| azd (Azure Developer CLI) | ≥ 1.9 |
| kubectl | ≥ 1.29 |
| Helm | ≥ 3.14 |

Ensure you are logged in:

```bash
az login
azd auth login
```

---

## 1. Provision the AKS cluster with Bicep

From the repository root:

```bash
azd up
```

`azd` will:
1. Create the resource group.
2. Deploy the virtual network (two subnets: `aks-subnet` and `agc-subnet`).
3. Deploy the AKS cluster with:
   - **Azure CNI Overlay** networking
   - **OIDC issuer** enabled
   - **Workload Identity** enabled  *(required for Step 2)*
4. Create a **user-assigned managed identity** for the ALB controller and
   pre-configure the necessary **role assignments** and **federated credentials**.

> The OIDC + workload-identity features are configured now so the cluster does
> not need to be modified in Step 2.

---

## 2. Deploy NGINX and the demo application

```bash
bash steps/01-initial-setup/deploy.sh
```

The script will:
- Fetch AKS credentials (`az aks get-credentials`).
- Install **ingress-nginx** via Helm.
- Apply the `defra` namespace, deployments, services, and the Ingress rules.
- Print the public IP once the LoadBalancer IP is assigned.

---

## 3. Verify

```bash
# Check ingress-nginx is running
kubectl get pods -n ingress-nginx

# Check demo app pods
kubectl get pods -n defra

# Get the external IP
kubectl get ingress -n defra
```

Open your browser:

- `http://<EXTERNAL_IP>/`             → DEFRA Digital Services portal
- `http://<EXTERNAL_IP>/api/services` → Services catalogue (JSON)
- `http://<EXTERNAL_IP>/api/health`   → Health check endpoint (JSON)

---

## Key files

| File | Purpose |
|------|---------|
| `infra/main.bicep` | azd entry point – creates RG, calls network + aks modules |
| `infra/modules/network.bicep` | VNet + subnets |
| `infra/modules/aks.bicep` | AKS cluster, ALB identity, role assignments, federated creds |
| `app/namespace.yaml` | `defra` namespace |
| `app/deployment.yaml` | `defra-frontend` and `defra-api` deployments |
| `app/service.yaml` | ClusterIP services for both apps |
| `steps/01-initial-setup/nginx-ingress.yaml` | NGINX Ingress resources with path-based routing |

---

## Next step

Proceed to **[Step 2 – Install App Gateway for Containers](../02-install-agc/README.md)**.
