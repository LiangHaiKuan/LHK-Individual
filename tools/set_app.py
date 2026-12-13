#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""set_app.py —— 一条命令改 App 的名字 / 图标 / 版本。

AI 或者你自己换项目时，只跑这个，不要手改一堆文件：
    python tools/set_app.py --name "扫码校准" --line1 扫码 --line2 校准 --bg "#0F9D58"
    python tools/set_app.py --name "电池校准" --line1 电池 --line2 校准 --bg "#E8590C" --fg "#FFFFFF"
    python tools/set_app.py --bump            # 版本号 +0.1（1.1.0 → 1.2.0）
    python tools/set_app.py --show            # 看当前配置
    python tools/set_app.py --name "新项目" --package scan_cal --org com.lhk

它会改：
    app_identity.json          ← 唯一事实来源（云端编译读它）
    pubspec.yaml 的 version    ← 手机上显示的版本号

然后你 push，云端就会用新名字/新图标编译。

注意：改 --package 会同时改 pubspec 的 name 和安卓包名（applicationId），
两个 App 才能同时装在一台手机上。改完代码里的 import 要用 `package:新名字/`。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
IDENTITY = os.path.join(ROOT, "app_identity.json")
PUBSPEC = os.path.join(ROOT, "pubspec.yaml")


def load(path: str) -> dict:
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def save(path: str, data: dict) -> None:
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")


def show(cfg: dict, version: str, build: str) -> None:
    ic = cfg.get("icon") or {}
    print("当前配置")
    print(f"  显示名    {cfg.get('name')}")
    print(f"  包名      {cfg.get('org')}.{cfg.get('package')}")
    print(f"  版本      {version}  (构建号 {build})")
    print(f"  图标底色  {ic.get('bg')}")
    print(f"  图标文字  {ic.get('line1')} / {ic.get('line2') or '（单行）'}")
    print(f"  文字颜色  {ic.get('fg')}")
    print(f"  字体      {ic.get('font') or '（自动找系统的微软雅黑/思源黑体）'}")


def read_pubspec_version() -> tuple[str, str]:
    with open(PUBSPEC, encoding="utf-8") as f:
        text = f.read()
    m = re.search(r"^version:\s*([0-9][^\s+]*)\+(\d+)", text, re.M)
    if not m:
        return "0.0.0", "0"
    return m.group(1), m.group(2)


def write_pubspec_version(name: str, build: str) -> None:
    with open(PUBSPEC, encoding="utf-8") as f:
        text = f.read()
    text = re.sub(r"^version:.*$", f"version: {name}+{build}", text, count=1, flags=re.M)
    with open(PUBSPEC, "w", encoding="utf-8") as f:
        f.write(text)


def write_pubspec_name(new_name: str) -> None:
    with open(PUBSPEC, encoding="utf-8") as f:
        text = f.read()
    text = re.sub(r"^name:\s*\S+", f"name: {new_name}", text, count=1, flags=re.M)
    with open(PUBSPEC, "w", encoding="utf-8") as f:
        f.write(text)


def bump(version: str) -> str:
    parts = version.split(".")
    while len(parts) < 3:
        parts.append("0")
    try:
        major, minor = int(parts[0]), int(parts[1])
    except ValueError:
        raise SystemExit(f"版本号看不懂：{version}")
    return f"{major}.{minor + 1}.0"


def main() -> int:
    ap = argparse.ArgumentParser(description="改 App 显示名 / 图标 / 版本")
    ap.add_argument("--name", help="桌面显示的名字")
    ap.add_argument("--line1", help="图标第一行大字")
    ap.add_argument("--line2", help="图标第二行小字（留空则单行）")
    ap.add_argument("--bg", help="图标底色 #RRGGBB")
    ap.add_argument("--fg", help="图标文字颜色 #RRGGBB")
    ap.add_argument("--font", help="字体文件路径（留空自动找）")
    ap.add_argument("--radius", type=float, help="圆角比例 0~0.5，默认 0.22")
    ap.add_argument("--package", help="pubspec 名 / 安卓包名后缀（小写字母下划线）")
    ap.add_argument("--org", help="包名前缀，比如 com.lhk")
    ap.add_argument("--version", help="直接指定版本号，比如 1.3.0")
    ap.add_argument("--bump", action="store_true", help="版本号 +0.1")
    ap.add_argument("--show", action="store_true", help="只看当前配置")
    args = ap.parse_args()

    # 允许用环境变量传参：bat 里套引号很麻烦，写成 set APP_NAME=xxx 更稳
    env = os.environ
    if not args.name:
        args.name = env.get("APP_NAME") or None
    if not args.line1:
        args.line1 = env.get("ICON_LINE1") or None
    if not args.line2:
        args.line2 = env.get("ICON_LINE2") or None
    if not args.bg:
        args.bg = env.get("ICON_BG") or None
    if not args.fg:
        args.fg = env.get("ICON_FG") or None

    cfg = load(IDENTITY)
    version, build = read_pubspec_version()

    nothing = not any([args.name, args.line1, args.line2, args.bg, args.fg,
                       args.package, args.org, args.version, args.bump,
                       args.font, args.radius])

    if args.show or (len(sys.argv) == 1 and nothing):
        show(cfg, version, build)
        return 0

    changed: list[str] = []

    if args.name:
        cfg["name"] = args.name.strip()
        changed.append(f"显示名 → {cfg['name']}")

    if args.package:
        pkg = args.package.strip()
        if not re.fullmatch(r"[a-z][a-z0-9_]*", pkg):
            raise SystemExit("包名只能用「小写字母、数字、下划线」，且以字母开头")
        old = cfg.get("package")
        cfg["package"] = pkg
        write_pubspec_name(pkg)
        changed.append(f"包名 → {cfg.get('org')}.{pkg}")
        if old and old != pkg:
            changed.append(f"  提醒：原包名 {old}，新包会装成另一个 App（旧的可卸载）")

    if args.org:
        cfg["org"] = args.org.strip()
        changed.append(f"包名前缀 → {cfg['org']}")

    icon = cfg.setdefault("icon", {})
    if args.line1 is not None:
        icon["line1"] = args.line1
        changed.append(f"图标第一行 → {args.line1}")
    if args.line2 is not None:
        icon["line2"] = args.line2
        changed.append(f"图标第二行 → {args.line2 or '（空，单行显示）'}")
    if args.bg:
        icon["bg"] = args.bg
        changed.append(f"底色 → {args.bg}")
    if args.fg:
        icon["fg"] = args.fg
        changed.append(f"文字色 → {args.fg}")
    if args.font is not None:
        icon["font"] = args.font
        changed.append(f"字体 → {args.font or '（自动）'}")
    if args.radius is not None:
        icon["radius"] = args.radius
        changed.append(f"圆角 → {args.radius}")

    if args.version:
        version = args.version.strip()
        write_pubspec_version(version, build)
        cfg["version"] = version
        changed.append(f"版本 → {version}")
    elif args.bump:
        version = bump(version)
        write_pubspec_version(version, build)
        cfg["version"] = version
        changed.append(f"版本 → {version}（+0.1）")

    save(IDENTITY, cfg)

    print("已更新")
    for c in changed:
        print("  " + c)
    print()
    print("下一步：")
    print("  git add -A && git commit -m \"chore: 改名为 %s\"" % cfg.get("name"))
    print("  git push        # 云端自动编译，产物里就是新名字新图标")
    return 0


if __name__ == "__main__":
    sys.exit(main())
