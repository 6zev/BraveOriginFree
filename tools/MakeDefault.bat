@echo off
REM ===========================================================================
REM  BraveOriginFree - register as a browser. Thin wrapper; all logic in
REM  make-default.ps1 (which resolves paths through src\common.ps1).
REM ===========================================================================
title Set Brave Origin as Browser
powershell -ExecutionPolicy Bypass -NoProfile -File "%~dp0..\src\make-default.ps1" %*
