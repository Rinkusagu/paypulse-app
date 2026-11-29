#!/usr/bin/env bash
# Fail if sensitive files are staged or tracked. Run before push.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail=0
warn() { printf '[check-secrets] WARN: %s\n' "$*" >&2; }
err() { printf '[check-secrets] ERROR: %s\n' "$*" >&2; fail=1; }
ok() { printf '[check-secrets] OK: %s\n' "$*"; }

if [[ ! -d .git ]]; then
  err "Not a git repository"
  exit 1
fi

# .env must be ignored and never tracked
if git check-ignore -q .env 2>/dev/null || [[ ! -f .env ]]; then
  ok ".env is ignored or absent"
else
  err ".env exists but is NOT ignored by .gitignore"
fi

if git ls-files --error-unmatch .env >/dev/null 2>&1; then
  err ".env is tracked by git — unstage/remove it immediately"
fi

# Staged sensitive paths
while IFS= read -r f; do
  [[ -z "$f" ]] && continue
  case "$f" in
    .env|.env.*|*.pem|*.key|credentials.json|*.tfvars|*kubeconfig*|**/secret.yaml|**/secrets.yaml)
      if [[ "$f" == ".env.example" || "$f" == *.tfvars.example ]]; then
        continue
      fi
      err "Sensitive path staged/tracked: $f"
      ;;
  esac
done < <(git diff --cached --name-only; git ls-files)

# Block obvious live secret patterns (exclude this checker — it contains the regex text).
# Split tokens so this file does not match its own patterns.
aws='AKIA''[0-9A-Z]{16}'
gh='ghp_''[A-Za-z0-9]{36}'
xox='xox''[baprs]-[A-Za-z0-9-]+'
pem='BEGIN (RSA |OPENSSH )?PRIVATE'' KEY'
sk='sk_''live_|sk-''live-'
patterns="${aws}|${gh}|${xox}|${pem}|${sk}"
if git grep -nE "$patterns" -- \
  '*.py' '*.ts' '*.tsx' '*.yml' '*.yaml' '*.md' '*.tf' '*.json' '*.env.example' \
  ':(exclude)scripts/check-secrets.*' >/tmp/paypulse-secret-hits 2>/dev/null; then
  err "Possible live secret pattern found in tracked files:"
  cat /tmp/paypulse-secret-hits >&2 || true
else
  ok "No common live-secret patterns in tracked source"
fi

if [[ "$fail" -ne 0 ]]; then
  err "Refusing to proceed — fix the issues above before push"
  exit 1
fi

ok "Secret checks passed"
exit 0
