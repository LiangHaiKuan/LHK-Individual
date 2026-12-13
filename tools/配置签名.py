#!/usr/bin/env python3
"""把签名证书配到 GitHub Secrets（解决「每次装包都要卸载」）。

背景（一句话）
-------------
Android 覆盖安装时比对签名。云端每次编译如果换一张证书，签名就变，
手机必然拒绝：INSTALL_FAILED_UPDATE_INCOMPATIBLE。
固定一张证书 + 递增的 versionCode = 直接覆盖安装，永不用卸载。

这个脚本做什么
-------------
它**不能**替你在网页上点按钮（GitHub 没给这个权限），但它把其余事情都做完了：

  1. 检查本地有没有证书，没有就现场生成
  2. 生成 4 个要填的值，并把 base64 复制到剪贴板
  3. 打开 Secrets 页面
  4. 一步一步告诉你这次该粘什么

你只需要：粘一次 → 填名字 → 重复 4 次。

用法
----
    右键本文件运行即可。
"""
from __future__ import annotations

import base64
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402

REPO = C.cfg("repo", "LiangHaiKuan/LHK-Individual")
SECRETS_URL = "https://github.com/%s/settings/secrets/actions" % REPO
KEYS_DIR = os.path.join(C.ROOT, "build", "keys")
KS = os.path.join(KEYS_DIR, "release.jks")
B64_FILE = os.path.join(KEYS_DIR, "KEYSTORE_BASE64.txt")

DEFAULT_PASS = "lhk123456"
DEFAULT_ALIAS = "lhk"


def ensure_keystore() -> bool:
    """有证书就直接用；没有就调 make_keystore 生成。"""
    if os.path.isfile(KS):
        C.ok("已找到本地证书：%s" % KS)
        size = os.path.getsize(KS)
        C.info("大小：%d 字节" % size)
        return True

    C.warn("本地还没有证书，现在生成一张 ...")
    C.hr()
    mk = os.path.join(C.HERE, "make_keystore.py")
    if not os.path.isfile(mk):
        C.err("找不到 make_keystore.py")
        return False

    env = dict(os.environ)
    # 本机把 Pillow/cryptography 装在 E:\tools\pylib
    pylib = r"E:\tools\pylib"
    if os.path.isdir(pylib):
        env["PYTHONPATH"] = pylib + os.pathsep + env.get("PYTHONPATH", "")

    try:
        r = subprocess.run(
            [sys.executable, mk, "--out", KEYS_DIR],
            cwd=C.ROOT, env=env, capture_output=True, text=True,
        )
        print(r.stdout)
        if r.stderr.strip():
            print(r.stderr)
        return os.path.isfile(KS)
    except Exception as e:
        C.err("生成失败：%s" % e)
        return False


def write_b64() -> str | None:
    """把证书转成单行 base64 并写到文件，返回那串字符。"""
    try:
        with open(KS, "rb") as f:
            raw = f.read()
        b64 = base64.b64encode(raw).decode("ascii")
        os.makedirs(KEYS_DIR, exist_ok=True)
        with open(B64_FILE, "w", encoding="utf-8", newline="") as f:
            f.write(b64)
        return b64
    except Exception as e:
        C.err("生成 base64 失败：%s" % e)
        return None


def copy_to_clipboard(text: str) -> bool:
    """把文本放进剪贴板（Windows）。"""
    try:
        subprocess.run(
            ["clip"], input=text.encode("utf-16-le"),
            check=True, shell=False,
        )
        return True
    except Exception:
        pass
    try:
        import tkinter
        r = tkinter.Tk()
        r.withdraw()
        r.clipboard_clear()
        r.clipboard_append(text)
        r.update()
        r.destroy()
        return True
    except Exception:
        return False


def open_url(url: str) -> None:
    try:
        os.startfile(url)  # type: ignore[attr-defined]
    except Exception:
        C.info("（自动打开失败，手动复制下面这个地址到浏览器）")
        C.info(url)


def main() -> int:
    C.title("配好签名证书（从此装包不用卸载）")

    if not ensure_keystore():
        C.err("没有证书，没法继续。")
        return 1

    b64 = write_b64()
    if not b64:
        return 1

    C.hr()
    C.ok("要填的 4 个值已经准备好了：")
    C.info("")
    C.info("  1) Name:  KEYSTORE_BASE64")
    C.info("     Secret: （已复制到剪贴板，直接 Ctrl+V）")
    C.info("             长度 %d 字符" % len(b64))
    C.info("")
    C.info("  2) Name:  KEYSTORE_PASSWORD")
    C.info("     Secret: %s" % DEFAULT_PASS)
    C.info("")
    C.info("  3) Name:  KEY_ALIAS")
    C.info("     Secret: %s" % DEFAULT_ALIAS)
    C.info("")
    C.info("  4) Name:  KEY_PASSWORD")
    C.info("     Secret: %s" % DEFAULT_PASS)
    C.hr()

    ok_copy = copy_to_clipboard(b64)
    if ok_copy:
        C.ok("第 1 个值（base64）已经放进剪贴板了。")
    else:
        C.warn("没法自动复制。请用记事本打开下面这个文件，全选复制：")
        C.info(B64_FILE)

    C.info("")
    C.info("现在打开 Secrets 页面 ...")
    open_url(SECRETS_URL)

    C.hr()
    C.info("在页面上做 4 次「New repository secret」：")
    C.info("")
    C.info("  第 1 次  Name 填 KEYSTORE_BASE64")
    C.info("          Secret 框里 Ctrl+V（刚复制的那串）")
    C.info("")
    C.info("  第 2 次  Name 填 KEYSTORE_PASSWORD")
    C.info("          Secret 填 %s" % DEFAULT_PASS)
    C.info("")
    C.info("  第 3 次  Name 填 KEY_ALIAS")
    C.info("          Secret 填 %s" % DEFAULT_ALIAS)
    C.info("")
    C.info("  第 4 次  Name 填 KEY_PASSWORD")
    C.info("          Secret 填 %s" % DEFAULT_PASS)
    C.hr()
    C.info("填完之后：随便 push 一次代码（或者我给你 push），")
    C.info("编译日志里会出现「✔ 已还原固定签名证书」，")
    C.info("那就说明生效了，以后覆盖安装再也不冲突。")
    C.info("")
    C.info("⚠ 这张证书等于你家钥匙：")
    C.info("   · 别提交进 Git（已被 .gitignore 排除）")
    C.info("   · 别发群里、别截图")
    C.info("   · 一旦启用就别再换（换证书 = 手机必须卸载重装一次）")
    C.hr()

    if C.confirm("再打开一次那个文件所在文件夹？（方便手动复制）",
                 default_no=True):
        try:
            os.startfile(KEYS_DIR)  # type: ignore[attr-defined]
        except Exception:
            C.info(KEYS_DIR)

    return 0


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
