# 调试基座（lhk_base）

一个**只干一件事**的 Flutter 工程：**把手机上的问题，变成 AI 能读懂的日志**。
以后每个新项目都从 `main` 拉分支往上盖，界面换成自己的，日志通道、自检、长按定位直接继承。

---

## 一、这个工程怎么定位（先读这段，能省很多争论）

**这是研发自用基座，不是要上架的产品。** 由此定下三条硬规矩：

| 规矩 | 原因 |
|---|---|
| **只出 release 包，不出 debug 包** | release 走 AOT，约 8 MB；debug 带 JIT 要 40 MB。本基座已有「崩溃落盘」，不需要为了看崩溃栈去装大包 |
| **只打 arm64-v8a** | 现在调试用的都是新手机。加 `armeabi-v7a` 只会让包变大，下载安装都变慢 |
| **永远不打 x86 / x86_64** | 手机没有 x86 CPU。加了纯属浪费几十 MB 流量 |

**"发布"在这个工程里有两个意思，别搞混：**

| 场景 | 架构 | 怎么出包 |
|---|---|---|
| **研发阶段**（日常调试、每次改完代码） | 只有 `arm64-v8a` | push 到 main 自动编译，Actions 里下 `调试基座-release-apk` |
| **正式对外分发**（要照顾老手机） | `arm64-v8a` + `armeabi-v7a` | Actions → Run workflow → **勾上「对外分发」**，会多出一个 `...-universal-apk` |

换句话说：**默认就是研发模式，一个架构、一个包、下得快。**
只有明确要发给别人用、且对方可能是老手机时，才手动勾一次 universal。

> 关于「一边编译一边运行」（hot reload / JIT）：
> 那需要本机装 Flutter SDK + Android Studio，走 `flutter run`。
> 本工程**不做这条路**，也**不为此加任何配置**——全流程走云端编译。

---

## 二、装包不用再卸载了（这条最容易踩）

如果你遇到：

```
INSTALL_FAILED_UPDATE_INCOMPATIBLE:
Package com.lhk.rx_receiver signatures do not match previously installed version
```

**这不是版本号问题，是签名不一致。** Android 覆盖安装时会比对签名，
只要老包和新包不是同一个证书签的，versionCode 再大也会拒绝。

以前云端每次编译都在全新机器上重新生成 `debug.keystore`，所以每次签名都不同。
现在有两种解法，**推荐第一种**：

### 方案 A：固定签名证书（一劳永逸）

**证书已经在本机生成好了**，直接拿来用：

```
build/keys/release.jks              证书本体（PKCS12，RSA 2048，有效期到 2056）
build/keys/KEYSTORE_BASE64.txt      已转好的单行 base64，直接全选复制
```

只需做一步 —— 把 4 个值填进仓库：

```
仓库 → Settings → Secrets and variables → Actions → New repository secret

  KEYSTORE_BASE64    = build/keys/KEYSTORE_BASE64.txt 的全部内容（单行）
  KEYSTORE_PASSWORD  = lhk123456
  KEY_ALIAS          = lhk
  KEY_PASSWORD       = lhk123456
```

填完再 push 一次（或点一次 Run workflow），workflow 自动检测到 Secrets
就会改用固定证书签名。**之后签名永远不变，直接覆盖安装，永远不用卸载。**

如果哪天想换一张新证书（比如怀疑泄露了）：

```bash
rm -f build/keys/release.jks
PYTHONPATH=E:/tools/pylib python tools/make_keystore.py --out build/keys
# 然后把新的 base64 再填一次 Secrets
```

> 换证书的代价：手机上必须卸载重装一次（签名变了）。
> 所以**不要在没必要时换**。

不需要本机 JDK：优先用 keytool，没有就退到 Python 的 cryptography 生成 PKCS#12，
两者 Gradle 都认。也可以完全在云端生成（`生成签名证书` 工作流）。

> ⚠ `release.jks` 等于你家钥匙：不要提交进 Git（已被 `.gitignore` 排除
> `build/` 和 `*.jks`），不要发群里、不要截图。云端用的就是 Secrets 里那一份。

### 方案 B：不配 Secrets（默认，也够用）

自动退回缓存的 `debug.keystore`（`actions/cache`，key `android-debug-keystore-v4`）。
缓存命中时签名也稳定；只有缓存过期（7 天不用）才会重新生成，那一次需要卸载装一次。

### 已经卡在"签名不匹配"怎么办

老包是别的证书签的，只能**手工卸一次**，之后就走上面两条路，不会再冲突：

```bash
"E:\tools\platform-tools\adb.exe" uninstall com.lhk.rx_receiver
# 或者手机上长按图标 → 卸载
```

---

## 三、日常怎么用

### 看日志（最常用）

```
tools\看日志.bat          ← 双击这个
```

它会自动发现手机、连上去、把日志同时显示在窗口里并写进：

```
tools\logs\latest.log        ← AI 读这个文件
tools\logs\latest.meta.json  ← 这是哪台手机、哪次编译的日志
```

电脑和手机不需要配 IP，靠 UDP 广播自动发现。换手机、换电脑、换网段都不用改配置。

### 手机上的三个调试开关（调试页）

| 开关 | 作用 |
|---|---|
| **点击日志** | 每点一下屏幕就打一行 `T/CLICK 点击「某按钮」`，看清走到哪一步 |
| **心跳日志** | 每秒一行 `D/HB #123`，证明链路活着（不用点任何东西） |
| **长按定位** | 按住 3 秒复制文字；按住 5 秒输出控件定位 |

「长按 5 秒输出什么」还能选：

- **精简**（默认）：`点击 FilledButton「开始校准」` —— 你自己看
- **详细**：控件链 + 尺寸 + 源码位置 —— 粘给 AI，它能直接定位到源码行

### 改 APP 名字 / 图标

```bash
python tools\set_app.py --show                                          # 看现在
python tools\set_app.py --bump                                          # 版本 +0.1
python tools\set_app.py --name 扫码校准 --line1 扫码 --line2 校准 --bg "#0F9D58"
python tools\set_app.py --name 电池校准 --package battery_cal --org com.lhk
```

唯一事实来源是 `app_identity.json`，云端编译读它改 manifest + 画图标。

### 崩溃了怎么办

不用连电脑。App **每次启动第一行**就会打出上次的现场：

```
E/CRASH ════ 上次运行崩溃了，以下是当时的现场 ════
E/CRASH # 崩溃时间 2026-12-13 15:26:31
E/CRASH # 类型 Flutter 框架异常
E/CRASH ...
W/CRASH 上次运行没有正常退出（崩溃 / 被系统杀）。最后 120 行：
W/PREV  ...
```

调试页底部还显示文件路径（点一下复制），可以直接把那个文件导出来。

---

## 四、目录结构

```
根目录
├─ app_identity.json        应用身份（名字 / 包名 / 图标两行字 / 底色）
├─ pubspec.yaml             版本号在这里
├─ lib/
│  ├─ main.dart             入口（顺序：捕获→崩溃落盘→日志服务→追踪→UI）
│  ├─ core/env.dart         编译时注入的常量（版本 / 分支 / 端口）
│  ├─ debug/
│  │  ├─ log_bus.dart       日志总线（环形缓冲 3000 行，接住所有输出）
│  │  ├─ log_server.dart    TCP 服务端 + UDP 广播发现
│  │  ├─ log_page.dart      手机内日志页（筛选 / 搜索 / 复制）
│  │  ├─ heartbeat.dart     每秒心跳
│  │  ├─ click_tracer.dart  每点一下打一行
│  │  ├─ locator.dart       长按 3 秒复制 / 5 秒定位（精简·详细）
│  │  └─ crash_store.dart   崩溃落盘 + 下次启动自报
│  └─ pages/                首页（空白）/ 调试 / 更新记录 / 自检 / 说明
├─ tools/                   电脑端脚本（全部在这里，根目录不放脚本）
│  ├─ 看日志.bat            日常就双击这个
│  ├─ 安装APK.bat           拖 apk 上去，自动 -r 覆盖安装
│  ├─ 查看系统日志.bat      adb logcat（要完整崩溃栈时用）
│  ├─ 装adb.bat             装/修复 adb
│  ├─ 改APP名字图标.bat     交互式改名字图标
│  ├─ _adb.cmd              内部共用：自动找 adb，找不到自动下载
│  ├─ _fix_bat.py           bat 编码一键校正（改坏 bat 后跑它）
│  ├─ logview.py            日志接收器
│  ├─ make_icon.py          画图标（底色 + 两行字 + 自适应）
│  ├─ set_app.py            改名字/包名/版本/图标
│  └─ make_keystore.py      本机生成签名证书（可选）
├─ assets/changelog.md      更新记录（App 里那一页读它）
├─ docs/
│  ├─ AI-读日志.md          AI 怎么拿日志（给 AI 看的）
│  └─ 调试手册.md           完整手册（为什么这么设计、故障对照表）
└─ .github/
   ├─ workflows/build-apk.yml        编译（push main 自动跑）
   ├─ workflows/make-keystore.yml    生成签名证书（手动跑一次）
   └─ scripts/                       编译时注入 manifest / 图标 / 签名
```

---

## 五、几个必须知道的坑（都踩过了）

### 0. 编码铁律（最重要，违反了必然满屏乱码）

**这条是花了大半天试出来的，别自己发明新做法。**

中文 Windows 的 cmd 按系统代码页（936/GBK）解释控制台输出，
而现代工具（Python、Flutter、Node）默认按 UTF-8 输出。两边一不一致就是乱码，
而且**从 bat 里修不干净** —— 因为 `set PYTHONUTF8=0` 只管那一个 bat 的子进程，
换个入口（IDE、终端、别的脚本）就绕过去了。

所以本仓库的约定是：

| 文件类型 | 编码 | 说明 |
|---|---|---|
| `.bat` / `.cmd` | **纯 ASCII + CRLF** | 没有一个汉字。只负责把活转交给 ps1 |
| `.ps1` | **UTF-8 带 BOM + CRLF** | BOM 必须有，否则 PowerShell 5.1 按 GBK 读 |
| `.py` | UTF-8 | 自己在代码里纠正输出编码 |
| `.dart` / `.md` / `.json` | UTF-8 | 正常 |

**为什么是「bat + ps1」两个文件**

- cmd 有个先天问题：它按字节偏移逐行解析批处理，一个汉字的 3 个字节会让
  后续命令错位（报 `'ho' 不是内部命令`）；同时它按代码页解释所有输出。
- PowerShell 没这些问题：`[Console]::OutputEncoding` 可以显式钉成 UTF-8，
  不受代码页束缚。

于是分工是：

```
看日志.bat        ← 纯 ASCII，只做一件事：调 lhk.ps1 log
lhk.ps1           ← 所有中文提示 + 实际逻辑，UTF-8 带 BOM
logview.py        ← 真正干活的 Python，内部强制对齐编码
```

**还有第三层保险**：`logview.py` 里的 `_fix_console_encoding()`
不信任环境变量，直接 `SetConsoleOutputCP(65001)` + `reconfigure(encoding='utf-8')`，
两者同时切，保证一致。

**改坏了怎么办**

```bash
python tools\_fix_bat.py --check    # 只检查
python tools\_fix_bat.py            # 自动修（bat 转 ASCII、ps1 加 BOM）
```

### 1. 老做法（已废弃，别再用）

以前是「bat 存 GBK + 中文直接写在 bat 里」。实测四种组合都会出问题：

| 文件编码 | 有 chcp 65001 | echo 中文 |
|---|---|---|
| GBK | 没有 | ✅ 勉强可用 |
| GBK | 有 | ❌ 乱码 |
| UTF-8 | 有 | ❌ 部分错位 |
| UTF-8 | 没有 | ❌ 报 `'ho' 不是内部命令` |

GBK 那行虽然能用，但只要 Python 输出 emoji 就变方框。所以整体换成 ps1 方案。

### 2. `echo → xxx` 会在根目录凭空造出文件

**这个坑我踩了，你也看到了后果。** `→` 在 cmd 里是重定向符（等同 `>`），
所以

```bat
echo → Generate new token
```

会把文字写进一个叫 `Generate` 的文件，而不是显示在屏幕上。
之前根目录莫名多出的 `Generate`、`勾选`、`生成后复制那串` 就是这么来的（已删）。

**规矩：bat 里不要出现 `>`、`<`、`|`、`→`、`&` 这些字符做文案。**
现在 bat 全是纯 ASCII，中文都在 ps1 里，从根上避免了。

### 3. 日志里的方框 / 问号

`logview.py` 会把目标编码编不了的字符（emoji 等）降级成
`[OK]`、`*`、`v` 这种能看懂的写法，不再吐方框。

### 4. 端口不写死

日志端口从 `47820` 起自动往上找（最多 11 个），广播里带的是**实际**端口。
换手机、换电脑都不需要改配置。

### 5. 路由器可能拦广播

如果电脑端一直提示"等待手机广播"，多半是路由器开了 **AP 隔离**（客户端之间不能通信）。
两个办法：手机开热点给电脑连；或者用 `python tools\logview.py --scan` 扫网段。

---

## 六、分支约定

```
main          基座，保持干净（只有调试能力 + 空白界面）
项目/xxx      各项目从这里拉
归档/xxx      改版前的旧代码
```

新项目开工：

```bash
git checkout main && git pull
git checkout -b 项目/xxx
python tools\set_app.py --name 新项目名 --package new_proj
# 然后换 lib/pages/home_page.dart 的内容，其余直接继承
```

---

## 七、AI 怎么拿日志（闭环）

AI 只需要读这一个文件：

```
E:\7.code\LHK-Individual\tools\logs\latest.log
```

你没开 `看日志.bat` 时，AI 可以自己抓：

```bash
python tools/logview.py --once 20      # 收 20 秒自动退出，写进 latest.log
python tools/logview.py --scan         # 广播被拦时扫网段
python tools/logview.py --list         # 看存过哪些会话
python tools/logview.py --grep "ERROR" # 只看匹配的行
```

详细套路见 **`docs/AI-读日志.md`**。
