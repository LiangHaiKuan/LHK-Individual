@echo off
chcp 65001 >nul
title 安装 APK 到手机
setlocal enabledelayedexpansion

rem ── 自动找 adb ──
set "ADB="
for %%p in (
  "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
  "C:\Android\platform-tools\adb.exe"
  "C:\platform-tools\adb.exe"
  "D:\platform-tools\adb.exe"
  "E:\tools\platform-tools\adb.exe"
  "E:\platform-tools\adb.exe"
) do (
  if exist %%p if not defined ADB set "ADB=%%~p"
)
if not defined ADB (
  for /f "delims=" %%i in ('where adb 2^>nul') do if not defined ADB set "ADB=%%i"
)

if not defined ADB (
  echo.
  echo  [没装 adb] 找不到 adb.exe。
  echo  装法：下载 platform-tools 解压到 E:\tools\platform-tools\
  echo        https://developer.android.com/tools/releases/platform-tools
  echo.
  echo  也可以直接在手机上点 APK 安装，不用电脑。
  echo.
  pause
  exit /b 1
)

if "%~1"=="" (
    echo 用法：把 apk 文件拖到这个 bat 文件上即可安装
    echo.
    echo 当前连接的设备：
    "%ADB%" devices
    pause
    exit /b
)

echo 正在安装：%~1
"%ADB%" install -r "%~1"
echo.
echo 安装结束，请到手机上打开「调试基座」
pause
