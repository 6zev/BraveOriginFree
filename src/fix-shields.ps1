# BraveOriginFree - Shields filter list diagnostics and repair.
#
# Default Shields lists (EasyList, Brave Default Adblock Filters, ...) are NOT
# bundled inside the portable zip: Brave fetches them with its component
# updater ("Ad Block Updater", adblock-data.s3.brave.com) and caches them in
# the profile. So they go empty when
#   1. --disable-component-update is on the command line
#   2. the profile (data\) is brand new or was deleted
#   3. Brave is running while the cache is cleared
#
# All paths come from src\common.ps1 - nothing is hard-coded and nothing is
# built from $MyInvocation here.

param(
    [switch]$Status,
    [switch]$Force,
    [switch]$FixFlags,
    [string]$DataDir,
    [string]$RootDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

# Allow an explicit override for a profile that lives outside the repo root
# (rare, but the old script accepted it and scripts may pass it).
$P = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
if ($DataDir) { $P.DataDir = $DataDir }

function Write-Info($m) { Write-Host ("  " + $m) -ForegroundColor Gray }
function Write-Ok($m)   { Write-Host ("[O] " + $m) -ForegroundColor Green }
function Write-Warn2($m){ Write-Host ("[!] " + $m) -ForegroundColor Yellow }
function Write-Err($m)  { Write-Host ("[x] " + $m) -ForegroundColor Red }

Write-Host ''
Write-Host ' ============================================' -ForegroundColor Cyan
Write-Host '   Brave Shields - Filter List Diagnostics' -ForegroundColor Cyan
Write-Host ' ============================================' -ForegroundColor Cyan
Write-Host ''

# --- 1. Launcher flags ------------------------------------------------------

$disabledLaunchers = Get-BofLaunchersWithBadFlag -RootDir $P.RootDir

Write-Host ' Launcher flags' -ForegroundColor Cyan
if (@($disabledLaunchers).Count -gt 0) {
    Write-Err ('--disable-component-update found in: ' + (($disabledLaunchers | ForEach-Object { Split-Path $_ -Leaf }) -join ', '))
    Write-Info 'This flag stops Brave from downloading the default filter lists.'
} else {
    Write-Ok 'Component update is enabled (no --disable-component-update).'
}

# --- 2. Profile cache -------------------------------------------------------

$state = Get-BofShieldsState -RootDir $P.RootDir

Write-Host ''
Write-Host ' Profile cache' -ForegroundColor Cyan
Write-Info ("Data dir: {0}" -f $P.DataDir)
Write-Info ("Component dirs: {0}   Files: {1}" -f $state.ComponentDirs, $state.ListFiles)

if (-not $state.Exists) {
    Write-Warn2 'Data dir does not exist yet - run Launcher.bat once, then re-check.'
} elseif ($state.CacheOk) {
    Write-Ok 'Adblock component cache present.'
} else {
    Write-Warn2 'No adblock component cache yet (Shields lists not fetched).'
}

if ($Status) {
    Write-Host ''
    if ($state.CacheOk -and @($disabledLaunchers).Count -eq 0) { Write-Ok 'Status: HEALTHY' }
    elseif (@($disabledLaunchers).Count -gt 0) { Write-Warn2 'Status: BROKEN (--disable-component-update set)' }
    else { Write-Warn2 'Status: MISSING LISTS (needs a normal online launch)' }
    exit 0
}

# --- 3. FixFlags ------------------------------------------------------------

if ($FixFlags) {
    Write-Host ''
    Write-Host ' Fixing launcher flags' -ForegroundColor Cyan
    $fixed = 0
    foreach ($rel in @($disabledLaunchers)) {
        $f = if ([System.IO.Path]::IsPathRooted($rel)) { $rel } else { Join-Path $P.RootDir $rel }
        if (Test-Path -LiteralPath $f) {
            $txt = Get-Content -LiteralPath $f -Raw
            if ($txt -match '--disable-component-update') {
                $new = ($txt -replace '\s*--disable-component-update', '')
                [System.IO.File]::WriteAllText($f, $new, (New-Object System.Text.UTF8Encoding($false)))
                $fixed++
                Write-Ok ("Patched {0}" -f (Split-Path $f -Leaf))
            }
        }
    }
    if ($fixed -eq 0) { Write-Info 'Nothing to patch.' }
    if (-not $Force) { exit 0 }
}

# --- 4. Force re-seed -------------------------------------------------------

if (-not $Force) {
    Write-Host ''
    Write-Info 'Nothing changed. Options:'
    Write-Info '  -Status    diagnose only'
    Write-Info '  -FixFlags  remove --disable-component-update from launchers'
    Write-Info '  -Force     clear the adblock cache so Shields re-downloads lists'
    Write-Info 'Then launch the browser ONLINE once and open brave://components.'
    exit 0
}

Write-Host ''
Write-Host ' Re-seeding the filter lists' -ForegroundColor Cyan

if (-not $state.Exists) {
    Write-Err 'Data dir missing. Launch the browser once first.'
    exit 1
}

# The browser must be gone before the cache is cleared: an open brave.exe keeps
# rewriting and locking the adblock component dir, which is exactly how a
# "repaired" profile comes back broken.
if (Test-BofRunning) {
    Write-Warn2 'Brave is running - closing it first.'
    if (-not (Stop-BofBrowser)) {
        Write-Err 'Brave is still running and cannot be closed. Close it manually, then run -Force again.'
        exit 1
    }
    Write-Ok 'Brave closed.'
}

$removed = 0
foreach ($pth in $state.Paths) {
    try {
        Remove-Item -LiteralPath $pth -Recurse -Force -ErrorAction Stop
        $removed++
        Write-Ok ("Cleared: {0}" -f $pth)
    } catch {
        Write-Warn2 ("Could not clear {0} : {1}" -f $pth, $_.Exception.Message)
    }
}

# A cleared cache without the First Run marker needs a fresh seed file so the
# component updater re-registers the catalog on the next start.
New-BofMasterPreferences -RootDir $P.RootDir | Out-Null

Write-Host ''
if ($removed -gt 0 -or $state.ComponentDirs -eq 0) {
    Write-Ok 'Adblock cache cleared. Launch the browser online once.'
    Write-Info 'Brave re-downloads the lists via the component updater.'
    Write-Info "Verify: brave://components -> 'Ad Block Updater' has a version."
    Write-Info 'Then: brave://adblock should list EasyList, Brave Default, ...'
} else {
    Write-Warn2 'Nothing was cleared (cache may be empty already).'
    Write-Info 'Launch the browser online and watch brave://components.'
}

Write-Host ''
exit 0
