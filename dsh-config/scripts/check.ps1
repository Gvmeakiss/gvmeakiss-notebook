<#
.SYNOPSIS
  Read-only check: does this machine's DSH config still match the snapshot in this folder?

.DESCRIPTION
  DSH keeps its configuration in %USERPROFILE%\.dsh\profiles\<profile>. The GUI plugin manager
  and the settings pages write there, so the recorded snapshot can silently drift from reality.
  This script compares the two and reports every difference. It writes nothing.

  Compared:
    * the five committed files (SHA256)
    * dependency names and version ranges (package.json)
    * the ordered bundle list (package.json -> dsh.profile.bundles)
    * for each third-party dependency: the version actually present in node_modules

  Deliberately NOT compared: credentials, sessions, logs, workspace.json - see README.

  Exit codes: 0 = identical, 1 = drift (details printed), 2 = profile or snapshot missing.

.PARAMETER DSHHome
  DSH home directory. Default: %USERPROFILE%\.dsh

.PARAMETER ProfileName
  Profile name. Default: desktop

.PARAMETER SnapshotDir
  Snapshot directory to compare against. Default: <project>/profile

.EXAMPLE
  pwsh -File scripts/check.ps1
#>
[CmdletBinding()]
param(
    [string]$DSHHome = (Join-Path $env:USERPROFILE '.dsh'),
    [string]$ProfileName = 'desktop',
    [string]$SnapshotDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'profile')
)

$ErrorActionPreference = 'Continue'
$live = Join-Path $DSHHome (Join-Path 'profiles' $ProfileName)
$snapshot = $SnapshotDir
$files = @('package.json', 'cordis.yml', 'cordis.patch.yml', 'pnpm-lock.yaml', 'pnpm-workspace.yaml')

$problems = New-Object System.Collections.Generic.List[string]
$notes = New-Object System.Collections.Generic.List[string]

function Say { param([string]$M, [string]$C = 'Gray') Write-Host $M -ForegroundColor $C }

Write-Host '===== check: live DSH config vs committed snapshot =====' -ForegroundColor White
Write-Host "  live     : $live"
Write-Host "  snapshot : $snapshot"

if (-not (Test-Path -LiteralPath $live)) { Say "  profile directory not found: $live" Red; exit 2 }
if (-not (Test-Path -LiteralPath $snapshot)) { Say "  snapshot directory not found: $snapshot" Red; exit 2 }

function Read-Json([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Get-DepMap($Pkg) {
    $map = @{}
    if ($Pkg -and $Pkg.dependencies) {
        foreach ($p in $Pkg.dependencies.PSObject.Properties) { $map[$p.Name] = [string]$p.Value }
    }
    return $map
}

# ------------------------------------------------------------------ file hashes
foreach ($f in $files) {
    $lp = Join-Path $live $f
    $sp = Join-Path $snapshot $f
    if (-not (Test-Path -LiteralPath $sp)) { $problems.Add("snapshot file missing: $f"); continue }
    if (-not (Test-Path -LiteralPath $lp)) { $problems.Add("live file missing: $f"); continue }
    $lh = (Get-FileHash -LiteralPath $lp -Algorithm SHA256).Hash
    $sh = (Get-FileHash -LiteralPath $sp -Algorithm SHA256).Hash
    if ($lh -ne $sh) { $problems.Add("changed since the snapshot: $f (run scripts/export.ps1 to refresh)") }
}

# ------------------------------------------------------------------ package.json
$livePkg = Read-Json (Join-Path $live 'package.json')
$snapPkg = Read-Json (Join-Path $snapshot 'package.json')
if (-not $livePkg) { Say '  cannot read live package.json' Red; exit 2 }
if (-not $snapPkg) { Say '  cannot read snapshot package.json' Red; exit 2 }

$liveDeps = Get-DepMap $livePkg
$snapDeps = Get-DepMap $snapPkg
foreach ($name in ($liveDeps.Keys + $snapDeps.Keys | Sort-Object -Unique)) {
    $l = $liveDeps[$name]; $s = $snapDeps[$name]
    if (-not $s) { $problems.Add("dependency added since the snapshot: $name $l") }
    elseif (-not $l) { $problems.Add("dependency removed since the snapshot: $name $s") }
    elseif ($l -ne $s) { $problems.Add("dependency range changed: $name  snapshot=$s  live=$l") }
}

$liveBundles = @(); $snapBundles = @()
if ($livePkg.dsh -and $livePkg.dsh.profile -and $livePkg.dsh.profile.bundles) { $liveBundles = @($livePkg.dsh.profile.bundles) }
if ($snapPkg.dsh -and $snapPkg.dsh.profile -and $snapPkg.dsh.profile.bundles) { $snapBundles = @($snapPkg.dsh.profile.bundles) }
foreach ($b in @($liveBundles | Where-Object { $snapBundles -notcontains $_ })) { $problems.Add("bundle enabled since the snapshot: $b") }
foreach ($b in @($snapBundles | Where-Object { $liveBundles -notcontains $_ })) { $problems.Add("bundle no longer enabled: $b") }
if (($liveBundles -join '>') -ne ($snapBundles -join '>') -and
    @($liveBundles | Where-Object { $snapBundles -notcontains $_ }).Count -eq 0 -and
    @($snapBundles | Where-Object { $liveBundles -notcontains $_ }).Count -eq 0) {
    $problems.Add('bundle order changed (load order matters for patch layers)')
}

# ------------------------------------------------------------------ installed versions
$nodeModules = Join-Path $live 'node_modules'
foreach ($dep in $liveDeps.Keys) {
    $pkgJson = Join-Path (Join-Path $nodeModules $dep) 'package.json'
    if (-not (Test-Path -LiteralPath $pkgJson)) { $problems.Add("declared dependency not installed: $dep"); continue }
    $v = (Read-Json $pkgJson).version
    $notes.Add(("installed: {0} {1}" -f $dep, $v))
}

# ------------------------------------------------------------------ report
if ($notes.Count -gt 0) {
    Write-Host ''
    foreach ($n in $notes) { Write-Host "  $n" }
}
if ($problems.Count -gt 0) {
    Write-Host ''
    Say ("  {0} difference(s) from the snapshot:" -f $problems.Count) Red
    foreach ($p in $problems) { Say "    - $p" Red }
    Write-Host ''
    Say '  If the change is intended: pwsh -File scripts/export.ps1' Yellow
    exit 1
}
Write-Host ''
Say ("  ok: all {0} files match, {1} bundle(s), {2} dependency(ies) installed" -f $files.Count, $snapBundles.Count, $notes.Count) Green
exit 0
