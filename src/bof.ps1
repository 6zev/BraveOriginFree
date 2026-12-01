<#
.SYNOPSIS
  BraveOriginFree - single PowerShell entry point used by every .bat.

.DESCRIPTION
  Launcher.bat, install.bat, Policies.bat, FixShields.bat and CheckUpdate.bat
  are thin wrappers: they download nothing, decide nothing and hold no path.
  They all call `powershell -File src\bof.ps1 -Action <name>` and this file
  asks src\common.ps1 for the layout.

.PARAMETER Action
  launch      seed + activation + reset guard, then start Brave
  status      one-screen diagnostics (paths, activation, guard, policies)
  seed        seed only (no browser start)
  install     download official Brave Origin build into bin\
  policies    (un)register the settings policies            -> handled by src\policies.ps1
  fix-shields (re)seed Shields filter lists                 -> handled by src\fix-shields.ps1
              -Diagnose maps to its -Status switch
  update      update check / install                        -> handled by src\update.ps1
  default     register as default browser surface           -> handled by make-default.ps1
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('launch','status','seed','install','policies','fix-shields','update','default','help')]
    [string]$Action,

    [switch]$CheckOnly,
    [ValidateSet('on','off','status')]
    [string]$Policies,
    [switch]$Force,
    [switch]$FixFlags,
    [Parameter(DontShow)]
    [switch]$Diagnose,
    [switch]$NoPause,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$P = Get-BofPathHere

function Show-BofBanner {
    param([string]$Text)
    Write-Host ''
    Write-Host ' ============================================' -ForegroundColor Cyan
    Write-Host ("   {0}" -f $Text) -ForegroundColor Cyan
    Write-Host ' ============================================' -ForegroundColor Cyan
    Write-Host ''
}

function Show-BofHelp {
    Show-BofBanner 'Brave Origin Free'
    Write-Host '  Launcher.bat            start the browser (only launcher)'
    Write-Host '  Launcher.bat --status   diagnostics: paths, activation, guard, policies'
    Write-Host '  Policies.bat            manage settings policies (DSE / extensions / tabs / homepage)'
    Write-Host '  install.bat             first-time install (downloads official build)'
    Write-Host '  CheckUpdate.bat         update to the newest Brave Origin build'
    Write-Host '  FixShields.bat          repair Shields filter lists'
    Write-Host '  MakeDefault.bat         register as default browser'
    Write-Host ''
}

function Invoke-BofLaunch {
    if (-not (Test-Path -LiteralPath $P.OriginExe)) {
        Write-Host '[!] Brave Origin not found.' -ForegroundColor Yellow
        Write-Host '[~] Starting installer...' -ForegroundColor Yellow
        Start-Sleep -Seconds 2
        & (Join-Path $P.RootDir 'install.bat')
        return
    }

    # The reset guard is best effort: if seeding fails (locked/mangled
    # Local State, odd JSON) the browser must still start. A crash here is
    # invisible in -Quiet mode and looks like "Launcher.bat does nothing".
    try {
        if (-not $Quiet) {
            $report = Set-BofProfileSeed
            if ($report.Seeded) {
                $why = if ($report.PathChanged) { 'folder moved - settings re-asserted' } else { 'first run in this profile' }
                Write-Host ("[O] Reset guard active ({0})" -f $why) -ForegroundColor Green
            }
        } else {
            Set-BofProfileSeed -Quiet | Out-Null
        }
    } catch {
        if (-not $Quiet) {
            Write-Host ("[!] Reset guard skipped: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
        }
    }

    $flags = Get-BofFlags
    Start-Process -FilePath $P.OriginExe -ArgumentList $flags -WorkingDirectory $P.BinDir
    return
}

function Show-BofStatus {
    Show-BofBanner 'Brave Origin Free - Status'

    $state = if (Test-Path -LiteralPath $P.OriginExe) { (Get-Item $P.OriginExe).VersionInfo.FileVersion } else { 'not installed' }
    $act   = Get-BofActivationStatus
    $sh    = Get-BofShieldsState
    $moved = Test-BofPathChanged
    $bad   = Get-BofLaunchersWithBadFlag
    $pol   = $null
    $polFile = Join-Path $P.SrcDir 'policies.ps1'
    if (Test-Path -LiteralPath $polFile) {
        # policies.ps1 defines Get-BofPolicyState; -DotOnly stops it before its
        # own CLI switch runs.
        . $polFile -DotOnly
        if (Get-Command Get-BofPolicyState -ErrorAction SilentlyContinue) {
            $pol = Get-BofPolicyState -RootDir $P.RootDir
        }
    }

    Write-Host ' Paths' -ForegroundColor Cyan
    Write-Host ("   root       {0}" -f $P.RootDir)            -ForegroundColor Gray
    Write-Host ("   bin        {0}" -f $P.BinDir)             -ForegroundColor Gray
    Write-Host ("   profile    {0}" -f $P.DataDir)            -ForegroundColor Gray
    Write-Host ("   version    {0}" -f $state)                -ForegroundColor Gray
    Write-Host ''
    Write-Host ' Reset guard' -ForegroundColor Cyan
    Write-Host ("   activation {0}" -f $act) -ForegroundColor Gray
    Write-Host ("   path       {0}" -f $(if ($moved -eq $true) { 'CHANGED since last launch (guard will re-seed)' } elseif ($moved -eq $false) { 'unchanged' } else { 'not recorded yet' })) -ForegroundColor Gray
    Write-Host ("   master_preferences {0}" -f $(if (Test-Path (Join-Path $P.DataDir 'master_preferences')) { 'present' } else { 'missing' })) -ForegroundColor Gray
    Write-Host ''
    Write-Host ' Shields' -ForegroundColor Cyan
    Write-Host ("   adblock cache {0} ({1} files)" -f $(if ($sh.CacheOk) { 'present' } else { 'empty' }), $sh.ListFiles) -ForegroundColor Gray
    if (@($bad).Count -gt 0) { Write-Host ("   [!] --disable-component-update in: {0}" -f ($bad -join ', ')) -ForegroundColor Yellow }
    Write-Host ''
    Write-Host ' Settings policies' -ForegroundColor Cyan
    if ($pol) {
        Write-Host ("   HKLM        {0}" -f $pol.Machine) -ForegroundColor Gray
        Write-Host ("   HKCU        {0}" -f $pol.User)    -ForegroundColor Gray
        Write-Host ("   source      {0}" -f $pol.Source)  -ForegroundColor Gray
        Write-Host ("   DSE         {0}" -f $pol.DefaultSearchEngine) -ForegroundColor Gray
        Write-Host ("   home        {0} (show button: {1})" -f $pol.Homepage, $pol.HomepageLocation) -ForegroundColor Gray
        Write-Host ("   extensions  {0}" -f $pol.Extensions) -ForegroundColor Gray
        Write-Host ("   pinned      {0}" -f $pol.PinnedTabs) -ForegroundColor Gray
    } else {
        Write-Host '   (policies.ps1 not found)' -ForegroundColor Yellow
    }
    Write-Host ''
}

switch ($Action) {
    'help'    { Show-BofHelp; exit 0 }
    'launch'  { Invoke-BofLaunch; exit (Get-BofExitCode) }
    'seed'    { Set-BofProfileSeed | Out-Null; exit 0 }
    'status'  { Show-BofStatus; exit 0 }
    'install' {
        if (-not (Test-Path -LiteralPath $P.OriginExe)) {
            Write-Host '[!] bin\brave.exe missing.' -ForegroundColor Yellow
            Write-Host ('[~] Run: powershell -File "{0}" -Action update' -f $PSCommandPath) -ForegroundColor Gray
            exit 1
        }
        Write-Host ('[O] Already installed: {0}' -f (Get-Item $P.OriginExe).VersionInfo.FileVersion) -ForegroundColor Green
        Set-BofProfileSeed | Out-Null
        exit 0
    }
    'policies' {
        $f = Join-Path $P.SrcDir 'policies.ps1'
        & $f -Mode $Policies -Force:$Force
        exit (Get-BofExitCode)
    }
    'fix-shields' {
        # -Status cannot be declared here: a script without [CmdletBinding()]
        # still reserves the common -Status meaning when called from a
        # pipeline, and a same-named switch breaks -?  Use -Diagnose.
        $f = Join-Path $P.SrcDir 'fix-shields.ps1'
        $a = @{ }
        if ($Diagnose.IsPresent) { $a['Status'] = $true }
        if ($FixFlags.IsPresent) { $a['FixFlags'] = $true }
        if ($Force.IsPresent)    { $a['Force'] = $true }
        & $f @a
        exit 0
    }
    'update' {
        $f = Join-Path $P.SrcDir 'update.ps1'
        & $f -CheckOnly:$CheckOnly
        exit (Get-BofExitCode)
    }
    'default' {
        $f = Join-Path $P.RootDir 'make-default.ps1'
        & $f -NoPause:$NoPause
        exit 0
    }
}
