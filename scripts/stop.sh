#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

MODE="${1:-compose}"
DELETE_CLUSTER=false
for arg in "$@"; do
  case "$arg" in
    --cluster|--delete-cluster) DELETE_CLUSTER=true ;;
    -v|--volumes) COMPOSE_VOLUMES=true ;;
  esac
done
COMPOSE_VOLUMES="${COMPOSE_VOLUMES:-false}"

stop_compose() {
  log "Stopping Docker Compose stack..."
  if [[ "$COMPOSE_VOLUMES" == "true" ]]; then
    docker compose down -v
  else
    docker compose down
  fi
  log "Compose stack stopped."
}

stop_kind() {
  command -v helm >/dev/null || { err "helm not installed"; exit 1; }
  pkill -f "port-forward.*paypulse|port-forward.*8000:8000|port-forward.*8001:8001" 2>/dev/null || true

  if helm -n "$KIND_NAMESPACE" status "$HELM_RELEASE" >/dev/null 2>&1; then
    log "Uninstalling Helm release '$HELM_RELEASE'..."
    helm uninstall "$HELM_RELEASE" -n "$KIND_NAMESPACE" || true
  fi

  if kubectl get ns "$KIND_NAMESPACE" >/dev/null 2>&1; then
    log "Deleting namespace '$KIND_NAMESPACE'..."
    kubectl delete namespace "$KIND_NAMESPACE" --wait=false || true
  fi

  if [[ "$DELETE_CLUSTER" == "true" ]]; then
    log "Deleting Kind cluster '$KIND_CLUSTER_NAME'..."
    kind delete cluster --name "$KIND_CLUSTER_NAME"
  else
    log "Kind app stopped. Cluster kept. Pass --cluster to delete the Kind cluster."
  fi
}

case "$MODE" in
  compose|"") stop_compose ;;
  kind) stop_kind ;;
  *) err "Usage: $0 [compose|kind] [--volumes|-v] [--cluster]"; exit 1 ;;
esac
