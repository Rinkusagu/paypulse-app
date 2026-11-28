# PayPulse Interview / Reliability Demo Script

## 1) Compose path (fastest)

```bash
cd paypulse-app
cp .env.example .env
./scripts/bootstrap.sh compose
./scripts/health-check.sh compose
./scripts/load-test.sh
# Open Web UI http://localhost:3000
# Transactions http://localhost:3000/transactions
./scripts/stop.sh compose
```


## 2) Kind path (Kubernetes + HPA + probes)

```bash
./scripts/bootstrap.sh kind
./scripts/status.sh kind
./scripts/health-check.sh kind
./scripts/load-test.sh   # watch HPA: kubectl -n paypulse get hpa -w
```

### Failure / self-heal demo

```bash
# Kill a payment-api pod — Deployment + readiness/liveness restore it
kubectl -n paypulse delete pod -l app=payment-api --field-selector=status.phase=Running | head -1
kubectl -n paypulse get pods -w
```

### Stop Kind

```bash
./scripts/stop.sh kind           # uninstall release
./scripts/stop.sh kind --cluster # also delete Kind cluster
```

## 3) Cloud (optional — costs money)

```bash
# AWS
cd terraform/envs/cloud-eks
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply
# then install ArgoCD + apply environments/aws-prod/application.yaml

# Azure
cd ../cloud-aks
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply

# Always destroy when idle
terraform destroy
```

## Talking points

- CI: GitHub Actions (pytest, ruff, dual push ECR+ACR, GitOps tag bump)
- CD: ArgoCD `selfHeal: true` / `prune: true`
- Probes: `/health` liveness, `/ready` readiness
- Autoscaling: HPA on payment-api
- Secrets: `.env` gitignored; K8s Secret created locally from `.env`
