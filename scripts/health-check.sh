#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

MODE="${1:-compose}"
API_URL="${PAYPULSE_API_URL:-http://localhost:8000}"
WORKER_URL="${PAYPULSE_WORKER_URL:-http://localhost:8001}"
FAILED=0

check_url() {
  local url="$1"
  if curl -fsS "$url"; then
    echo
    log "OK $url"
  else
    err "FAIL $url"
    FAILED=1
  fi
}

log "Running health-check mode=$MODE"

check_url "$API_URL/health"
check_url "$API_URL/ready"
check_url "$WORKER_URL/health"
check_url "$WORKER_URL/ready"

if [[ "$MODE" == "compose" ]]; then
  if command -v docker >/dev/null; then
    depth=$(docker compose exec -T redis redis-cli LLEN paypulse:transactions 2>/dev/null || echo "n/a")
    log "Redis queue depth: $depth"
    rows=$(docker compose exec -T mysql \
      mysql -N -u "${MYSQL_USER:-paypulse}" -p"${MYSQL_PASSWORD:-changeme_local_only}" "${MYSQL_DATABASE:-paypulse}" \
      -e "SELECT count(*) FROM transactions;" 2>/dev/null || echo "n/a")
    log "MySQL transaction rows: $rows"
  fi
elif [[ "$MODE" == "kind" ]]; then
  kubectl get pods -n "$KIND_NAMESPACE"
  not_ready=$(kubectl get pods -n "$KIND_NAMESPACE" --no-headers 2>/dev/null | awk '$2 !~ /^[0-9]+\/[0-9]+$/ || $3 != "Running" {print}' | wc -l | tr -d ' ')
  if [[ "${not_ready:-0}" != "0" ]]; then
    err "Some pods are not Ready/Running"
    FAILED=1
  else
    log "All pods Ready/Running in $KIND_NAMESPACE"
  fi
fi

if [[ "$FAILED" -ne 0 ]]; then
  exit 1
fi
log "Health-check passed."
