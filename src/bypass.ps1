# BraveOriginFree - standalone activation patcher for an EXISTING Brave profile.
#
# Kept for people who already run Brave Origin (installed or portable) and only
# want the activation flag. The portable launcher uses src\common.ps1 instead -
# same code, no duplication.
#
#   .\src\bypass.ps1                       # auto-detect a profile
#   .\src\bypass.ps1 -Status               # report only
#   .\src\bypass.ps1 -ProfilePath "C:\path\User Data"
#   .\src\bypass.ps1 -Portable             # use this repo's data\ folder

param(
    [string]$ProfilePath,
    [switch]$Status,
    [switch]$Portable
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

Write-Host 'Brave Origin Free - Activation patcher' -ForegroundColor Cyan
Write-Host ''

$P = Get-BofPathHere

# Layout handled by this repo's own portable profile.
if ($Portable -or (-not $ProfilePath -and (Test-Path -LiteralPath $P.LocalState))) {
    $ProfilePath = $P.DataDir
}

# Auto-detect an installed Brave profile.
$detected = @(
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Origin\User Data",
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Origin-Beta\User Data",
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Origin-Nightly\User Data",
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data",
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser-Beta\User Data",
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser-Nightly\User Data"
)

if (-not $ProfilePath) {
    foreach ($candidate in $detected) {
        if (Test-Path -LiteralPath (Join-Path $candidate 'Local State')) { $ProfilePath = $candidate; break }
    }
}

if (-not $ProfilePath) {
    Write-Host 'Could not find a Brave profile.' -ForegroundColor Yellow
    Write-Host 'Usage:' -ForegroundColor Gray
    Write-Host '  .\src\bypass.ps1                          # auto-detect'
    Write-Host '  .\src\bypass.ps1 -Status                  # check status'
    Write-Host '  .\src\bypass.ps1 -Portable                # this repo''s data\'
    Write-Host '  .\src\bypass.ps1 -ProfilePath "C:\path"   # manual path'
    exit 1
}

if ($Status) {
    $localState = Join-Path $ProfilePath 'Local State'
    $state = Read-BofJson -Path $localState
    $origin = Get-BofProp -InputObject (Get-BofProp -InputObject $state -Name 'brave') -Name 'origin'
    if ((Get-BofProp -InputObject $origin -Name 'purchase_validated') -eq $true) {
        Write-Host 'Status: ACTIVATED (purchase_validated = true)' -ForegroundColor Green
    } elseif ($state) {
        Write-Host 'Status: NOT ACTIVATED' -ForegroundColor Red
    } else {
        Write-Host 'Status: unknown (no readable Local State)' -ForegroundColor Yellow
    }
    exit 0
}

Write-Host ("Profile: {0}" -f $ProfilePath) -ForegroundColor Gray

# Never patch underneath a running browser: it rewrites Local State on exit.
if (Test-BofRunning) {
    Write-Host '[!] Brave is running - closing it first.' -ForegroundColor Yellow
    if (-not (Stop-BofBrowser)) {
        Write-Host '[x] Close Brave manually and retry.' -ForegroundColor Red
        exit 1
    }
}

try {
    if ($ProfilePath -eq $P.DataDir) {
        Set-BofActivation -RootDir $P.RootDir | Out-Null
    } else {
        # Foreign profile: patch its Local State in place with the same merge
        # the launcher uses (Set-BofActivationOnState). One implementation, so
        # a StrictMode fix can never land in only one of the two paths.
        $localState = Join-Path $ProfilePath 'Local State'
        $state = Read-BofJson -Path $localState
        if (-not (Test-BofObject $state)) {
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($localState, $script:BofActivationJson, $utf8)
        } else {
            $result = Set-BofActivationOnState -State $state
            Write-BofJsonFile -Path $localState -Data $result.State -Depth 40
        }
    }
    Write-Host 'Activation applied successfully.' -ForegroundColor Green
    Write-Host 'Restart Brave Origin if it is running.' -ForegroundColor Cyan
} catch {
    Write-Host ("Error: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
