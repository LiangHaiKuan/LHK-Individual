#!/usr/bin/env python3
"""安装 APK 到手机。

两种用法
--------
1. 直接把 apk 拖到本文件上（Windows 会把路径当参数传进来）—— 最快
2. 直接双击/右键运行 —— 会问你是装「下载」里最新的，还是从 GitHub 拉最新包

装失败会自动识别原因：
  · INSTALL_FAILED_UPDATE_INCOMPATIBLE  → 签名不一致，问你要不要卸载重装
  · INSTALL_FAILED_VERSION_DOWNGRADE    → 版本比手机上的低，提示原因
  · INSTALL_FAILED_INSUFFICIENT_STORAGE → 空间不够
"""
from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402


def _explain_failure(out: str, adb: str, apk: str) -> None:
    """把 adb 的报错翻译成"怎么办"。"""
    if "INSTALL_FAILED_UPDATE_INCOMPATIBLE" in out:
        C.hr()
        C.err("签名不一致")
        C.info("新包和老包不是同一个证书签的（跟版本号无关，versionCode 再大也会被拒）。")
        C.info("")
        C.info("只能先卸一次，之后就不会再冲突：")
        C.info("  y = 自动卸载再装（App 数据会丢）")
        C.info("  N = 你自己回手机上点")
        C.info("")
        C.info("想以后都不再冲突：跑一次「生成签名证书」工作流，")
        C.info("把 4 个值存进仓库 Secrets，从此签名固定。详见 README 第二节。")
        C.hr()

        pkg = C.apk_package(apk)
        if pkg:
            C.info("包名：%s" % pkg)
        else:
            C.warn("没解析出包名，卸载得你自己来")

        if not C.confirm("卸载并重装？", default_no=True):
            return
        if not pkg:
            C.warn("没有包名，跳过。")
            return

        C.info("正在卸载 %s ..." % pkg)
        import subprocess
        subprocess.run([adb, "uninstall", pkg], capture_output=True, text=True)

        C.info("正在安装 ...")
        okk, out2 = C.adb_install(adb, apk)
        if okk:
            C.ok("装好了（App 数据已清空）。")
        else:
            C.err("还是失败，下面是 adb 原文：")
            print(out2)
        return

    if "INSTALL_FAILED_VERSION_DOWNGRADE" in out:
        C.hr()
        C.err("版本号比手机上装的小")
        C.info("Android 拒绝降级安装。三个办法：")
        C.info("  1) 手机上先卸载，再装")
        C.info("  2) 等一次构建号更大的包（push 一次就会变大）")
        C.info("  3) 本脚本支持加 -d 强制降级，但会丢数据")
        C.hr()
        if C.confirm("用 -d 强制降级安装？（会清空 App 数据）", default_no=True):
            okk, out2 = C.adb_install(adb, apk, allow_downgrade=True)
            if okk:
                C.ok("装好了。")
            else:
                C.err("还是失败：")
                print(out2)
        return

    if "INSTALL_FAILED_INSUFFICIENT_STORAGE" in out:
        C.err("手机空间不够。清一点再试。")
        return

    if "INSTALL_PARSE_FAILED" in out:
        C.err("这个 apk 文件本身有问题（下坏了 / 不是真 apk）。重新下载一次。")
        return

    C.err("装失败了，上面是 adb 的原文。")
    C.info("把那段原文复制给 AI，它能判断原因。")


def main() -> int:
    # ── 1. 先定出要装哪个 apk ──
    apk = C.find_apk_arg()

    if not apk:
        C.title("安装 APK")
        pick = C.choose(
            "选一个",
            [
                "装「下载」文件夹里最新的 apk",
                "从 GitHub 下最新编译包再装",
            ],
            default=1,
        )
        if pick == 2:
            from_github()
            return 0

        apk = C.latest_download_apk()
        if not apk:
            C.warn("「下载」文件夹里没找到 apk。")
            C.info("")
            C.info("两种用法：")
            C.info("  · 把 apk 文件直接拖到「安装APK.py」上")
            C.info("  · 或者先下载到「下载」文件夹，再运行本脚本")
            return 1

    if not os.path.isfile(apk):
        C.err("文件不存在：%s" % apk)
        return 1

    # ── 2. 找 adb 和手机 ──
    adb = C.find_adb()
    if not adb:
        C.err("找不到 adb。先运行「装adb.py」。")
        return 1

    C.title("安装 APK")
    C.info("包：%s" % apk)
    size_mb = os.path.getsize(apk) / 1024 / 1024
    C.info("大小：%.2f MB" % size_mb)

    pkg = C.apk_package(apk)
    if pkg:
        C.info("包名：%s" % pkg)

    dev = C.require_device(adb)
    if not dev:
        return 1
    C.info("设备：%s" % dev)
    C.hr()

    # ── 3. 装 ──
    C.info("开始安装（-r 覆盖安装，不用先卸载）...")
    okk, out = C.adb_install(adb, apk)
    print()
    for line in out.strip().splitlines():
        C.info(line)

    if okk:
        print()
        C.ok("装好了。手机上打开看看。")
        return 0

    _explain_failure(out, adb, apk)
    return 1


def from_github() -> int:
    """从 GitHub 拉最新成功编译的包并装上。"""
    sys.path.insert(0, C.HERE)
    import _gh_api

    repo = "LiangHaiKuan/LHK-Individual"
    token_file = os.path.join(os.environ.get("USERPROFILE", ""), ".lhk_token")

    if not os.path.isfile(token_file):
        C.title("从 GitHub 下最新包")
        C.info("这个功能需要一个 GitHub 只读令牌（只存你本机，不会上传）。")
        C.info("")
        C.info("1) 打开 https://github.com/settings/tokens")
        C.info("   点 Generate new token (classic)")
        C.info("   勾选 read:user 和 repo 的只读权限")
        C.info("2) 把以 ghp_ 开头的那串字符存进这个文件（只存令牌，不要换行）：")
        C.info("   %s" % token_file)
        C.info("3) 再运行一次本脚本")
        C.info("")
        C.info("不想弄就用老办法：浏览器下载 apk，拖到本文件上")
        C.info("")
        C.info("手动下载地址：https://github.com/%s/actions" % repo)
        return 1

    token = ""
    try:
        with open(token_file, encoding="utf-8") as f:
            token = f.read().strip()
    except Exception:
        pass
    if not token:
        C.err("令牌文件是空的：%s" % token_file)
        return 1

    C.title("从 GitHub 下最新包")
    C.info("正在查最近一次编译成功的包 ...")

    run_id = _gh_api.latest_success_run(repo, token)
    if not run_id:
        C.err("查询失败。令牌没权限，或网络不通。")
        C.info("去看看：https://github.com/%s/actions" % repo)
        return 1
    C.info("build run id = %s" % run_id)

    url = _gh_api.artifact_url(repo, token, run_id)
    if not url:
        C.err("这个 build 没有 apk 附件（可能还在编译，或编译失败）。")
        return 1

    tmp_zip = os.path.join(os.environ.get("TEMP", "."), "lhk_latest.zip")
    tmp_dir = os.path.join(os.environ.get("TEMP", "."), "lhk_latest")

    C.info("正在下载 ...")
    if not _gh_api.download(url, token, tmp_zip):
        C.err("下载失败。重试一次，或改用浏览器手动下载。")
        return 1

    C.info("正在解压 ...")
    import zipfile
    try:
        if os.path.isdir(tmp_dir):
            import shutil
            shutil.rmtree(tmp_dir, ignore_errors=True)
        os.makedirs(tmp_dir, exist_ok=True)
        with zipfile.ZipFile(tmp_zip) as z:
            z.extractall(tmp_dir)
    except Exception as e:
        C.err("解压失败：%s" % e)
        return 1

    apk = None
    for root, _dirs, files in os.walk(tmp_dir):
        for f in files:
            if f.lower().endswith(".apk"):
                apk = os.path.join(root, f)
                break
        if apk:
            break

    if not apk:
        C.err("压缩包里没有 apk")
        return 1

    C.ok("下载完成：%s" % apk)
    print()

    # 递归装（把 apk 路径当作参数传给自己）
    adb = C.find_adb()
    if not adb:
        C.err("找不到 adb。先运行「装adb.py」。")
        return 1
    dev = C.require_device(adb)
    if not dev:
        return 1

    okk, out = C.adb_install(adb, apk)
    print()
    for line in out.strip().splitlines():
        C.info(line)
    if okk:
        print()
        C.ok("装好了。")
        return 0
    _explain_failure(out, adb, apk)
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
