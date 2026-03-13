# AKS: Migrating from NGINX Ingress to App Gateway for Containers

A three-step walkthrough demo that takes you from a classic NGINX Ingress
setup to **Azure App Gateway for Containers** using the
**Kubernetes Gateway API** – zero downtime, no secrets, no manual Azure portal
clicks.

---

## What you will build

```
Step 1 – Initial setup
  ┌─────────────────────────────────────────────────────────┐
  │  AKS Cluster (Azure CNI Overlay, OIDC, Workload ID)     │
  │                                                         │
  │  [Internet] → Azure LB → NGINX Ingress Controller       │
  │                                /    \                   │
  │                      defra-frontend  defra-api           │
  └─────────────────────────────────────────────────────────┘

Step 2 – Install App Gateway for Containers
  ┌─────────────────────────────────────────────────────────┐
  │  ALB Controller (Workload Identity)                     │
  │  App Gateway for Containers (provisioned, idle)         │
  └─────────────────────────────────────────────────────────┘

Step 3 – Migration (zero-downtime cut-over)
  ┌─────────────────────────────────────────────────────────┐
  │  [Internet] → App Gateway for Containers                │
  │                   HTTPRoute /    \                      │
  │                 defra-frontend  defra-api               │
  │                                                         │
  │  NGINX Ingress removed                                  │
  └─────────────────────────────────────────────────────────┘
```

---

## Repository structure

```
.
├── azure.yaml                            # azd project config
├── infra/
│   ├── main.bicep                        # Subscription-scope entry point
│   ├── main.bicepparam                   # azd parameter bindings
│   └── modules/
│       ├── network.bicep                 # VNet + subnets (aks-subnet, agc-subnet)
│       ├── aks.bicep                     # AKS, ALB identity, roles, federated creds
│       ├── acr.bicep                     # Azure Container Registry
│       └── roleAssignment.bicep          # Cross-RG role assignment helper
├── src/
│   ├── frontend/                         # Static HTML frontend (nginx container)
│   │   └── Dockerfile
│   └── api/                              # Python Flask mock API
│       ├── Dockerfile
│       ├── app.py
│       └── requirements.txt
├── app/
│   ├── namespace.yaml                    # defra namespace
│   ├── deployment.yaml                   # defra-frontend + defra-api deployments
│   └── service.yaml                      # ClusterIP services
└── steps/
    ├── 01-initial-setup/
    │   ├── README.md                     # Step 1 instructions
    │   ├── deploy.sh                     # Install NGINX + deploy app
    │   └── nginx-ingress.yaml            # NGINX Ingress with path routing
    ├── 02-install-agc/
    │   ├── README.md                     # Step 2 instructions
    │   └── install-agc.sh               # Install ALB Controller + create AGC
    └── 03-migration/
        ├── README.md                     # Step 3 instructions + diff
        ├── migrate.sh                    # Guided migration script
        ├── gateway.yaml                  # GatewayClass + Gateway
        └── httproute.yaml               # HTTPRoute (replaces NGINX Ingress)
```

---

## Pre-requisites

| Tool | Min version | Install |
|------|-------------|---------|
| Azure CLI | 2.60 | [docs.microsoft.com](https://learn.microsoft.com/cli/azure/install-azure-cli) |
| azd | 1.9 | `winget install microsoft.azd` / `brew install azd` |
| kubectl | 1.29 | [kubernetes.io](https://kubernetes.io/docs/tasks/tools/) |
| Helm | 3.14 | [helm.sh](https://helm.sh/docs/intro/install/) |

You need an Azure subscription with enough quota for:
- 1 AKS cluster (2 × `Standard_D4s_v5` nodes by default)
- 1 App Gateway for Containers instance

---

## Quickstart

### 1. Clone and initialise

```bash
git clone <this-repo>
cd demo-aks-nginx-to-agc-migration

az login
azd auth login
```

### 2. Provision infrastructure

```bash
azd up
```

Select your subscription, location, and environment name when prompted.
`azd` will deploy:
- Resource group
- Virtual network (two subnets)
- AKS cluster (OIDC + Workload Identity enabled)
- Managed identity for the ALB controller (with role assignments + federated credential)

> `azd up` saves outputs (cluster name, resource group, ALB identity client ID)
> to the azd environment so the step scripts can load them automatically.

### 3. Step 1 – NGINX Ingress + demo app

```bash
bash steps/01-initial-setup/deploy.sh
```

### 4. Step 2 – Install App Gateway for Containers

```bash
bash steps/02-install-agc/install-agc.sh
```

### 5. Step 3 – Migrate to App Gateway for Containers

```bash
bash steps/03-migration/migrate.sh
```

---

## Environment variables

The scripts load these automatically from the azd environment (`azd env get-values`).
You can also export them manually:

| Variable | Description |
|----------|-------------|
| `AZURE_RESOURCE_GROUP` | Resource group name |
| `AZURE_AKS_CLUSTER_NAME` | AKS cluster name |
| `ALB_IDENTITY_CLIENT_ID` | ALB controller managed identity client ID |
| `AZURE_LOCATION` | Azure region |
| `AGC_SUBNET_NAME` | App Gateway for Containers subnet name (default: `agc-subnet`) |
| `AZURE_CONTAINER_REGISTRY_ENDPOINT` | ACR login server (e.g. `acrXXXXXX.azurecr.io`) |

---

## Why Gateway API over Ingress?

The Kubernetes `Ingress` API was designed as a minimal common denominator.
Advanced features (rewrites, header manipulation, traffic splitting) ended up
as controller-specific annotations – not portable between NGINX, Traefik, and
cloud-native implementations.

**Kubernetes Gateway API** (`gateway.networking.k8s.io`) solves this:

- **Expressive routing** – matches, filters, and rewrites are first-class fields.
- **Role-oriented** – GatewayClass (infra), Gateway (ops), HTTPRoute (dev).
- **Portable** – the same HTTPRoute manifest works across any conformant implementation.
- **App Gateway for Containers** is a fully conformant, Azure-managed Gateway API implementation.

---

## Clean up

```bash
azd down
```

This removes all Azure resources created by `azd up`.

---

## Further reading

- [App Gateway for Containers – overview](https://learn.microsoft.com/azure/application-gateway/for-containers/overview)
- [Kubernetes Gateway API](https://gateway-api.sigs.k8s.io/)
- [ALB Controller – managed deployment](https://learn.microsoft.com/azure/application-gateway/for-containers/quickstart-deploy-application-gateway-for-containers-alb-controller)
- [Migrate from Ingress to Gateway API](https://learn.microsoft.com/azure/application-gateway/for-containers/migrate-from-agic-ingress)
