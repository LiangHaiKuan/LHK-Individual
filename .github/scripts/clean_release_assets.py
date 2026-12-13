#!/usr/bin/env python3
"""清理 Release 上的旧附件，只留最近 N 个。

为什么需要
---------
GitHub 的资源 API **不是原子替换**。用固定文件名 + overwrite_files 反复覆盖
时，经常出现"这一步报成功，但 Release 上挂的还是旧文件"。

所以 build-apk.yml 里改成「文件名带构建号，每次都是新附件」，
再靠本脚本把旧的删掉。

用法
----
    GH_TOKEN=xxx python clean_release_assets.py --repo 用户/仓库 --tag latest --keep 3

在 Actions 里，GH_TOKEN 用 secrets.GITHUB_TOKEN 就行（要 contents: write）。
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

# 统一 stdout 编码，别让中文 tag（如 branch-睡眠APP）在 Windows 终端上炸掉。
# 之前跑这个脚本会报 UnicodeEncodeError 'ascii' codec，就是这个原因。
for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

API = "https://api.github.com"


def req(url: str, token: str, method: str = "GET") -> dict | None:
    r = urllib.request.Request(
        url,
        method=method,
        headers={
            "Authorization": "Bearer %s" % token,
            "Accept": "application/vnd.github+json",
            "User-Agent": "lhk-tool",
            "X-GitHub-Api-Version": "2022-11-28",
        },
    )
    try:
        with urllib.request.urlopen(r, timeout=30) as resp:
            body = resp.read().decode("utf-8")
            return json.loads(body) if body.strip() else {}
    except urllib.error.HTTPError as e:
        print("[clean] HTTP %s on %s %s" % (e.code, method, url))
        return None
    except Exception as e:
        print("[clean] %s %s" % (type(e).__name__, e))
        return None


def build_number(name: str) -> int:
    """从文件名里抽构建号，抽不到就当 0（最旧）。"""
    m = re.search(r"-b(\d+)\.apk$", name, re.I)
    return int(m.group(1)) if m else 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True, help="形如 用户/仓库")
    ap.add_argument("--tag", required=True, help="release 的 tag")
    ap.add_argument("--keep", type=int, default=3, help="保留几个 apk")
    args = ap.parse_args()

    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or ""
    if not token:
        print("[clean] 没有 GH_TOKEN，跳过")
        return 0

    # 找 release
    #
    # tag 一定要 URL 编码：分支 tag 可能是中文（branch-睡眠APP），
    # 直接拼进 URL 会发出去一堆裸字节，GitHub 直接 404。
    rel = req("%s/repos/%s/releases/tags/%s"
              % (API, args.repo, urllib.parse.quote(args.tag)), token)
    if not rel:
        print("[clean] 找不到 release %s，跳过" % args.tag)
        return 0

    assets = rel.get("assets") or []
    apks = [a for a in assets if (a.get("name") or "").lower().endswith(".apk")]
    print("[clean] 当前 apk 附件 %d 个：%s" % (
        len(apks), ", ".join(a["name"] for a in apks) or "（无）"))

    # 第一步：删掉名字里不带构建号的老附件（比如早期的 app-release.apk）。
    # 那些是"固定文件名覆盖"时代的残骸，留着只会让人下错。
    legacy = [a for a in apks if build_number(a.get("name", "")) == 0]
    kept_apks = []
    for a in apks:
        if a in legacy:
            rid = a.get("id")
            if not rid:
                continue
            got = req("%s/repos/%s/releases/assets/%s" % (API, args.repo, rid),
                      token, method="DELETE")
            if got is None:
                print("[clean]   x 旧格式 %s 没删掉（不影响使用）" % a["name"])
            else:
                print("[clean]   v 旧格式 %s 已删（不带构建号的老残骸）" % a["name"])
        else:
            kept_apks.append(a)

    apks = kept_apks
    if len(apks) <= args.keep:
        print("[clean] 保留 %d 个，不用再清理（上限 %d）" % (len(apks), args.keep))
        return 0

    # 按构建号从新到旧，留前 keep 个，其余删掉
    apks.sort(key=lambda a: build_number(a.get("name", "")), reverse=True)
    drop = apks[args.keep:]

    print("[clean] 保留：%s" % ", ".join(a["name"] for a in apks[:args.keep]))
    print("[clean] 删除：%s" % ", ".join(a["name"] for a in drop))

    failed = 0
    for a in drop:
        rid = a.get("id")
        if not rid:
            continue
        got = req("%s/repos/%s/releases/assets/%s" % (API, args.repo, rid),
                  token, method="DELETE")
        # 204 无内容也算成功，所以 got 是 {} 或 None 都要看情况
        if got is None:
            failed += 1
            print("[clean]   x %s 删除失败" % a["name"])
        else:
            print("[clean]   v %s 已删" % a["name"])

    if failed:
        print("[clean] 有 %d 个没删掉（不影响使用）" % failed)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
