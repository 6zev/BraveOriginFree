@echo off
REM ===========================================================================
REM  BraveOriginFree - Brave.bat
REM
REM  The ONLY entry point at the package root. Double-click it and the browser
REM  starts (silently). Everything else - status, maintenance, diagnostics - is
REM  a switch on this same file, so there is exactly one code path:
REM
REM      Brave.bat                  launch (quiet, no console flash)
REM      Brave.bat --status         one-screen diagnostics
REM      Brave.bat --help           list every switch
REM
REM  Maintenance entry points live in tools\ (install / CheckUpdate / ...).
REM  Flags and paths come from src\common.ps1 (Get-BofFlags / Get-BofPath).
REM  Never hard-code a path here, and never put quotes inside `set "VAR=..."`.
REM ===========================================================================
setlocal
title Brave Origin Free
color 0B

set "APP_DIR=%~dp0"
REM Keep the script path in its own variable: a quote inside `set "VAR=value"`
REM would close the value early and truncate it.
set "BOF_PS1=%APP_DIR%src\bof.ps1"

if not exist "%BOF_PS1%" goto :nofiles

REM ---- switch table --------------------------------------------------------
if /I "%~1"=="--status"     goto :status
if /I "%~1"=="--seed"       goto :seed
if /I "%~1"=="--resetdiag"  goto :resetdiag
if /I "%~1"=="--tamper"     goto :tamper
if /I "%~1"=="--untamper"   goto :untamper
if /I "%~1"=="--rebaseline" goto :rebaseline
if /I "%~1"=="--chromeplus" goto :chromeplus
if /I "%~1"=="--fixext"     goto :fixext
if /I "%~1"=="--stopwatch"  goto :stopwatch
if /I "%~1"=="--help"       goto :help
if /I "%~1"=="-?"           goto :help

REM ---- default: launch -----------------------------------------------------
REM -Quiet keeps the console empty; the browser starts in well under a second.
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action launch -Quiet
exit /b %ERRORLEVEL%

REM ---- switches ------------------------------------------------------------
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

:chromeplus
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action chromeplus
pause
exit /b 0

:fixext
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action fixext
pause
exit /b 0

:stopwatch
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action stopwatch
pause
exit /b 0

:help
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOF_PS1%" -Action help
pause
exit /b 0

:nofiles
echo.
echo  [!] src\bof.ps1 not found next to this file.
echo  [!] Extract the whole ZIP, then run tools\install.bat first.
echo.
echo  looked in: "%BOF_PS1%"
echo.
pause
exit /b 1
