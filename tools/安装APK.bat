@echo off
chcp 936 >nul
cd /d "%~dp0.."
title 安装 APK

set "APK=%~1"

rem 没给路径就自动找下载文件夹里最新的 apk
if not "%APK%"=="" goto :have
for /f "delims=" %%F in ('dir /b /o-d "%USERPROFILE%\Downloads\*.apk" 2^>nul') do if not defined APK set "APK=%USERPROFILE%\Downloads\%%F"

:have
if "%APK%"=="" goto :noapk
if not exist "%APK%" goto :noapk

echo.
echo  安装包：%APK%
echo.

call "%~dp0_adb.cmd"
if not defined ADB_OK goto :noadb

"%ADB%" start-server >nul 2>nul
echo  当前连接的手机：
"%ADB%" devices
echo.

"%ADB%" devices | findstr /r /c:"device$" >nul
if errorlevel 1 goto :nodevice

echo  开始安装（-r 覆盖安装，不用先卸载）...
"%ADB%" install -r "%APK%"
echo.
pause
exit /b 0

:noapk
echo  没找到 APK。
echo.
echo  用法：把 apk 拖到本文件上，或者先放进「下载」文件夹再双击本文件。
echo.
pause
exit /b 1

:noadb
echo.
echo  ------------------------------------------------------------
echo  没有 adb（自动下载也失败了），但装 App 其实不需要 adb：
echo    1) 把 apk 传到手机（微信文件传输 / QQ / 数据线拷都行）
echo    2) 在手机上点开它，允许「安装未知应用」即可
echo  只有想看系统级崩溃日志时，才需要 adb。
echo  ------------------------------------------------------------
echo.
pause
exit /b 1

:nodevice
echo.
echo  ------------------------------------------------------------
echo  adb 在，但没看到手机。常见原因：
echo    1) 手机没开「开发者选项 - USB 调试」
echo    2) 数据线是「只能充电」的线（换一根）
echo    3) 手机上没点「允许此电脑调试」
echo    4) 小米/红米要额外开「USB 调试（安全设置）」
echo.
echo  实在连不上就别折腾了：把 apk 拷到手机里手动装，
echo  日志用「看日志.bat」走 WiFi 收，一样能调。
echo  ------------------------------------------------------------
echo.
pause
exit /b 1
