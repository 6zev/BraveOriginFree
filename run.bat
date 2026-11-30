@echo off
REM ---------------------------------------------------------------------------
REM  Deprecated compatibility shim.
REM
REM  run.bat and Launch.bat used to be two near-identical launchers. They are
REM  now one: Launcher.bat. This file stays only so that
REM    - desktop shortcuts created by older installers
REM    - update.ps1 copying refreshed files into an existing install
REM    - pinned taskbar entries
REM  keep working. It forwards everything to Launcher.bat and does nothing else:
REM  no paths, no flags, no Local State writes.
REM ---------------------------------------------------------------------------
setlocal
call "%~dp0Launcher.bat" %*
exit /b %ERRORLEVEL%
