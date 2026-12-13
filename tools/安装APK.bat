@echo off
cd /d "%~dp0.."
title 安装 APK

rem ============================================================
rem  用法：
rem    1) 把 apk 拖到本文件上
rem    2) 或双击本文件：自动找「下载」文件夹里最新的 apk
rem    3) 或双击并输入 gh：自动下载 GitHub 上最新编译好的包再装
rem  本文件必须 GBK + CRLF，改完跑 python tools\_fix_bat.py
rem ============================================================

set "APK=%~1"
if not "%APK%"=="" goto :have

echo.
echo   1 = 装「下载」文件夹里最新的 apk
echo   2 = 从 GitHub 下最新编译包再装（要能上网）
echo.
set /p PICK= 选一个（回车=1）:
if "%PICK%"=="2" goto :fromgithub

for /f "delims=" %%F in ('dir /b /o-d "%USERPROFILE%\Downloads\*.apk" 2^>nul') do if not defined APK set "APK=%USERPROFILE%\Downloads\%%F"
goto :have

:fromgithub
call "%~dp0装最新包.bat"
goto :done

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
echo.
"%ADB%" install -r "%APK%" > "%TEMP%\lhk_install.txt" 2>&1
set "RC=%ERRORLEVEL%"
type "%TEMP%\lhk_install.txt"

if "%RC%"=="0" goto :ok

findstr /c:"INSTALL_FAILED_UPDATE_INCOMPATIBLE" "%TEMP%\lhk_install.txt" >nul
if not errorlevel 1 goto :sigconflict

findstr /c:"INSTALL_FAILED_VERSION_DOWNGRADE" "%TEMP%\lhk_install.txt" >nul
if not errorlevel 1 goto :downgrade

echo.
echo  装失败了，上面是 adb 的原文。
goto :done

:sigconflict
rem 从 APK 里解出包名，卸载要用它
set "PKG="
for /f "delims=" %%P in ('python "%~dp0_apk_pkg.py" "%APK%" 2^>nul') do set "PKG=%%P"
echo.
echo  ============================================================
echo   签名不一致：新包和老包不是同一个证书签的
echo   （跟版本号无关，versionCode 再大也会被拒）
echo.
if defined PKG echo   包名：%PKG%
echo.
echo   只能先卸一次，之后就不会再冲突：
echo     选项 A = 自动卸载再装（App 数据会丢）
echo     选项 B = 什么都不做，自己回手机上点
echo.
echo   想以后都不再冲突：跑一次「生成签名证书」工作流，把 4 个
echo   值存进仓库 Secrets，从此签名固定。详见 README 第二节。
echo  ============================================================
echo.
set /p ANS= 卸载并重装？(y/N):
if /i not "%ANS%"=="y" goto :done

if not defined PKG goto :nopkg

echo.
echo  正在卸载 %PKG% ...
"%ADB%" uninstall "%PKG%"
echo  正在安装...
"%ADB%" install "%APK%"
if errorlevel 1 goto :stillfail
echo.
echo  装好了（代价是 App 数据被清空）。
goto :done

:nopkg
echo.
echo  没解析出包名，手动卸载吧：手机上长按图标 → 卸载，或
echo    "%ADB%" uninstall 你的包名
goto :done

:stillfail
echo.
echo  还是失败。把上面的原文发我。
goto :done

:downgrade
echo.
echo  ============================================================
echo   版本号比手机上装的还小，Android 拒绝降级。
echo   办法：手机卸载后再装，或者等一次构建号更大的包。
echo  ============================================================
goto :done

:ok
echo.
echo  装好了。手机上打开看看。
goto :done

:noapk
echo.
echo  没找到 APK。
echo.
echo  用法：把 apk 拖到本文件上，或者先放进「下载」文件夹再双击本文件。
goto :done

:nodevice
echo.
echo  手机没连上。检查：
echo    1) 数据线是不是只充电的线（换一根）
echo    2) 手机上「开发者选项 - USB 调试」打开了吗
echo    3) 手机弹的「允许 USB 调试」点允许了吗
echo    4) 试一下 tools\装adb.bat 修一下 adb
goto :done

:noadb
goto :done

:done
echo.
pause
exit /b 0
