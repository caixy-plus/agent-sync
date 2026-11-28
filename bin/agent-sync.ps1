# Thin Windows PowerShell wrapper invoking Git Bash on bin/agent-sync.
# Pure ASCII; uses lib/run-from-ps.sh so quotes and spaces never cross Win32 argv.
$ErrorActionPreference = "Stop"

function Find-GitBash {
  $roots = @()
  $gitCmd = Get-Command git.exe -ErrorAction SilentlyContinue
  if ($gitCmd -and $gitCmd.Source) {
    try {
      $execPath = (& $gitCmd.Source --exec-path 2>$null | Select-Object -First 1)
      if ($execPath) {
        $norm = ($execPath.Trim() -replace "/", "\")
        $r = Split-Path (Split-Path (Split-Path $norm -Parent) -Parent) -Parent
        if ($r) { $roots += $r }
      }
    } catch {}
    $roots += (Split-Path (Split-Path $gitCmd.Source -Parent) -Parent)
  }
  if ($env:ProgramFiles) { $roots += (Join-Path $env:ProgramFiles "Git") }
  if (${env:ProgramFiles(x86)}) { $roots += (Join-Path ${env:ProgramFiles(x86)} "Git") }
  if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA "Programs\Git") }
  if ($env:USERPROFILE) { $roots += (Join-Path $env:USERPROFILE "scoop\apps\git\current") }

  $candidates = @()
  foreach ($r in $roots) { if ($r) { $candidates += (Join-Path $r "bin\bash.exe") } }
  foreach ($r in $roots) { if ($r) { $candidates += (Join-Path $r "usr\bin\bash.exe") } }

  foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath $c)) { return $c }
  }
  throw "Git Bash (bash.exe from Git for Windows) was not found. Install via 'winget install --id Git.Git -e'"
}

$binDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$toolDir = Split-Path -Parent $binDir
$libDir = Join-Path $toolDir "lib"
$targetCli = Join-Path $binDir "agent-sync"

$prevHome = $env:HOME
if (-not $env:HOME -and $env:USERPROFILE) { $env:HOME = $env:USERPROFILE }

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8NoBom
try { [Console]::OutputEncoding = $utf8NoBom } catch {}

$gitBash = Find-GitBash
$env:AGY_PS_TARGET = ($targetCli -replace "\\", "/")
$env:AGY_PS_ARGC = [string]$args.Count
for ($j = 0; $j -lt $args.Count; $j++) {
  Set-Item -Path "Env:AGY_PS_ARG_$j" -Value ([string]$args[$j])
}

Push-Location -LiteralPath $libDir
$prevEap = $ErrorActionPreference
try {
  $ErrorActionPreference = "Continue"
  & $gitBash "./run-from-ps.sh"
  $code = $LASTEXITCODE
} finally {
  $ErrorActionPreference = $prevEap
  Pop-Location
  Remove-Item -Path "Env:AGY_PS_TARGET" -ErrorAction SilentlyContinue
  Remove-Item -Path "Env:AGY_PS_ARGC" -ErrorAction SilentlyContinue
  for ($j = 0; $j -lt $args.Count; $j++) {
    Remove-Item -Path "Env:AGY_PS_ARG_$j" -ErrorAction SilentlyContinue
  }
  if ($null -eq $prevHome) { Remove-Item -Path "Env:HOME" -ErrorAction SilentlyContinue }
  else { $env:HOME = $prevHome }
}

exit $code
