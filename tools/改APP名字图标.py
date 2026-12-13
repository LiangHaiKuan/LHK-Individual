#!/usr/bin/env python3
"""改 APP 名字 / 图标 / 包名。

用法
----
    右键运行即可，全程问你几句就好。

它做什么
--------
改 app_identity.json，然后（可选）立刻画一张图标预览图给你看。
云端编译时会读这份配置：自动改 manifest 里的显示名、自动画全套图标。

想只改版本号
-----------
本脚本菜单里有「版本号 +0.1」这一项。

想一条命令搞定（不进菜单）
------------------------
    python tools/set_app.py --name 扫码校准 --line1 扫码 --line2 校准 --bg "#0F9D58"
    python tools/set_app.py --bump

图标是怎么画的
-------------
一个圆角方块（底色）+ 两行字（文字颜色）。字号自动缩到不溢出。
Android 8+ 还会生成自适应图标，不会被系统套白圈。
"""
from __future__ import annotations

import io
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _console
_console.setup()

import _common as C  # noqa: E402

SET_APP = os.path.join(C.HERE, "set_app.py")
MAKE_ICON = os.path.join(C.HERE, "make_icon.py")


def show() -> None:
    """调 set_app.py --show，把当前配置打出来。"""
    try:
        subprocess.run([sys.executable, SET_APP, "--show"], cwd=C.ROOT)
    except Exception as e:
        C.err("读取配置失败：%s" % e)


def load() -> dict:
    if not os.path.isfile(C.IDENTITY):
        return {}
    try:
        with io.open(C.IDENTITY, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def run_set_app(args: list[str]) -> int:
    try:
        r = subprocess.run([sys.executable, SET_APP] + args, cwd=C.ROOT)
        return r.returncode
    except Exception as e:
        C.err("执行失败：%s" % e)
        return 1


def preview_icon() -> None:
    """画一张预览图并试着打开它。"""
    out = os.path.join(C.ROOT, "build", "icon_preview")
    C.info("正在画图标预览 ...")
    try:
        r = subprocess.run([sys.executable, MAKE_ICON, "--preview", "--out", out],
                           cwd=C.ROOT, capture_output=True, text=True)
        print(r.stdout)
        if r.stderr.strip():
            print(r.stderr)
    except Exception as e:
        C.err("画图失败：%s" % e)
        return

    png = os.path.join(out, "preview.png")
    if os.path.isfile(png):
        C.ok("预览图：%s" % png)
        # 试着用系统默认看图程序打开（失败也不影响什么）
        try:
            os.startfile(png)  # type: ignore[attr-defined]
        except Exception:
            C.info("（自动打开失败，你手动双击上面那个路径就行）")
    else:
        C.warn("没生成 preview.png，可能 make_icon.py 缺依赖（Pillow）。")


def main() -> int:
    C.title("改 APP 名字 / 图标 / 包名")
    C.info("当前配置：")
    C.hr()
    show()
    C.hr()

    cur = load()

    pick = C.choose(
        "要做哪件事",
        [
            "完整改一遍（名字 + 图标两行字 + 底色）",
            "只改显示名字",
            "只改图标（两行字 + 底色）",
            "版本号 +0.1（pubspec 里的 version）",
            "改包名（两个 App 能同时装）",
            "只看不改（退出）",
        ],
        default=1,
    )

    if pick == 6:
        return 0

    if pick == 4:
        C.hr()
        rc = run_set_app(["--bump"])
        if rc == 0:
            C.ok("版本号已 +0.1")
        return rc

    if pick == 5:
        C.hr()
        C.info("包名决定「能不能和别的 App 同时装」。")
        C.info("两个 App 包名不同 → 可以共存；相同 → 后装的会覆盖前装的。")
        pkg = C.ask("新包名（小写字母/数字/下划线）",
                    str(cur.get("package", "lhk_base")))
        org = C.ask("组织前缀", str(cur.get("org", "com.lhk")))
        args = ["--package", pkg, "--org", org]

        name = C.ask("显示名字（留空=不改）", str(cur.get("name", "")))
        if name:
            args += ["--name", name]

        rc = run_set_app(args)
        if rc == 0:
            C.ok("包名已改成 %s.%s" % (org, pkg))
            C.info("下次编译会是一个新 App，和旧的共存。")
        return rc

    # 1/2/3：名字和图标
    args: list[str] = []

    if pick in (1, 2):
        name = C.ask("显示名字（手机桌面看到的）", str(cur.get("name", "调试基座")))
        if name:
            args += ["--name", name]

    if pick in (1, 3):
        icon = cur.get("icon") or {}
        line1 = C.ask("图标第一行字", str(icon.get("line1", "调试")))
        line2 = C.ask("图标第二行字（留空=只显示一行）", str(icon.get("line2", "基座")))
        bg = C.ask("底色 #RRGGBB", str(icon.get("bg", "#1B6EF3")))
        fg = C.ask("文字颜色 #RRGGBB", str(icon.get("fg", "#FFFFFF")))

        # 用户可能不带 # 就输，这里补上
        if bg and not bg.startswith("#"):
            bg = "#" + bg
        if fg and not fg.startswith("#"):
            fg = "#" + fg

        if line1:
            args += ["--line1", line1]
        # 明确传（允许清空第二行）
        args += ["--line2", line2]
        if bg:
            args += ["--bg", bg]
        if fg:
            args += ["--fg", fg]

    if not args:
        C.warn("什么都没改。")
        return 0

    C.hr()
    C.info("正在写入 app_identity.json ...")
    rc = run_set_app(args)
    if rc != 0:
        C.err("写入失败。")
        return rc

    C.ok("已保存。")
    C.hr()

    if C.confirm("现在画一张图标预览看看？", default_no=False):
        preview_icon()

    C.hr()
    C.info("改动什么时候生效：")
    C.info("· 图标和显示名 → 下次云端编译时生效（push 到 main 就开始编）")
    C.info("· 想在手机上看到新图标，装新包即可")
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
