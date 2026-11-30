<#
.SYNOPSIS
  Refresh the committed snapshot of this machine's DSH configuration.

.DESCRIPTION
  Copies the files that define a DSH profile from the live home into this project:

    package.json         dependencies + dsh.profile.bundles (what loads, in which order)
    cordis.yml           profile root (normally an empty entry list)
    cordis.patch.yml     every setting you changed in the GUI: model, thinking effort, UI,
                         permission presets, plugin market index, per-plugin config
    pnpm-lock.yaml       resolved versions (reproducible installs)
    pnpm-workspace.yaml  package manager options (nodeLinker: hoisted)

  Deliberately NOT copied (see README for the reasoning and what that means for a restore):
    .credentials.yaml    secrets - never commit
    sessions/ logs/ cache/ attachments/ llm-deepseek/   runtime data, private, large
    node_modules/        build output; reinstalled by apply.ps1 from the lockfile
    storages/workspace.json  personal workspace path and session ids

  Safety: every candidate file is scanned for token-shaped strings before it is copied. A hit
  aborts the export instead of publishing a secret. Every copy is verified by comparing the
  SHA256 of source and destination.

.PARAMETER DSHHome
  DSH home directory. Default: %USERPROFILE%\.dsh

.PARAMETER ProfileName
  Profile name. Default: desktop

.PARAMETER SnapshotDir
  Snapshot directory. Default: <project>/profile

.EXAMPLE
  pwsh -File scripts/export.ps1 -WhatIf

.EXAMPLE
  pwsh -File scripts/export.ps1
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$DSHHome = (Join-Path $env:USERPROFILE '.dsh'),
    [string]$ProfileName = 'desktop',
    [string]$SnapshotDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'profile')
)

$ErrorActionPreference = 'Stop'
$live = Join-Path $DSHHome (Join-Path 'profiles' $ProfileName)
$files = @('package.json', 'cordis.yml', 'cordis.patch.yml', 'pnpm-lock.yaml', 'pnpm-workspace.yaml')

function Say { param([string]$M, [string]$C = 'Gray') Write-Host $M -ForegroundColor $C }
function Ok { param([string]$M) Write-Host "  ok    $M" -ForegroundColor Green }
function Warn { param([string]$M) Write-Host "  WARN  $M" -ForegroundColor Yellow }

Write-Host '===== export: live DSH config -> committed snapshot =====' -ForegroundColor White
Write-Host "  from : $live"
Write-Host "  to   : $SnapshotDir"

if (-not (Test-Path -LiteralPath $live)) {
    Say "  profile directory not found: $live" Red
    Say '  run DSH once so it creates the profile, or pass -ProfileName' Yellow
    exit 2
}
if (-not (Test-Path -LiteralPath $SnapshotDir)) {
    if ($PSCmdlet.ShouldProcess($SnapshotDir, 'create snapshot directory')) {
        New-Item -ItemType Directory -Force -Path $SnapshotDir | Out-Null
    }
}

# Token shapes that must never reach a public repository. Deliberately broad.
$secretPatterns = @(
    'sk-[A-Za-z0-9_-]{16,}',
    'gh[pousr]_[A-Za-z0-9]{16,}',
    'github_pat_[A-Za-z0-9_]{20,}',
    'xox[baprs]-[A-Za-z0-9-]{10,}',
    'AKIA[0-9A-Z]{16}',
    '-----BEGIN [A-Z ]*PRIVATE KEY-----',
    '(?i)(api[_-]?key|access[_-]?token|client[_-]?secret|refresh[_-]?token)\s*[:=]\s*[''"]?[A-Za-z0-9_-]{16,}'
)

$changed = 0; $same = 0
foreach ($f in $files) {
    $src = Join-Path $live $f
    $dst = Join-Path $SnapshotDir $f
    if (-not (Test-Path -LiteralPath $src)) { Warn "not present in the live profile, skipped: $f"; continue }

    $text = Get-Content -LiteralPath $src -Raw -Encoding UTF8
    $hit = $null
    foreach ($pattern in $secretPatterns) {
        if ($text -match $pattern) { $hit = $pattern; break }
    }
    if ($hit) {
        Say "  REFUSED: $f matches a secret pattern ($hit) - not copied" Red
        Say '  remove the secret from the file (or keep it in .credentials.yaml) and re-run' Yellow
        exit 3
    }

    $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
    $dstHash = if (Test-Path -LiteralPath $dst) { (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash } else { '' }
    if ($srcHash -eq $dstHash) { Ok "unchanged: $f"; $same++; continue }

    if (-not $PSCmdlet.ShouldProcess($dst, "copy $f from the live profile")) { Write-Host "  would update $f" -ForegroundColor Cyan; continue }

    Copy-Item -LiteralPath $src -Destination $dst -Force
    $afterHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
    if ($afterHash -ne $srcHash) { throw "copy verification failed for $f (source $srcHash, destination $afterHash)" }
    Ok "updated: $f ($([math]::Round((Get-Item -LiteralPath $dst).Length / 1KB, 1)) KB, sha256 $($srcHash.Substring(0,12))...)"
    $changed++
}

Write-Host ''
if ($WhatIfPreference) { Say '  dry run: nothing was written' Yellow }
else { Say ("  done: {0} file(s) updated, {1} unchanged" -f $changed, $same) Green }
Say '  next: git diff -- dsh-config/profile ; then commit if the change is intended' Gray
exit 0
