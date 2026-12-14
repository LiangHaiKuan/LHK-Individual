#!/usr/bin/env python3
"""从 GitHub 下最新的编译包并安装到手机。

用法
----
    右键运行即可，不用拖任何文件。

它做什么
--------
1. 问 GitHub：main 分支上最近一次编译成功的是哪个 build
2. 取那个 build 的 apk 下载地址（这个地址是短期有效的，所以每次现取）
3. 下载 → 解压 → 调 adb 装上
4. 装完把临时文件清掉

第一次用要一个 GitHub 只读令牌
------------------------------
存在 %USERPROFILE%\\.lhk_token，只在你本机，不会上传任何地方。
怎么弄：本脚本第一次运行会一步步告诉你。
"""
from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402
import _gh_api  # noqa: E402

REPO = C.cfg("repo", "LiangHaiKuan/LHK-Individual")
TOKEN_FILE = os.path.join(os.environ.get("USERPROFILE", ""), ".lhk_token")


def load_token() -> str | None:
    if not os.path.isfile(TOKEN_FILE):
        return None
    try:
        with open(TOKEN_FILE, encoding="utf-8") as f:
            t = f.read().strip()
        return t or None
    except Exception:
        return None


def show_token_help() -> None:
    C.title("需要一次性配置：GitHub 只读令牌")
    C.info("这个功能要问 GitHub「最近编好的是哪个包」，所以要一个令牌。")
    C.info("令牌只存在你自己电脑上，不会进仓库、不会上传。")
    C.info("")
    C.info("步骤：")
    C.info("1) 浏览器打开 https://github.com/settings/tokens")
    C.info("2) 点右上 Generate new token → Generate new token (classic)")
    C.info("3) Note 随便填，比如 lhk-tools")
    C.info("   过期时间选 No expiration（或 1 年）")
    C.info("   权限只勾 read:user 和 repo（repo 里只读即可）")
    C.info("4) 点最下面 Generate token")
    C.info("5) 复制那串 ghp_ 开头的字符")
    C.info("6) 新建一个文本文件，路径必须是：")
    C.info("   %s" % TOKEN_FILE)
    C.info("   把令牌粘进去（只粘令牌，不要有空格或换行）")
    C.info("7) 再运行一次本脚本")
    C.info("")
    C.info("不想弄也行：浏览器打开下面地址手动下载 apk，")
    C.info("然后把它拖到「安装APK.py」上，效果一样。")
    C.info("   https://github.com/%s/releases/tag/latest" % REPO)


def _extract_apk(zip_path: str, dest_dir: str) -> str | None:
    """从 artifact 的 zip 里找出 apk。不是 zip / 找不到就返回 None。"""
    import shutil
    import zipfile
    try:
        if os.path.isdir(dest_dir):
            shutil.rmtree(dest_dir, ignore_errors=True)
        os.makedirs(dest_dir, exist_ok=True)
        with zipfile.ZipFile(zip_path) as z:
            z.extractall(dest_dir)
    except Exception:
        return None
    for root, _d, files in os.walk(dest_dir):
        for fn in files:
            if fn.lower().endswith(".apk"):
                return os.path.join(root, fn)
    return None


def main() -> int:
    adb = C.find_adb()
    if not adb:
        C.err("找不到 adb。先运行「装adb.py」。")
        return 1

    dev = C.require_device(adb)
    if not dev:
        return 1

    C.title("从 GitHub 下最新包")
    apk = None
    tmp_zip = os.path.join(os.environ.get("TEMP", "."), "lhk_latest.zip")
    tmp_dir = os.path.join(os.environ.get("TEMP", "."), "lhk_latest")

    # 通道 1（首选）：公开 Release，零令牌、零配置
    # 云端每次编译把带构建号的 apk 挂到 latest 这个公开 Release 上，
    # 浏览器直链就能下，不用令牌、不用 config.json。
    C.info("查公开下载页（latest）...")
    rel = _gh_api.latest_release_apk(REPO)
    if rel:
        rel_name, rel_url, rel_size = rel
        C.ok("找到公开包：%s（%.2f MB）" % (
            rel_name, (rel_size or 0) / 1024 / 1024))
        C.info("正在下载 ...")
        if _gh_api.download(rel_url, "", tmp_zip):
            apk = _extract_apk(tmp_zip, tmp_dir)
            if not apk:
                # Release 附件本身可能就是 apk（不是 artifact 的 zip）
                apk = tmp_zip
        else:
            C.warn("公开链接下载失败，转到令牌通道。")

    # 通道 2（兜底）：令牌查 Actions artifact
    if not apk:
        token = load_token()
        if not token:
            C.err("公开通道没拿到包，本机也没有令牌。")
            show_token_help()
            return 1

        C.info("查最近一次编译成功的 build ...")
        run_id = _gh_api.latest_success_run(REPO, token)
        if not run_id:
            C.err("查询失败：令牌权限 / 过期 / 网络，三种可能。")
            C.info("手动地址：https://github.com/%s/actions" % REPO)
            return 1
        C.ok("build run id = %s" % run_id)

        url = _gh_api.artifact_url(REPO, token, run_id)
        if not url:
            C.err("这个 build 没有 apk 附件（还在编译或编译失败）。")
            C.info("去看看：https://github.com/%s/actions/runs/%s" % (REPO, run_id))
            return 1

        C.info("正在下载 ...")
        if not _gh_api.download(url, token, tmp_zip):
            C.err("下载失败。重试一次；或浏览器手动下载。")
            return 1
        apk = _extract_apk(tmp_zip, tmp_dir)

    if not apk:
        C.err("没能拿到 apk。")
        return 1

    size_mb = os.path.getsize(apk) / 1024 / 1024
    C.ok("下载完成：%s（%.2f MB）" % (os.path.basename(apk), size_mb))
    C.hr()
    C.info("开始安装 ...")

    okk, out = C.adb_install(adb, apk)
    print()
    for line in out.strip().splitlines():
        C.info(line)

    # 清理临时文件
    try:
        os.remove(tmp_zip)
        shutil.rmtree(tmp_dir, ignore_errors=True)
    except Exception:
        pass

    if okk:
        print()
        C.ok("装好了。")
        return 0

    if "INSTALL_FAILED_UPDATE_INCOMPATIBLE" in out:
        C.hr()
        C.err("签名不一致（跟版本号无关）")
        pkg = C.apk_package(apk)
        if pkg:
            C.info("包名：%s" % pkg)
        C.info("需要先卸载一次，之后就不会再冲突。")
        if C.confirm("现在卸载并重装？", default_no=True) and pkg:
            import subprocess
            subprocess.run([adb, "uninstall", pkg], capture_output=True, text=True)
            okk2, out2 = C.adb_install(adb, apk)
            print()
            for line in out2.strip().splitlines():
                C.info(line)
            if okk2:
                C.ok("装好了。")
                return 0
        C.info("想根治：配好固定签名证书（见 README 第二节）。")
        return 1

    C.err("装失败了，上面是 adb 原文。")
    return 1


if __name__ == "__main__":
    code = 1
    try:
        code = main()
    except Exception as e:
        C.err("出错了：%s" % e)
        import traceback
        traceback.print_exc()
    _console.pause()
    sys.exit(code)
