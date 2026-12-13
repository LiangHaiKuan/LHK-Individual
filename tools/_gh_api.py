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
    """带鉴权下载到 dest。成功返回 True。"""
    try:
        req = urllib.request.Request(
            url,
            headers={
                "Authorization": "Bearer %s" % token,
                "User-Agent": "lhk-tool",
            },
        )
        with urllib.request.urlopen(req, timeout=300) as r:
            data = r.read()
        with open(dest, "wb") as f:
            f.write(data)
        return True
    except Exception:
        return False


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
