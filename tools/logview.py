#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""logview.py —— 电脑端收手机日志。不需要 adb，不需要数据线。

它做两件事：
  1. 监听 UDP 47821，等手机 App 广播「我在 192.168.x.x:47820」；
  2. 连上手机的 TCP 47820，把日志实时打印到黑窗口，同时落盘。

用法：
    python tools/logview.py                 # 自动发现
    python tools/logview.py 192.168.1.23    # 直连（自动发现不通时用）
    python tools/logview.py --out D:\\log    # 换个保存目录

日志文件：tools/日志/ 下，每 5 分钟一个，只保留最近 6 个（约 30 分钟）。
Ctrl+C 退出。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import socket
import sys
import time

BEACON_PORT = 47821
DEFAULT_PORT = 47820
MAGIC = "LHKLOG1"

LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) ([DIWE])/(\S+) (.*)$")


# ──────────────────────────── 颜色 ────────────────────────────

def _enable_ansi() -> bool:
    if os.name != "nt":
        return True
    try:
        import ctypes

        k = ctypes.windll.kernel32
        handle = k.GetStdHandle(-11)
        mode = ctypes.c_uint32()
        if not k.GetConsoleMode(handle, ctypes.byref(mode)):
            return False
        k.SetConsoleMode(handle, mode.value | 0x0004)
        return True
    except Exception:
        return False


ANSI = _enable_ansi() and getattr(sys.stdout, "isatty", lambda: False)()


def c(code: str, s: str) -> str:
    return f"\033[{code}m{s}\033[0m" if ANSI else s


def dim(s: str) -> str:
    return c("90", s)


def red(s: str) -> str:
    return c("91", s)


def yellow(s: str) -> str:
    return c("93", s)


def cyan(s: str) -> str:
    return c("96", s)


def green(s: str) -> str:
    return c("92", s)


def bold(s: str) -> str:
    return c("1", s)


def say(*parts: object) -> None:
    print(*parts, flush=True)


# ──────────────────────────── 落盘 ────────────────────────────

class Writer:
    """按时间滚动写文件，只保留最近 keep 个（默认 6 × 5 分钟 ≈ 30 分钟）。"""

    def __init__(self, folder: str, minutes: int = 5, keep: int = 6) -> None:
        self.folder = folder
        self.minutes = minutes
        self.keep = keep
        self._fh = None
        self._opened_at = 0.0
        try:
            os.makedirs(folder, exist_ok=True)
        except OSError as e:
            say(red(f"建不了日志目录 {folder}：{e}"))

    def _prune(self) -> None:
        try:
            files = sorted(f for f in os.listdir(self.folder) if f.endswith(".log"))
        except OSError:
            return
        for name in files[: -self.keep]:
            try:
                os.remove(os.path.join(self.folder, name))
            except OSError:
                pass

    def _open(self) -> None:
        self.close()
        name = time.strftime("%Y%m%d-%H%M%S.log")
        try:
            self._fh = open(os.path.join(self.folder, name), "a", encoding="utf-8")
            self._opened_at = time.time()
            self._prune()
        except OSError as e:
            say(red(f"写不了日志文件：{e}"))
            self._fh = None

    def write(self, line: str) -> None:
        if self._fh is None or time.time() - self._opened_at > self.minutes * 60:
            self._open()
        if self._fh is None:
            return
        try:
            self._fh.write(line + "\n")
            self._fh.flush()
        except OSError:
            self._fh = None

    def close(self) -> None:
        if self._fh is not None:
            try:
                self._fh.close()
            finally:
                self._fh = None


# ──────────────────────────── 收日志 ────────────────────────────

def on_line(line: str, writer: Writer) -> None:
    if not line:
        return

    if line.startswith("#HELLO "):
        try:
            info = json.loads(line[7:])
        except Exception:
            info = {}
        say()
        say(bold(f"═══ {info.get('name', '设备')} ═══"))
        say(f"  App    {info.get('app')} v{info.get('ver')} 构建 {info.get('build')}")
        say(f"  分支   {info.get('branch')}    模式 {info.get('mode')}")
        say(f"  设备   {info.get('dev')}    {info.get('ip')}:{info.get('port')}")
        say(dim("─" * 66))
        return

    if line.startswith("#HIST "):
        say(dim(f"（先补发最近 {line[6:].strip()} 行历史）"))
        return

    if line.startswith("#PONG"):
        return

    m = LINE_RE.match(line)
    if m:
        ts, lv, tag, msg = m.groups()
        paint = {"D": dim, "I": (lambda s: s), "W": yellow, "E": red}.get(
            lv, lambda s: s
        )
        say(f"{dim(ts)} {paint(lv)}/{cyan(tag.ljust(5))} {paint(msg)}")
    else:
        say(line)

    writer.write(line)


def stream(ip: str, port: int, writer: Writer) -> None:
    say(green(f"→ 连接 {ip}:{port} …"))
    sock = socket.create_connection((ip, port), timeout=8)
    sock.settimeout(None)
    say(green("✔ 已连接") + dim("（历史日志马上到，之后实时）"))

    buf = b""
    try:
        while True:
            chunk = sock.recv(65536)
            if not chunk:
                say(yellow("✖ 手机端断开（App 被杀 / 切后台 / 重启）"))
                return
            buf += chunk
            while b"\n" in buf:
                raw, buf = buf.split(b"\n", 1)
                on_line(raw.decode("utf-8", "replace").rstrip("\r"), writer)
    finally:
        try:
            sock.close()
        except OSError:
            pass


def wait_device(udp: socket.socket) -> tuple[str, int] | None:
    say(dim("等待手机广播…（打开 App，并确认和电脑在同一个 WiFi）"))
    last_tip = time.time()
    while True:
        try:
            data, addr = udp.recvfrom(4096)
        except socket.timeout:
            if time.time() - last_tip > 20:
                last_tip = time.time()
                say(
                    dim(
                        "… 还没收到广播。检查：① 同一 WiFi  ② 关掉路由器『AP 隔离』"
                        "  ③ 电脑防火墙放行 Python  ④ 或者直接指定 IP"
                    )
                )
            continue
        except KeyboardInterrupt:
            raise

        try:
            info = json.loads(data.decode("utf-8", "replace"))
        except Exception:
            continue
        if info.get("magic") != MAGIC:
            continue

        ip = str(info.get("ip") or addr[0])
        port = int(info.get("port") or DEFAULT_PORT)
        say()
        say(
            green("✔ 发现设备"),
            bold(str(info.get("name", "?"))),
            dim(
                f"v{info.get('ver', '?')} 构建{info.get('build', '?')} "
                f"分支{info.get('branch', '?')}"
            ),
        )
        say("   " + dim(f"{ip}:{port}   设备名 {info.get('dev', '?')}"))
        return ip, port


# ──────────────────────────── 主流程 ────────────────────────────

def main() -> int:
    ap = argparse.ArgumentParser(
        description="收手机 App 通过局域网推过来的日志（不需要 adb）"
    )
    ap.add_argument("ip", nargs="?", default=None, help="手机 IP，不填则自动发现")
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--beacon-port", type=int, default=BEACON_PORT)
    ap.add_argument("--out", default=None, help="日志保存目录")
    args = ap.parse_args()

    here = os.path.dirname(os.path.abspath(__file__))
    out_dir = args.out or os.path.join(here, "日志")
    writer = Writer(out_dir)

    say(bold("手机日志接收器"), dim(f"保存到 {out_dir}"))
    say(dim("Ctrl+C 退出"))

    udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        udp.bind(("0.0.0.0", args.beacon_port))
    except OSError as e:
        say(red(f"UDP {args.beacon_port} 绑定失败：{e}（是不是已经开了一个接收器？）"))
        return 1
    udp.settimeout(1.0)

    target = args.ip
    port = args.port
    try:
        while True:
            if target is None:
                found = wait_device(udp)
                if not found:
                    continue
                target, port = found

            try:
                stream(target, port, writer)
            except (OSError, socket.timeout) as e:
                say(red(f"连不上 {target}:{port} → {e}"))

            if args.ip:
                say(dim("3 秒后重试这个 IP…"))
                time.sleep(3)
            else:
                target = None
                say(dim("回到等待广播…"))
    except KeyboardInterrupt:
        say()
        say(dim("已退出"))
    finally:
        writer.close()
        udp.close()

    return 0


if __name__ == "__main__":
    sys.exit(main())
