#!/usr/bin/env bash
# Shared helpers for PayPulse scripts.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:-compose}"
API_URL="${PAYPULSE_API_URL:-http://localhost:8000}"
WORKER_URL="${PAYPULSE_WORKER_URL:-http://localhost:8001}"
KIND_CLUSTER_NAME="${KIND_CLUSTER_NAME:-paypulse}"
KIND_NAMESPACE="${KIND_NAMESPACE:-paypulse}"
HELM_RELEASE="${HELM_RELEASE:-paypulse}"
GITOPS_DIR="${GITOPS_DIR:-$ROOT_DIR/../paypulse-gitops}"

log() { printf '[paypulse] %s\n' "$*"; }
err() { printf '[paypulse] ERROR: %s\n' "$*" >&2; }

ensure_env_file() {
  if [[ ! -f "$ROOT_DIR/.env" ]]; then
    if [[ -f "$ROOT_DIR/.env.example" ]]; then
      cp "$ROOT_DIR/.env.example" "$ROOT_DIR/.env"
      log "Created .env from .env.example — edit secrets before production use."
    else
      err "Missing .env and .env.example"
      exit 1
    fi
  fi
}

wait_http() {
  local url="$1"
  local name="$2"
  local tries="${3:-60}"
  local i
  for ((i = 1; i <= tries; i++)); do
    if curl -fsS "$url" >/dev/null 2>&1; then
      log "$name is healthy ($url)"
      return 0
    fi
    sleep 2
  done
  err "$name did not become healthy: $url"
  return 1
}
