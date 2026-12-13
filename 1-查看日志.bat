@echo off
rem ============================================================
rem  重要：本文件必须保存为 GBK / ANSI 编码（cmd 只认 GBK）
rem  存成 UTF-8 会让中文和命令错位，报 "'ho' 不是内部或外部命令"。
rem ============================================================
chcp 936 >nul
title 查看手机日志（adb 方案，需要数据线）
setlocal enabledelayedexpansion
cd /d "%~dp0"

rem ---- 自动找 adb：先看常见安装位置，再看 PATH ----
set "ADB="
for %%p in (
  "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
  "C:\Android\platform-tools\adb.exe"
  "C:\platform-tools\adb.exe"
  "D:\platform-tools\adb.exe"
  "E:\tools\platform-tools\adb.exe"
  "E:\platform-tools\adb.exe"
) do if exist %%p if not defined ADB set "ADB=%%~p"

if not defined ADB (
  for /f "delims=" %%i in ('where adb 2^>nul') do if not defined ADB set "ADB=%%i"
)

if not defined ADB goto NOADB

echo 使用 adb：%ADB%
echo.
echo ============================================
echo   1. 数据线连手机，手机弹窗选「允许 USB 调试」
echo   2. 下面能看到设备序列号，才说明真的连上了
echo ============================================
echo.
"%ADB%" devices
echo.

set /a COUNT=0
for /f "skip=1 tokens=1,2" %%a in ('"%ADB%" devices') do if not "%%b"=="" set /a COUNT+=1

if %COUNT%==0 goto NODEV
if %COUNT% GTR 1 goto MANYDEV

echo ---------- 只显示 App 与崩溃日志（Ctrl+C 退出）----------
echo.
"%ADB%" logcat -v time -s flutter:I AndroidRuntime:E chromium:E
pause
exit /b 0

:NODEV
echo [没有设备] 检查这几项：
echo   线是不是只能充电 / 手机有没有弹「允许调试」/ 驱动装没装
echo   小米红米还要额外打开「USB 调试（安全设置）」
echo.
echo   日常看日志不用这么麻烦，双击「看日志.bat」走局域网就行。
echo.
pause
exit /b 1

:MANYDEV
echo [有多台设备] adb 不知道该连哪台，拔掉多余的手机再试。
echo.
pause
exit /b 1

:NOADB
echo.
echo  [没装 adb] 这台电脑上没有 Android platform-tools，
echo  所以这个脚本以前一直没反应 —— 不是操作错了。
echo.
echo  要装的话：
echo    1) 下载 https://developer.android.com/tools/releases/platform-tools
echo    2) 解压到 E:\tools\platform-tools\ ，脚本会自动找到
echo.
echo  日常看日志不用这么麻烦，直接双击「看日志.bat」，
echo  走局域网，不需要数据线、不需要 adb。
echo.
pause
exit /b 1
