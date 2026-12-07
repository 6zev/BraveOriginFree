# BraveOriginFree - self-update.
#
# Installs the newest BraveOriginFree package built by this repo's own GitHub
# Actions workflow (it already contains bin\, the launchers and a pre-applied
# Local State), so nothing is compiled locally. Rollback to bin.bak on failure.
# Falls back to the raw Brave Origin zip only when no release exists yet.
#
# Paths: every one of them comes from src\common.ps1. The file list that gets
# refreshed from a package is authoritative there too, so adding a launcher
# never means editing this file again.

param(
    [switch]$CheckOnly,
    [int]$ScanDepth = 40
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$P         = Get-BofPathHere
# Owner/repo is NOT spelled out here: src\common.ps1 owns that identity (and
# asks the git remote when there is one), so a fork or a mirror updates itself.
$Repo      = Get-BofRepoInfo -RootDir $P.RootDir
$ApiBase   = $Repo.ApiBase
$BraveApi  = 'https://api.github.com/repos/brave/brave-browser'

# Files a package refreshes inside an existing install (root-relative).
$PACKAGE_FILES = @('Brave.bat', 'README.md', 'CHANGELOG.md', 'LICENSE')
$PACKAGE_DIRS = @('src', 'config', 'tools')

function Write-Info($m) { Write-Host ("  " + $m) -ForegroundColor Gray }
function Write-Ok($m)   { Write-Host ("[O] " + $m) -ForegroundColor Green }
function Write-Warn2($m){ Write-Host ("[!] " + $m) -ForegroundColor Yellow }
function Write-Err($m)  { Write-Host ("[x] " + $m) -ForegroundColor Red }

function Get-BofCurrentVersion {
    if (Test-Path -LiteralPath $P.VersionFile) {
        $v = (Get-Content -LiteralPath $P.VersionFile -Raw).Trim()
        if ($v) { return $v }
    }
    if (Test-Path -LiteralPath $P.OriginExe) {
        try { return (Get-Item $P.OriginExe).VersionInfo.FileVersion } catch {}
    }
    return 'unknown'
}

function Test-BofNewer($a, $b) {
    try { return ([version]$a -gt [version]$b) } catch { return ($a -ne $b) }
}

function Get-ApiJson($url) {
    $ProgressPreference = 'SilentlyContinue'
    return (Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 30 -Headers @{
        'User-Agent' = 'BraveOriginFree-Updater'
        'Accept'     = 'application/vnd.github+json'
    }).Content | ConvertFrom-Json
}

function Find-LatestPackage {
    $releases = Get-ApiJson "$ApiBase/releases?per_page=$ScanDepth"
    $candidates = @()
    foreach ($r in $releases) {
        $pkg = $r.assets | Where-Object { $_.name -match '^BraveOriginFree-v[0-9.]+\.zip$' } | Select-Object -First 1
        if ($null -eq $pkg) { continue }
        $candidates += [pscustomobject]@{
            Version = ($r.tag_name -replace '^v', '')
            Url     = $pkg.browser_download_url
            Name    = $pkg.name
            Layout  = 'package'
        }
    }
    if ($candidates.Count -eq 0) { return $null }
    return ($candidates | Sort-Object { try { [version]$_.Version } catch { [version]'0.0.0' } } -Descending | Select-Object -First 1)
}

function Find-LatestOrigin {
    $releases = Get-ApiJson "$BraveApi/releases?per_page=$ScanDepth"
    $candidates = @()
    foreach ($r in $releases) {
        $asset = $r.assets | Where-Object { $_.name -match '^brave-origin-v[0-9.]+-win32-x64\.zip$' } | Select-Object -First 1
        if ($null -eq $asset) { continue }
        $candidates += [pscustomobject]@{
            Version = ($r.tag_name -replace '^v', '')
            Url     = $asset.browser_download_url
            Name    = $asset.name
            Layout  = 'origin'
        }
    }
    if ($candidates.Count -eq 0) { return $null }
    return ($candidates | Sort-Object { try { [version]$_.Version } catch { [version]'0.0.0' } } -Descending | Select-Object -First 1)
}

Write-Host 'Brave Origin Free - Update' -ForegroundColor Cyan
Write-Host ''
Write-Info ("Folder: {0}" -f $P.RootDir)

$current = Get-BofCurrentVersion
Write-Info ("Installed: v{0}" -f $current)

Write-Host 'Checking for updates...' -ForegroundColor Yellow
try {
    $target = Find-LatestPackage
    if ($null -eq $target) {
        Write-Warn2 'No BraveOriginFree release yet - falling back to the raw Brave Origin build.'
        $target = Find-LatestOrigin
    }
} catch {
    Write-Err ("Could not reach GitHub: {0}" -f $_.Exception.Message)
    exit 1
}

if ($null -eq $target) {
    Write-Err ("No update source found in the last {0} releases." -f $ScanDepth)
    exit 1
}

$latest = $target.Version
Write-Info ("Latest:    v{0}" -f $latest)

if (-not (Test-BofNewer $latest $current)) {
    Write-Ok 'Already up to date.'
    exit 0
}

Write-Host ("Update available: v{0} -> v{1}" -f $current, $latest) -ForegroundColor Yellow
if ($CheckOnly) { exit 0 }

# --- Close the browser ------------------------------------------------------
# Must happen before anything is replaced: an open brave.exe keeps handles on
# bin\ and writes the profile on exit, so swapping files under it corrupts the
# profile - which Brave then reports as "changed from outside of Brave".

if (-not (Stop-BofBrowser)) {
    Write-Err 'Aborted - close Brave manually and run CheckUpdate.bat again.'
    exit 1
}

# --- Download ---------------------------------------------------------------

$zipPath = Join-Path $env:TEMP $target.Name
$staging = Join-Path $P.RootDir '_update.tmp'
Write-Host ("Downloading {0} ..." -f $target.Name) -ForegroundColor Yellow
try {
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest $target.Url -OutFile $zipPath -UseBasicParsing -TimeoutSec 900
} catch {
    Write-Err ("Download failed: {0}" -f $_.Exception.Message)
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    exit 1
}

# --- Unpack + verify --------------------------------------------------------

if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
try {
    Expand-Archive -LiteralPath $zipPath -DestinationPath $staging -Force
} catch {
    Write-Err ("Extraction failed: {0}" -f $_.Exception.Message)
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    exit 1
}
Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

# Packages are rooted at BraveOriginFree-v<ver>\; raw zip are not rooted.
$packRoot = $staging
if (-not (Test-Path -LiteralPath (Join-Path $staging 'bin\brave.exe'))) {
    $inner = @(Get-ChildItem -LiteralPath $staging -Directory)
    if ($inner.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $inner[0].FullName 'bin\brave.exe'))) {
        $packRoot = $inner[0].FullName
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $packRoot 'bin\brave.exe'))) {
    Write-Err 'Downloaded archive has no bin\brave.exe - aborting.'
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}

# --- Swap in ----------------------------------------------------------------

$backup = Join-Path $P.RootDir 'bin.bak'
if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue }
if (Test-Path -LiteralPath $P.BinDir) {
    try {
        Move-Item -LiteralPath $P.BinDir -Destination $backup -Force
        Write-Info 'Backed up old build to bin.bak'
    } catch {
        Write-Err ("Could not back up bin\: {0}" -f $_.Exception.Message)
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        exit 1
    }
}

try {
    Move-Item -LiteralPath (Join-Path $packRoot 'bin') -Destination $P.BinDir -Force

    if ($target.Layout -eq 'package') {
        foreach ($item in $PACKAGE_FILES) {
            $srcItem = Join-Path $packRoot $item
            if (Test-Path -LiteralPath $srcItem) { Copy-Item -LiteralPath $srcItem -Destination $P.RootDir -Force }
        }
        foreach ($d in $PACKAGE_DIRS) {
            $srcD = Join-Path $packRoot $d
            if (Test-Path -LiteralPath $srcD) {
                $dstD = Join-Path $P.RootDir $d
                if (-not (Test-Path -LiteralPath $dstD)) { New-Item -ItemType Directory -Path $dstD -Force | Out-Null }
                Copy-Item -Path (Join-Path $srcD '*') -Destination $dstD -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    Set-Content -LiteralPath $P.VersionFile -Value $latest -Encoding ASCII -NoNewline
    Write-Ok ("Updated to v{0}" -f $latest)

    # bin\ was just replaced, and the portable loader lived in it.
    if ((Get-BofDefaults).UseChromePlus) {
        try {
            $null = Install-BofChromePlus -RootDir $P.RootDir
            Write-Info 'Portable loader reinstalled next to the new brave.exe.'
        } catch {
            Write-Warn2 ("Portable loader not reinstalled: {0} (run Brave.bat --chromeplus)" -f $_.Exception.Message)
        }
    }
} catch {
    Write-Err ("Install failed: {0}" -f $_.Exception.Message)
    Remove-Item -LiteralPath $P.BinDir -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $P.BinDir -Force }
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}

Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue

# --- Re-apply activation + reset guard -------------------------------------

$report = Set-BofProfileSeed
Write-Ok 'Activation and reset guard re-applied.'
if ($report.Seeded) { Write-Info 'Profile re-seeded (master_preferences refreshed).' }

Write-Host ''
Write-Ok ("Done. v{0} is ready - run Brave.bat." -f $latest)
exit 0
