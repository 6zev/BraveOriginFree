<#
.SYNOPSIS
  BraveOriginFree - register the portable copy as a browser.

.DESCRIPTION
  Registers a ProgID + StartMenuInternet application under HKCU and points the
  open command at Launcher.bat, never at brave.exe directly. That way every
  launch goes through the one code path in src\common.ps1 (seed + reset guard
  + identical flags) instead of inventing a second command line -- a second
  command line is what made Brave think the profile came "from outside".

  No path is computed here: src\common.ps1 resolves them, and the registry
  value stores the resolved absolute path because Windows needs one.
#>

[CmdletBinding()]
param([switch]$NoPause)

$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'src\common.ps1')

$P = Get-BofPathHere

if (-not (Test-Path -LiteralPath $P.OriginExe)) {
    Write-Host '[!] Brave Origin not found. Run install.bat first.' -ForegroundColor Red
    if (-not $NoPause) { Read-Host 'Press Enter to exit' }
    exit 1
}

$AppName  = $script:BofDisplayName
$ProgId   = 'BraveOriginFreeHTML'
$Launcher = Join-Path $P.RootDir 'Launcher.bat'
$OpenCmd  = ('"{0}" "%1"' -f $Launcher)

Write-Host '============================================' -ForegroundColor Cyan
Write-Host '  Set Brave Origin Free as a browser' -ForegroundColor Cyan
Write-Host '============================================' -ForegroundColor Cyan
Write-Host ''
Write-Host ('  launcher : {0}' -f $Launcher) -ForegroundColor Gray
Write-Host '  [~] Registering...' -ForegroundColor Yellow

# --- ProgID -----------------------------------------------------------------
$regPath = "HKCU:\Software\Classes\$ProgId"
New-Item -Path $regPath -Force | Out-Null
Set-ItemProperty -Path $regPath -Name '(Default)' -Value $AppName -Force
New-Item -Path "$regPath\DefaultIcon" -Force | Out-Null
Set-ItemProperty -Path "$regPath\DefaultIcon" -Name '(Default)' -Value ('"{0}",0' -f $P.OriginExe) -Force
New-Item -Path "$regPath\shell\open\command" -Force | Out-Null
Set-ItemProperty -Path "$regPath\shell\open\command" -Name '(Default)' -Value $OpenCmd -Force

# --- Protocol / file association placeholders ------------------------------
@('http', 'https', '.html', '.htm') | ForEach-Object {
    $p = "HKCU:\Software\Classes\$_"
    New-Item -Path $p -Force | Out-Null
    Set-ItemProperty -Path $p -Name '(Default)' -Value $ProgId -Force
}

# --- RegisteredApplications + Capabilities ---------------------------------
$caps = "HKCU:\Software\Clients\StartMenuInternet\$AppName\Capabilities"
New-Item -Path $caps -Force | Out-Null
Set-ItemProperty -Path $caps -Name 'ApplicationDescription' -Value $AppName -Force
Set-ItemProperty -Path $caps -Name 'ApplicationName' -Value $AppName -Force
Set-ItemProperty -Path $caps -Name 'ApplicationIcon' -Value ('"{0}",0' -f $P.OriginExe) -Force

New-Item -Path "$caps\URLAssociations" -Force | Out-Null
Set-ItemProperty -Path "$caps\URLAssociations" -Name 'http'  -Value $ProgId -Force
Set-ItemProperty -Path "$caps\URLAssociations" -Name 'https' -Value $ProgId -Force

New-Item -Path "$caps\FileAssociations" -Force | Out-Null
Set-ItemProperty -Path "$caps\FileAssociations" -Name '.html' -Value $ProgId -Force
Set-ItemProperty -Path "$caps\FileAssociations" -Name '.htm'  -Value $ProgId -Force

New-Item -Path 'HKCU:\Software\RegisteredApplications' -Force | Out-Null
Set-ItemProperty -Path 'HKCU:\Software\RegisteredApplications' -Name $AppName `
    -Value "Software\Clients\StartMenuInternet\$AppName\Capabilities" -Force

# --- StartMenuInternet application -----------------------------------------
$appReg = "HKCU:\Software\Clients\StartMenuInternet\$AppName"
New-Item -Path $appReg -Force | Out-Null
Set-ItemProperty -Path $appReg -Name '(Default)' -Value $AppName -Force
New-Item -Path "$appReg\DefaultIcon" -Force | Out-Null
Set-ItemProperty -Path "$appReg\DefaultIcon" -Name '(Default)' -Value ('"{0}",0' -f $P.OriginExe) -Force
New-Item -Path "$appReg\shell\open\command" -Force | Out-Null
Set-ItemProperty -Path "$appReg\shell\open\command" -Name '(Default)' -Value $OpenCmd -Force

Write-Host '[O] Registration complete!' -ForegroundColor Green
Write-Host ''
Write-Host '  Windows may still show its own confirmation prompt:' -ForegroundColor Yellow
Write-Host '  Settings > Apps > Default apps > search "Brave Origin Free".' -ForegroundColor Gray
Write-Host ''
Write-Host '  Tip: the launcher already passes --no-protocol-handler-intent, so the' -ForegroundColor Gray
Write-Host '  "make default?" bubble will not reappear on every start.' -ForegroundColor Gray
Write-Host ''

if (-not $NoPause) { Read-Host 'Press Enter to exit' }
