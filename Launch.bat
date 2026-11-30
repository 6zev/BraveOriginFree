@echo off
REM ---------------------------------------------------------------------------
REM  Deprecated compatibility shim - see Launcher.bat.
REM
REM  The old "instant launcher" passed a *different* flag list than run.bat
REM  (no Brave* feature disables), which is exactly how the portable profile
REM  ended up looking "changed from outside of Brave" and getting its search
REM  engine / extensions / pinned tabs / home button reset.
REM
REM  Both names now run the same code path. Nothing is defined here.
REM ---------------------------------------------------------------------------
setlocal
call "%~dp0Launcher.bat" %*
exit /b %ERRORLEVEL%
