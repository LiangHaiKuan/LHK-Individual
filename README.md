# 调试基座（lhk_base）

一个**只干一件事**的 Flutter 工程：**把手机上的问题，变成 AI 能读懂的日志**。
以后每个新项目都从 `main` 拉分支往上盖，界面换成自己的，日志通道、自检、长按定位直接继承。

> 目标：改代码 → 云端编译 → 装手机 → **不用数据线**就能在电脑和 AI 那边看到日志。
> 本机不需要安装 Flutter / Android SDK / adb。

---

## 一、基座里有什么

| 模块 | 位置 | 作用 |
|---|---|---|
| 日志总线 | `lib/debug/log_bus.dart` | 收全部日志（含崩溃/未捕获异常），环形缓冲最近 3000 行 |
| 心跳 | `lib/debug/heartbeat.dart` | 每秒一条，证明链路活着；调试页可暂停 |
| 日志通道 | `lib/debug/log_server.dart` | 手机开 TCP 47820（占用自动换）服务 + UDP 47821 广播「我在这儿」 |
| **长按定位** | `lib/debug/locator.dart` | 按住 3 秒复制控件文字；按住 5 秒输出控件链并复制，粘给 AI 就能定位源码 |
| 日志页 | `lib/debug/log_page.dart` | 手机上直接看，可筛选/搜索/复制 |
| 自检页 | `lib/pages/selftest_page.dart` | 逐项真跑：系统/IP/端口/回连/广播/存储/时钟/编译信息 |
| 首页 | `lib/pages/home_page.dart` | **空白**，只有右上角「⋮」→ 调试 / 更新记录 |
| 更新记录 | `lib/pages/changelog_page.dart` + `assets/changelog.md` | 每版改了什么 |
| 电脑端接收器 | `tools/logview.py` | UDP 自动发现 + TCP 收日志 + 落盘 `tools/logs/latest.log` |
| 应用身份 | `app_identity.json` | **名字/图标/包名只在这里改**，云端编译读它 |

**为什么不用 adb 看日志**：adb 要数据线、要驱动、要多套 adb 不打架，任一不满足就"时好时坏"。
局域网日志不走 USB，换线、换口、换电脑都不影响。

**为什么日志不走 UDP**：UDP 不重传，网络一忙就丢包乱序，最怕丢的正好是报错那行。
UDP 只负责「让电脑找到手机」，数据一律走 TCP。

---

## 二、目录：脚本都在 `tools\`

```
tools\
  看日志.bat            日常就双击这个（一定要用这个，不要用 adb）
  安装APK.bat           拖 apk 到它上面，或自动装「下载」里最新的
  查看系统日志.bat      adb logcat，看崩溃栈时才用
  装adb.bat             装/修复 platform-tools（会下到 E:\tools\platform-tools）
  改APP名字图标.bat     交互式改名字和图标
  logview.py            接收器本体（也可以命令行用）
  make_icon.py          按 app_identity.json 画图标
  set_app.py            改名字/图标/版本的命令行版（AI 用这个）
  logs\                 日志落盘（不入库）
     latest.log           ← **AI 读这个**
     latest.meta.json     这一份是哪台设备、哪个版本
```

**bat 必须存成 ANSI(GBK) + CRLF**，存成 UTF-8 会被 cmd 读坏、窗口一闪就退。详见手册 §9。

---

## 三、云端编译闭环

| 步骤 | 做什么 | 在哪 |
|---|---|---|
| 1 | 改代码（`lib/`） | 本机 |
| 2 | `git add -A && git commit && git push` | 本机 |
| 3 | 等 5~8 分钟 | GitHub → Actions |
| 4 | 下 APK | Actions → 本次运行 → Artifacts |
| 5 | 装手机 | `tools\安装APK.bat`，或直接把 apk 传到手机点开 |
| 6 | 看日志 | 双击 `tools\看日志.bat` |

每次编译出**两个包**：

| 产物 | 大小 | 什么时候用 |
|---|---|---|
| `<名字>-release.apk` | ~20 MB | **日常装这个** |
| `<名字>-debug.apk` | ~40 MB | 要看完整崩溃栈时 |

- 只打 **arm64-v8a**（现在所有手机都是这个），不含 x86/x86_64 —— 加了只会把包撑大几十 MB
- 构建号用 GitHub 运行序号，**单调递增**，覆盖安装不用先卸载
- 签名证书缓存在 Actions 里，同一份证书，所以签名也不变

---

## 四、看日志

1. 手机和电脑连**同一个 WiFi**。
2. 打开 App（首页本来就是空白，别慌，右上角有「⋮」）。
3. 电脑双击 **`tools\看日志.bat`** → 自动发现 → 出现「发现设备」就是通了。
4. 广播被拦时：

```bash
python tools\logview.py --scan          # 扫整个网段找手机
python tools\logview.py 192.168.1.23    # 直接指名
```

日志落在 `tools\logs\latest.log`，每 5 分钟切一个文件，只留最近 6 个（约 30 分钟）。

---

## 五、长按定位（重点，改界面不再靠嘴描述）

| 动作 | 结果 |
|---|---|
| 按住任意控件 **3 秒** | 它的文字进剪贴板（系统复制） |
| 按住控件 **5 秒** | 控件类型、文字、尺寸、父级链进日志**并复制到剪贴板** |

5 秒复制出来的长这样：

```
════════ 长按定位（5 秒）════════
时间: 12:40:31.123
坐标: (215, 780)
控件: FilledButton
文字: 「开始全部校准」
尺寸: 320.0×48.0   左上角: (20,756)
链条: FilledButton「开始全部校准」 ← Padding ← Column ← Card ← ListView ← ...
搜法: 在 lib/ 里搜「开始全部校准」即可定位到源码
```

直接粘给 AI，它按「文字 + 控件链」去 `lib/` 里搜，不用再猜"左上角那个蓝按钮下面第二行"。

原理：Flutter 的每个 RenderObject 在 debug 下都记着自己是哪个 Element 创建的，
在按下的坐标上做一次命中测试就能反查整条控件链（官方 Inspector 也是这么干的，
只是我们做成了"长按触发"，不用开 DevTools、不用连电脑）。

---

## 六、换名字 / 换图标（每个新项目都要做）

```bash
python tools/set_app.py --name "扫码校准" --line1 扫码 --line2 校准 --bg "#0F9D58"
python tools/set_app.py --bump            # 版本号 +0.1
python tools/set_app.py --show            # 看当前配置
```

或者双击 `tools\改APP名字图标.bat`，一路回车式输入。

改的是 `app_identity.json`（唯一事实来源），云端编译时：
读名字 → 改 manifest → 用 `make_icon.py` 画出全套尺寸图标（含 Android 8+ 自适应图标）→ 编译。

**想换包名**（两个 App 同时装一台手机）：

```bash
python tools/set_app.py --name "电池校准" --package battery_cal --org com.lhk
```

---

## 七、写代码怎么打日志

```dart
import 'debug/log_bus.dart';

L.i('NET', '连上 192.168.1.9:47800');
L.w('NET', '第 3 次重连');
L.e('AUDIO', '解码失败', e, stack);
```

`tag` 用 3~6 个大写字母：`BOOT` 启动 / `NET` 网络 / `UI` 界面 / `AUDIO` 音频 / `DATA` 数据 / `TEST` 测试 / `LOC` 定位

**别用 `print`**：只进系统控制台，不插线看不到。

---

## 八、分支约定

```
main            基座 —— 保持干净，只放通用能力
项目/xxx         从 main 拉出来做具体项目
归档/扫码App     main 改造前的旧版本，留证用，别删
```

```bash
git checkout main && git pull
git checkout -b 项目/新项目名
```

---

## 九、常见问题

| 现象 | 先去查 |
|---|---|
| 双击 `看日志.bat` 秒退 | 电脑没装 Python 3，或没勾 Add to PATH |
| 一直「等待手机广播」 | 不是同一 WiFi / 路由器开了 AP 隔离 / 防火墙拦了 Python → 用 `--scan` |
| 首页/调试页显示「未联网」 | 手机没连 WiFi；只开 4G 不行 |
| 端口绑定失败 | 47820~47830 全被占满了（很少见），日志页会写明用了哪个 |
| 没收到日志但物理上连着 | App 被系统杀后台 → 允许「后台运行/自启动」 |
| 报 `'ho' 不是内部或外部命令` | bat 被存成 UTF-8 了，必须 ANSI/GBK + CRLF，见手册 §9 |
| 装 APK 提示「签名不一致」 | 换了签名证书 → 卸载旧的一次，之后就不会了 |

详细排查、adb 与无线调试、AI 怎么取日志，看：
**[docs/调试手册.md](docs/调试手册.md)** · **[docs/AI-读日志.md](docs/AI-读日志.md)**
