@echo off
chcp 65001 >nul
title 查看手机日志（adb 方案，需要数据线）
setlocal enabledelayedexpansion

rem ── 自动找 adb：先找常见安装位置，再找 PATH ──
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
  echo  [没装 adb] 这台电脑上没有 Android platform-tools，
  echo  所以这个脚本以前一直没反应 —— 不是操作问题。
  echo.
  echo  要装的话：
  echo    1^) 下载 https://developer.android.com/tools/releases/platform-tools
  echo    2^) 解压到 E:\tools\platform-tools\  ^(脚本会自动找到^)
  echo.
  echo  平时看日志不用这么麻烦，直接双击「看日志.bat」就行，
  echo  走局域网，不需要数据线、不需要 adb。
  echo.
  pause
  exit /b 1
)

echo 使用 adb: %ADB%
echo.
echo ============================================
echo   1. 数据线连手机，手机弹窗选「允许 USB 调试」
echo   2. 下面能看到设备序列号才说明连上了
echo ============================================
echo.
"%ADB%" devices
echo.

set /a COUNT=0
for /f "skip=1 tokens=1,2" %%a in ('"%ADB%" devices') do if not "%%b"=="" set /a COUNT+=1

if %COUNT%==0 (
  echo [没有设备] 检查：线是不是只能充电 / 手机没弹窗 / 驱动没装 /
  echo           小米要额外开「USB 调试（安全设置）」
  pause
  exit /b 1
)
if %COUNT% GTR 1 (
  echo [有多台设备] adb 不知道该用哪台，请拔掉多余的手机。
  pause
  exit /b 1
)

echo ---------- 只显示 App 与崩溃日志（Ctrl+C 退出）----------
echo.
"%ADB%" logcat -v time -s flutter:I AndroidRuntime:E chromium:E
pause
