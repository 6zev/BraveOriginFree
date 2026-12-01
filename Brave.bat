@echo off
REM ===========================================================================
REM  BraveOriginFree - single launcher (Brave.bat)
REM
REM  Replaces run.bat + Launch.bat. They were byte-for-byte the same job with
REM  two different flag lists, so half the "Brave reset these settings" reports
REM  came from launching through the odd one out. One entry point, one flag set,
REM  defined in src\common.ps1 -> Get-BofFlags.
REM
REM  Every path is relative to this file (%~dp0). Copy the folder to another
REM  drive, USB stick or PC and it still works: src\bof.ps1 re-derives the
REM  layout and re-asserts the settings the move would otherwise reset.
REM ===========================================================================
setlocal
title Brave Origin Free
color 0B

set "APP_DIR=%~dp0"
REM Never put quotes inside a `set "VAR=value"` pair: the closing quote ends the
REM value there and the rest is truncated. Keep the script path separate.
set "BOF_PS1=%APP_DIR%src\bof.ps1"

if not exist "%BOF_PS1%" goto :nofiles

if /I "%~1"=="--status"     goto :status
if /I "%~1"=="--seed"       goto :seed
if /I "%~1"=="--resetdiag"  goto :resetdiag
if /I "%~1"=="--tamper"     goto :tamper
if /I "%~1"=="--untamper"   goto :untamper
if /I "%~1"=="--rebaseline" goto :rebaseline
if /I "%~1"=="--chromeplus" goto :chromeplus
if /I "%~1"=="--help"       goto :chromeplus
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action chromeplus
pause
exit /b 0

:help
if /I "%~1"=="-?"           goto :help

REM Default: silent launch (no console flash, browser starts in ~0.5s).
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action launch -Quiet
exit /b %ERRORLEVEL%

:status
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action status
pause
exit /b 0

:seed
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action seed
exit /b 0

:resetdiag
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action resetdiag
pause
exit /b 0

:tamper
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action tamper
pause
exit /b 0

:untamper
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action untamper
pause
exit /b 0

:rebaseline
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action rebaseline
pause
exit /b 0

:help
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action help
pause
exit /b 0

:nofiles
echo.
echo  [!] src\bof.ps1 not found next to this file.
echo  [!] Extract the whole ZIP, then run install.bat first.
echo.
echo  looked in: "%BOF_PS1%"
echo.
pause
exit /b 1
