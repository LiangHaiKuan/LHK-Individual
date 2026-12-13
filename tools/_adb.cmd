@echo off
rem ============================================================
rem  _adb.cmd  --  找 adb，找不到就当场下载安装
rem  用法：在其他 bat 里  call "%~dp0_adb.cmd"
rem  返回：ADB      = adb.exe 的完整路径（找到了才有）
rem        ADB_OK   = 1 表示可用
rem  注意：这里故意不写 setlocal，否则变量传不回调用者
rem ============================================================

set "ADB_OK="
set "ADB="

call :find
if defined ADB goto :done

rem 找不到就自动装（装到 E:\tools\platform-tools）
if exist "%~dp0装adb.bat" call "%~dp0装adb.bat" /silent

call :find
goto :done

:find
if defined ADB exit /b 0
for %%P in (
    "E:\tools\platform-tools\adb.exe"
    "%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
    "%USERPROFILE%\AppData\Local\Android\Sdk\platform-tools\adb.exe"
    "C:\platform-tools\adb.exe"
    "D:\tools\platform-tools\adb.exe"
    "C:\Android\platform-tools\adb.exe"
) do if not defined ADB if exist %%P set "ADB=%%~fP"

if defined ADB exit /b 0

for /f "delims=" %%W in ('where adb 2^>nul') do if not defined ADB set "ADB=%%W"
exit /b 0

:done
if defined ADB set "ADB_OK=1"
exit /b 0
