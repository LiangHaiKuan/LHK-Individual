#!/usr/bin/env python3
"""把 tools/ 下的 .bat/.cmd 统一成「中文能正常显示、绝不闪退」的样子。

为什么是 GBK，而不是 UTF-8（这是实测定论，别再改回去）
-----------------------------------------------------
中文 Windows 的 cmd.exe 在**加载整个批处理文件**时就按当前代码页
（默认 936 / GBK）解码了所有字节。文件里写的 `chcp 65001` 要到执行
那一行才生效，此时整个文件早就按 GBK 解码完了 —— 所以：

| 文件编码 | 文件里有 chcp 65001 | echo 中文 | 结果 |
|---|---|---|---|
| GBK   | 没有（代码页 936） | 正常 | ✅ 正确方案 |
| GBK   | 有                | 乱码 | ✘ 文件是 GBK，控制台却按 UTF-8 解 |
| UTF-8 | 有                | 部分正常部分错位 | ✘ 长短不一的字会把字节切断 |
| UTF-8 | 没有              | 错位、报 "'ho' 不是内部命令" | ✘ 最典型的闪退 |

**所以：文件存 GBK(ANSI)，代码页保持 936，不要往 bat 里塞 chcp 65001。**

至于 Python 输出 emoji 变方框，那是在 Python 进程里解决的（见
logview.py 的 _fix_console_encoding），跟 bat 的编码无关。

用法
----
    python tools/_fix_bat.py            # 修全部
    python tools/_fix_bat.py --check    # 只检查（CI 里用，不合格就报错）
"""
from __future__ import annotations

import glob
import io
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

# GBK 编不进去的字符，统一换成安全写法
REPLACEMENTS = {
    "\u2192": "->",      # →
    "\u2190": "<-",      # ←
    "\u2605": "*",       # ★
    "\u2606": "*",       # ☆
    "\u2714": "v",       # ✔
    "\u2716": "x",       # ✖
    "\u2705": "[OK]",    # ✅
    "\u274c": "[X]",     # ❌
    "\u2026": "...",     # …
    "\ufe0f": "",        # 变体选择符
}


def analyze(path: str) -> dict:
    raw = open(path, "rb").read()
    text = None
    enc = None
    try:
        text = raw.decode("gbk")
        enc = "gbk"
    except UnicodeDecodeError:
        text = raw.decode("utf-8-sig", errors="replace")
        enc = "utf-8"

    return {
        "raw": raw,
        "text": text,
        "encoding": enc,
        "bom": raw[:3] == b"\xef\xbb\xbf",
        "crlf_only": raw.count(b"\r\n") == raw.count(b"\n"),
        "has_bad_chcp": bool(re.search(r"^\s*chcp\s+65001", text, re.M | re.I)),
        "has_paren_if": bool(re.search(r"^\s*if\s*[\(\s].*\)\s*$", text, re.M | re.I)),
    }


def fix_one(path: str, check_only: bool = False) -> tuple[bool, str]:
    info = analyze(path)
    text = info["text"]

    # 1) 替换 GBK 编不了的字符
    for k, v in REPLACEMENTS.items():
        text = text.replace(k, v)

    # 2) 去掉 chcp 65001（它和 GBK 文件是冲突的）
    text = re.sub(r"^[ \t]*chcp\s+65001[^\n]*\n", "", text, flags=re.M | re.I)

    # 3) 统一换行
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if not text.endswith("\n"):
        text += "\n"

    try:
        out = text.replace("\n", "\r\n").encode("gbk")
    except UnicodeEncodeError as e:
        bad = text[e.start:e.end]
        return False, "有 GBK 编不了的字符 %r（位置 %d），请手改" % (bad, e.start)

    problems = []
    if info["bom"]:
        problems.append("有 BOM")
    if info["encoding"] != "gbk":
        problems.append("不是 GBK")
    if not info["crlf_only"]:
        problems.append("有裸 LF（会闪退）")
    if info["has_bad_chcp"]:
        problems.append("含 chcp 65001（会和 GBK 文件打架，导致乱码）")
    if info["has_paren_if"]:
        problems.append("用了 if(...) 括号块（出错难查，建议改 goto 标签）")

    if check_only:
        if problems:
            return False, "；".join(problems)
        return True, "OK"

    if info["raw"] == out:
        if info["has_paren_if"]:
            return True, "编码已合格（提示：有 if(...) 括号块，建议改 goto）"
        return True, "已是 GBK + CRLF，无需改动"

    with open(path, "wb") as f:
        f.write(out)

    note = "已重写为 GBK + CRLF"
    if info["encoding"] != "gbk":
        note += "（原编码 %s）" % info["encoding"]
    if info["has_bad_chcp"]:
        note += "，已移除 chcp 65001"
    return True, note


def main() -> int:
    check_only = "--check" in sys.argv
    files = sorted(
        glob.glob(os.path.join(HERE, "*.bat")) + glob.glob(os.path.join(HERE, "*.cmd"))
    )
    if not files:
        print("没找到 bat/cmd 文件")
        return 0

    bad = 0
    for p in files:
        ok, msg = fix_one(p, check_only=check_only)
        print(("  OK   " if ok else "  FAIL ") + os.path.basename(p).ljust(22) + msg)
        if not ok:
            bad += 1

    print()
    if bad:
        print("有 %d 个文件不合格，见上面的原因。" % bad)
        return 1
    print("全部合格：GBK(ANSI) + CRLF，中文 Windows 的 cmd 能正常显示中文。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
