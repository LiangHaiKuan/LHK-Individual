@echo off
chcp 936 >nul
cd /d "%~dp0.."
title 改 APP 名字和图标

echo.
echo  ============================================================
echo    改 APP 名字和图标（改完 push 就生效）
echo    直接回车 = 保持不变
echo  ============================================================
echo.

where python >nul 2>nul
if errorlevel 1 goto :nopy

python "%~dp0set_app.py" --show
echo.

set "NM="
set "N1="
set "N2="
set "BG="

set /p NM=  桌面显示的名字（比如 扫码校准）:
set /p N1=  图标第一行大字（2 个字最好看）:
set /p N2=  图标第二行小字（直接回车 = 不改）:
set /p BG=  底色，形如 #0F9D58（直接回车 = 不改）:

rem 用环境变量传给 python，避免 cmd 里套引号出错
set "APP_NAME=%NM%"
set "ICON_LINE1=%N1%"
set "ICON_LINE2=%N2%"
set "ICON_BG=%BG%"

python "%~dp0set_app.py"
if errorlevel 1 goto :failed

echo.
echo  生成一张预览图看看效果...
python "%~dp0make_icon.py" --preview --out "%~dp0..\build\icon_preview"
if exist "%~dp0..\build\icon_preview\preview.png" start "" "%~dp0..\build\icon_preview\preview.png"
if exist "%~dp0..\build\icon_preview\preview.png" goto :done
echo  （预览图没生成，多半是没装 Pillow：pip install pillow）
echo  （不影响云端编译，云端会自动装）
goto :done

:failed
echo.
echo  改失败了，把上面的报错发我。
pause
exit /b 1

:done
echo.
echo  ------------------------------------------------------------
echo  下一步（AI 或你自己都能做）：
echo    git add -A
echo    git commit -m "chore: 改名字和图标"
echo    git push
echo  云端会自动编译，出来的就是新名字新图标。
echo  ------------------------------------------------------------
echo.
pause
exit /b 0

:nopy
echo  【没装 Python】改名字/图标要用 Python 3。
echo  装的时候记得勾 "Add python.exe to PATH"。
pause
exit /b 1
