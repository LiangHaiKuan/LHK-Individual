#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""logview.py —— 电脑端收手机日志。不需要 adb，不需要数据线，不需要知道手机 IP。

它做两件事：
  1. 监听 UDP 47821，等手机 App 广播「我在 192.168.x.x:端口」；
  2. 连上手机的 TCP 端口（47820 起），把日志实时打印到黑窗口，同时落盘。

落盘位置（**给 AI 读的就是这两个**）：
    tools/logs/latest.log        最新一份，永远是这个路径
    tools/logs/latest.meta.json  这一份是哪个设备、哪个版本、哪台手机
    tools/logs/<时间>.log        按 5 分钟切，只留最近 6 个（约 30 分钟）

常用：
    python tools/logview.py                    # 自动发现，一直收（日常就这个）
    python tools/logview.py 192.168.1.23       # 广播被拦时直接指定 IP
    python tools/logview.py --scan             # 扫整个网段找手机
    python tools/logview.py --all              # 同时收多台手机
    python tools/logview.py --once 20          # 收 20 秒就退出（给 AI 一次性取日志）
    python tools/logview.py --list             # 看已经存了哪些日志

Ctrl+C 退出。
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import socket
import sys
import threading
import time

# ──────────────────────────── 控制台编码 ────────────────────────────
#
# 这块专治「中文/emoji 变问号、方框、满屏乱码」。踩过的坑全在这，别乱改。
#
# 真实原因（实测，不是猜的）
# -------------------------
# 中文 Windows 的 cmd 代码页是 936（GBK）。而 Python 的输出编码由三件事决定：
#   1. 控制台代码页（GetConsoleOutputCP）
#   2. 环境变量 PYTHONUTF8 / PYTHONIOENCODING   ← 元凶
#   3. 是否被重定向到文件/管道
#
# 你机器上有个全局 `PYTHONUTF8=1`，于是 Python 按 UTF-8 吐字节，
# cmd 却按 GBK 解释 → **满屏乱码，连中文都没有**。
# 而 bat 里 `set PYTHONUTF8=0` 只管那一个 bat 的子进程，
# 从别处（IDE、终端、别的脚本）跑就绕过去了 —— 所以必须修在 Python 里。
#
# 解决办法（强制定死，不看环境变量脸色）
# -------------------------------------
#   1. 先用 __stdout__（原始流）判断到底是控制台还是文件；
#   2. 是控制台：把代码页和 stdout 编码**同时**切成同一个值，两者必须一致，
#      否则一定乱码。默认切 UTF-8（65001），因为 emoji 只有它能表示；
#   3. 被重定向到文件：直接写 UTF-8，文件永远是对的；
#   4. 编不出来的字符降级成可读替代（[OK]/*），不吐方框。

_ENCODING_FIXED = False

# 控制台最终用哪种编码。True=UTF-8(65001)，False=跟随系统(GBK)
# 用 UTF-8 的理由：只有它能同时表示中文和 emoji，且现代 Windows 10/11 都支持。
_WANT_UTF8 = os.name == "nt"

# 编不出目标编码的字符 -> 可读替代。宁可难看一点，也不要一堆方框。
_SAFE_FALLBACK = {
    "\u2705": "[OK]",   # 勾
    "\u274c": "[X]",    # 叉
    "\u2714": "v",
    "\u2716": "x",
    "\u26a0": "!",
    "\u2605": "*",
    "\u2606": "*",
    "\u2026": "...",
    "\ufe0f": "",       # 变体选择符
    "\u270b": "",
    "\u2b50": "*",
    "\u2192": "->",
    "\u2190": "<-",
}


def _is_real_console() -> bool:
    """判断输出是不是真的接在控制台上（而不是被重定向到文件/管道）。"""
    try:
        stream = getattr(sys, "__stdout__", None) or sys.stdout
        return bool(stream.isatty())
    except Exception:
        return False


def _target_encoding() -> str:
    """决定最终该用哪种编码。"""
    if os.name != "nt":
        return "utf-8"
    if not _is_real_console():
        # 重定向到文件：一律 UTF-8。文件不需要迁就代码页。
        return "utf-8"
    if _WANT_UTF8:
        return "utf-8"
    # 不想要 UTF-8 时跟随系统代码页
    try:
        import ctypes

        cp = ctypes.windll.kernel32.GetConsoleOutputCP()
        if cp == 936:
            return "gbk"
        if cp:
            return "cp%d" % cp
    except Exception:
        pass
    return "utf-8"


def _fix_console_encoding() -> None:
    """把控制台代码页和 stdout 编码强制对齐，开启 ANSI 颜色。"""
    global _ENCODING_FIXED
    if _ENCODING_FIXED:
        return
    _ENCODING_FIXED = True

    target = _target_encoding()

    if os.name == "nt" and _is_real_console():
        try:
            import ctypes

            k = ctypes.windll.kernel32
            # ① 代码页：必须和下面的 encoding 一致，否则一定乱码
            if target == "utf-8":
                k.SetConsoleOutputCP(65001)
                k.SetConsoleCP(65001)
            # ② 打开 ANSI 颜色（Win10+ 需要显式开 VT 处理）
            handle = k.GetStdHandle(-11)
            mode = ctypes.c_uint32()
            if k.GetConsoleMode(handle, ctypes.byref(mode)):
                k.SetConsoleMode(handle, mode.value | 0x0004)
        except Exception:
            pass

    # ③ 覆盖掉环境变量 PYTHONUTF8 / PYTHONIOENCODING 造成的影响
    for s in (sys.stdout, sys.stderr):
        try:
            s.reconfigure(encoding=target, errors="replace")
        except Exception:
            pass


def _safe(text: str, encoding: str | None = None) -> str:
    """把目标编码编不了的字符换成可读替代，绝不吐方框。"""
    enc = encoding or _target_encoding()
    try:
        text.encode(enc)
        return text
    except (UnicodeEncodeError, LookupError):
        pass

    for k, v in _SAFE_FALLBACK.items():
        text = text.replace(k, v)

    out = []
    for ch in text:
        try:
            ch.encode(enc)
            out.append(ch)
        except (UnicodeEncodeError, LookupError):
            out.append("?")
    return "".join(out)


_fix_console_encoding()

BEACON_PORT = 47821
PORT_BASE = 47820
PORT_COUNT = 11
MAGIC = "LHKLOG1"

LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) ([DIWE])/(\S+) ?(.*)$")

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.join(HERE, "logs")


# ──────────────────────────── 颜色 ────────────────────────────
#
# ANSI 颜色（含 VT 模式的开关）已经在 _fix_console_encoding() 里一起处理了，
# 这里只留一个"要不要上色"的闸门。
# 判定：不是 TTY（被重定向到文件/管道）或显式 --no-color 时不上色，
# 免得写进文件里一堆 [36m 这类转义码。


_COLOR = sys.stdout.isatty()


def c(code: str, s: str) -> str:
    return f"\033[{code}m{s}\033[0m" if _COLOR else s


def dim(s):    return c("90", s)
def red(s):    return c("91", s)
def yellow(s): return c("93", s)
def cyan(s):   return c("96", s)
def green(s):  return c("92", s)
def bold(s):   return c("1", s)


def say(*parts) -> None:
    """打印一行。编不了的字符会被降级成可读形式，不会变成方框。"""
    print(*[_safe(p) for p in parts], flush=True)


# ──────────────────────────── 落盘 ────────────────────────────

class Writer:
    """一份 latest.log + 按时间滚动的会话文件。线程安全。"""

    def __init__(self, folder: str, minutes: int = 5, keep: int = 6,
                 quiet: bool = False) -> None:
        self.folder = os.path.abspath(folder)
        self.minutes = minutes
        self.keep = keep
        self.quiet = quiet
        self.lock = threading.Lock()
        self._fh = None
        self._latest = None
        self._opened_at = 0.0
        self.latest_path = os.path.join(self.folder, "latest.log")
        self.meta_path = os.path.join(self.folder, "latest.meta.json")
        try:
            os.makedirs(self.folder, exist_ok=True)
        except OSError as e:
            say(red(f"建不了日志目录 {self.folder}：{e}"))

    def _prune(self) -> None:
        try:
            files = sorted(glob.glob(os.path.join(self.folder, "*.log")))
        except OSError:
            return
        for path in files[: max(0, len(files) - self.keep)]:
            if os.path.basename(path) == "latest.log":
                continue
            try:
                os.remove(path)
            except OSError:
                pass

    def _open(self) -> None:
        self.close()
        try:
            # latest.log 每次启动清空重写，保证 AI 读到的就是本次
            self._latest = open(self.latest_path, "w", encoding="utf-8")
        except OSError as e:
            say(red(f"写不了 {self.latest_path}：{e}"))
            self._latest = None
        name = time.strftime("%Y%m%d-%H%M%S.log")
        try:
            self._fh = open(os.path.join(self.folder, name), "a", encoding="utf-8")
            self._opened_at = time.time()
            self._prune()
        except OSError as e:
            say(red(f"写不了会话日志：{e}"))
            self._fh = None

    def header(self, lines: list[str]) -> None:
        with self.lock:
            if self._latest is None:
                self._open()
            for h in lines:
                self._raw(h)

    def _raw(self, line: str) -> None:
        for fh in (self._latest, self._fh):
            if fh is None:
                continue
            try:
                fh.write(line + "\n")
                fh.flush()
            except OSError:
                pass

    def write(self, line: str) -> None:
        with self.lock:
            if self._fh is None or time.time() - self._opened_at > self.minutes * 60:
                self._open()
            self._raw(line)

    def meta(self, data: dict) -> None:
        try:
            with open(self.meta_path, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
        except OSError:
            pass

    def close(self) -> None:
        for attr in ("_fh", "_latest"):
            fh = getattr(self, attr)
            if fh is not None:
                try:
                    fh.close()
                finally:
                    setattr(self, attr, None)


# ──────────────────────────── 单台设备 ────────────────────────────

class Receiver:
    def __init__(self, args, writer: Writer) -> None:
        self.args = args
        self.writer = writer
        self.lock = threading.Lock()
        self.active: dict[tuple[str, int], str] = {}
        self.told: set[tuple[str, int]] = set()
        self.hist_shown = 0

    # ---------- 广播来的设备 ----------

    def on_beacon(self, info: dict, addr) -> None:
        ip = str(info.get("ip") or addr[0])
        port = int(info.get("port") or PORT_BASE)
        key = (ip, port)

        with self.lock:
            if key in self.active:
                return
            if not self.args.all and self.active:
                if key not in self.told:
                    self.told.add(key)
                    say(dim(f"（还发现一台 {ip}:{port}，想同时收多台加 --all）"))
                return
            self.active[key] = ""

        label = str(info.get("name") or ip)
        say()
        say(green("✔ 发现设备"), bold(label),
            dim(f"v{info.get('ver','?')} 构建{info.get('build','?')} 分支{info.get('branch','?')}"))
        say("   " + dim(f"{ip}:{port}   设备名 {info.get('dev','?')}"))
        threading.Thread(target=self.serve, args=(ip, port, info), daemon=True).start()

    # ---------- 连上去收 ----------

    def serve(self, ip: str, port: int, beacon: dict) -> None:
        key = (ip, port)
        label = str(beacon.get("name") or ip)
        try:
            say(green(f"→ 连接 {ip}:{port} …"))
            sock = socket.create_connection((ip, port), timeout=8)
            sock.settimeout(1.0)
            say(green("✔ 已连接") + dim("（先补发历史，然后实时）"))
        except OSError as e:
            say(red(f"连不上 {ip}:{port} → {e}"))
            with self.lock:
                self.active.pop(key, None)
            return

        buf = b""
        started = time.time()
        try:
            while True:
                if self.args.once and time.time() - started > self.args.once:
                    say(dim(f"（--once {self.args.once} 秒到，收工）"))
                    return
                try:
                    chunk = sock.recv(65536)
                except socket.timeout:
                    continue
                except OSError:
                    return
                if not chunk:
                    say(yellow("✖ 手机端断开（App 被杀 / 切后台 / 重启）"))
                    return
                buf += chunk
                while b"\n" in buf:
                    raw, buf = buf.split(b"\n", 1)
                    line = raw.decode("utf-8", "replace").rstrip("\r")
                    self.on_line(line, label, key, beacon)
        finally:
            try:
                sock.close()
            except OSError:
                pass
            with self.lock:
                self.active.pop(key, None)

    def on_line(self, line: str, label: str, key, beacon: dict) -> None:
        if not line:
            return

        if line.startswith("#HELLO "):
            try:
                info = json.loads(line[7:])
            except Exception:
                info = {}
            self.writer.header([
                f"# 设备 {info.get('name')} v{info.get('ver')} 构建{info.get('build')} "
                f"分支{info.get('branch')} 模式{info.get('mode')}",
                f"# 地址 {info.get('ip')}:{info.get('port')}  记录于 {time.strftime('%Y-%m-%d %H:%M:%S')}",
            ])
            self.writer.meta({
                "captured_at": time.strftime("%Y-%m-%d %H:%M:%S"),
                "device": info,
                "endpoint": f"{key[0]}:{key[1]}",
            })
            say(dim("─" * 66))
            return

        if line.startswith("#HIST "):
            n = line[6:].strip()
            try:
                self._hist_left = int(n)
            except ValueError:
                self._hist_left = 0
            if self.args.tail:
                say(dim(f"（历史 {n} 行，只显示最后 {self.args.tail} 行，文件里是全的）"))
            else:
                say(dim(f"（先补发最近 {n} 行历史）"))
            return

        if line.startswith("#PONG"):
            return

        self.writer.write(line)

        # 历史行按 --tail 截断（文件仍然写全）
        if self._hist_left > 0:
            self._hist_left -= 1
            if self.args.tail and self._hist_left >= self.args.tail:
                return

        if self.args.grep and not re.search(self.args.grep, line, re.I):
            return

        m = LINE_RE.match(line)
        if m:
            ts, lv, tag, msg = m.groups()
            paint = {"D": dim, "I": (lambda s: s), "W": yellow, "E": red}.get(
                lv, lambda s: s)
            prefix = f"{dim(label)} " if self.args.all else ""
            say(f"{prefix}{dim(ts)} {paint(lv)}/{cyan(tag.ljust(5))} {paint(msg)}")
        else:
            say(line)

    _hist_left = 0


# ──────────────────────────── 扫描网段 ────────────────────────────

def local_prefix() -> str | None:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        parts = ip.split(".")
        if len(parts) == 4:
            return ".".join(parts[:3])
    except OSError:
        pass
    return None


def scan(prefix: str, ports: list[int], timeout: float = 0.5) -> list[tuple[str, int]]:
    found: list[tuple[str, int]] = []
    lock = threading.Lock()
    done = threading.Event()

    def probe(host: int) -> None:
        if done.is_set():
            return
        ip = f"{prefix}.{host}"
        for p in ports:
            try:
                s = socket.create_connection((ip, p), timeout=timeout)
            except OSError:
                continue
            try:
                s.settimeout(2.0)
                data = s.recv(64)
            except OSError:
                data = b""
            finally:
                try:
                    s.close()
                except OSError:
                    pass
            if data.startswith(b"#HELLO"):
                with lock:
                    found.append((ip, p))
                    done.set()
                return

    say(dim(f"扫描 {prefix}.1~254 的端口 {ports[0]}…{ports[-1]}（约 10 秒）"))
    threads = [threading.Thread(target=probe, args=(h,), daemon=True)
               for h in range(1, 255)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=14)
    return found


# ──────────────────────────── 看已存的日志 ────────────────────────────

def list_logs(folder: str) -> None:
    files = sorted(glob.glob(os.path.join(folder, "*.log")))
    if not files:
        say(f"{folder} 里还没有日志。先双击「tools\\看日志.bat」收一份。")
        return
    say(bold(f"日志目录：{folder}"))
    for path in files:
        try:
            size = os.path.getsize(path)
            lines = 0
            first = last = ""
            with open(path, encoding="utf-8", errors="replace") as f:
                for line in f:
                    line = line.rstrip("\n")
                    if not line:
                        continue
                    lines += 1
                    if not first:
                        first = line
                    last = line
            say(f"  {os.path.basename(path):<26} {size/1024:7.1f} KB  {lines:6} 行")
            if first:
                say(dim(f"      首 {first[:70]}"))
            if last:
                say(dim(f"      末 {last[:70]}"))
        except OSError as e:
            say(red(f"  {path} 读不了：{e}"))
    say()
    say(dim("AI 直接读：tools/logs/latest.log"))


# ──────────────────────────── 主流程 ────────────────────────────

def main() -> int:
    global _COLOR

    ap = argparse.ArgumentParser(
        description="收手机 App 通过局域网推过来的日志（不需要 adb）")
    ap.add_argument("ip", nargs="?", default=None, help="手机 IP，不填则自动发现")
    ap.add_argument("--port", type=int, default=None,
                    help=f"手机日志端口（默认从 {PORT_BASE} 开始自动试）")
    ap.add_argument("--beacon-port", type=int, default=BEACON_PORT)
    ap.add_argument("--out", default=None, help="日志保存目录（默认 tools/logs）")
    ap.add_argument("--all", action="store_true", help="同时收多台设备")
    ap.add_argument("--once", type=float, default=0,
                    help="收多少秒后自动退出（给 AI 一次性取日志用）")
    ap.add_argument("--grep", default=None, help="只在屏幕上显示匹配这个正则的行")
    ap.add_argument("--tail", type=int, default=0, help="连上时只显示最近 N 行历史")
    ap.add_argument("--scan", action="store_true", help="扫本网段找手机（广播被拦时用）")
    ap.add_argument("--list", action="store_true", help="列出已保存的日志")
    ap.add_argument("--no-color", action="store_true")
    ap.add_argument("--minutes", type=int, default=5, help="会话文件切分分钟数")
    ap.add_argument("--keep", type=int, default=6, help="保留最近几个会话文件")
    ap.add_argument("--quiet", action="store_true", help="屏幕少说话")
    args = ap.parse_args()

    _COLOR = (not args.no_color) and getattr(sys.stdout, "isatty", lambda: False)()

    out_dir = args.out or DEFAULT_OUT

    if args.list:
        list_logs(out_dir)
        return 0

    writer = Writer(out_dir, minutes=args.minutes, keep=args.keep)
    writer.header([f"# 接收器启动 {time.strftime('%Y-%m-%d %H:%M:%S')}"])

    say(bold("手机日志接收器"), dim(f"保存到 {out_dir}"))
    say(dim("AI 直接读 tools/logs/latest.log    Ctrl+C 退出"))

    # 1) 直接指定 IP
    target = None
    if args.ip:
        port = args.port or PORT_BASE
        target = (args.ip, port)
        say(dim(f"直连 {args.ip}:{port}"))

    # 2) 扫网段
    elif args.scan:
        prefix = local_prefix()
        if not prefix:
            say(red("拿不到本机网段，改用 --ip 指定手机 IP"))
            return 1
        ports = [args.port] if args.port else list(range(PORT_BASE, PORT_BASE + PORT_COUNT))
        hits = scan(prefix, ports)
        if not hits:
            say(red("没扫到。检查：手机 App 开着吗？同一个 WiFi 吗？"))
            return 1
        target = hits[0]
        say(green(f"扫到 {target[0]}:{target[1]}"))

    receiver = Receiver(args, writer)
    stop_at = time.time() + args.once if args.once else None

    try:
        if target:
            info = {"name": target[0], "ip": target[0], "port": target[1]}
            with receiver.lock:
                receiver.active[target] = ""
            receiver.serve(target[0], target[1], info)
            return 0

        # 3) 自动发现（默认）
        udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            udp.bind(("0.0.0.0", args.beacon_port))
        except OSError as e:
            say(red(f"UDP {args.beacon_port} 绑定失败：{e}（是不是已经开了一个接收器？）"))
            return 1
        udp.settimeout(1.0)

        if not args.quiet:
            say(dim("等待手机广播…（打开 App，并确认和电脑在同一个 WiFi）"))
        last_tip = time.time()

        while True:
            if stop_at and time.time() > stop_at:
                say(dim(f"--once {args.once} 秒到，收工"))
                break
            try:
                data, addr = udp.recvfrom(4096)
            except socket.timeout:
                if not args.quiet and time.time() - last_tip > 20:
                    last_tip = time.time()
                    say(dim("… 还没收到广播。① 同一 WiFi ② 关掉路由器『AP 隔离』"
                            " ③ 放行防火墙 ④ 或者 --scan / 直接给 IP"))
                continue
            try:
                info = json.loads(data.decode("utf-8", "replace"))
            except Exception:
                continue
            if info.get("magic") != MAGIC:
                continue
            receiver.on_beacon(info, addr)
    except KeyboardInterrupt:
        say()
        say(dim("已退出"))
    finally:
        writer.close()

    return 0


if __name__ == "__main__":
    sys.exit(main())
