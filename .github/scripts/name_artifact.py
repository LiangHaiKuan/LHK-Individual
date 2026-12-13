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

    # 文件名里不要空格、不要中文。
    #
    # 踩过的坑：文件名用中文时，action-gh-release 上传后 asset 名会被
    # GitHub 处理成 "-1.2.2-b50.apk"（中文部分整个丢掉，只剩横杠），
    # 日志里虽然打印了 "Restoring asset label to 调试基座-..."，
    # 但最终下载链接里的文件名仍然是残的。
    #
    # 所以：本地不再产出中文文件名，一律用 ASCII slug。
    # APP_ASSET_SLUG 由 app_identity.json 显式指定，没配就用 app 兜底。
    slug = (os.environ.get("APP_ASSET_SLUG") or "").strip()
    if not slug:
        slug = "app"
        print("[name] 没配 APP_ASSET_SLUG，文件名用 app 兜底",
              file=sys.stderr)
    asset_name = "%s-%s-b%s.apk" % (slug, ver, run)

    src = os.path.join(ws, "build", "app", "outputs", "flutter-apk",
                       "app-release.apk")
    if not os.path.isfile(src):
        print("[name] 找不到编译产物：%s" % src, file=sys.stderr)
        return 1

    dst = os.path.join(ws, "build", "app", "outputs", "flutter-apk", asset_name)
    shutil.copyfile(src, dst)

    print("[name] 源文件 %.2f MB" % (os.path.getsize(src) / 1048576))
    print("[name] 显示名 %s（只用于日志，不进文件名）" % name)
    print("[name] 文件名 %s" % asset_name)
    print("[name] 绝对路径 %s" % dst)

    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        # newline='' 防止 Windows 写成 CRLF（CRLF 会让值带 \r，见 read_identity.py 的注释）
        with open(out, "a", encoding="utf-8", newline="") as f:
            f.write("path=%s\n" % dst)
            f.write("name=%s\n" % asset_name)
            f.write("size=%d\n" % os.path.getsize(dst))
    else:
        print("[name] 不在 Actions 环境里，跳过 GITHUB_OUTPUT")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
