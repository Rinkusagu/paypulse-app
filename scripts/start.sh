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

  local expected_nodes=3
  local ingress_manifest="https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.12.0/deploy/static/provider/kind/deploy.yaml"
  local metrics_manifest="https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.7.2/components.yaml"
  local metrics_patch="$ROOT_DIR/kind/metrics-server-patch.json"
  local web_url="http://localhost:8080"
  local api_url="http://localhost:8080/pay-api"

  if kind get clusters 2>/dev/null | grep -qx "$KIND_CLUSTER_NAME"; then
    local node_count
    node_count="$(kubectl get nodes --no-headers 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "$node_count" == "$expected_nodes" ]]; then
      log "Kind cluster '$KIND_CLUSTER_NAME' already exists ($node_count nodes)."
    else
      log "Cluster topology outdated ($node_count nodes, want $expected_nodes). Recreating..."
      kind delete cluster --name "$KIND_CLUSTER_NAME"
      log "Creating Kind cluster '$KIND_CLUSTER_NAME' (1 control-plane + 2 workers)..."
      kind create cluster --name "$KIND_CLUSTER_NAME" --config "$ROOT_DIR/kind/cluster.yaml"
    fi
  else
    log "Creating Kind cluster '$KIND_CLUSTER_NAME' (1 control-plane + 2 workers)..."
    kind create cluster --name "$KIND_CLUSTER_NAME" --config "$ROOT_DIR/kind/cluster.yaml"
  fi

  log "Installing ingress-nginx for Kind..."
  kubectl apply -f "$ingress_manifest"
  kubectl wait --namespace ingress-nginx \
    --for=condition=ready pod \
    --selector=app.kubernetes.io/component=controller \
    --timeout=180s

  log "Installing metrics-server (kubectl top)..."
  kubectl apply -f "$metrics_manifest"
  kubectl -n kube-system patch deployment metrics-server --type=json --patch-file "$metrics_patch"
  kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s

  log "Building images..."
  docker build -t paypulse/payment-api:local -f docker/payment-api.Dockerfile .
  docker build -t paypulse/ledger-worker:local -f docker/ledger-worker.Dockerfile .
  docker build -t paypulse/web:local -f docker/web.Dockerfile \
    --build-arg NEXT_PUBLIC_API_URL="$api_url" .

  log "Loading images into Kind..."
  kind load docker-image paypulse/payment-api:local --name "$KIND_CLUSTER_NAME"
  kind load docker-image paypulse/ledger-worker:local --name "$KIND_CLUSTER_NAME"
  kind load docker-image paypulse/web:local --name "$KIND_CLUSTER_NAME"

  kubectl get ns "$KIND_NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$KIND_NAMESPACE"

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

  log "Deploying Helm chart (with Ingress)..."
  helm upgrade --install "$HELM_RELEASE" "$GITOPS_DIR/charts/paypulse" \
    --namespace "$KIND_NAMESPACE" \
    --create-namespace \
    -f "$values" \
    --wait --timeout 8m

  if [[ -f "$GITOPS_DIR/environments/local/application.yaml" ]]; then
    log "Applying ArgoCD Application (requires ArgoCD installed in cluster)..."
    kubectl apply -f "$GITOPS_DIR/environments/local/application.yaml" || \
      log "ArgoCD Application apply skipped/failed (install ArgoCD to enable GitOps sync)."
  fi

  log "Waiting for rollouts..."
  kubectl -n "$KIND_NAMESPACE" rollout status deploy/payment-api --timeout=180s
  kubectl -n "$KIND_NAMESPACE" rollout status deploy/ledger-worker --timeout=180s
  kubectl -n "$KIND_NAMESPACE" rollout status deploy/web --timeout=180s

  wait_http "$web_url/api/health" "web (ingress)"
  wait_http "$api_url/health" "payment-api (ingress)"
  log "Kind stack is up — Ingress: Web $web_url  API $api_url"
}

case "$MODE" in
  compose|"") start_compose ;;
  kind) start_kind ;;
  *) err "Usage: $0 [compose|kind]"; exit 1 ;;
esac
