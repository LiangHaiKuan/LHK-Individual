@echo off
chcp 936 >nul
rem ============================================================
rem  装adb.bat  --  下装 Android platform-tools 到 E:\tools\platform-tools
rem  以后再也不用为「adb 用不了」发愁：其他脚本会自动来调它
rem ============================================================
set "DEST=E:\tools"
set "ZIP=%DEST%\platform-tools.zip"
set "URL=https://dl.google.com/android/repository/platform-tools-latest-windows.zip"
set "SILENT=%~1"

if exist "%DEST%\platform-tools\adb.exe" goto :already

echo.
echo  没有找到 adb，正在下载 platform-tools（约 8 MB）...
echo  目标目录：%DEST%\platform-tools
echo.

if not exist "%DEST%" mkdir "%DEST%" >nul 2>nul

where curl >nul 2>nul
if errorlevel 1 goto :nocurl

curl -L --retry 3 --retry-all-errors -m 600 -o "%ZIP%" "%URL%"
if not exist "%ZIP%" goto :download_fail
for %%A in ("%ZIP%") do if %%~zA LSS 3000000 goto :download_fail

echo  解压中...
where tar >nul 2>nul
if not errorlevel 1 goto :untar
powershell -NoProfile -ExecutionPolicy Bypass -Command "Expand-Archive -Force -LiteralPath '%ZIP%' -DestinationPath '%DEST%'" >nul 2>nul
goto :check

:untar
tar -xf "%ZIP%" -C "%DEST%" >nul 2>nul

:check
if exist "%DEST%\platform-tools\adb.exe" goto :ok
goto :download_fail

:already
echo.
echo  adb 已经装好了：
echo    %DEST%\platform-tools\adb.exe
"%DEST%\platform-tools\adb.exe" version
echo.
if /i "%SILENT%"=="/silent" exit /b 0
pause
exit /b 0

:ok
echo.
echo  装好了：
"%DEST%\platform-tools\adb.exe" version
echo.
if /i "%SILENT%"=="/silent" exit /b 0
pause
exit /b 0

:nocurl
echo  【没有 curl】这台 Windows 太旧了，手动装一下：
goto :manual

:download_fail
echo  【下载失败】网络不通（Google 的地址在国内有时会断）。
goto :manual

:manual
echo.
echo  ------------------------------------------------------------
echo  手动装 adb 的三种办法，任选一种：
echo.
echo  1) 让 IT 或同事从别的电脑拷一份 platform-tools 文件夹，
echo     放到  E:\tools\platform-tools  即可（里面要有 adb.exe）。
echo.
echo  2) 装 Android Studio，它自带 platform-tools。
echo.
echo  3) 用手机浏览器下载 APK 直接安装，完全不需要 adb。
echo     只有想看「系统级崩溃日志」时才需要 adb。
echo.
echo  下载地址（浏览器打开）：
echo  %URL%
echo  ------------------------------------------------------------
echo.
if /i "%SILENT%"=="/silent" exit /b 1
pause
exit /b 1
