#!/usr/bin/env python3
"""给编译产物起一个带构建号的文件名，并输出 GitHub Actions 的 output。

为什么单独一个文件
----------------
原来写在 workflow 的 `run: |` 里用 heredoc（`python3 - <<'PY' ... PY`），
但 YAML 的缩进会让结束标记 `PY` 前面带上空格，Python 收不到内容，
输出为空。这个坑很难看出来，所以改成独立脚本。

★ 真正让文件名变成 `-1.2.2-b31.apk` 的原因（2026-12-14 查清）
------------------------------------------------------------
不是 heredoc。是 **action-gh-release 上传附件时会把文件名里的非 ASCII 字符吞掉**：

  · `调试基座-1.2.2-b62.apk` → 附件变成 `-1.2.2-b62.apk`（中文前缀被吃）
  · `sleep-guide-1.2.2-b61.apk` → 附件正常（纯 ASCII）

所以下面强制用 ASCII 前缀：应用名是中文时退回包名（APP_PKG），再不行用 app。

用法
----
    python3 .github/scripts/name_artifact.py

读取环境变量：
    APP_NAME, APP_PKG, APP_VERSION, GITHUB_RUN_NUMBER, GITHUB_WORKSPACE, GITHUB_OUTPUT

写到 GITHUB_OUTPUT：
    path=<绝对路径>
    name=<文件名>
"""
from __future__ import annotations

import os
import shutil
import sys


def ascii_only(s: str) -> str:
    """去掉空格和路径分隔符，再把非 ASCII 字符全部丢掉。

    附件名必须是纯 ASCII，否则 action-gh-release 上传时会把中文吞掉，
    文件名开头只剩一个孤零零的 `-`。
    """
    s = (s or "").replace(" ", "").replace("/", "_").replace("\\", "_")
    return s.encode("ascii", "ignore").decode().strip()


def main() -> int:
    name = (os.environ.get("APP_NAME") or "").strip()
    art = (os.environ.get("APP_ARTIFACT") or "").strip()
    pkg = (os.environ.get("APP_PKG") or "").strip()
    ver = (os.environ.get("APP_VERSION") or "").strip()
    run = (os.environ.get("GITHUB_RUN_NUMBER") or "").strip()
    ws = os.environ.get("GITHUB_WORKSPACE") or os.getcwd()

    # 前缀优先级：app_identity.json 的 artifact 别名 → 应用名(ASCII) → 包名(ASCII) → app
    safe = ascii_only(art)
    if not safe:
        safe = ascii_only(name)
    if not safe and name:
        safe = ascii_only(pkg)
        if safe:
            print("[name] 应用名「%s」含中文，GitHub 上传附件会吞掉非 ASCII 字符，"
                  "改用包名 %s 当前缀" % (name, safe), file=sys.stderr)
    if not safe:
        print("[name] 应用名和包名都没有可用 ASCII，用 app 兜底", file=sys.stderr)
        safe = "app"
    if not ver:
        print("[name] APP_VERSION 为空，用 0.0.0 兜底", file=sys.stderr)
        ver = "0.0.0"
    if not run:
        print("[name] GITHUB_RUN_NUMBER 为空，用 0 兜底", file=sys.stderr)
        run = "0"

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
