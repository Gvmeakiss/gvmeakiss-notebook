<#
.SYNOPSIS
  Apply the committed DSH configuration to this machine (one command after a reinstall).

.DESCRIPTION
  Restores the profile snapshot into %USERPROFILE%\.dsh\profiles\<profile> and installs the
  plugins pinned by the lockfile:

    1. back up every file it is about to overwrite (verified by hash)
    2. copy the five config files, verify each copy by SHA256
    3. install dependencies with pnpm (DSH's bundled pnpm, then PATH, then corepack, then npx)
    4. verify that every declared dependency is actually present and print its version

  What it does NOT restore, by design:
    * credentials and account login  -> sign in once in the app
    * sessions, logs, attachments    -> runtime data, not configuration
    * workspace list                 -> per-machine paths

  After a successful run, restart DSH. Open Settings and check the model, permission preset and
  theme are the ones recorded in profile/cordis.patch.yml.

.PARAMETER DSHHome
  DSH home directory. Default: %USERPROFILE%\.dsh

.PARAMETER ProfileName
  Profile name. Default: desktop

.PARAMETER PnpmPath
  Explicit pnpm entry point (pnpm.cjs / pnpm.exe / pnpm). Auto-detected when omitted.

.PARAMETER SkipInstall
  Copy the files but do not run pnpm (for offline machines; install plugins in the GUI later).

.EXAMPLE
  pwsh -File scripts/apply.ps1 -WhatIf

.EXAMPLE
  pwsh -File scripts/apply.ps1
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$DSHHome = (Join-Path $env:USERPROFILE '.dsh'),
    [string]$ProfileName = 'desktop',
    [string]$PnpmPath,
    [switch]$SkipInstall
)

$ErrorActionPreference = 'Stop'
$snapshot = Join-Path (Split-Path -Parent $PSScriptRoot) 'profile'
$live = Join-Path $DSHHome (Join-Path 'profiles' $ProfileName)
$files = @('package.json', 'cordis.yml', 'cordis.patch.yml', 'pnpm-lock.yaml', 'pnpm-workspace.yaml')

function Say { param([string]$M, [string]$C = 'Gray') Write-Host $M -ForegroundColor $C }
function Ok { param([string]$M) Write-Host "  ok    $M" -ForegroundColor Green }
function Warn { param([string]$M) Write-Host "  WARN  $M" -ForegroundColor Yellow }
function Fail { param([string]$M, [int]$Code) Write-Host "  FAIL  $M" -ForegroundColor Red; exit $Code }

Write-Host '===== apply: committed DSH config -> this machine =====' -ForegroundColor White
Write-Host "  from : $snapshot"
Write-Host "  to   : $live"

if (-not (Test-Path -LiteralPath $snapshot)) { Fail "snapshot not found: $snapshot" 2 }
foreach ($f in $files) {
    if (-not (Test-Path -LiteralPath (Join-Path $snapshot $f))) { Fail "snapshot is incomplete, missing: $f" 2 }
}

if (-not (Test-Path -LiteralPath $live)) {
    Warn "profile directory does not exist yet: $live"
    if ($PSCmdlet.ShouldProcess($live, 'create profile directory')) {
        New-Item -ItemType Directory -Force -Path $live | Out-Null
    }
}

# ------------------------------------------------------------------ 1) backup
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupRoot = Join-Path $DSHHome (Join-Path '.config-backup' $stamp)
$toBackup = @($files | Where-Object { Test-Path -LiteralPath (Join-Path $live $_) })
if ($toBackup.Count -gt 0) {
    if ($PSCmdlet.ShouldProcess($backupRoot, "back up $($toBackup.Count) existing file(s)")) {
        New-Item -ItemType Directory -Force -Path $backupRoot | Out-Null
        foreach ($f in $toBackup) {
            $src = Join-Path $live $f
            $dst = Join-Path $backupRoot $f
            Copy-Item -LiteralPath $src -Destination $dst -Force
            if ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash) {
                Fail "backup verification failed for $f" 4
            }
        }
        Ok "backed up $($toBackup.Count) file(s) to $backupRoot"
    }
} else {
    Ok 'nothing to back up (fresh profile)'
}

# ------------------------------------------------------------------ 2) copy + verify
foreach ($f in $files) {
    $src = Join-Path $snapshot $f
    $dst = Join-Path $live $f
    if (-not $PSCmdlet.ShouldProcess($dst, "write $f")) { Write-Host "  would write $f" -ForegroundColor Cyan; continue }
    Copy-Item -LiteralPath $src -Destination $dst -Force
    $want = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
    $got = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
    if ($want -ne $got) { Fail "copy verification failed for $f (want $want, got $got)" 4 }
    Ok "wrote $f"
}

if ($WhatIfPreference) { Say '' ; Say '  dry run: nothing was written' Yellow; exit 0 }

# ------------------------------------------------------------------ 3) install
if ($SkipInstall) {
    Warn 'install skipped (-SkipInstall): install the plugins in the DSH plugin manager later'
} else {
    function Resolve-Pnpm {
        if ($PnpmPath) { return @{ Kind = 'explicit'; Path = $PnpmPath } }

        $roots = @(
            (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness\resources\runtime\primary-runtime\dependencies\pnpm'),
            (Join-Path $env:ProgramFiles 'DeepSeek Harness\resources\runtime\primary-runtime\dependencies\pnpm')
        )
        foreach ($root in $roots) {
            $cjs = Join-Path $root 'bin\pnpm.cjs'
            if (Test-Path -LiteralPath $cjs) { return @{ Kind = 'bundled'; Path = $cjs } }
        }

        $cmd = Get-Command pnpm -ErrorAction SilentlyContinue
        if ($cmd) { return @{ Kind = 'path'; Path = $cmd.Source } }

        $corepack = Get-Command corepack -ErrorAction SilentlyContinue
        if ($corepack) { return @{ Kind = 'corepack'; Path = $corepack.Source } }

        $npx = Get-Command npx -ErrorAction SilentlyContinue
        if ($npx) { return @{ Kind = 'npx'; Path = $npx.Source } }

        return $null
    }

    $pnpm = Resolve-Pnpm
    if (-not $pnpm) { Fail 'no pnpm found; install Node.js (which ships corepack) or pass -PnpmPath, or use -SkipInstall' 5 }

    Write-Host ''
    Say ("  installing with {0}: {1}" -f $pnpm.Kind, $pnpm.Path)

    $args = @('install', '--dir', $live, '--frozen-lockfile')
    switch ($pnpm.Kind) {
        'bundled' { $node = (Get-Command node -ErrorAction SilentlyContinue).Source; if (-not $node) { Fail 'pnpm.cjs needs node, but node was not found on PATH' 5 }; $exe = $node; $argv = @($pnpm.Path) + $args }
        'corepack' { $exe = $pnpm.Path; $argv = @('pnpm') + $args }
        'npx' { $exe = $pnpm.Path; $argv = @('--yes', 'pnpm@11') + $args }
        default { $exe = $pnpm.Path; $argv = $args }
    }

    $output = & $exe @argv 2>&1
    $code = $LASTEXITCODE
    $output | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
    if ($code -ne 0) {
        Fail ("pnpm install failed (exit $code); the config files are in place - install the plugins from the DSH plugin manager, or re-run with a fixed -PnpmPath") 5
    }
    Ok 'pnpm install finished'
}

# ------------------------------------------------------------------ 4) verify
Write-Host ''
$pkg = Get-Content -LiteralPath (Join-Path $live 'package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$missing = 0
foreach ($p in $pkg.dependencies.PSObject.Properties) {
    $name = $p.Name
    $pkgJson = Join-Path (Join-Path (Join-Path $live 'node_modules') $name) 'package.json'
    if (-not (Test-Path -LiteralPath $pkgJson)) {
        Warn "declared dependency not installed: $name $($p.Value)"
        $missing++
        continue
    }
    $v = (Get-Content -LiteralPath $pkgJson -Raw -Encoding UTF8 | ConvertFrom-Json).version
    Ok ("{0} {1}" -f $name, $v)
}
if ($missing -gt 0 -and -not $SkipInstall) { Fail "$missing dependency(ies) missing after install" 6 }

Write-Host ''
Say '  done. Restart DSH, then verify with: pwsh -File scripts/check.ps1' Green
Say '  account sign-in is not part of this snapshot: sign in once in the app.' Gray
exit 0
