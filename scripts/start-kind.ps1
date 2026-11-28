# Start PayPulse on a local Kind cluster (1 control-plane + 2 workers + Ingress).
$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

$KindClusterName = if ($env:KIND_CLUSTER_NAME) { $env:KIND_CLUSTER_NAME } else { "paypulse" }
$KindNamespace = if ($env:KIND_NAMESPACE) { $env:KIND_NAMESPACE } else { "paypulse" }
$HelmRelease = if ($env:HELM_RELEASE) { $env:HELM_RELEASE } else { "paypulse" }
$GitopsDir = if ($env:GITOPS_DIR) { $env:GITOPS_DIR } else { Join-Path (Split-Path $RootDir -Parent) "paypulse-gitops" }
$KindBin = Join-Path $env:LOCALAPPDATA "kind\kind.exe"
$IngressManifest = "https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.12.0/deploy/static/provider/kind/deploy.yaml"
$MetricsServerManifest = "https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.7.2/components.yaml"
$MetricsServerPatch = Join-Path $RootDir "kind\metrics-server-patch.json"
$ExpectedNodes = 3
$WebPublicUrl = "http://localhost:8080"
$ApiPublicUrl = "http://localhost:8080/pay-api"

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
  $clusters = @(& $kind get clusters 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -notmatch "No kind clusters" })
  $ErrorActionPreference = $prevEap
} catch {
  $clusters = @()
}

$needCreate = $true
if ($clusters | Where-Object { $_ -eq $KindClusterName }) {
  & $kind export kubeconfig --name $KindClusterName | Out-Null
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  $nodeCount = @(& $kubectl get nodes --no-headers 2>&1 | Where-Object { $_ -match "Ready|NotReady" }).Count
  $ErrorActionPreference = $prevEap
  $portMap = (docker ps --format "{{.Names}} {{.Ports}}" | Select-String "paypulse-control-plane").ToString()
  $hasIngressPort = $portMap -match ":8080->80"
  if ($nodeCount -eq $ExpectedNodes -and $hasIngressPort) {
    Write-Log "Kind cluster '$KindClusterName' already exists ($nodeCount nodes, ingress :8080)."
    $needCreate = $false
  } else {
    Write-Log "Cluster topology/ports outdated (nodes=$nodeCount, ports='$portMap'). Recreating..."
    & $kind delete cluster --name $KindClusterName
  }
}

if ($needCreate) {
  Write-Log "Creating Kind cluster '$KindClusterName' (1 control-plane + 2 workers)..."
  & $kind create cluster --name $KindClusterName --config (Join-Path $RootDir "kind\cluster.yaml")
  if ($LASTEXITCODE -ne 0) { throw "kind create cluster failed (is host port 80/443 free?)" }
}

Write-Log "Installing ingress-nginx for Kind..."
& $kubectl apply -f $IngressManifest | Out-Null
& $kubectl wait --namespace ingress-nginx `
  --for=condition=ready pod `
  --selector=app.kubernetes.io/component=controller `
  --timeout=180s

Write-Log "Installing metrics-server (kubectl top)..."
& $kubectl apply -f $MetricsServerManifest | Out-Null
& $kubectl -n kube-system patch deployment metrics-server --type=json --patch-file $MetricsServerPatch | Out-Null
& $kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s

Write-Log "Building images..."
docker build -t paypulse/payment-api:local -f docker/payment-api.Dockerfile .
docker build -t paypulse/ledger-worker:local -f docker/ledger-worker.Dockerfile .
docker build -t paypulse/web:local -f docker/web.Dockerfile `
  --build-arg NEXT_PUBLIC_API_URL=$ApiPublicUrl .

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

Write-Log "Deploying Helm chart (with Ingress)..."
& $helm upgrade --install $HelmRelease (Join-Path $GitopsDir "charts\paypulse") `
  --namespace $KindNamespace `
  --create-namespace `
  -f $values `
  --wait --timeout 8m

Write-Log "Waiting for rollouts..."
& $kubectl -n $KindNamespace rollout status deploy/payment-api --timeout=180s
& $kubectl -n $KindNamespace rollout status deploy/ledger-worker --timeout=180s
& $kubectl -n $KindNamespace rollout status deploy/web --timeout=180s

function Wait-Http($url, $name, $tries = 60) {
  for ($i = 1; $i -le $tries; $i++) {
    try {
      $code = & curl.exe -s -o NUL -w "%{http_code}" --max-time 3 $url
      if ($code -match '^2') {
        Write-Log "$name is healthy ($url)"
        return
      }
    } catch { }
    Start-Sleep -Seconds 2
  }
  throw "$name did not become healthy: $url"
}

Write-Log "Checking Ingress traffic on :8080..."
Wait-Http "$WebPublicUrl/api/health" "web (ingress)"
Wait-Http "$ApiPublicUrl/health" "payment-api (ingress)"

Write-Log "Kind stack is up — 1 control-plane + 2 workers, traffic via Ingress :8080."
Write-Log "  Web UI:         $WebPublicUrl"
Write-Log "  Transactions:   $WebPublicUrl/transactions"
Write-Log "  API:            $ApiPublicUrl"
Write-Log "  API health:     $ApiPublicUrl/health"
Write-Log "Nodes: kubectl get nodes"
Write-Log "Pods:  kubectl -n $KindNamespace get pods -o wide"
Write-Log "Ing:   kubectl -n $KindNamespace get ingress"
