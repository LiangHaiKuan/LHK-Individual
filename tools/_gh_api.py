#!/usr/bin/env python3
"""GitHub API 小工具：查最近一次成功的编译、取 artifact 下载地址。

给 tools/装最新包.bat 用。单独拆出来是因为 bat 里写 JSON 解析太痛苦。

为什么要「每次现取地址」
------------------------
GitHub 的 Artifact 下载地址是**短期有效**的（每次请求都会给新的带签名 URL），
所以不可能存一个固定链接反复用。做法是每次运行都现查现下 ——
这就是你问的「是不是每 30 秒要换一次」的真相：不用你管，脚本每次都重新取。

用法
----
    python tools/_gh_api.py latest-run --repo 用户/仓库 --token ghp_xxx
    python tools/_gh_api.py artifact-url --repo 用户/仓库 --token ghp_xxx --run 123456
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.error
import urllib.request


def api(url: str, token: str) -> dict:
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


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("action", choices=["latest-run", "artifact-url"])
    ap.add_argument("--repo", required=True)
    ap.add_argument("--token", required=True)
    ap.add_argument("--run", default="")
    args = ap.parse_args()

    try:
        if args.action == "latest-run":
            # 只看 main 上成功的 run，按时间倒序
            url = (
                "https://api.github.com/repos/%s/actions/runs"
                "?branch=main&status=success&per_page=1" % args.repo
            )
            d = api(url, args.token)
            runs = d.get("workflow_runs") or []
            if not runs:
                print("", end="")
                return 1
            print(runs[0]["id"])
            return 0

        if args.action == "artifact-url":
            if not args.run:
                return 1
            url = "https://api.github.com/repos/%s/actions/runs/%s/artifacts" % (
                args.repo,
                args.run,
            )
            d = api(url, args.token)
            arts = d.get("artifacts") or []
            # 优先带 release-apk 的那个
            pick = None
            for a in arts:
                name = a.get("name", "")
                if "release" in name and "apk" in name:
                    pick = a
                    break
            if pick is None and arts:
                pick = arts[0]
            if pick is None:
                return 1
            print(pick["archive_download_url"])
            return 0

    except urllib.error.HTTPError as e:
        print("HTTP %s: %s" % (e.code, e.reason), file=sys.stderr)
        return 1
    except Exception as e:
        print(str(e), file=sys.stderr)
        return 1

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
