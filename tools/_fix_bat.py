#!/usr/bin/env python3
r"""检查/修正本工程所有脚本文件的编码。

规则（详见 README 第五节第 0 条）
--------------------------------
| 文件 | 编码 | 换行 | 为什么 |
|---|---|---|---|
| .bat / .cmd | **纯 ASCII** | CRLF | cmd 按字节偏移解析批处理，中文会让命令错位 |
| .ps1        | **UTF-8 带 BOM** | CRLF | PowerShell 5.1 没 BOM 会按 GBK 读，中文乱码 |
| .py         | UTF-8 | LF | 自己内部纠正输出编码 |

用法
----
    python tools/_fix_bat.py            # 自动修正
    python tools/_fix_bat.py --check    # 只检查，不合格时退出码 1（可进 CI）
"""
from __future__ import annotations

import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

# bat 的 echo 行里这些符号会被 cmd 当特殊字符，可能"凭空造文件"
# （`echo → xxx` 里的 → 等同 >，会把文字写进名为 xxx 的文件）
RISKY_IN_ECHO = ["\u2192", "\u2190", "\u2191", "\u2193", "|"]


def analyze_bat(path: str) -> dict:
    raw = open(path, "rb").read()
    return {
        "raw": raw,
        "ascii_ok": not any(b > 127 for b in raw),
        "bare_lf": raw.count(b"\n") - raw.count(b"\r\n"),
    }


def fix_bat(path: str, check_only: bool) -> tuple[bool, str]:
    info = analyze_bat(path)
    problems = []
    if not info["ascii_ok"]:
        problems.append("含非 ASCII 字符")
    if info["bare_lf"]:
        problems.append("有裸 LF")

    if not problems:
        return True, "OK"

    if check_only:
        return False, "；".join(problems) + "（中文请移到 lhk.ps1）"

    text = info["raw"].decode("ascii", errors="replace")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if not text.endswith("\n"):
        text += "\n"
    out = text.replace("\n", "\r\n").encode("ascii", errors="ignore")
    with open(path, "wb") as f:
        f.write(out)

    bad_lines = [
        (i + 1, ln)
        for i, ln in enumerate(info["raw"].decode("utf-8", "replace").split("\n"))
        if any(ord(ch) > 127 for ch in ln)
    ]
    msg = "已转 ASCII + CRLF"
    if bad_lines:
        msg += "；但以下行含中文，需人工搬到 lhk.ps1："
        for n, ln in bad_lines[:5]:
            msg += "\n        第 %d 行: %s" % (n, ln.strip()[:60])
    return True, msg


def analyze_ps1(path: str) -> dict:
    raw = open(path, "rb").read()
    return {
        "raw": raw,
        "has_bom": raw[:3] == b"\xef\xbb\xbf",
        "bare_lf": raw.count(b"\n") - raw.count(b"\r\n"),
    }


def fix_ps1(path: str, check_only: bool) -> tuple[bool, str]:
    info = analyze_ps1(path)
    problems = []
    if not info["has_bom"]:
        problems.append("缺 UTF-8 BOM（PowerShell 5.1 会按 GBK 读，中文乱码）")
    if info["bare_lf"]:
        problems.append("有裸 LF")

    if not problems:
        return True, "OK"

    if check_only:
        return False, "；".join(problems)

    body = info["raw"]
    if body[:3] == b"\xef\xbb\xbf":
        body = body[3:]
    text = body.decode("utf-8", errors="replace")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if not text.endswith("\n"):
        text += "\n"
    out = b"\xef\xbb\xbf" + text.replace("\n", "\r\n").encode("utf-8")
    with open(path, "wb") as f:
        f.write(out)
    return True, "已补 BOM + CRLF"


def scan_risky(path: str) -> list[str]:
    """找出 bat 里 echo 行可能被 cmd 误解析的符号。"""
    raw = open(path, "rb").read()
    text = raw.decode("ascii", errors="replace")
    hits = []
    for i, ln in enumerate(text.split("\n"), 1):
        low = ln.strip().lower()
        if not low.startswith("echo"):
            continue
        for ch in RISKY_IN_ECHO:
            if ch in ln:
                hits.append("第 %d 行含 %r: %s" % (i, ch, ln.strip()[:60]))
                break
    return hits


def main() -> int:
    check_only = "--check" in sys.argv
    bad = 0

    print("-- .bat / .cmd  (should be pure ASCII + CRLF) --")
    bats = sorted(
        glob.glob(os.path.join(HERE, "*.bat")) + glob.glob(os.path.join(HERE, "*.cmd"))
    )
    for p in bats:
        ok, msg = fix_bat(p, check_only)
        print(("  OK   " if ok else "  FAIL ") + os.path.basename(p).ljust(22) + msg)
        if not ok:
            bad += 1

    print()
    print("-- .ps1  (should be UTF-8 with BOM + CRLF) --")
    ps1s = sorted(glob.glob(os.path.join(HERE, "*.ps1")))
    for p in ps1s:
        ok, msg = fix_ps1(p, check_only)
        print(("  OK   " if ok else "  FAIL ") + os.path.basename(p).ljust(22) + msg)
        if not ok:
            bad += 1

    risky = []
    for p in bats:
        risky += [(os.path.basename(p), h) for h in scan_risky(p)]
    if risky:
        print()
        print("-- warning: risky characters in echo lines --")
        for name, h in risky[:10]:
            print("  %s  %s" % (name.ljust(20), h))

    print()
    if bad:
        print("%d file(s) failed." % bad)
        return 1
    print("All good: bat is pure ASCII, ps1 has BOM, line endings are CRLF.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
