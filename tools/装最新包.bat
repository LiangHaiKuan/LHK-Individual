@echo off
cd /d "%~dp0.."
title 从 GitHub 下最新包并安装

rem ============================================================
rem  「一键装最新包」：从 GitHub Actions 下最近一次编译成功的 APK，
rem  再用 adb 覆盖安装。省得每次开浏览器点 Artifacts。
rem
rem  注意：GitHub 的 Artifact 下载**需要登录**，所以要一个 Personal
rem  Access Token（PAT，只读 public_repo 权限即可）。
rem  Token 存在本机 %USERPROFILE%\.lhk_token，不会进仓库、不会上传。
rem
rem  为什么不用每 30 秒换一次的临时链接：
rem  Artifact 的下载地址是短期有效的，所以每次都要现取现下——
rem  本脚本就是这么做的（每次运行重新取地址），不需要人工管。
rem ============================================================

set "REPO=LiangHaiKuan/LHK-Individual"
set "TOKEN_FILE=%USERPROFILE%\.lhk_token"

if not exist "%TOKEN_FILE%" goto :notoken
set /p TOKEN=<"%TOKEN_FILE%"
if "%TOKEN%"=="" goto :notoken

echo.
echo  正在查最近一次编译成功的包...
echo.

rem 取最近一次成功的 run id
for /f "delims=" %%R in ('python "%~dp0_gh_api.py" latest-run --repo "%REPO%" --token "%TOKEN%" 2^>nul') do set "RUNID=%%R"

if "%RUNID%"=="" goto :noapi
echo  run id = %RUNID%

rem 取该 run 的 artifact 下载地址
for /f "delims=" %%A in ('python "%~dp0_gh_api.py" artifact-url --repo "%REPO%" --token "%TOKEN%" --run "%RUNID%" 2^>nul') do set "URL=%%A"
if "%URL%"=="" goto :noart

echo  正在下载...
set "OUT=%TEMP%\lhk_latest.zip"
del /q "%OUT%" 2>nul
curl -L -s -H "Authorization: Bearer %TOKEN%" -o "%OUT%" "%URL%"
if not exist "%OUT%" goto :dlerr

echo  正在解压...
set "DIR=%TEMP%\lhk_latest"
if exist "%DIR%" rd /s /q "%DIR%"
mkdir "%DIR%" 2>nul
python -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "%OUT%" "%DIR%" 2>nul
if errorlevel 1 goto :unziperr

for /f "delims=" %%F in ('dir /b /s "%DIR%\*.apk" 2^>nul') do if not defined APK set "APK=%%F"
if "%APK%"=="" goto :noapk

echo  下载完成：%APK%
echo.

call "%~dp0_adb.cmd"
if not defined ADB_OK goto :noadb

"%ADB%" devices | findstr /r /c:"device$" >nul
if errorlevel 1 goto :nodevice

echo  开始安装（-r 覆盖安装）...
echo.
"%ADB%" install -r "%APK%"
echo.
echo  完成了。如果报签名不一致，见 README 第二节。
goto :done

:notoken
echo.
echo  ============================================================
echo   这个功能需要一个 GitHub 访问令牌（只读，只用一次）
echo.
echo   1) 打开 https://github.com/settings/tokens
echo      -> Generate new token (classic)
echo      -> 勾选 read:user 和 repo 的只读权限即可
echo      -> 生成后复制那串 ghp_ 开头的字符
echo.
echo   2) 新建一个文本文件，把令牌粘进去（只粘令牌，不要换行）：
echo      %TOKEN_FILE%
echo.
echo   3) 再双击本文件
echo.
echo   令牌只存在你自己电脑上，不会进仓库、不会上传。
echo   不想弄就用老办法：浏览器下载 APK，拖到「安装APK.bat」上。
echo  ============================================================
goto :done

:noapi
echo.
echo  查询失败。可能是令牌没权限，或者网络不通。
echo  用浏览器手动下也行：https://github.com/%REPO%/actions
goto :done

:noart
echo.
echo  这个 build 没有 apk 附件（可能还在编译，或编译失败）。
echo  去看看：https://github.com/%REPO%/actions
goto :done

:dlerr
echo  下载失败。可能网络问题，重试一次；或改用浏览器手动下载。
goto :done

:unziperr
echo  解压失败。可能下载不完整，重试一次。
goto :done

:noapk
echo  压缩包里没有 apk 文件。
goto :done

:nodevice
echo  手机没连上。见「安装APK.bat」里的排查步骤。
goto :done

:noadb
goto :done

:done
echo.
pause
exit /b 0
