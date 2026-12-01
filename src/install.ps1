<#
.SYNOPSIS
  BraveOriginFree - installer.

.DESCRIPTION
  Downloads the official Brave Origin build published on Brave's GitHub
  releases, extracts it into <root>\bin, applies activation, installs the
  reset guard and creates the desktop shortcut.

  Paths come from src\common.ps1 only. Everything is relative to the folder
  this file sits in, so the finished folder is portable: copy it anywhere and
  Launcher.bat still finds bin\ and data\.

.PARAMETER Version
  Exact Brave Origin version (e.g. 1.92.140) or 'latest'.

.PARAMETER NoShortcut
  Do not create the desktop shortcut.

.PARAMETER NoLaunch
  Do not start the browser at the end.

.PARAMETER Repair
  Re-run activation + reset guard + policies on an existing install and exit.
#>

[CmdletBinding()]
param(
    [string]$Version = 'latest',
    [switch]$NoShortcut,
    [switch]$NoLaunch,
    [switch]$Repair,
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$P = Get-BofPathHere
$ProgressPreference = 'SilentlyContinue'

function Write-Step($m) { Write-Host ("[.] " + $m) -ForegroundColor Gray }
function Write-Ok($m)   { Write-Host ("[O] " + $m) -ForegroundColor Green }
function Write-Warn3($m){ Write-Host ("[!] " + $m) -ForegroundColor Yellow }

function Get-LatestOriginVersion {
    $headers = @{ 'User-Agent' = 'BraveOriginFree-Installer'; 'Accept' = 'application/vnd.github+json' }
    $rels = (Invoke-WebRequest 'https://api.github.com/repos/brave/brave-browser/releases?per_page=40' -UseBasicParsing -Headers $headers -TimeoutSec 20).Content | ConvertFrom-Json
    $cands = @()
    foreach ($r in $rels) {
        $asset = $r.assets | Where-Object { $_.name -match '^brave-origin-v[0-9.]+-win32-x64\.zip$' } | Select-Object -First 1
        if ($null -eq $asset) { continue }
        $cands += [pscustomobject]@{ Version = ($r.tag_name -replace '^v',''); Url = $asset.browser_download_url }
    }
    if ($cands.Count -eq 0) { throw 'No Brave Origin win32-x64 build found in the last 40 releases.' }
    return ($cands | Sort-Object { try { [version]$_.Version } catch { [version]'0.0.0' } } -Descending | Select-Object -First 1)
}

function Add-BofDesktopShortcut {
    param([string]$RootDir)

    $p = Get-BofPath -RootDir $RootDir
    $desktop = [Environment]::GetFolderPath('Desktop')
    if (-not $desktop) { $desktop = Join-Path $env:USERPROFILE 'Desktop' }
    $shortcut = Join-Path $desktop ('{0}.lnk' -f $script:BofDisplayName)

    try {
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($shortcut)
        $sc.TargetPath       = (Join-Path $p.RootDir 'Launcher.bat')
        $sc.Arguments        = ''
        $sc.WorkingDirectory = $p.RootDir
        $sc.IconLocation     = ('{0},0' -f $p.OriginExe)
        $sc.Description      = $script:BofDisplayName
        $sc.WindowStyle      = 7           # minimised: launcher console never flashes
        $sc.Save()
        return $shortcut
    } catch {
        Write-Warn3 ("Shortcut skipped: {0}" -f $_.Exception.Message)
        return $null
    }
}

Write-Host ''
Write-Host ' ============================================' -ForegroundColor Cyan
Write-Host '    Brave Origin for Windows - free build' -ForegroundColor Cyan
Write-Host ' ============================================' -ForegroundColor Cyan
Write-Host ''
Write-Host (" Folder : {0}" -f $P.RootDir) -ForegroundColor Gray
Write-Host (" Profile: {0}" -f $P.DataDir)  -ForegroundColor Gray
Write-Host ''

# --- Repair-only fast path --------------------------------------------------

if ($Repair) {
    if (-not (Test-Path -LiteralPath $P.OriginExe)) {
        Write-Warn3 'bin\brave.exe missing - nothing to repair, run a full install.'
        exit 1
    }
    Stop-BofBrowser | Out-Null
    Set-BofProfileSeed | Out-Null
    Write-Ok 'Activation + reset guard re-applied.'
    Write-Host '    Policies: run Policies.bat to (re)register them.' -ForegroundColor Gray
    exit 0
}

# --- Resolve version --------------------------------------------------------

$target = $null
if ($Version -and $Version -ne 'latest') {
    $v = $Version -replace '^v', ''
    $target = [pscustomobject]@{
        Version = $v
        Url     = "https://github.com/brave/brave-browser/releases/download/v$v/brave-origin-v$v-win32-x64.zip"
    }
    Write-Step ("Using requested version v{0}" -f $v)
} else {
    Write-Step 'Resolving the newest Brave Origin build...'
    try { $target = Get-LatestOriginVersion }
    catch {
        Write-Warn3 ("Could not query GitHub: {0}" -f $_.Exception.Message)
        Write-Warn3 'Download manually from https://github.com/brave/brave-browser/releases'
        exit 1
    }
}

$already = $null
if (Test-Path -LiteralPath $P.OriginExe) {
    try { $already = (Get-Item $P.OriginExe).VersionInfo.FileVersion } catch {}
}

$needDownload = $true
if ($already -and $Version -eq 'latest') {
    try {
        if (-not ([version]$target.Version -gt [version]$already)) { $needDownload = $false }
    } catch { $needDownload = $true }
}

if (-not $needDownload) {
    Write-Ok ("Already installed: v{0}" -f $already)
} else {
    if ($already) { Write-Step ("Updating v{0} -> v{1}" -f $already, $target.Version) }
    Write-Step ("Downloading v{0} (~220 MB)..." -f $target.Version)
    if (Test-BofRunning) { Stop-BofBrowser | Out-Null }

    $zip = Join-Path $env:TEMP ("brave-origin-v{0}.zip" -f $target.Version)
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    try {
        Invoke-WebRequest -Uri $target.Url -OutFile $zip -UseBasicParsing -TimeoutSec 900
    } catch {
        Write-Warn3 ("Download failed: {0}" -f $_.Exception.Message)
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        exit 1
    }
    Write-Ok 'Download complete.'

    # Stage, verify, then swap. A corrupt download must never leave the
    # install without a browser.
    $stage = Join-Path $P.RootDir '_install.tmp'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Write-Step 'Extracting...'
    try {
        Expand-Archive -LiteralPath $zip -DestinationPath $stage -Force
        $stagedExe = Join-Path $stage 'brave.exe'
        if (-not (Test-Path -LiteralPath $stagedExe)) { throw 'archive has no brave.exe at its root' }
    } catch {
        Write-Warn3 ("Extraction failed: {0}" -f $_.Exception.Message)
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        exit 1
    }
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue

    if (Test-Path -LiteralPath $P.BinDir) {
        $bak = Join-Path $P.RootDir 'bin.bak'
        if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Recurse -Force }
        Move-Item -LiteralPath $P.BinDir -Destination $bak -Force
    }
    Move-Item -LiteralPath $stage -Destination $P.BinDir -Force
    Remove-Item -LiteralPath (Join-Path $P.RootDir 'bin.bak') -Recurse -Force -ErrorAction SilentlyContinue
    Set-Content -LiteralPath $P.VersionFile -Value $target.Version -Encoding ASCII -NoNewline
    Write-Ok ("brave.exe v{0} in place." -f $target.Version)
}

# --- Portable layer: Chrome++ ----------------------------------------------

# chrome++.ini owns data_dir / cache_dir from here on; the launcher only falls
# back to --user-data-dir when the loader is missing. Same model as
# helium_browser_portable, minus the vendor-specific folder names.
if ((Get-BofDefaults).UseChromePlus) {
    Write-Step 'Installing the Chrome++ portable loader...'
    try {
        $tag = Install-BofChromePlus -RootDir $P.RootDir
        Write-Ok ("Chrome++ {0} installed (bin\version.dll + bin\chrome++.ini)." -f $tag)
    } catch {
        Write-Warn3 ("Chrome++ not installed: {0}" -f $_.Exception.Message)
        Write-Warn3 'The launcher will fall back to --user-data-dir; retry later with Launcher.bat --chromeplus'
    }
} else {
    Write-Step 'UseChromePlus is false - profile flags stay on the command line.'
}

# --- Activation + reset guard ----------------------------------------------

Write-Step 'Applying activation and reset guard...'
Set-BofProfileSeed | Out-Null
Write-Ok ("Activation: {0}" -f (Get-BofActivationStatus))

# --- Desktop shortcut -------------------------------------------------------

if (-not $NoShortcut) {
    $lnk = Add-BofDesktopShortcut -RootDir $P.RootDir
    if ($lnk) { Write-Ok ("Shortcut: {0}" -f $lnk) }
}

# --- Done -------------------------------------------------------------------

Write-Host ''
Write-Host ' ============================================' -ForegroundColor Cyan
Write-Host '    Ready.' -ForegroundColor Cyan
Write-Host ' ============================================' -ForegroundColor Cyan
Write-Host ''
Write-Host '  Launcher.bat     start the browser'
Write-Host '  Launcher.bat --status   diagnostics'
Write-Host '  Policies.bat     stop "Brave reset these settings" on folder moves'
Write-Host '  FixShields.bat   repair Shields filter lists'
Write-Host '  CheckUpdate.bat  update'
Write-Host ''
Write-Host '  The folder is portable - copy it anywhere, the launcher re-derives'
Write-Host '  every path and re-asserts the settings on the first run.'
Write-Host ''

if ($NoLaunch) { exit 0 }

$answer = 'Y'
if (-not $Yes) {
    if ($Host.UI -and $Host.UI.RawUI) {
        $answer = Read-Host 'Launch Brave Origin now? [Y/n]'
        if ([string]::IsNullOrWhiteSpace($answer)) { $answer = 'Y' }
    }
}
if ($answer -notmatch '^[Nn]') {
    & (Join-Path $P.RootDir 'Launcher.bat')
} else {
    Write-Host 'Done. Double-click Launcher.bat when you are ready.' -ForegroundColor Cyan
}

exit 0
