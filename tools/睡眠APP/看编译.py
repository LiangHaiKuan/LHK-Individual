#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""看云端编译结果 —— 不用浏览器，一条命令定位失败在哪一行。

为什么需要这个
--------------
以前看编译失败要：打开浏览器 → 登录 → Actions → 找到那次运行 →
点进去 → 展开步骤 → 翻几百行日志找 Error。这个流程走一遍两三分钟，
而且手机上根本没法看。

这个脚本直接问 GitHub API，把"哪一步失败、哪个文件第几行、什么错"
抠出来打印到终端，几秒钟看完。

用法
----
    python tools\\睡眠APP\\看编译.py                  # 看当前分支最近一次
    python tools\\睡眠APP\\看编译.py --branch main
    python tools\\睡眠APP\\看编译.py --run 49106321131  # 指定某次
    python tools\\睡眠APP\\看编译.py --wait             # 卡着等编译跑完

Token 从 %USERPROFILE%\\.lhk_token 读（和 装最新包.py 用的是同一个文件）。
没有的话脚本会告诉你去哪生成。
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass


TOKEN_FILE = os.path.join(os.environ.get("USERPROFILE", ""), ".lhk_token")
API = "https://api.github.com"

# Dart / Flutter 报错的典型格式：
#   lib/foo.dart:12:5: Error: Something is wrong.
#   Error: ...
#   FAILURE: Build failed with an exception.
ERROR_LINE = re.compile(
    r"^\s*(?P<file>[\w./\\-]+\.dart):(?P<line>\d+):(?P<col>\d+):\s*"
    r"(?P<level>Error|Warning):\s*(?P<msg>.+)$"
)
PLAIN_ERROR = re.compile(r"^\s*(?:Error|FAILURE|Exception|error:)\b")


def c(text, color):
    """简单着色。Windows 老终端不支持 ANSI 时静默降级。"""
    codes = {"red": "31", "green": "32", "yellow": "33", "blue": "36", "dim": "90"}
    if os.environ.get("NO_COLOR") or not sys.stdout.isatty():
        return text
    return "\033[%sm%s\033[0m" % (codes.get(color, "0"), text)


def load_token():
    if not os.path.isfile(TOKEN_FILE):
        return None
    with open(TOKEN_FILE, "r", encoding="utf-8", errors="replace") as f:
        t = f.read().strip()
    return t or None


def api(path, token, raw=False):
    req = urllib.request.Request(
        API + path,
        headers={
            "Authorization": "Bearer %s" % token,
            "Accept": "application/vnd.github+json",
            "User-Agent": "lhk-tool",
        },
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        data = r.read()
    if raw:
        return data
    return json.loads(data.decode("utf-8"))


def fetch_logs(repo, token, job_id):
    """取 job 日志。

    这里有个坑：日志接口会 302 跳到 objects.githubusercontent.com 的
    临时签名地址，而**那个地址不能带 Authorization 头**（带了就 401）。
    urllib 又不会自动帮你去掉头重定向，所以这里手动处理两次请求：
    第一次带 token 拿 302 的 Location，第二次不带 token 去下载。
    """
    import urllib.error

    url = "%s/repos/%s/actions/jobs/%s/logs" % (API, repo, job_id)

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *a, **kw):
            return None  # 不让 urllib 自己跟

    opener = urllib.request.build_opener(NoRedirect)
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": "Bearer %s" % token,
            "Accept": "application/vnd.github+json",
            "User-Agent": "lhk-tool",
        },
    )
    try:
        resp = opener.open(req, timeout=60)
        return resp.read()
    except urllib.error.HTTPError as e:
        if e.code not in (301, 302, 303, 307, 308):
            raise
        location = e.headers.get("Location")
        if not location:
            raise
    # 第二次：不带头，去签名地址下载
    req2 = urllib.request.Request(location, headers={"User-Agent": "lhk-tool"})
    with urllib.request.urlopen(req2, timeout=120) as r:
        return r.read()


def repo_owner_name():
    """从 git remote 里读 用户/仓库。"""
    try:
        url = subprocess.check_output(
            ["git", "remote", "get-url", "origin"],
            stderr=subprocess.DEVNULL, text=True,
        ).strip()
    except Exception:
        return None
    m = re.search(r"[:/]([^/:]+/[^/]+?)(?:\.git)?$", url)
    return m.group(1) if m else None


def current_branch():
    try:
        return subprocess.check_output(
            ["git", "rev-parse", "--abbrev-ref", "HEAD"],
            stderr=subprocess.DEVNULL, text=True,
        ).strip()
    except Exception:
        return None


def pick_run(repo, token, branch, run_id):
    if run_id:
        return api("/repos/%s/actions/runs/%s" % (repo, run_id), token)
    q = "/repos/%s/actions/runs?per_page=10" % repo
    if branch:
        from urllib.parse import quote
        q += "&branch=" + quote(branch)
    runs = api(q, token).get("workflow_runs") or []
    if not runs:
        return None
    # 优先返回还在跑的，其次最近的
    for r in runs:
        if r.get("status") != "completed":
            return r
    return runs[0]


def wait_done(repo, token, run, interval=20):
    """卡着等编译跑完。"""
    rid = run["id"]
    last = None
    while True:
        r = api("/repos/%s/actions/runs/%s" % (repo, rid), token)
        st = r.get("status")
        if st != last:
            print(c("  状态：%s" % st, "blue"))
            last = st
        if st == "completed":
            return r
        time.sleep(interval)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--branch", default=None, help="看哪个分支（默认当前分支）")
    ap.add_argument("--run", default=None, help="指定 run id")
    ap.add_argument("--wait", action="store_true", help="等它跑完再看")
    ap.add_argument("--repo", default=None, help="用户/仓库（默认从 git remote 读）")
    ap.add_argument("--full", action="store_true", help="打印全部日志，不只错误")
    args = ap.parse_args()

    token = load_token()
    if not token:
        print(c("找不到 %s" % TOKEN_FILE, "red"))
        print("去 https://github.com/settings/tokens 生成一个 classic token，")
        print("勾 repo 权限，然后把内容存到这个文件里（一行，不要换行）。")
        return 1

    repo = args.repo or repo_owner_name()
    if not repo:
        print(c("读不到 git remote，请用 --repo 用户/仓库 指定", "red"))
        return 1

    branch = args.branch if args.branch is not None else current_branch()

    print(c("仓库：%s" % repo, "dim"))
    print(c("分支：%s" % (branch or "(不限)", ), "dim"))

    try:
        run = pick_run(repo, token, branch, args.run)
    except Exception as e:
        print(c("查运行记录失败：%s" % e, "red"))
        return 1

    if not run:
        print(c("这个分支还没有编译记录", "yellow"))
        return 1

    print()
    print("构建 #%s  %s" % (run["run_number"], run.get("display_title", "")))
    print(c("  commit %s" % run["head_sha"][:8], "dim"))

    if args.wait and run.get("status") != "completed":
        run = wait_done(repo, token, run)

    status = run.get("status")
    concl = run.get("conclusion")
    if status != "completed":
        print(c("\n还在跑（%s）。加 --wait 可以等它跑完。" % status, "yellow"))
        print(run["html_url"])
        return 0

    if concl == "success":
        print(c("\n✔ 编译成功", "green"))
        print(run["html_url"])
        return 0

    print(c("\n✘ 编译失败（%s）" % concl, "red"))

    # ── 找出哪一步失败 ──
    jobs = api("/repos/%s/actions/runs/%s/jobs" % (repo, run["id"]), token)
    job_list = jobs.get("jobs") or []
    failed_job = None
    for j in job_list:
        if j.get("conclusion") == "failure":
            failed_job = j
            break
    if not failed_job:
        print("没找到失败的 job，看网页版：")
        print(run["html_url"])
        return 1

    print("\n步骤：")
    for s in failed_job.get("steps", []):
        cn = s.get("conclusion")
        mark = {"success": c("✔", "green"), "failure": c("✘", "red"),
                "skipped": c("-", "dim")}.get(cn, "?")
        line = "  %s %2d. %s" % (mark, s["number"], s["name"])
        if cn == "failure":
            line = c(line, "red")
        print(line)

    # ── 抠日志里的错误 ──
    try:
        raw = fetch_logs(repo, token, failed_job["id"])
        text = raw.decode("utf-8", errors="replace")
    except Exception as e:
        print(c("\n取日志失败：%s" % e, "red"))
        print("（token 可能没有 repo 权限，或者日志已过期）")
        return 1

    lines = text.replace("\r\n", "\n").split("\n")
    # GitHub 日志每行前面有 "2026-12-13T11:59:59.077Z " 这样的时间戳
    lines = [re.sub(r"^\d{4}-\d\d-\d\dT[\d:.]+Z\s?", "", ln) for ln in lines]

    print("\n" + "=" * 64)
    if args.full:
        for ln in lines:
            print(ln)
    else:
        hits = []
        for i, ln in enumerate(lines):
            if ERROR_LINE.search(ln) or PLAIN_ERROR.search(ln):
                hits.append(i)
        if not hits:
            print(c("日志里没找到标准格式的错误，最后 40 行：", "yellow"))
            for ln in lines[-40:]:
                print(ln)
        else:
            print(c("找到 %d 处错误：" % len(hits), "red"))
            shown = set()
            for i in hits:
                # 每条错误带上后两行（通常是对应代码或 "Try ..." 提示）
                for k in range(i, min(i + 3, len(lines))):
                    if k in shown:
                        continue
                    shown.add(k)
                    ln = lines[k]
                    m = ERROR_LINE.search(ln)
                    if m:
                        print(c("  %s:%s:%s" % (m.group("file"), m.group("line"),
                                                m.group("col")), "yellow"))
                        print("    %s" % m.group("msg"))
                        # 顺手把这个文件的完整路径打出来，方便直接打开
                        f = m.group("file").replace("\\", "/")
                        if os.path.exists(f):
                            print(c("    → %s" % os.path.abspath(f), "dim"))
                    elif ln.strip():
                        print(c("    %s" % ln.strip(), "dim"))

    print("=" * 64)
    print("\n网页版（能点开每步看完整日志）：")
    print(run["html_url"])
    return 1


if __name__ == "__main__":
    sys.exit(main())
