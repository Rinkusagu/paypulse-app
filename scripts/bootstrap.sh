#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

MODE="${1:-compose}"

need() {
  if ! command -v "$1" >/dev/null 2>&1; then
    err "Missing required tool: $1"
    MISSING=1
  else
    log "Found $1: $(command -v "$1")"
  fi
}

MISSING=0
need docker
need curl

case "$MODE" in
  compose|"")
    if ! docker compose version >/dev/null 2>&1; then
      err "Docker Compose plugin required"
      MISSING=1
    fi
    ;;
  kind)
    need kind
    need kubectl
    need helm
    ;;
  *)
    err "Usage: $0 [compose|kind]"
    exit 1
    ;;
esac

if [[ "$MISSING" -ne 0 ]]; then
  exit 1
fi

ensure_env_file
log "Prerequisites OK. Starting mode=$MODE ..."
exec "$SCRIPT_DIR/start.sh" "$MODE"
