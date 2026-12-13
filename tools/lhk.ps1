<#
  ============================================================
   调试基座 · 电脑端工具总入口
  ============================================================

  为什么要「bat + ps1」两个文件
  ---------------------------
  中文 Windows 的 cmd.exe 有个改不掉的毛病：它按「系统代码页」
  （通常是 936/GBK）解释控制台里的字节。而现代工具（Python、
  Flutter、Node）基本都是按 UTF-8 输出。两边一不一致就是满屏乱码。

  更麻烦的是，把中文写进 .bat 还会连带把命令解析搞坏
  （报 'ho' 不是内部或外部命令之类），因为 cmd 按字节偏移
  逐行切分，一个汉字的 3 个字节会让后续命令错位。

  PowerShell 没有这些限制：
    · [Console]::OutputEncoding 可以显式钉死成 UTF-8
    · 不受 cmd 那套代码页解析的束缚
    · 错误处理、参数解析都正常得多

  所以这里的约定是：
    · 所有 .bat 只做一件事 —— 用纯 ASCII 把请求转交给本文件
    · 所有中文提示、实际逻辑都写在这一个 .ps1 里
    · 本文件存成 UTF-8 **带 BOM**（Windows PowerShell 5.1 必须靠
      BOM 才能认出这是 UTF-8，否则会按 GBK 读，中文照样乱）

  用法（也可以直接双击同名 .bat）
  ---------------------------------
    powershell -ExecutionPolicy Bypass -File tools\lhk.ps1 log
    powershell -ExecutionPolicy Bypass -File tools\lhk.ps1 install [apk路径]
    powershell -ExecutionPolicy Bypass -File tools\lhk.ps1 install-latest
    powershell -ExecutionPolicy Bypass -File tools\lhk.ps1 logcat
    powershell -ExecutionPolicy Bypass -File tools\lhk.ps1 get-adb
    powershell -ExecutionPolicy Bypass -File tools\lhk.ps1 set-app
#>

param(
    [Parameter(Position = 0)]
    [string]$Action = 'help',

    [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = 'Stop'

# ───────────────────────── 编码：第一件事，先钉死 ─────────────────────────

try {
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = $utf8
    [Console]::InputEncoding = $utf8
    $OutputEncoding = $utf8
} catch { }
$PSDefaultParameterValues['*:Encoding'] = 'utf8'

# 让 Python 也走 UTF-8（logview.py 里还会再兜一层，这里是省事）
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUNBUFFERED = '1'

# ───────────────────────── 公共位置与助手 ─────────────────────────

$ToolsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Split-Path -Parent $ToolsDir
Set-Location $Root

function Write-Title([string]$Text) {
    Write-Host ''
    Write-Host (' ' + ('=' * 58)) -ForegroundColor DarkCyan
    Write-Host ('   ' + $Text) -ForegroundColor Cyan
    Write-Host (' ' + ('=' * 58)) -ForegroundColor DarkCyan
    Write-Host ''
}

function Write-Ok([string]$Text) { Write-Host "  $Text" -ForegroundColor Green }
function Write-Warn2([string]$Text) { Write-Host "  $Text" -ForegroundColor Yellow }
function Write-Err2([string]$Text) { Write-Host "  $Text" -ForegroundColor Red }
function Write-Info([string]$Text) { Write-Host "  $Text" -ForegroundColor Gray }

function Get-PythonPath {
    foreach ($cand in @('python', 'py')) {
        $cmd = Get-Command $cand -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    return $null
}

function Invoke-Python {
    param([string[]]$PyArgs)
    $py = Get-PythonPath
    if (-not $py) { throw '没装 Python' }
    & $py @PyArgs
    return $LASTEXITCODE
}

function Find-Adb {
    # 依次找：环境变量 ADB → E:\tools\platform-tools → PATH → 常见位置
    $cands = @()
    if ($env:ADB) { $cands += $env:ADB }
    $cands += (Join-Path $ToolsDir '_adb_path.txt')
    $cands += 'E:\tools\platform-tools\adb.exe'
    $cands += 'C:\platform-tools\adb.exe'
    $cands += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe')

    foreach ($c in $cands) {
        if ($c -and (Test-Path $c -PathType Leaf)) { return $c }
    }
    $onPath = Get-Command adb -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    return $null
}

function Get-Devices([string]$Adb) {
    $raw = & $Adb devices 2>&1
    return ($raw | Where-Object { $_ -match '^\S+\s+device$' })
}

function Wait-Key {
    Write-Host ''
    Read-Host '按回车关闭窗口' | Out-Null
}

# ───────────────────────── 动作分发 ─────────────────────────

switch ($Action.ToLower()) {

    'log' {
        # 日志接收器（原来叫「看日志.bat」）
        $script = Join-Path $ToolsDir 'logview.py'
        if (-not (Test-Path $script)) { Write-Err2 "找不到 logview.py"; Wait-Key; exit 1 }
        $py = Get-PythonPath
        if (-not $py) {
            Write-Warn2 '【没装 Python】电脑端收日志要用 Python 3。'
            Write-Info '下载 https://www.python.org/downloads/ ，安装时勾选 "Add python.exe to PATH"'
            Write-Info '不想装也可以：手机上「调试」-「打开日志」直接看'
            Wait-Key; exit 1
        }
        Write-Title '手机日志接收器'
        Write-Info '手机和电脑连同一个 WiFi，手机上打开「调试基座」'
        Write-Info '日志写进 tools\logs\latest.log（AI 读这个文件）'
        Write-Info 'Ctrl+C 退出'
        Write-Host ''
        & $py $script @Rest
        $code = $LASTEXITCODE
        Write-Host ''
        Write-Info "接收器已退出（退出码 $code）"
        Wait-Key
        exit $code
    }

    'install' {
        # 安装 APK（原来叫「安装APK.bat」）
        $apk = if ($Rest -and $Rest.Count -gt 0) { $Rest[0] } else { $null }
        $adb = Find-Adb
        if (-not $adb) {
            Write-Err2 '找不到 adb。先跑一次「装adb.bat」，或看 README。'
            Wait-Key; exit 1
        }

        if (-not $apk) {
            Write-Title '安装 APK'
            Write-Info "1 = 装「下载」文件夹里最新的 apk"
            Write-Info "2 = 从 GitHub 下最新编译包再装"
            $pick = Read-Host ' 选一个（回车=1）'
            if ($pick -eq '2') {
                & powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath install-latest
                exit $LASTEXITCODE
            }
            $dl = Join-Path $env:USERPROFILE 'Downloads'
            $latest = Get-ChildItem -Path $dl -Filter '*.apk' -ErrorAction SilentlyContinue |
                      Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($latest) { $apk = $latest.FullName }
            else {
                Write-Warn2 '「下载」文件夹里没有 apk。'
                Write-Info '用法：把 apk 拖到「安装APK.bat」上，或先放进下载文件夹'
                Wait-Key; exit 1
            }
        }

        if (-not (Test-Path $apk)) { Write-Err2 "文件不存在：$apk"; Wait-Key; exit 1 }

        $devs = Get-Devices $adb
        if (-not $devs) {
            Write-Err2 '手机没连上。检查：'
            Write-Info '1) 数据线是不是只充电的（换一根）'
            Write-Info '2) 开发者选项 - USB 调试 打开了吗'
            Write-Info '3) 手机上「允许 USB 调试」点允许了吗'
            Wait-Key; exit 1
        }

        Write-Title '安装 APK'
        Write-Info "包：$apk"
        Write-Info "设备：$($devs -join ', ')"
        Write-Host ''
        Write-Info '开始安装（-r 覆盖安装）…'
        Write-Host ''

        $out = & $adb install -r $apk 2>&1
        $out | ForEach-Object { Write-Host "  $_" }

        if ($LASTEXITCODE -eq 0) {
            Write-Ok '装好了。'
            Wait-Key; exit 0
        }

        $joined = ($out -join "`n")
        if ($joined -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
            # 从 APK 里解包名
            $pkg = $null
            try {
                $r = & (Get-PythonPath) (Join-Path $ToolsDir '_apk_pkg.py') $apk 2>$null
                if ($r) { $pkg = ($r | Select-Object -First 1).Trim() }
            } catch { }

            Write-Host ''
            Write-Title '签名不一致'
            Write-Info '新包和老包不是同一个证书签的（跟版本号无关）。'
            if ($pkg) { Write-Info "包名：$pkg" }
            Write-Host ''
            Write-Info '只能先卸一次，之后就不会再冲突：'
            Write-Info '  y = 自动卸载再装（App 数据会丢）'
            Write-Info '  N = 你自己回手机上点'
            Write-Host ''
            $ans = Read-Host ' 卸载并重装？(y/N)'
            if ($ans -match '^[Yy]' -and $pkg) {
                Write-Info "正在卸载 $pkg …"
                & $adb uninstall $pkg
                Write-Info '正在安装 …'
                & $adb install $apk
                if ($LASTEXITCODE -eq 0) { Write-Ok '装好了（App 数据已清空）。' }
                else { Write-Err2 '还是失败，把上面的原文发我。' }
            }
            Wait-Key; exit 0
        }

        if ($joined -match 'INSTALL_FAILED_VERSION_DOWNGRADE') {
            Write-Host ''
            Write-Title '版本号比手机上装的小'
            Write-Info 'Android 拒绝降级。手机卸载后再装，或等一次构建号更大的包。'
            Wait-Key; exit 0
        }

        Write-Err2 '装失败了，上面是 adb 的原文。'
        Wait-Key; exit 1
    }

    'install-latest' {
        # 从 GitHub 下最新成功编译的包并装上
        $repo = 'LiangHaiKuan/LHK-Individual'
        $tokenFile = Join-Path $env:USERPROFILE '.lhk_token'

        if (-not (Test-Path $tokenFile)) {
            Write-Title '从 GitHub 下最新包'
            Write-Info '这个功能需要一个 GitHub 只读令牌（只存你本机，不上传）。'
            Write-Host ''
            Write-Info '1) 打开 https://github.com/settings/tokens'
            Write-Info '   → Generate new token (classic) → 勾 read:user 和 repo 只读'
            Write-Info '2) 把以 ghp_ 开头的那串存进这个文件（只存令牌，不要换行）：'
            Write-Info "   $tokenFile"
            Write-Info '3) 再双击一次'
            Write-Host ''
            Write-Info "不想弄就用老办法：浏览器下载 apk，拖到「安装APK.bat」上"
            Write-Host ''
            Write-Info "手动下载地址：https://github.com/$repo/actions"
            Wait-Key; exit 1
        }

        $token = (Get-Content $tokenFile -Raw).Trim()
        $py = Get-PythonPath
        if (-not $py) { Write-Err2 '需要 Python 才能查 GitHub API'; Wait-Key; exit 1 }

        Write-Title '从 GitHub 下最新编译包'
        Write-Info '正在查最近一次编译成功的包 …'

        $runId = & $py (Join-Path $ToolsDir '_gh_api.py') latest-run --repo $repo --token $token 2>$null
        if (-not $runId) {
            Write-Err2 '查询失败。令牌没权限，或网络不通。'
            Write-Info "去看看：https://github.com/$repo/actions"
            Wait-Key; exit 1
        }
        Write-Info "build run id = $runId"

        $url = & $py (Join-Path $ToolsDir '_gh_api.py') artifact-url --repo $repo --token $token --run $runId 2>$null
        if (-not $url) {
            Write-Err2 '这个 build 没有 apk 附件（可能还在编译或编译失败）。'
            Wait-Key; exit 1
        }

        $zip = Join-Path $env:TEMP 'lhk_latest.zip'
        $dir = Join-Path $env:TEMP 'lhk_latest'
        if (Test-Path $zip) { Remove-Item $zip -Force }
        if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null

        Write-Info '正在下载 …'
        try {
            Invoke-WebRequest -Uri $url -OutFile $zip -Headers @{
                'Authorization' = "Bearer $token"
                'User-Agent'    = 'lhk-tool'
            } -UseBasicParsing
        } catch {
            Write-Err2 "下载失败：$($_.Exception.Message)"
            Wait-Key; exit 1
        }

        Write-Info '正在解压 …'
        Expand-Archive -Path $zip -DestinationPath $dir -Force

        $apkFile = Get-ChildItem -Path $dir -Filter '*.apk' -Recurse | Select-Object -First 1
        if (-not $apkFile) { Write-Err2 '压缩包里没有 apk'; Wait-Key; exit 1 }

        Write-Ok "下载完成：$($apkFile.FullName)"
        Write-Host ''
        & powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath install $apkFile.FullName
        exit $LASTEXITCODE
    }

    'logcat' {
        # 查看系统日志（adb logcat）
        $adb = Find-Adb
        if (-not $adb) { Write-Err2 '找不到 adb，先跑「装adb.bat」'; Wait-Key; exit 1 }

        $devs = Get-Devices $adb
        if (-not $devs) { Write-Err2 '手机没连上'; Wait-Key; exit 1 }

        Write-Title '系统日志（adb logcat）'
        Write-Info '这是 Android 系统层的日志，能看到崩溃堆栈。'
        Write-Info '按 Ctrl+C 退出。'
        Write-Host ''
        & $adb logcat -v time @Rest
        Wait-Key
    }

    'get-adb' {
        # 装/修 adb
        Write-Title '安装 adb（Android platform-tools）'

        $existing = Find-Adb
        if ($existing) {
            Write-Ok "已经装好了：$existing"
            & $existing version | Select-Object -First 2 | ForEach-Object { Write-Info $_ }
            Wait-Key; exit 0
        }

        $dest = 'E:\tools'
        $zip = Join-Path $env:TEMP 'platform-tools.zip'
        $url = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'

        Write-Info "下载到 $dest …"
        try {
            Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
        } catch {
            Write-Err2 "下载失败：$($_.Exception.Message)"
            Write-Info '手动下载后解压到 E:\tools\platform-tools\ 也行：'
            Write-Info $url
            Wait-Key; exit 1
        }

        if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
        Expand-Archive -Path $zip -DestinationPath $dest -Force

        $adb = Join-Path $dest 'platform-tools\adb.exe'
        if (Test-Path $adb) {
            Write-Ok "装好了：$adb"
            & $adb version | Select-Object -First 2 | ForEach-Object { Write-Info $_ }
        } else {
            Write-Err2 '解压后没找到 adb.exe，检查压缩包结构。'
        }
        Wait-Key
    }

    'set-app' {
        # 改名字/图标/版本
        $py = Get-PythonPath
        if (-not $py) { Write-Err2 '需要 Python'; Wait-Key; exit 1 }
        Write-Title '改 APP 名字 / 图标 / 版本'
        Write-Info '当前配置：'
        Write-Host ''
        & $py (Join-Path $ToolsDir 'set_app.py') --show
        Write-Host ''
        Write-Info '常用命令（在仓库根目录执行）：'
        Write-Info '  python tools\set_app.py --bump                          版本 +0.1'
        Write-Info '  python tools\set_app.py --name 扫码校准 --line1 扫码 --line2 校准 --bg "#0F9D58"'
        Write-Info '  python tools\set_app.py --name 电池校准 --package battery_cal'
        Wait-Key
    }

    'bat-check' {
        # 检查所有 bat 的编码是否合规
        $py = Get-PythonPath
        if (-not $py) { Write-Err2 '需要 Python'; Wait-Key; exit 1 }
        & $py (Join-Path $ToolsDir '_fix_bat.py') --check
        Wait-Key
    }

    default {
        Write-Title '调试基座 · 电脑端工具'
        Write-Info 'log          看手机日志（日常用这个）'
        Write-Info 'install      装 APK（可拖 apk 上来）'
        Write-Info 'install-latest  从 GitHub 下最新包并装'
        Write-Info 'logcat       看 Android 系统日志（崩溃栈）'
        Write-Info 'get-adb      装/修 adb'
        Write-Info 'set-app      改 APP 名字 / 图标 / 版本'
        Write-Info 'bat-check    检查 bat 编码'
        Wait-Key
    }
}
