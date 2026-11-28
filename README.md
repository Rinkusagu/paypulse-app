# PayPulse App

**PayPulse** — FastAPI backend + Next.js frontend payment platform with GitOps DevOps (Compose/Kind → AWS EKS + Azure AKS).

Companion repo: [`paypulse-gitops`](../paypulse-gitops) (Helm charts + ArgoCD Applications).

## What it does

- **Frontend (`web`)** — Next.js payment console at `:3000`
- **`payment-api`** — FastAPI `POST /pay`, `GET /transactions`, `/health`, `/ready`
- **`ledger-worker`** — commits Redis queue items to MySQL
- OpenTelemetry collector for traces/metrics (debug export)
- CI/CD: GitHub Actions (CI) + ArgoCD (CD)

## Secrets (do not push to GitHub)

```bash
cp .env.example .env   # edit real passwords locally
```

`.gitignore` blocks `.env`, keys, `*.tfvars`, kubeconfig, and credential files. Only `.env.example` is committed.

## Start / stop

### Kind (recommended — all containers managed by Kubernetes)

```powershell
cd paypulse-app
Copy-Item .env.example .env   # once
.\scripts\start-kind.ps1      # creates cluster, loads images, Helm deploys everything
.\scripts\stop-kind.ps1       # uninstalls app; keep cluster
.\scripts\stop-kind.ps1 -Cluster  # also deletes the Kind cluster
```

Bash equivalent: `./scripts/start.sh kind` / `./scripts/stop.sh kind [--cluster]`

Workloads in namespace `paypulse`: `mysql`, `redis`, `otel-collector`, `payment-api`, `ledger-worker`, `web`.

```powershell
kubectl -n paypulse get pods
```

### Docker Compose (optional local alternative)

```powershell
cd paypulse-app
docker compose up -d --build
docker compose down
```

## Local URLs (Kind or Compose)

| Service | URL |
|--------|-----|
| **Web UI (Pay)** | http://localhost:3000 |
| **Web Transactions** | http://localhost:3000/transactions |
| payment-api home | http://localhost:8000 |
| API health | http://localhost:8000/health |
| API ready | http://localhost:8000/ready |
| ledger-worker home | http://localhost:8001 |
| ledger-worker health | http://localhost:8001/health |

**Where to see payment status**

1. After pay: success message on http://localhost:3000 (`Queued …`)
2. When committed: table on http://localhost:3000/transactions

## Tests

```bash
pip install ruff pytest httpx
pip install -r services/payment-api/requirements.txt
pip install -r services/ledger-worker/requirements.txt
ruff check services tests
pytest -q
```

## Architecture

```
Browser → Next.js web → payment-api → Redis → ledger-worker → MySQL
                              ↘ OTel Collector (debug)
```

## View MySQL data

Kind:

```powershell
kubectl -n paypulse exec -it deploy/mysql -- mysql -u paypulse -pchangeme_local_only paypulse -e "SELECT * FROM transactions ORDER BY created_at DESC;"
```

Compose:

```powershell
docker compose exec mysql mysql -u paypulse -pchangeme_local_only paypulse -e "SELECT * FROM transactions ORDER BY created_at DESC;"
```
