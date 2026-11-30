@echo off
REM ===========================================================================
REM  BraveOriginFree - single launcher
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
set "PS=powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%src\bof.ps1""

if /I "%~1"=="--status" goto :status
if /I "%~1"=="--seed"   goto :seed
if /I "%~1"=="--help"   goto :help
if /I "%~1"=="-?"       goto :help

REM Default: silent launch (no console flash, browser starts in ~0.5s).
%PS% -Action launch -Quiet
exit /b %ERRORLEVEL%

:status
%PS% -Action status
pause
exit /b 0

:seed
%PS% -Action seed
exit /b 0

:help
%PS% -Action help
pause
exit /b 0
