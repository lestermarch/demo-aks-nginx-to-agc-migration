# Step 2 – Install Azure App Gateway for Containers

This step installs the **ALB (Application Load Balancer) Controller** into the
AKS cluster and provisions an **App Gateway for Containers** resource. It does
**not** affect the running Contoso application – NGINX Ingress continues to
serve traffic while AGC is prepared.

---

## What is App Gateway for Containers?

**App Gateway for Containers** (AGC) is Azure's next-generation Layer 7 load
balancer for Kubernetes. Key differences from the classic Application Gateway
Ingress Controller (AGIC):

| | NGINX Ingress | App Gateway for Containers |
|--|--------------|---------------------------|
| Standard | Kubernetes Ingress (v1) | **Kubernetes Gateway API** (GA) |
| Routing plane | In-cluster pod | **Azure-managed PaaS** |
| TLS offload | In-cluster | Azure-managed |
| Per-route health probes | Limited | Native per-backend config |
| Mutual TLS | Manual | Built-in |
| Traffic splitting | Via annotations | Native HTTPRoute weights |

---

## Architecture after this step

```
Internet
   │
   ▼
Azure Load Balancer  ← still NGINX (unchanged)
   │
   ▼
NGINX Ingress Controller (namespace: ingress-nginx)  ← still serving /
   │
   ├── /      → defra-frontend
   └── /api   → defra-api

                        ┌──────────────────────────────┐
                        │  App Gateway for Containers  │  ← provisioned,
                        │  (not yet receiving traffic) │    not yet wired
                        └──────────────────────────────┘
```

---

## Pre-requisites

- Step 1 must be complete (`azd up` has been run).
- The following azd outputs must be available (auto-loaded from azd env):
  - `AZURE_RESOURCE_GROUP`
  - `AZURE_AKS_CLUSTER_NAME`
  - `ALB_IDENTITY_CLIENT_ID`
  - `AZURE_LOCATION`

---

## How it works

### ALB Controller and Workload Identity

The Bicep in Step 1 already:
- Enabled **OIDC issuer** on the AKS cluster.
- Enabled **Workload Identity**.
- Created a **user-assigned managed identity** (`id-alb-controller-*`).
- Assigned the managed identity the **AppGw for Containers Configuration Manager** role on the `MC_*` resource group.
- Assigned **Network Contributor** on the VNet.
- Created a **Federated Identity Credential** binding `azure-alb-system/alb-controller-sa` to the managed identity.

This means the ALB controller pod can authenticate to Azure using a projected
service account token – without any secrets stored in the cluster.

### ApplicationLoadBalancer CRD

The `ApplicationLoadBalancer` custom resource (installed by the ALB controller)
represents the AGC instance in Kubernetes. When created it instructs the ALB
controller to:
1. Create an **App Gateway for Containers** resource in the `MC_*` resource group.
2. Associate it with the `agc-subnet` (which has the required service delegation).

---

## Run the installation

```bash
bash steps/02-install-agc/install-agc.sh
```

The script will:
1. Install **Kubernetes Gateway API CRDs** (standard channel).
2. Install the **ALB controller** Helm chart from MCR.
3. Create the **`ApplicationLoadBalancer`** custom resource.
4. Wait for AGC to be provisioned (~3–5 minutes).

---

## Verify

```bash
# ALB controller pods
kubectl get pods -n azure-alb-system

# ApplicationLoadBalancer resource status
kubectl describe applicationloadbalancer agc-defra -n azure-alb-system

# AGC resource in Azure (appears in the MC_ resource group)
az network alb list --resource-group <MC_RESOURCE_GROUP> -o table
```

---

## Troubleshooting

| Symptom | Check |
|---------|-------|
| ALB controller `CrashLoopBackOff` | Verify `ALB_IDENTITY_CLIENT_ID` and federated credential subject matches `system:serviceaccount:azure-alb-system:alb-controller-sa` |
| `ApplicationLoadBalancer` stuck in `Pending` | Confirm `agc-subnet` has the `Microsoft.ServiceNetworking/trafficControllers` delegation |
| Role assignment errors | Ensure the identity has `AppGw for Containers Configuration Manager` on the MC_ RG and `Network Contributor` on the VNet |

---

## Next step

Proceed to **[Step 3 – Migrate from NGINX to App Gateway for Containers](../03-migration/README.md)**.
