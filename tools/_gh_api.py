#!/usr/bin/env python3
"""GitHub API 小工具：查最近一次成功的编译、取 artifact 下载地址。

既能被别的脚本 import，也能单独在命令行用：

    python _gh_api.py latest-run  --repo 用户/仓库 --token ghp_xxx
    python _gh_api.py artifact-url --repo 用户/仓库 --token ghp_xxx --run 123456

为什么要「每次现取地址」
------------------------
GitHub 的 Artifact 下载地址是**短期有效**的（每次请求返回新的带签名 URL），
所以不存在一个固定链接可以反复用。做法是每次运行都现查现下。
"""
from __future__ import annotations

import json
import re
import sys
import urllib.request


def _get(url: str, token: str) -> dict:
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": "Bearer %s" % token,
            "Accept": "application/vnd.github+json",
            "User-Agent": "lhk-tool",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode("utf-8"))


def latest_success_run(repo: str, token: str) -> str | None:
    """返回 main 分支上最近一次编译成功的 run id。"""
    try:
        url = ("https://api.github.com/repos/%s/actions/runs"
               "?branch=main&status=success&per_page=1" % repo)
        d = _get(url, token)
        runs = d.get("workflow_runs") or []
        if not runs:
            return None
        return str(runs[0]["id"])
    except Exception:
        return None


def artifact_url(repo: str, token: str, run_id: str) -> str | None:
    """返回该 run 里 apk 附件的临时下载地址。"""
    try:
        url = "https://api.github.com/repos/%s/actions/runs/%s/artifacts" % (
            repo, run_id)
        d = _get(url, token)
        arts = d.get("artifacts") or []
        pick = None
        for a in arts:
            name = (a.get("name") or "").lower()
            if "release" in name and "apk" in name:
                pick = a
                break
        if pick is None and arts:
            pick = arts[0]
        if pick is None:
            return None
        return pick.get("archive_download_url")
    except Exception:
        return None


def download(url: str, token: str, dest: str) -> bool:
    """下载到 dest。token 为空时不带鉴权头（公开 Release 直链用）。成功返回 True。"""
    try:
        headers = {"User-Agent": "lhk-tool"}
        if token:
            headers["Authorization"] = "Bearer %s" % token
        req = urllib.request.Request(url, headers=headers)
        with urllib.request.urlopen(req, timeout=300) as r:
            data = r.read()
        with open(dest, "wb") as f:
            f.write(data)
        return True
    except Exception:
        return False


def latest_release_apk(repo: str, tag: str = "latest") -> tuple[str, str, int] | None:
    """公开通道：从一个 Release 里挑出**构建号最大**的 apk 附件。

    返回 (文件名, 浏览器直链, 字节数)。不需要令牌——Release 是公开的。

    为什么按文件名里的 `-b<数字>` 排序，而不是按时间：
      云端「更新最新版」是往同一个 Release 里**追加**附件、旧的过一阵才删，
      所以 Release 里同时有好几个包。名字末尾的 b57 / b60 / b61 就是编译序号，
      取数字最大的那个才是真正的最新包（时间排序会被重新上传的旧包带偏）。
    """
    try:
        url = "https://api.github.com/repos/%s/releases/tags/%s" % (repo, tag)
        req = urllib.request.Request(
            url,
            headers={
                "Accept": "application/vnd.github+json",
                "User-Agent": "lhk-tool",
            },
        )
        with urllib.request.urlopen(req, timeout=30) as r:
            d = json.loads(r.read().decode("utf-8"))
        apks = [
            a for a in (d.get("assets") or [])
            if str(a.get("name", "")).lower().endswith(".apk")
        ]
        if not apks:
            return None

        def build_no(a: dict) -> int:
            m = re.search(r"-b(\d+)\.apk$", str(a.get("name", "")), re.I)
            return int(m.group(1)) if m else -1

        apks.sort(key=lambda a: (build_no(a), a.get("id") or 0))
        pick = apks[-1]
        return (
            str(pick.get("name") or ""),
            str(pick.get("browser_download_url") or ""),
            int(pick.get("size") or 0),
        )
    except Exception:
        return None


# ────────────────────── 命令行用法 ──────────────────────

def _cli() -> int:
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 1

    action = args[0]
    opts = {}
    i = 1
    while i < len(args) - 1:
        if args[i].startswith("--"):
            opts[args[i][2:]] = args[i + 1]
            i += 2
        else:
            i += 1

    repo = opts.get("repo", "")
    token = opts.get("token", "")
    if not repo or not token:
        print("缺少 --repo 或 --token")
        return 1

    if action == "latest-run":
        rid = latest_success_run(repo, token)
        if not rid:
            return 1
        print(rid)
        return 0

    if action == "artifact-url":
        rid = opts.get("run", "")
        if not rid:
            return 1
        url = artifact_url(repo, token, rid)
        if not url:
            return 1
        print(url)
        return 0

    print("未知动作：%s" % action)
    return 1


if __name__ == "__main__":
    raise SystemExit(_cli())
