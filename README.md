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
| **研发阶段**（日常调试、每次改完代码） | 只有 `arm64-v8a` | push 到 main 自动编译，手机上从 `/releases/tag/latest` 下 |
| **正式对外分发**（要照顾老手机） | `arm64-v8a` + `armeabi-v7a` | Actions → Run workflow → **勾上「对外分发」**，多出一个 `...-universal-apk` |

换句话说：**默认就是研发模式，一个架构、一个包、下得快。**
只有明确要发给别人用、且对方可能是老手机时，才手动勾一次 universal。

> 关于「一边编译一边运行」（hot reload / JIT）：
> 那需要本机装 Flutter SDK + Android Studio，走 `flutter run`。
> 本工程**不做这条路**，也**不为此加任何配置** —— 全流程走云端编译。

---

## 二、电脑端工具：全是 Python 脚本（不再用 bat）

**从今天起这个仓库里没有 `.bat` 了。** 原因见第五节。

### 怎么用：右键 → 用 Python 运行

```
tools\
  看日志.py            ← 日常必用，收手机日志
  安装APK.py           ← 装包（可以把 apk 直接拖到它上面）
  装最新包.py          ← 从 GitHub 下最新包并装
  查看系统日志.py       ← adb logcat，看崩溃堆栈
  装adb.py             ← 装/修 adb
  改APP名字图标.py      ← 交互式改名字/图标/版本
  配置签名.py           ← 配 GitHub Secrets，从此装包不用卸载
```

三种启动方式，随便哪种：

1. **双击**（前提：`.py` 已关联到 Python）
2. **右键 → Open with → Python**，或右键 → Run with Python
3. **拖文件进来**：安装 `安装APK.py` 时，直接把 `.apk` 拖到它图标上

每个脚本跑完都会**停住等回车**，不会一闪就关，出错了也能看清。

### `看日志.py` 是干什么的

1. 自动在局域网找跑着调试基座的手机（UDP 广播）
2. 连上去（TCP），先收最近 3000 行历史，再实时收
3. 同时写进 `tools/logs/latest.log` —— **AI 直接读这个文件**
4. 屏幕上用颜色区分级别，Ctrl+C 退出

---

## 三、装包不用再卸载了（这条最容易踩）

如果你遇到：

```
INSTALL_FAILED_UPDATE_INCOMPATIBLE:
Package com.lhk.rx_receiver signatures do not match previously installed version
```

**这不是版本号问题，是签名不一致。** Android 覆盖安装时比对签名，
只要老包和新包不是同一个证书签的，versionCode 再大也会拒绝。

以前云端每次编译都在全新机器上重新生成 `debug.keystore`，所以每次签名都不同。

### 怎么彻底解决（两步）

**第 1 步：本地已经生成好证书了**

```
build/keys/release.jks            证书本体（PKCS12, RSA2048, 有效期到 2056）
build/keys/KEYSTORE_BASE64.txt    已转好的单行 base64
```

**第 2 步：运行 `tools\配置签名.py`**

它会：
- 检查证书（没有就现场生成）
- 把 base64 复制到剪贴板
- 打开 Secrets 页面
- 一步步告诉你这次该粘什么

你只需要在网页上点 4 次「New repository secret」：

```
KEYSTORE_BASE64    = （脚本已复制，Ctrl+V）
KEYSTORE_PASSWORD  = lhk123456
KEY_ALIAS          = lhk
KEY_PASSWORD       = lhk123456
```

填完再 push 一次，编译日志里出现 `✔ 已还原固定签名证书` 就生效了。
**之后签名永远不变，直接覆盖安装，永远不用卸载。**

> ⚠ `release.jks` 等于你家钥匙：不要提交进 Git（已被 `.gitignore` 排除），
> 不要发群里、不要截图。云端用的就是 Secrets 里那一份。
>
> 一旦启用就别再换 —— 换证书 = 手机必须卸载重装一次。

### 已经卡在"签名不匹配"怎么办

老包是别的证书签的，只能**手工卸一次**，之后就不会再冲突。
`安装APK.py` 会自动识别这个错误、解析包名、问你要不要卸载重装。

---

## 四、手机自己下载（不用电脑）

编译好的包会挂到一个**固定页面**上：

```
https://github.com/LiangHaiKuan/LHK-Individual/releases/tag/latest
```

手机浏览器收藏这个链接，点开 → 点 apk → 下载 → 安装。
**不用登录 GitHub、不用开电脑、不用 adb。**

每次 push 到 main 都会自动更新这个页面，只保留最近 3 个包。

---

## 五、为什么彻底放弃 bat（踩了一整天的坑）

### 根本原因

中文 Windows 的 `cmd.exe` 有两个先天问题：

1. **它按系统代码页（通常 936/GBK）解释控制台输出的每一个字节。**
   而 Python、Flutter、Node 都按 UTF-8 输出。两边一不一致就是满屏乱码。
2. **它按字节偏移逐行解析批处理文件。** 一个汉字的 3 个字节会让后续命令
   错位，报出 `'ho' 不是内部或外部命令` 这种莫名其妙的错。

### 从 bat 里修不干净

试过所有组合，都不行：

| 文件编码 | 有 `chcp 65001` | echo 中文 | Python 输出 |
|---|---|---|---|
| GBK | 没有 | 勉强可用 | emoji 变方框 |
| GBK | 有 | 乱码 | 乱码 |
| UTF-8 | 有 | 部分错位 | 部分可用 |
| UTF-8 | 没有 | 报 `'ho' 不是内部命令` | 错位 |

更要命的是：`bat` 里 `set PYTHONUTF8=0` **只管那一个 bat 的子进程**。
如果环境变量在别处被设成了 UTF-8（这台机器就是），从 IDE、终端、
别的脚本启动就绕过去了 —— **在 bat 里打补丁永远修不干净。**

### 还有一次事故

我在 `装最新包.bat` 里写了：

```bat
echo → Generate new token (classic)
```

`→` 在 cmd 里**等同重定向符 `>`**，于是 echo 把文字写进了名为 `Generate`
的文件。三条这样的 echo 在根目录凭空造出三个垃圾文件（已删）。

### 现在的做法

**全程 Python，一个语言，一套编码规则：**

```python
import _console
_console.setup()      # 第一件事：把代码页和 stdout 编码一起切成 UTF-8
```

`_console.setup()` 做两件事，**必须一起做**：
- `SetConsoleOutputCP(65001)` —— 让 cmd 按 UTF-8 解释
- `sys.stdout.reconfigure(encoding='utf-8')` —— 让 Python 按 UTF-8 输出

只改一个一定乱码，两个一起改才稳。而且它**不看环境变量脸色**，直接强制定死。

**实测**：在这台机器（`PYTHONUTF8=1` + 代码页 936）上，
中文、`→`、`（）【】`、`「」`、`·` 全部正常，零乱码。

### 三条规矩

1. **不要新建 `.bat` / `.cmd` / `.ps1`**，一律写 `.py`
2. Python 脚本**第一件事**就是 `import _console; _console.setup()`
3. 脚本末尾用 `_console.pause()`，否则双击运行时窗口一闪就关

---

## 六、目录结构

```
根目录
├─ app_identity.json        应用身份（名字 / 包名 / 图标两行字 / 底色）
├─ pubspec.yaml             版本号在这里
├─ lib/
│  ├─ main.dart             入口（捕获 → 崩溃落盘 → 日志服务 → 追踪 → UI）
│  ├─ core/env.dart         编译时注入的常量（版本 / 分支 / 端口）
│  ├─ debug/
│  │  ├─ log_bus.dart       日志总线（环形缓冲 3000 行）
│  │  ├─ log_server.dart    TCP 服务端 + UDP 广播发现
│  │  ├─ log_page.dart      手机内日志页
│  │  ├─ heartbeat.dart     每秒心跳
│  │  ├─ click_tracer.dart  每点一下打一行
│  │  ├─ locator.dart       长按 3 秒复制 / 5 秒定位（精简·详细）
│  │  └─ crash_store.dart   崩溃落盘 + 下次启动自报
│  └─ pages/                首页（空白）/ 调试 / 更新记录 / 自检 / 说明
├─ tools/                   电脑端脚本（全是 Python）
│  ├─ 看日志.py             日常就运行这个
│  ├─ 安装APK.py            装包（可拖 apk 上来）
│  ├─ 装最新包.py           从 GitHub 下最新包并装
│  ├─ 查看系统日志.py       adb logcat
│  ├─ 装adb.py              装/修 adb
│  ├─ 改APP名字图标.py      交互式改名字图标
│  ├─ 配置签名.py           配 Secrets（解决必须卸载）
│  ├─ _console.py           编码统一（所有脚本都 import 它）
│  ├─ _common.py            公共工具（找 adb / 找设备 / 解析包名）
│  ├─ logview.py            日志接收器本体
│  ├─ make_icon.py          画图标（底色 + 两行字 + 自适应）
│  ├─ set_app.py            改名字/包名/版本/图标
│  ├─ make_keystore.py      生成签名证书
│  ├─ _gh_api.py            GitHub API（下最新包用）
│  ├─ logs/                 日志落盘（latest.log 就是 AI 读的那个）
│  └─ 备份/                 旧的 bat 版本，留着以防万一，不用管
├─ assets/changelog.md      更新记录（App 里那一页读它）
├─ docs/
│  ├─ 根目录说明.md         每个文件是干什么的
│  ├─ AI-读日志.md          AI 怎么拿日志
│  └─ 调试手册.md           完整手册
└─ .github/
   ├─ workflows/build-apk.yml        编译（push main 自动跑）
   ├─ workflows/release.yml          发正式版（双架构）
   ├─ workflows/make-keystore.yml    生成签名证书（备用）
   └─ scripts/                       编译时注入 manifest / 图标 / 签名
```

---

## 七、日常怎么用

### 看日志

```
右键 tools\看日志.py → 用 Python 运行
```

日志同时出现在窗口和 `tools\logs\latest.log`。

### 手机上的三个调试开关（App 里「⋮ → 调试」）

| 开关 | 作用 |
|---|---|
| **点击日志** | 每点一下打一行 `T/CLICK 点击「某按钮」` |
| **心跳日志** | 每秒一行 `D/HB #123`，证明链路活着 |
| **长按定位** | 按住 3 秒复制文字；按住 5 秒输出控件定位 |

「长按 5 秒输出什么」还能选精简（给自己看）/ 详细（给 AI）。

### 改名字 / 图标 / 版本

```
右键 tools\改APP名字图标.py
```

或者一条命令：

```bash
python tools\set_app.py --name 扫码校准 --line1 扫码 --line2 校准 --bg "#0F9D58"
python tools\set_app.py --bump
```

### 崩溃了怎么办

不用连电脑。App **每次启动第一行**就打出上次的现场：

```
E/CRASH ════ 上次运行崩溃了，以下是当时的现场 ════
E/CRASH # 崩溃时间 2026-12-13 15:26:31
E/CRASH # 类型 Flutter 框架异常
W/CRASH 上次运行没有正常退出。最后 120 行：
```

调试页底部显示文件路径（点一下复制）。

---

## 八、几个必须知道的坑

### 1. 端口不写死

日志端口从 `47820` 起自动往上找（最多 11 个），广播里带的是**实际**端口。
换手机、换电脑都不需要改配置。

### 2. 路由器可能拦广播

如果电脑端一直提示"等待手机广播"，多半是路由器开了 **AP 隔离**。
两个办法：手机开热点给电脑连；或者 `python tools\logview.py --scan` 扫网段。

### 3. 电脑上有好几个 adb 会互相抢

"这个程序能用、另一个一开就崩" 十有八九是多份 `adb.exe` 抢 5037 端口。
`装adb.py` 会检测并提示你。

### 4. Release 附件不要用固定文件名覆盖

GitHub 的资源 API 不是原子替换，`overwrite_files: true` 经常
"报成功但文件没换"。所以文件名带构建号，旧的由
`.github/scripts/clean_release_assets.py` 清掉。

---

## 九、分支约定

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

## 十、AI 怎么拿日志（闭环）

AI 只需要读这一个文件：

```
E:\7.code\LHK-Individual\tools\logs\latest.log
```

你没开 `看日志.py` 时，AI 可以自己抓：

```bash
python tools/logview.py --once 20      # 收 20 秒自动退出
python tools/logview.py --scan         # 广播被拦时扫网段
python tools/logview.py --list         # 看存过哪些会话
python tools/logview.py --grep "ERROR" # 只看匹配的行
```

详细套路见 **`docs/AI-读日志.md`**。
