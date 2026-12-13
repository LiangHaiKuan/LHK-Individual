@echo off
chcp 65001 >nul
title 看手机日志（局域网，不用数据线）
cd /d "%~dp0"

where python >nul 2>nul
if errorlevel 1 (
    echo.
    echo  [缺 Python] 这台电脑没找到 python 命令。
    echo    装一个 Python 3（安装时勾选 Add Python to PATH）就能用这个方式。
    echo    或者改用数据线方案：1-查看日志.bat
    echo.
    pause
    exit /b 1
)

python "tools\logview.py" %*

echo.
echo 日志已保存在 tools\日志\ 目录下（只留最近 30 分钟）
pause
