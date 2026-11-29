# Security policy

## Secrets

- **Never commit** `.env`, cloud keys, kubeconfigs, or Terraform `*.tfvars`.
- Copy `.env.example` → `.env` for local use only.
- Values like `changeme_local_only` in `.env.example` / docs are **local demo placeholders**, not production credentials.
- Kubernetes DB credentials are injected at runtime as Secret `paypulse-secrets` (from your local `.env`), not stored in Git.
- GitHub Actions cloud credentials must live in **GitHub Actions secrets** (`AWS_ROLE_TO_ASSUME`, `AZURE_*`, `GITOPS_TOKEN`, etc.), never in workflow YAML literals.

## Before every push

From `paypulse-app`:

```bash
./scripts/check-secrets.sh
```

Or PowerShell:

```powershell
.\scripts\check-secrets.ps1
```

## Reporting

If you accidentally push a real secret, rotate it immediately and scrub git history before making the repo public.
