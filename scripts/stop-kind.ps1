# Stop PayPulse Kind workloads. Pass -Cluster to delete the Kind cluster too.
param(
  [switch]$Cluster
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

$KindClusterName = if ($env:KIND_CLUSTER_NAME) { $env:KIND_CLUSTER_NAME } else { "paypulse" }
$KindNamespace = if ($env:KIND_NAMESPACE) { $env:KIND_NAMESPACE } else { "paypulse" }
$HelmRelease = if ($env:HELM_RELEASE) { $env:HELM_RELEASE } else { "paypulse" }
$KindBin = Join-Path $env:LOCALAPPDATA "kind\kind.exe"

function Write-Log($msg) { Write-Host "[paypulse] $msg" }
function Resolve-Cmd($name, $fallback) {
  if (Get-Command $name -ErrorAction SilentlyContinue) { return $name }
  if ($fallback -and (Test-Path $fallback)) { return $fallback }
  return $null
}

$kind = Resolve-Cmd "kind" $KindBin
$kubectl = Resolve-Cmd "kubectl" $null
$helm = Resolve-Cmd "helm" $null

Get-CimInstance Win32_Process -Filter "Name = 'kubectl.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match "port-forward.*(8000:8000|8001:8001|3000:3000|paypulse)" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

if ($helm -and $kubectl) {
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  $null = & $helm -n $KindNamespace status $HelmRelease 2>&1
  $helmOk = ($LASTEXITCODE -eq 0)
  $ErrorActionPreference = $prevEap
  if ($helmOk) {
    Write-Log "Uninstalling Helm release '$HelmRelease'..."
    & $helm uninstall $HelmRelease -n $KindNamespace
  }
  $ErrorActionPreference = "Continue"
  $ns = (& $kubectl get ns $KindNamespace -o name 2>&1 | Out-String).Trim()
  $ErrorActionPreference = $prevEap
  if ($ns -and $ns -notmatch "NotFound|Error") {
    Write-Log "Deleting namespace '$KindNamespace'..."
    & $kubectl delete namespace $KindNamespace --wait=false
  }
}

if ($Cluster) {
  if (-not $kind) { throw "kind not found" }
  Write-Log "Deleting Kind cluster '$KindClusterName'..."
  & $kind delete cluster --name $KindClusterName
} else {
  Write-Log "Kind app stopped. Cluster kept. Pass -Cluster to delete the Kind cluster."
}
