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
cp .env.example .env   # local only — never commit .env
./scripts/check-secrets.sh          # Bash: verify nothing sensitive is tracked
# .\scripts\check-secrets.ps1       # PowerShell
```

`.gitignore` blocks `.env`, keys, `*.tfvars`, kubeconfig, and credential files. Only `.env.example` (demo placeholders) is committed. See [SECURITY.md](SECURITY.md).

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

Kind topology: **1 control-plane + 2 workers**, traffic via **ingress-nginx** on host **:8080** (`/` → web, `/pay-api` → payment-api).

Workloads in namespace `paypulse`: `mysql`, `redis`, `otel-collector`, `payment-api`, `ledger-worker`, `web`.

```powershell
kubectl get nodes
kubectl top node                 # needs metrics-server (installed by start-kind)
kubectl top pods -n paypulse
kubectl -n paypulse get pods -o wide
kubectl -n paypulse get ingress
```

### Docker Compose (optional local alternative)

```powershell
cd paypulse-app
docker compose up -d --build
docker compose down
```

## Local URLs

### Kind (Ingress)

| Service | URL |
|--------|-----|
| **Web UI (Pay)** | http://localhost:8080 |
| **Web Transactions** | http://localhost:8080/transactions |
| payment-api (FastAPI home) | http://localhost:8080/pay-api/ |
| API health | http://localhost:8080/pay-api/health |
| API ready | http://localhost:8080/pay-api/ready |
| API transactions | http://localhost:8080/pay-api/transactions |
| **Swagger UI (GET/POST methods)** | http://localhost:8080/pay-api/docs |
| ReDoc | http://localhost:8080/pay-api/redoc |

> Note: use the `/pay-api/...` paths. Plain `http://localhost:8080/health` hits the Next.js app and returns 404.  
> `/pay` is **POST only** — open Swagger to try it, or use the Web UI.

### Compose

| Service | URL |
|--------|-----|
| **Web UI (Pay)** | http://localhost:3000 |
| **Web Transactions** | http://localhost:3000/transactions |
| payment-api | http://localhost:8000 |
| ledger-worker | http://localhost:8001 |

**Where to see payment status (Kind)**

1. After pay: success message on http://localhost:8080 (`Queued …`)
2. When committed: table on http://localhost:8080/transactions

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

## MySQL persistence (Kind)

MySQL uses a **PersistentVolume** + **PersistentVolumeClaim** (`mysql-data` → `paypulse-mysql-pv`, hostPath on `paypulse-worker`).

```powershell
kubectl get pv,pvc -n paypulse
kubectl -n paypulse get pod -l app=mysql -o wide
```

## View MySQL data

Use the password from your local `.env` (`MYSQL_PASSWORD`). Demo default in `.env.example` is for local only.

Kind:

```powershell
kubectl -n paypulse exec -it deploy/mysql -- `
  mysql -u paypulse -p"$env:MYSQL_PASSWORD" paypulse `
  -e "SELECT * FROM transactions ORDER BY created_at DESC;"
```

Compose:

```powershell
docker compose exec mysql `
  mysql -u paypulse -p"$env:MYSQL_PASSWORD" paypulse `
  -e "SELECT * FROM transactions ORDER BY created_at DESC;"
```

(Load `.env` first, or substitute your local password interactively with `-p` alone.)
