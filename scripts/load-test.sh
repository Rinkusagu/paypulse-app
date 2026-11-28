#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

API_URL="${PAYPULSE_API_URL:-http://localhost:8000}"
REQUESTS="${REQUESTS:-100}"
CONCURRENCY="${CONCURRENCY:-10}"

log "Load testing $API_URL/pay — requests=$REQUESTS concurrency=$CONCURRENCY"

tmp="$(mktemp)"
success=0
fail=0

worker() {
  local i="$1"
  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$API_URL/pay" \
    -H "Content-Type: application/json" \
    -d "{\"amount\":$((1 + i % 50)).99,\"currency\":\"USD\",\"merchant_id\":\"m-load\",\"customer_id\":\"c-$i\"}" || echo "000")
  echo "$code" >>"$tmp"
}

running=0
for ((i = 1; i <= REQUESTS; i++)); do
  worker "$i" &
  running=$((running + 1))
  if ((running >= CONCURRENCY)); then
    wait -n 2>/dev/null || wait
    running=$((running - 1))
  fi
done
wait

while read -r code; do
  if [[ "$code" == "202" ]]; then
    success=$((success + 1))
  else
    fail=$((fail + 1))
  fi
done <"$tmp"
rm -f "$tmp"

log "Done. success=$success fail=$fail"
[[ "$fail" -eq 0 ]]
