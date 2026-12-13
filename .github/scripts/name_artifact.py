#!/usr/bin/env python3
"""给编译产物起一个带构建号的文件名，并输出 GitHub Actions 的 output。

为什么单独一个文件
----------------
原来写在 workflow 的 `run: |` 里用 heredoc（`python3 - <<'PY' ... PY`），
但 YAML 的缩进会让结束标记 `PY` 前面带上空格，Python 收不到内容，
输出为空，最终文件名变成 `-1.2.1-b31.apk`（应用名丢了）。
这个坑很难看出来，所以改成独立脚本，一次解决。

用法
----
    python3 .github/scripts/name_artifact.py

读取环境变量：
    APP_NAME, APP_VERSION, GITHUB_RUN_NUMBER, GITHUB_WORKSPACE, GITHUB_OUTPUT

写到 GITHUB_OUTPUT：
    path=<绝对路径>
    name=<文件名>
"""
from __future__ import annotations

import os
import shutil
import sys


def main() -> int:
    name = (os.environ.get("APP_NAME") or "").strip()
    ver = (os.environ.get("APP_VERSION") or "").strip()
    run = (os.environ.get("GITHUB_RUN_NUMBER") or "").strip()
    ws = os.environ.get("GITHUB_WORKSPACE") or os.getcwd()

    if not name:
        print("[name] APP_NAME 为空，用 app 兜底", file=sys.stderr)
        name = "app"
    if not ver:
        print("[name] APP_VERSION 为空，用 0.0.0 兜底", file=sys.stderr)
        ver = "0.0.0"
    if not run:
        print("[name] GITHUB_RUN_NUMBER 为空，用 0 兜底", file=sys.stderr)
        run = "0"

    # 文件名里不要空格（容易在 shell 里被拆开），中文保留
    safe = name.replace(" ", "").replace("/", "_")
    fname = "%s-%s-b%s.apk" % (safe, ver, run)

    src = os.path.join(ws, "build", "app", "outputs", "flutter-apk",
                       "app-release.apk")
    if not os.path.isfile(src):
        print("[name] 找不到编译产物：%s" % src, file=sys.stderr)
        return 1

    dst = os.path.join(ws, "build", "app", "outputs", "flutter-apk", fname)
    shutil.copyfile(src, dst)

    size_mb = os.path.getsize(dst) / 1048576
    print("[name] 源文件 %.2f MB" % (os.path.getsize(src) / 1048576))
    print("[name] 新名字 %s" % fname)
    print("[name] 绝对路径 %s" % dst)

    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        # newline='' 防止 Windows 写成 CRLF（CRLF 会让值带 \r，见 read_identity.py 的注释）
        with open(out, "a", encoding="utf-8", newline="") as f:
            f.write("path=%s\n" % dst)
            f.write("name=%s\n" % fname)
            f.write("size=%d\n" % os.path.getsize(dst))
    else:
        print("[name] 不在 Actions 环境里，跳过 GITHUB_OUTPUT")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
