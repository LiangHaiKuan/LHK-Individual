#!/usr/bin/env python3
r"""检查 GitHub Actions 的 YAML 是否有常见缩进错误。

为什么要自己写
--------------
GitHub 报 "You have an error in your yaml syntax on line 133" 时，
本地没有 yaml 库，只能靠猜，很费时间。这个脚本用纯文本分析，
能提前抓到最常犯的三种错：

  1. run: | 或 run: > 块里，有行顶格（缩进 <= run 的缩进）
     —— heredoc 正文一顶格就把 YAML 块截断了，必报语法错
  2. 文件里出现 Tab（YAML 明确禁止 Tab 缩进）
  3. 同一层级下 - name: 的缩进不一致

用法
----
    python tools/_check_workflow.py            # 检查 .github/workflows/ 全部
    python tools/_check_workflow.py 某文件.yml  # 检查单个
"""
from __future__ import annotations

import glob
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WF_DIR = os.path.join(ROOT, ".github", "workflows")


def indent_of(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def check(path: str) -> list[str]:
    """返回问题列表，空表示没问题。"""
    problems: list[str] = []
    try:
        lines = io.open(path, encoding="utf-8").read().split("\n")
    except Exception as e:
        return ["读不了这个文件：%s" % e]

    # ── Tab 检查 ──
    for i, line in enumerate(lines, 1):
        if "\t" in line:
            problems.append("第 %d 行有 Tab（YAML 禁止用 Tab 缩进）" % i)

    # ── run 块内容缩进检查 ──
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r"^(\s*)run:\s*[|>]", line)
        if not m:
            i += 1
            continue

        run_indent = len(m.group(1))
        block_start = i + 1
        j = block_start
        block_lines: list[tuple[int, str]] = []

        while j < len(lines):
            cur = lines[j]
            if not cur.strip():
                block_lines.append((j + 1, cur))
                j += 1
                continue
            cur_indent = indent_of(cur)
            if cur_indent <= run_indent:
                break
            block_lines.append((j + 1, cur))
            j += 1

        # 块里第一个非空行的缩进就是"标准缩进"
        content = [(n, l) for n, l in block_lines if l.strip()]

        # ── 关键检查：块结束后紧跟着的行，如果缩进比 run 还小，
        #    但它看起来像中文正文（不是 YAML 键），说明是 heredoc 正文顶格了。
        #    这是最容易犯、GitHub 报错最难懂的一种。
        if content and j < len(lines):
            base = indent_of(content[0][1])
            nxt = lines[j]
            # 注释行是合法的 YAML 内容，不算"截断"
            if nxt.strip() and not nxt.lstrip().startswith("#"):
                nxt_indent = indent_of(nxt)
                looks_like_yaml = bool(re.match(
                    r"^\s*(-\s|\w[\w\-]*\s*:)",
                    nxt))
                if nxt_indent < base and not looks_like_yaml:
                    problems.append(
                        "第 %d 行：run 块（第 %d 行开始，块内基准缩进 %d）"
                        "被这行提前截断了 —— 它只有 %d 个空格缩进，"
                        "看着像 heredoc 正文顶格了。"
                        "改法：把这段正文挪出 run 块（放到仓库里的单独文件），"
                        "或者给它 +%d 个空格"
                        % (j + 1, block_start, base, nxt_indent, base - nxt_indent)
                    )

        # ── 块内部：有行的缩进小于基准（相对缩进错乱）──
        if content:
            base = indent_of(content[0][1])
            for n, l in content:
                ind = indent_of(l)
                if ind < base:
                    problems.append(
                        "第 %d 行：run 块（第 %d 行开始）里这行缩进是 %d，"
                        "小于块内基准 %d"
                        % (n, block_start, ind, base)
                    )
        i = max(j, i + 1)

    # ── 步骤名缩进一致性 ──
    name_indents: dict[int, int] = {}
    for i, line in enumerate(lines, 1):
        m = re.match(r"^(\s*)- name:", line)
        if m:
            ind = len(m.group(1))
            name_indents[ind] = name_indents.get(ind, 0) + 1
    if len(name_indents) > 1:
        detail = "，".join("%d 空格×%d" % (k, v)
                          for k, v in sorted(name_indents.items()))
        problems.append("步骤（- name:）缩进不一致：%s" % detail)

    return problems


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("-")]
    if args:
        files = args
    else:
        files = sorted(glob.glob(os.path.join(WF_DIR, "*.yml")) +
                       glob.glob(os.path.join(WF_DIR, "*.yaml")))

    if not files:
        print("没找到 workflow 文件")
        return 1

    bad = 0
    for f in files:
        name = os.path.basename(f)
        probs = check(f)
        if probs:
            bad += 1
            print("FAIL %s" % name)
            for p in probs:
                print("       " + p)
        else:
            print("OK   %s" % name)

    print()
    if bad:
        print("%d 个文件有问题，改了再 push，否则 GitHub 会报 Invalid workflow file。" % bad)
        return 1
    print("全部通过。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
