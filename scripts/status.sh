#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

MODE="${1:-compose}"

status_compose() {
  log "Docker Compose status:"
  docker compose ps || true
  echo
  for url in "$API_URL/health" "$API_URL/ready" "$WORKER_URL/health" "$WORKER_URL/ready"; do
    if curl -fsS "$url" >/dev/null 2>&1; then
      log "OK  $url"
    else
      log "FAIL $url"
    fi
  done
}

status_kind() {
  log "Kind / Kubernetes status (ns=$KIND_NAMESPACE):"
  kubectl get pods,hpa,svc -n "$KIND_NAMESPACE" -o wide || true
  echo
  for url in "http://localhost:8000/health" "http://localhost:8000/ready"; do
    if curl -fsS "$url" >/dev/null 2>&1; then
      log "OK  $url"
    else
      log "FAIL $url (is port-forward running?)"
    fi
  done
}

case "$MODE" in
  compose|"") status_compose ;;
  kind) status_kind ;;
  *) err "Usage: $0 [compose|kind]"; exit 1 ;;
esac
