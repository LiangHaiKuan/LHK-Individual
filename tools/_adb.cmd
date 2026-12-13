@echo off
rem ============================================================
rem  _adb.cmd -- locate adb, and download it if it is missing.
rem
rem  Pure ASCII on purpose (see lhk.ps1 for the full explanation).
rem  Call this from another .bat to get %ADB% and %ADB_OK% set:
rem      call "%~dp0_adb.cmd"
rem      if not defined ADB_OK goto :noadb
rem      "%ADB%" devices
rem ============================================================

set "ADB="
set "ADB_OK="

rem 1) explicit override
if defined ADB_EXE if exist "%ADB_EXE%" set "ADB=%ADB_EXE%" & goto :found

rem 2) the path we usually install to
if exist "E:\tools\platform-tools\adb.exe" set "ADB=E:\tools\platform-tools\adb.exe" & goto :found
if exist "C:\platform-tools\adb.exe" set "ADB=C:\platform-tools\adb.exe" & goto :found
if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe" & goto :found

rem 3) whatever is on PATH
for /f "delims=" %%P in ('where adb 2^>nul') do if not defined ADB set "ADB=%%P"
if defined ADB goto :found

rem 4) download it
echo.
echo  [adb not found] downloading platform-tools to E:\tools ...
echo.
if not exist "E:\tools" mkdir "E:\tools" 2>nul
set "ZIP=%TEMP%\platform-tools.zip"
curl -L -s -o "%ZIP%" "https://dl.google.com/android/repository/platform-tools-latest-windows.zip"
if not exist "%ZIP%" goto :nodl
tar -xf "%ZIP%" -C "E:\tools" 2>nul
if exist "E:\tools\platform-tools\adb.exe" set "ADB=E:\tools\platform-tools\adb.exe" & goto :found

:nodl
echo  Could not get adb automatically.
echo  Download and unzip manually into E:\tools\platform-tools\
echo    https://developer.android.com/tools/releases/platform-tools
echo.
exit /b 1

:found
set "ADB_OK=1"
exit /b 0
