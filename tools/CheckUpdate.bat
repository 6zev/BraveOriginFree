@echo off
REM ===========================================================================
REM  BraveOriginFree - update. Thin wrapper; all logic in src\update.ps1.
REM ===========================================================================
setlocal
title Brave Origin Free - Update
color 0B

echo.
echo  ============================================
echo     Brave Origin Free - Update
echo  ============================================
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\src\update.ps1" %*
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo  Update finished.
) else (
    echo  Update did not complete. Exit code: %RC%
)
echo.
pause
exit /b %RC%
