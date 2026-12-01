@echo off
REM ===========================================================================
REM  BraveOriginFree - first-time installer
REM
REM  Thin wrapper: all logic (version resolve, download, extract, activation,
REM  reset guard, desktop shortcut) lives in src\install.ps1, which gets every
REM  path from src\common.ps1. No path is hard-coded in this file.
REM ===========================================================================
setlocal
title BraveOriginFree - Installer
color 0B

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\src\install.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo.
    echo [!] Installer exit code: %RC%
    pause
)
exit /b %RC%
