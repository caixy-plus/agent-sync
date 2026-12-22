# Windows PowerShell installer for agent-sync (PowerShell 5.1 & 7+). Pure ASCII.
$ErrorActionPreference = "Stop"

$fromLocal = ""
$repoUrl = ""
$prefix = if ($env:AGENT_SYNC_HOME) { $env:AGENT_SYNC_HOME } else { Join-Path $env:LOCALAPPDATA "agent-sync" }

for ($i = 0; $i -lt $args.Count; $i++) {
  $a = [string]$args[$i]
  if (($a -eq "-FromLocal" -or $a -eq "--from-local") -and ($i + 1) -lt $args.Count) {
    $fromLocal = [string]$args[$i + 1]; $i++
  } elseif (($a -eq "-Repo" -or $a -eq "--repo") -and ($i + 1) -lt $args.Count) {
    $repoUrl = [string]$args[$i + 1]; $i++
  } elseif (($a -eq "-Prefix" -or $a -eq "--prefix") -and ($i + 1) -lt $args.Count) {
    $prefix = [string]$args[$i + 1]; $i++
  }
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $fromLocal -and -not $repoUrl -and (Test-Path -LiteralPath (Join-Path $scriptDir "bin\agent-sync.ps1"))) {
  $fromLocal = $scriptDir
}

if ($fromLocal) {
  $resolved = (Resolve-Path -LiteralPath $fromLocal).Path.TrimEnd("\")
  if (-not (Test-Path -LiteralPath (Join-Path $resolved "bin\agent-sync"))) {
    throw "Invalid local source (missing bin\agent-sync): $resolved"
  }
  $inPlace = $false
  if (Test-Path -LiteralPath $prefix) {
    $prefixResolved = (Resolve-Path -LiteralPath $prefix).Path.TrimEnd("\")
    if ($resolved.ToLowerInvariant() -eq $prefixResolved.ToLowerInvariant()) {
      $prefix = $prefixResolved
      $inPlace = $true
    } elseif ($resolved.ToLowerInvariant().StartsWith($prefixResolved.ToLowerInvariant() + "\")) {
      throw "Install prefix '$prefixResolved' cannot be a parent directory of source '$resolved'"
    }
  }
  if (-not $inPlace) {
    if (Test-Path -LiteralPath $prefix) { Remove-Item -LiteralPath $prefix -Recurse -Force }
    New-Item -ItemType Directory -Path $prefix -Force | Out-Null
    foreach ($item in @("bin", "lib", "hooks", "templates", "docs", "LICENSE", "THIRD_PARTY_NOTICES.md", "README.md", "README.zh-CN.md")) {
      $src = Join-Path $resolved $item
      if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $prefix -Recurse -Force }
    }
  }
} elseif ($repoUrl) {
  $gitCmd = Get-Command git.exe -ErrorAction SilentlyContinue
  if (-not $gitCmd) { throw "git.exe is required for -Repo install" }
  if (Test-Path -LiteralPath (Join-Path $prefix ".git")) {
    & $gitCmd.Source -C $prefix pull --ff-only
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } else {
    if (Test-Path -LiteralPath $prefix) { Remove-Item -LiteralPath $prefix -Recurse -Force }
    & $gitCmd.Source clone --depth 1 $repoUrl $prefix
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  }
} else {
  throw "Run install.ps1 from an agent-sync checkout or pass -FromLocal / -Repo <url>."
}

$prefix = [System.IO.Path]::GetFullPath($prefix)
$binDir = Join-Path $prefix "bin"
Write-Host "OK - installed agent-sync into $prefix"
Write-Host "Add '$binDir' to your user PATH, then run: agent-sync init; if (`$LASTEXITCODE -eq 0) { agent-sync sync }"
