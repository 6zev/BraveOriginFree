@echo off
REM ===========================================================================
REM  BraveOriginFree - settings policies (DSE / extensions / pinned tabs /
REM  home button). This is the actual fix for:
REM
REM    "Brave reset these settings - These settings were changed from outside
REM     of Brave. To protect you, Brave reset them."
REM
REM  Registry policy makes those four values authoritative, so a portable
REM  profile that moved to another drive / PC is no longer "changed from
REM  outside" and nothing gets reset.
REM ===========================================================================
setlocal
title Brave Origin Free - Settings Policies
color 0B

set "APP_DIR=%~dp0.."

echo.
echo  ============================================
echo     Settings Policies (reset guard)
echo  ============================================
echo.
echo   [1] Status
echo   [2] Apply  (current user - no admin)
echo   [3] Apply  (machine - admin, survives profile wipes)
echo   [4] Remove policies
echo.
choice /C 1234 /N /M " Choose [1-4]: "
if errorlevel 4 goto :off
if errorlevel 3 goto :machine
if errorlevel 2 goto :user
if errorlevel 1 goto :status

:status
powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%src\policies.ps1" -Mode status
pause
exit /b 0

:user
powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%src\policies.ps1" -Mode on -Scope user
pause
exit /b 0

:machine
powershell -NoProfile -ExecutionPolicy Bypass -Command "if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host '[!] Not elevated - applying as user policy instead.' -ForegroundColor Yellow; & '%APP_DIR%src\policies.ps1' -Mode on -Scope user } else { & '%APP_DIR%src\policies.ps1' -Mode on -Scope machine }"
pause
exit /b 0

:off
powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%src\policies.ps1" -Mode off
pause
exit /b 0
