@echo off
rem ============================================================
rem  Fetch latest build from GitHub  ->  lhk.ps1 install-latest
rem
rem  Pure-ASCII launcher. All logic and all Chinese text live in
rem  lhk.ps1, which pins the console to UTF-8. Do not add Chinese
rem  characters into this file: cmd.exe would split commands at the
rem  wrong byte offset and the window would close instantly.
rem  Keep this file ASCII + CRLF.
rem ============================================================

setlocal
cd /d "%~dp0"

set "PS=pwsh"
where pwsh >nul 2>nul
if not errorlevel 1 goto :launch
set "PS=powershell"

:launch
"%PS%" -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%~dp0lhk.ps1" install-latest %*
if errorlevel 1 (
  echo.
  echo   [ERROR] Could not start the shell.
  echo   Run this manually from a terminal:
  echo     powershell -ExecutionPolicy Bypass -File "%~dp0lhk.ps1" install-latest
  echo.
  pause
)
endlocal
