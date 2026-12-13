@echo off
rem ============================================================
rem  重要：本文件必须保存为 GBK / ANSI 编码
rem  中文 Windows 的 cmd 只认 GBK；存成 UTF-8 会让中文和命令错位，
rem  报 "'ho' 不是内部或外部命令" 之类，双击后窗口一闪就退。
rem  记事本另存为时选「ANSI」；VSCode 右下角选 GB18030/GBK 再保存。
rem ============================================================
chcp 936 >nul
title 看手机日志（局域网，不需要数据线）
cd /d "%~dp0"

where python >nul 2>nul
if errorlevel 1 goto NOPY

echo 正在启动日志接收器…（Ctrl+C 退出）
echo.
python "tools\logview.py" %*
echo.
echo 日志已保存在 tools\日志 目录下（只留最近 30 分钟）
pause
exit /b 0

:NOPY
echo.
echo  [缺 Python] 这台电脑没找到 python 命令。
echo   装一个 Python 3（安装时勾选 Add Python to PATH）就能用这个方式。
echo   或者改用数据线方案：1-查看日志.bat
echo.
pause
exit /b 1
