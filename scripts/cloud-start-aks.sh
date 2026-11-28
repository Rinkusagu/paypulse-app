#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/terraform/envs/cloud-aks"
[[ -f terraform.tfvars ]] || cp terraform.tfvars.example terraform.tfvars
terraform init
terraform apply "$@"
