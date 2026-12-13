@echo off
chcp 936 >nul
cd /d "%~dp0.."
title 系统日志 logcat

rem 这个脚本走 adb，看的是「安卓系统级」日志（崩溃栈、原生异常）。
rem 日常调试用「看日志.bat」就行，那个不需要数据线。
rem 用法：系统日志.bat            看全部（已过滤掉噪音）
rem       系统日志.bat 关键字     只看含关键字的行

call "%~dp0_adb.cmd"
if not defined ADB_OK goto :noadb

"%ADB%" start-server >nul 2>nul
"%ADB%" devices | findstr /r /c:"device$" >nul
if errorlevel 1 goto :nodevice

echo.
echo  开始抓系统日志，Ctrl+C 停止。
echo  崩溃栈通常出现在 AndroidRuntime / flutter / DEBUG 这几行。
echo.

if "%~1"=="" goto :all
"%ADB%" logcat -v time | findstr /i "%~1"
goto :end

:all
"%ADB%" logcat -v time flutter:V AndroidRuntime:E DEBUG:V libc:E *:S

:end
echo.
pause
exit /b 0

:noadb
echo.
echo  没有 adb（自动下载也失败了）。系统日志这条路暂时走不通。
echo  但 App 自己的日志用「看日志.bat」走 WiFi 就能收，不依赖 adb。
echo.
pause
exit /b 1

:nodevice
echo.
echo  adb 在，但没看到手机：
echo    1) 开「开发者选项 - USB 调试」
echo    2) 换一根能传数据的线
echo    3) 手机上点「允许此电脑调试」
echo    4) 小米/红米还要开「USB 调试（安全设置）」
echo.
echo  小技巧：Android 11 以上可以用「无线调试」，
echo  手机和电脑同一个 WiFi 就能连，完全不插线。
echo.
pause
exit /b 1
