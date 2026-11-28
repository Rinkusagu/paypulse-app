# Start PayPulse on a local Kind cluster (all containers managed by Kubernetes).
$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

$KindClusterName = if ($env:KIND_CLUSTER_NAME) { $env:KIND_CLUSTER_NAME } else { "paypulse" }
$KindNamespace = if ($env:KIND_NAMESPACE) { $env:KIND_NAMESPACE } else { "paypulse" }
$HelmRelease = if ($env:HELM_RELEASE) { $env:HELM_RELEASE } else { "paypulse" }
$GitopsDir = if ($env:GITOPS_DIR) { $env:GITOPS_DIR } else { Join-Path (Split-Path $RootDir -Parent) "paypulse-gitops" }
$KindBin = Join-Path $env:LOCALAPPDATA "kind\kind.exe"
$LogDir = Join-Path $env:TEMP "paypulse-kind"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

function Write-Log($msg) { Write-Host "[paypulse] $msg" }
function Assert-Cmd($name, $fallback) {
  if (Get-Command $name -ErrorAction SilentlyContinue) { return $name }
  if ($fallback -and (Test-Path $fallback)) { return $fallback }
  throw "$name not found. Install it and ensure it is on PATH."
}

$kind = Assert-Cmd "kind" $KindBin
$kubectl = Assert-Cmd "kubectl" $null
$helm = Assert-Cmd "helm" $null

if (-not (Test-Path (Join-Path $RootDir ".env"))) {
  Copy-Item (Join-Path $RootDir ".env.example") (Join-Path $RootDir ".env")
  Write-Log "Created .env from .env.example"
}

# Parse .env into a hashtable (simple KEY=VALUE lines)
$EnvMap = @{}
Get-Content (Join-Path $RootDir ".env") | ForEach-Object {
  $line = $_.Trim()
  if (-not $line -or $line.StartsWith("#")) { return }
  $idx = $line.IndexOf("=")
  if ($idx -lt 1) { return }
  $EnvMap[$line.Substring(0, $idx).Trim()] = $line.Substring($idx + 1).Trim()
}

Write-Log "Stopping Docker Compose so ports/resources are free..."
docker compose down 2>$null | Out-Null

$clusters = @()
try {
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  $clusters = @(& $kind get clusters 2>&1 | Where-Object { $_ -is [string] -or $_.ToString() } | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -notmatch "No kind clusters" })
  $ErrorActionPreference = $prevEap
} catch {
  $clusters = @()
}
if (-not ($clusters | Where-Object { $_ -eq $KindClusterName })) {
  Write-Log "Creating Kind cluster '$KindClusterName'..."
  & $kind create cluster --name $KindClusterName --config (Join-Path $RootDir "kind\cluster.yaml")
  if ($LASTEXITCODE -ne 0) { throw "kind create cluster failed" }
} else {
  Write-Log "Kind cluster '$KindClusterName' already exists."
  & $kind export kubeconfig --name $KindClusterName | Out-Null
}

Write-Log "Building images..."
docker build -t paypulse/payment-api:local -f docker/payment-api.Dockerfile .
docker build -t paypulse/ledger-worker:local -f docker/ledger-worker.Dockerfile .
docker build -t paypulse/web:local -f docker/web.Dockerfile `
  --build-arg NEXT_PUBLIC_API_URL=http://localhost:8000 .

Write-Log "Loading images into Kind..."
& $kind load docker-image paypulse/payment-api:local --name $KindClusterName
& $kind load docker-image paypulse/ledger-worker:local --name $KindClusterName
& $kind load docker-image paypulse/web:local --name $KindClusterName

$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$ns = (& $kubectl get ns $KindNamespace -o name 2>&1 | Out-String).Trim()
$ErrorActionPreference = $prevEap
if (-not $ns -or $ns -match "NotFound|Error") {
  & $kubectl create namespace $KindNamespace | Out-Null
}

$mysqlRoot = if ($EnvMap["MYSQL_ROOT_PASSWORD"]) { $EnvMap["MYSQL_ROOT_PASSWORD"] } else { "changeme_root_local_only" }
$mysqlUser = if ($EnvMap["MYSQL_USER"]) { $EnvMap["MYSQL_USER"] } else { "paypulse" }
$mysqlPass = $EnvMap["MYSQL_PASSWORD"]
$mysqlDb = if ($EnvMap["MYSQL_DATABASE"]) { $EnvMap["MYSQL_DATABASE"] } else { "paypulse" }
if (-not $mysqlPass) { throw "MYSQL_PASSWORD missing from .env" }

Write-Log "Applying secrets..."
& $kubectl -n $KindNamespace create secret generic paypulse-secrets `
  --from-literal=MYSQL_ROOT_PASSWORD=$mysqlRoot `
  --from-literal=MYSQL_PASSWORD=$mysqlPass `
  --from-literal=MYSQL_USER=$mysqlUser `
  --from-literal=MYSQL_DATABASE=$mysqlDb `
  --dry-run=client -o yaml | & $kubectl apply -f - | Out-Null

$values = Join-Path $GitopsDir "environments\local\values.yaml"
if (-not (Test-Path $values)) { throw "Missing Helm values at $values" }

Write-Log "Deploying Helm chart (mysql, redis, otel, payment-api, ledger-worker, web)..."
& $helm upgrade --install $HelmRelease (Join-Path $GitopsDir "charts\paypulse") `
  --namespace $KindNamespace `
  --create-namespace `
  -f $values `
  --wait --timeout 8m

Write-Log "Waiting for rollouts..."
& $kubectl -n $KindNamespace rollout status deploy/payment-api --timeout=180s
& $kubectl -n $KindNamespace rollout status deploy/ledger-worker --timeout=180s
& $kubectl -n $KindNamespace rollout status deploy/web --timeout=180s

# Stop any previous port-forwards for these ports
Get-CimInstance Win32_Process -Filter "Name = 'kubectl.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match "port-forward.*(8000:8000|8001:8001|3000:3000)" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Write-Log "Port-forwarding services..."
Start-Process -FilePath $kubectl -ArgumentList @("-n", $KindNamespace, "port-forward", "svc/payment-api", "8000:8000") `
  -WindowStyle Hidden -RedirectStandardOutput (Join-Path $LogDir "pf-api.log") -RedirectStandardError (Join-Path $LogDir "pf-api.err.log")
Start-Process -FilePath $kubectl -ArgumentList @("-n", $KindNamespace, "port-forward", "svc/ledger-worker", "8001:8001") `
  -WindowStyle Hidden -RedirectStandardOutput (Join-Path $LogDir "pf-worker.log") -RedirectStandardError (Join-Path $LogDir "pf-worker.err.log")
Start-Process -FilePath $kubectl -ArgumentList @("-n", $KindNamespace, "port-forward", "svc/web", "3000:3000") `
  -WindowStyle Hidden -RedirectStandardOutput (Join-Path $LogDir "pf-web.log") -RedirectStandardError (Join-Path $LogDir "pf-web.err.log")

Start-Sleep -Seconds 3

function Wait-Http($url, $name, $tries = 60) {
  for ($i = 1; $i -le $tries; $i++) {
    try {
      $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 2
      if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300) {
        Write-Log "$name is healthy ($url)"
        return
      }
    } catch { }
    Start-Sleep -Seconds 2
  }
  throw "$name did not become healthy: $url"
}

Wait-Http "http://localhost:8000/health" "payment-api (kind)"
Wait-Http "http://localhost:8001/health" "ledger-worker (kind)"
Wait-Http "http://localhost:3000/api/health" "web (kind)"

Write-Log "Kind stack is up — all containers managed by the '$KindClusterName' cluster."
Write-Log "  Web UI:         http://localhost:3000"
Write-Log "  Transactions:   http://localhost:3000/transactions"
Write-Log "  API:            http://localhost:8000"
Write-Log "  Worker:         http://localhost:8001"
Write-Log "Pods: kubectl -n $KindNamespace get pods"
