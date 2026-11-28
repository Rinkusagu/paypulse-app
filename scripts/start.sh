#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

MODE="${1:-compose}"
ensure_env_file

start_compose() {
  log "Starting PayPulse with Docker Compose..."
  docker compose up -d --build
  wait_http "$API_URL/health" "payment-api"
  wait_http "$WORKER_URL/health" "ledger-worker"
  wait_http "http://localhost:3000/api/health" "web"
  log "Compose stack is up."
  log "  Web UI:         http://localhost:3000"
  log "  Transactions:   http://localhost:3000/transactions"
  log "  API:            $API_URL"
  log "  Worker:         $WORKER_URL"
}

start_kind() {
  command -v kind >/dev/null || { err "kind not installed"; exit 1; }
  command -v kubectl >/dev/null || { err "kubectl not installed"; exit 1; }
  command -v helm >/dev/null || { err "helm not installed"; exit 1; }

  if ! kind get clusters 2>/dev/null | grep -qx "$KIND_CLUSTER_NAME"; then
    log "Creating Kind cluster '$KIND_CLUSTER_NAME'..."
    kind create cluster --name "$KIND_CLUSTER_NAME" --config "$ROOT_DIR/kind/cluster.yaml"
  else
    log "Kind cluster '$KIND_CLUSTER_NAME' already exists."
  fi

  log "Building images..."
  docker build -t paypulse/payment-api:local -f docker/payment-api.Dockerfile .
  docker build -t paypulse/ledger-worker:local -f docker/ledger-worker.Dockerfile .
  docker build -t paypulse/web:local -f docker/web.Dockerfile \
    --build-arg NEXT_PUBLIC_API_URL=http://localhost:8000 .

  log "Loading images into Kind..."
  kind load docker-image paypulse/payment-api:local --name "$KIND_CLUSTER_NAME"
  kind load docker-image paypulse/ledger-worker:local --name "$KIND_CLUSTER_NAME"
  kind load docker-image paypulse/web:local --name "$KIND_CLUSTER_NAME"

  kubectl get ns "$KIND_NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$KIND_NAMESPACE"

  # Apply local secrets from .env (not committed)
  # shellcheck disable=SC1091
  set -a
  source "$ROOT_DIR/.env"
  set +a
  kubectl -n "$KIND_NAMESPACE" create secret generic paypulse-secrets \
    --from-literal=MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-changeme_root_local_only}" \
    --from-literal=MYSQL_PASSWORD="${MYSQL_PASSWORD}" \
    --from-literal=MYSQL_USER="${MYSQL_USER:-paypulse}" \
    --from-literal=MYSQL_DATABASE="${MYSQL_DATABASE:-paypulse}" \
    --dry-run=client -o yaml | kubectl apply -f -

  local values="$GITOPS_DIR/environments/local/values.yaml"
  if [[ ! -f "$values" ]]; then
    err "Missing Helm values at $values"
    exit 1
  fi

  log "Deploying Helm chart..."
  helm upgrade --install "$HELM_RELEASE" "$GITOPS_DIR/charts/paypulse" \
    --namespace "$KIND_NAMESPACE" \
    --create-namespace \
    -f "$values" \
    --wait --timeout 5m

  # Optional ArgoCD Application if chart/manifest present
  if [[ -f "$GITOPS_DIR/environments/local/application.yaml" ]]; then
    log "Applying ArgoCD Application (requires ArgoCD installed in cluster)..."
    kubectl apply -f "$GITOPS_DIR/environments/local/application.yaml" || \
      log "ArgoCD Application apply skipped/failed (install ArgoCD to enable GitOps sync)."
  fi

  log "Waiting for rollouts..."
  kubectl -n "$KIND_NAMESPACE" rollout status deploy/payment-api --timeout=180s
  kubectl -n "$KIND_NAMESPACE" rollout status deploy/ledger-worker --timeout=180s
  kubectl -n "$KIND_NAMESPACE" rollout status deploy/web --timeout=180s

  log "Port-forwarding services (background)..."
  pkill -f "port-forward.*(8000:8000|8001:8001|3000:3000)" 2>/dev/null || true
  kubectl -n "$KIND_NAMESPACE" port-forward svc/payment-api 8000:8000 >/tmp/paypulse-pf-api.log 2>&1 &
  kubectl -n "$KIND_NAMESPACE" port-forward svc/ledger-worker 8001:8001 >/tmp/paypulse-pf-worker.log 2>&1 &
  kubectl -n "$KIND_NAMESPACE" port-forward svc/web 3000:3000 >/tmp/paypulse-pf-web.log 2>&1 &
  sleep 2
  wait_http "http://localhost:8000/health" "payment-api (kind)"
  wait_http "http://localhost:3000/api/health" "web (kind)"
  log "Kind stack is up. Web UI: http://localhost:3000"
}

case "$MODE" in
  compose|"") start_compose ;;
  kind) start_kind ;;
  *) err "Usage: $0 [compose|kind]"; exit 1 ;;
esac
