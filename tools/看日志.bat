@echo off
rem ============================================================
rem  手机日志接收器
rem  本文件必须是 GBK(ANSI) + CRLF。改完运行 python tools\_fix_bat.py
rem  PYTHONUTF8=0：让 Python 按系统代码页(GBK)输出，和 cmd 对得上
rem ============================================================
set "PYTHONUTF8=0"
set "PYTHONIOENCODING="

cd /d "%~dp0.."
title 手机日志接收器

echo.
echo  ============================================================
echo    手机日志接收器
echo    - 手机和电脑连同一个 WiFi
echo    - 手机上打开「调试基座」
echo    - 这个窗口会自动找手机，日志写进 tools\logs\latest.log
echo    - AI 直接读那个文件就能看到现场
echo    Ctrl+C 退出
echo  ============================================================
echo.

set "PY="
where python >nul 2>nul
if not errorlevel 1 set "PY=python"
if defined PY goto :run
where py >nul 2>nul
if not errorlevel 1 set "PY=py -3"
if defined PY goto :run
goto :nopython

:run
%PY% "%~dp0logview.py" %*
echo.
echo  接收器已退出。
pause
exit /b 0

:nopython
echo  【没装 Python】电脑端收日志要用 Python 3。
echo.
echo  1) 打开 https://www.python.org/downloads/  下载安装
echo     安装时务必勾选 "Add python.exe to PATH"
echo  2) 装好后再双击本文件
echo.
echo  不想装 Python 也可以：手机上「调试」-「打开日志」直接看，
echo  或者长按 5 秒定位后把剪贴板内容发给 AI。
echo.
pause
exit /b 1
