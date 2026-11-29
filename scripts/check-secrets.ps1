# Fail if sensitive files are staged/tracked. Run before push to GitHub.
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$fail = $false
function Write-Ok($m) { Write-Host "[check-secrets] OK: $m" }
function Write-Err($m) { Write-Host "[check-secrets] ERROR: $m" -ForegroundColor Red; $script:fail = $true }

if (-not (Test-Path .git)) { Write-Err "Not a git repository"; exit 1 }

# .env ignored?
$ignored = git check-ignore -q .env 2>$null; $code = $LASTEXITCODE
if ((Test-Path .env) -and $code -ne 0) {
  Write-Err ".env exists but is NOT ignored by .gitignore"
} else {
  Write-Ok ".env is ignored or absent"
}

$trackedEnv = git ls-files .env
if ($trackedEnv) {
  Write-Err ".env is tracked by git — run: git rm --cached .env"
}

$sensitive = @(
  '\.env$',
  '\.pem$',
  '\.key$',
  'credentials\.json$',
  '\.tfvars$',
  'kubeconfig',
  'secret\.yaml$',
  'secrets\.yaml$'
)
$allow = @('\.env\.example$', '\.tfvars\.example$')

$files = @(git diff --cached --name-only) + @(git ls-files)
$files = $files | Where-Object { $_ } | Select-Object -Unique
foreach ($f in $files) {
  $blocked = $false
  foreach ($pat in $sensitive) {
    if ($f -match $pat) { $blocked = $true; break }
  }
  if (-not $blocked) { continue }
  $allowed = $false
  foreach ($pat in $allow) {
    if ($f -match $pat) { $allowed = $true; break }
  }
  if (-not $allowed) {
    Write-Err "Sensitive path staged/tracked: $f"
  }
}

# Live secret patterns in tracked content
$hit = git grep -nE "AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|BEGIN (RSA |OPENSSH )?PRIVATE KEY|sk_live_|sk-live-" -- "*.py" "*.ts" "*.tsx" "*.yml" "*.yaml" "*.md" "*.sh" "*.ps1" "*.tf" "*.json" 2>$null
if ($LASTEXITCODE -eq 0 -and $hit) {
  Write-Err "Possible live secret pattern found:`n$hit"
} else {
  Write-Ok "No common live-secret patterns in tracked source"
}

if ($fail) {
  Write-Err "Refusing to proceed — fix issues before push"
  exit 1
}
Write-Ok "Secret checks passed"
exit 0
