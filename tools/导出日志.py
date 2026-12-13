#!/usr/bin/env python3
"""把日志导出成一份「AI 友好」的文件，直接拖给 AI 就行。

为什么要这个
-----------
以前流程是：出问题 → AI 自己去 tools/logs/ 捞 latest.log → 里面几千行
→ 自己找关键部分。中间浪费很多来回。

现在做成一份**自包含的报告**：
  · 开头一段概况（App 版本、设备、什么时候、多少行、有没有错误）
  · 错误和崩溃单独摘出来放前面（AI 先看这些）
  · 最后附上完整日志（折叠在后面，需要细节时看）

用法
----
    python tools/导出日志.py              # 导出最新那份
    python tools/导出日志.py --errors-only # 只要错误部分
    python tools/导出日志.py <日志文件>     # 指定某个会话文件

产物
----
    tools/logs/export/日志报告-20261213-1908.md

直接把这个 .md 拖进对话窗口给我就行。
"""
from __future__ import annotations

import glob
import io
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402

LOG_DIR = C.cfg("log_dir") or C.LOGS
EXPORT_DIR = os.path.join(LOG_DIR, "export")

LINE_RE = re.compile(r"^(\d{2}:\d{2}:\d{2}\.\d{3}) ([VDIWEF])/(\S+) ?(.*)$")

LEVEL_NAME = {
    "V": "verbose", "D": "debug", "I": "info",
    "W": "warn", "E": "error", "F": "fatal",
}


def newest_log() -> str | None:
    """最新的会话日志（不看 latest.log，因为它可能是空的）。"""
    files = []
    for p in glob.glob(os.path.join(LOG_DIR, "*.log")):
        if os.path.basename(p) == "latest.log":
            continue
        files.append(p)
    if not files:
        latest = os.path.join(LOG_DIR, "latest.log")
        return latest if os.path.isfile(latest) else None
    files.sort(key=lambda p: os.path.getmtime(p), reverse=True)
    return files[0]


def read_meta() -> dict:
    """读 latest.meta.json，拿到设备名/App 版本这些。

    注意结构是嵌套的：{"captured_at":..., "device": {...}, "endpoint": ...}
    所以设备信息要取 meta["device"]，不是 meta 本身。
    """
    import json
    p = os.path.join(LOG_DIR, "latest.meta.json")
    if not os.path.isfile(p):
        return {}
    try:
        with io.open(p, encoding="utf-8") as f:
            raw = json.load(f)
    except Exception:
        return {}

    dev = raw.get("device")
    if not isinstance(dev, dict):
        dev = {}
    return {
        "captured_at": raw.get("captured_at", ""),
        "endpoint": raw.get("endpoint", ""),
        "app_name": dev.get("name", ""),
        "app_ver": dev.get("ver", ""),
        "app_build": dev.get("build", ""),
        "branch": dev.get("branch", ""),
        "mode": dev.get("mode", ""),
        "dev": dev.get("dev", ""),
        "ip": dev.get("ip", ""),
    }


def classify(lines: list[str]) -> dict:
    """把日志按级别分类。"""
    counts = {"V": 0, "D": 0, "I": 0, "W": 0, "E": 0, "F": 0, "OTHER": 0}
    problems = []       # W/E/F 和崩溃
    crashes = []        # F / CRASH 相关

    for i, line in enumerate(lines):
        m = LINE_RE.match(line)
        if m:
            lv = m.group(2)
            counts[lv] = counts.get(lv, 0) + 1
            if lv in "WEF":
                problems.append((i, line))
            if lv == "F" or "CRASH" in line or "Exception" in line:
                crashes.append((i, line))
        else:
            counts["OTHER"] += 1
            if "CRASH" in line or "Exception" in line or "Fatal" in line:
                crashes.append((i, line))
                problems.append((i, line))

    return {"counts": counts, "problems": problems, "crashes": crashes}


def build_report(log_path: str, errors_only: bool = False) -> str:
    """生成 markdown 报告。"""
    try:
        with io.open(log_path, encoding="utf-8", errors="replace") as f:
            raw = f.read()
    except Exception as e:
        return "# 读取失败\n\n%s" % e

    lines = raw.splitlines()
    meta = read_meta()
    info = classify(lines)

    app = C.load_identity()
    ver, build = C.read_version()
    counts = info["counts"]

    out = io.StringIO()
    w = out.write

    # ───── 头 ─────
    w("# 调试日志报告\n\n")
    w("> 由 `tools/导出日志.py` 生成。直接把这个文件拖给 AI 即可。\n\n")

    w("## 概况\n\n")
    w("| 项 | 值 |\n|---|---|\n")
    w("| App | %s |\n" % app.get("name", "?"))
    w("| 包名 | %s.%s |\n" % (app.get("org", "?"), app.get("package", "?")))
    w("| 版本 | %s+%s |\n" % (ver, build))
    w("| 导出时间 | %s |\n" % time.strftime("%Y-%m-%d %H:%M:%S"))
    w("| 日志文件 | `%s` |\n" % os.path.basename(log_path))
    w("| 日志时间 | %s |\n" % time.strftime(
        "%Y-%m-%d %H:%M",
        time.localtime(os.path.getmtime(log_path))))
    w("| 总行数 | %d |\n" % len(lines))
    w("| 设备 | %s |\n" % (meta.get("dev") or "未知"))
    w("| 手机 IP | %s |\n" % (meta.get("endpoint") or meta.get("ip") or "未知"))
    w("| 编译分支 | %s |\n" % (meta.get("branch") or "未知"))
    w("| 打包模式 | %s |\n" % (meta.get("mode") or "未知"))
    w("\n")

    # ───── 级别分布 ─────
    w("## 日志级别分布\n\n")
    w("| 级别 | 条数 | 说明 |\n|---|---|---|\n")
    desc = {
        "V": "verbose 逐帧逐字节",
        "D": "debug 内部状态",
        "I": "info 正常流程",
        "W": "warn 还能跑但可能有问题",
        "E": "error 这一步失败了",
        "F": "fatal 整个 App 挂了",
        "OTHER": "非标准格式的行（多行堆栈等）",
    }
    for k in ("F", "E", "W", "I", "D", "V", "OTHER"):
        if counts.get(k):
            w("| %s | %d | %s |\n" % (k, counts[k], desc[k]))
    w("\n")

    # ───── 错误摘要（最重要的放前面）─────
    has_problem = bool(info["crashes"] or info["problems"])
    if has_problem:
        w("## ⚠ 问题和崩溃（AI 先看这段）\n\n")

        if info["crashes"]:
            w("### 崩溃 / 致命错误\n\n")
            w("```\n")

            # 崩溃上下文前后各 3 行，但相邻的崩溃会重叠，
            # 所以按"行号区间合并"再输出，避免同一段堆栈重复好几遍。
            spans = []
            for i, _line in info["crashes"][:40]:
                lo = max(0, i - 3)
                hi = min(len(lines), i + 4)
                if spans and lo <= spans[-1][1]:
                    spans[-1] = (spans[-1][0], max(spans[-1][1], hi))
                else:
                    spans.append((lo, hi))

            for lo, hi in spans[:12]:      # 最多 12 段，够看了
                w("… 第 %d-%d 行 …\n" % (lo + 1, hi))
                for j in range(lo, hi):
                    w(lines[j] + "\n")
                w("\n")

            if len(spans) > 12:
                w("（还有 %d 段，见下面完整日志）\n" % (len(spans) - 12))
            w("```\n\n")

        # 用行号集合去重，不能靠内容比较（两行内容可能完全相同）
        crash_ids = {i for i, _ in info["crashes"]}
        others = [p for p in info["problems"] if p[0] not in crash_ids]
        if others:
            w("### 警告和错误\n\n")
            w("```\n")
            for _i, line in others[:60]:
                w(line + "\n")
            if len(others) > 60:
                w("（还有 %d 条，见下面完整日志）\n" % (len(others) - 60))
            w("```\n\n")
    else:
        w("## ✓ 没有发现错误或崩溃\n\n")
        w("日志里没有 W/E/F 级别的记录。如果仍有异常表现，")
        w("建议打开「点击日志」复现一次再导出。\n\n")

    # ───── 点击路径（还原操作轨迹）─────
    clicks = [l for l in lines if "CLICK" in l]
    if clicks:
        w("## 用户操作轨迹（T/CLICK）\n\n")
        w("这是用户点过的每一步，按时间顺序。\n\n")
        w("```\n")
        for line in clicks[-60:]:
            w(line + "\n")
        if len(clicks) > 60:
            w("（只显示最后 60 次点击，共 %d 次）\n" % len(clicks))
        w("```\n\n")

    # ───── 完整日志 ─────
    if not errors_only:
        w("## 完整日志\n\n")
        w("<details>\n<summary>点开看全部 %d 行</summary>\n\n" % len(lines))
        w("```\n")
        for line in lines:
            w(line + "\n")
        w("```\n\n</details>\n\n")

    w("---\n\n")
    w("**给 AI 的提示**：这份报告是自动生成的。概况表说明环境，")
    w("「问题和崩溃」是最需要注意的，「用户操作轨迹」能还原用户点了什么。\n")

    return out.getvalue()


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("-")]
    errors_only = "--errors-only" in sys.argv

    if args:
        log_path = args[0]
        if not os.path.isfile(log_path):
            C.err("找不到这个日志文件：%s" % log_path)
            return 1
    else:
        log_path = newest_log()
        if not log_path:
            C.err("还没收到过日志。先运行「看日志.py」收一份。")
            C.info("目录：%s" % LOG_DIR)
            return 1

    C.title("导出日志报告")
    C.info("来源：%s" % log_path)

    report = build_report(log_path, errors_only=errors_only)

    os.makedirs(EXPORT_DIR, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    out_path = os.path.join(EXPORT_DIR, "日志报告-%s.md" % stamp)

    with io.open(out_path, "w", encoding="utf-8", newline="") as f:
        f.write(report)

    size_kb = os.path.getsize(out_path) / 1024
    lines = report.count("\n")

    print()
    C.ok("已生成：%s" % out_path)
    C.info("大小：%.1f KB　%d 行" % (size_kb, lines))

    # 统计一下有没有问题，给个直观提示
    try:
        with io.open(log_path, encoding="utf-8", errors="replace") as f:
            content = f.read().splitlines()
        info = classify(content)
        err = info["counts"].get("E", 0) + info["counts"].get("F", 0)
        warn = info["counts"].get("W", 0)
        print()
        if err or info["crashes"]:
            C.warn("里面有 %d 条错误、%d 条警告、%d 处崩溃" % (
                err, warn, len(info["crashes"])))
            C.info("这些问题已摘到报告最前面。")
        else:
            C.ok("没发现错误，日志看起来是正常的。")
    except Exception:
        pass

    print()
    C.info("怎么用：把这个 .md 文件直接拖进对话窗口给我就行。")
    C.info("（或者右键打开，全选复制粘过来）")

    if C.confirm("现在打开这个文件看看？", default_no=False):
        try:
            os.startfile(out_path)  # type: ignore[attr-defined]
        except Exception:
            C.info("打开失败，手动双击：%s" % out_path)

    return 0


if __name__ == "__main__":
    code = 1
    try:
        code = main()
    except Exception as e:
        C.err("出错了：%s" % e)
        import traceback
        traceback.print_exc()
    _console.pause()
    sys.exit(code)
