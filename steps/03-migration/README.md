# Step 3 – Migrate from NGINX Ingress to App Gateway for Containers

This is the core of the demo. We perform a **zero-downtime migration** of the
DEFRA Digital Services Portal from NGINX Ingress to **App Gateway for Containers**, using
the **Kubernetes Gateway API**.

---

## Migration at a glance

| Aspect | NGINX Ingress (before) | App Gateway for Containers (after) |
|--------|------------------------|-------------------------------------|
| API kind | `networking.k8s.io/v1` **Ingress** | `gateway.networking.k8s.io/v1` **HTTPRoute** |
| Routing config | Annotations on the Ingress | Declarative HTTPRoute rules |
| Path rewriting | `nginx.ingress.kubernetes.io/rewrite-target` annotation | `URLRewrite` filter in HTTPRoute |
| Load balancer | In-cluster NGINX pod | Azure-managed AGC PaaS |
| Class / controller | `kubernetes.io/ingress.class: nginx` | `gatewayClassName: azure-alb-external` |

---

## How the migration works (zero-downtime)

```
Phase 1 ─ Baseline
  NGINX IP ──► / , /api   (serving traffic)
  AGC IP   ──  (none yet)

Phase 2 ─ Deploy Gateway API resources
  NGINX IP ──► / , /api   (still serving)
  AGC IP   ──► / , /api   (also serving – shadow traffic period)

           ← DNS cut-over point: swap DNS record →

Phase 3 ─ Remove NGINX Ingress
  NGINX IP ──  (no routes)
  AGC IP   ──► / , /api   (sole entry point)
```

During Phase 2, both ingress paths exist simultaneously. This gives you time
to verify the AGC IP, update DNS, and wait for TTL expiry before removing NGINX.

---

## Key manifest changes

### Before – NGINX Ingress

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: defra-ingress
  namespace: defra
  annotations:
    kubernetes.io/ingress.class: "nginx"
    nginx.ingress.kubernetes.io/rewrite-target: /$2
spec:
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: defra-frontend
                port:
                  number: 80
          - path: /api(/|$)(.*)
            pathType: ImplementationSpecific
            backend:
              service:
                name: defra-api                port:
                  number: 80
```

### After – Gateway API (App Gateway for Containers)

**GatewayClass** (cluster-scoped, once per cluster):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: azure-alb-external
spec:
  controllerName: alb.networking.azure.io/alb-controller
```

**Gateway** (namespace-scoped, links to the AGC instance):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: defra-gateway
  namespace: defra
  annotations:
    alb.networking.azure.io/alb-namespace: azure-alb-system
    alb.networking.azure.io/alb-name: agc-defra   # ApplicationLoadBalancer resource name
spec:
  gatewayClassName: azure-alb-external
  listeners:
    - name: http-listener
      port: 80
      protocol: HTTP
      allowedRoutes:
        namespaces:
          from: Same
```

**HTTPRoute** (replaces the Ingress – clean, no annotations):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: defra-route
  namespace: defra
spec:
  parentRefs:
    - name: defra-gateway
      namespace: defra
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /api
      filters:
        - type: URLRewrite
          urlRewrite:
            path:
              type: ReplacePrefixMatch
              replacePrefixMatch: /
      backendRefs:
        - name: defra-api          port: 80
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: defra-frontend          port: 80
```

---

## Notable Gateway API improvements

1. **No annotations for routing logic** – path rewrites, header manipulation,
   and traffic splitting are first-class fields in HTTPRoute, not controller-
   specific annotations.

2. **Traffic splitting** (e.g. canary deployments) uses `weight` fields:
   ```yaml
   backendRefs:
     - name: defra-frontend-v2
       port: 80
       weight: 20
     - name: defra-frontend-v1
       port: 80
       weight: 80
   ```

3. **Separation of concerns** – platform team manages GatewayClass/Gateway;
   app teams manage HTTPRoutes. No cluster-admin access required for route changes.

---

## Run the migration

```bash
bash steps/03-migration/migrate.sh
```

The script guides you through all four phases interactively. At the DNS
cut-over prompt, update your DNS record before confirming NGINX removal.

---

## Manual step-by-step

If you prefer applying manifests manually:

```bash
# 1. Apply GatewayClass and Gateway
kubectl apply -f steps/03-migration/gateway.yaml

# 2. Apply HTTPRoute
kubectl apply -f steps/03-migration/httproute.yaml

# 3. Wait for Gateway address
kubectl get gateway defra-gateway -n defra -w

# 4. Test via the new IP
AGC_IP=$(kubectl get gateway defra-gateway -n defra \
           -o jsonpath='{.status.addresses[0].value}')
curl http://${AGC_IP}/
curl http://${AGC_IP}/api

# 5. Remove NGINX Ingress (after DNS cut-over)
kubectl delete ingress defra-ingress -n defra

# 6. (Optional) Uninstall NGINX controller
helm uninstall ingress-nginx -n ingress-nginx
```

---

## Verify final state

```bash
# Gateway and HTTPRoute status
kubectl get gateway,httproute -n defra

# AGC resource in Kubernetes
kubectl describe applicationloadbalancer agc-defra -n azure-alb-system

# No more NGINX ingress
kubectl get ingress -n defra   # should return: No resources found
```

---

## Congratulations!

The DEFRA Digital Services Portal is now served entirely by **Azure App Gateway for
Containers**. NGINX is no longer in the critical path.
