#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""make_icon.py —— 按 app_identity.json 生成安卓启动图标。

你换图标的套路一直是固定的：一个底色 + 两行字（上面大、下面小）。
所以这里不搞花活，只吃那几个参数，产出全套尺寸的 PNG：

    mipmap-mdpi      48      mipmap-xhdpi     96
    mipmap-hdpi      72      mipmap-xxhdpi   144
    mipmap-xxxhdpi  192

同时生成自适应图标（Android 8+ 的圆形/方形/水滴裁切）需要的前景图，
否则新系统会把图标塞进一个白圈里，很难看。

用法：
    python tools/make_icon.py                    # 输出到 build/app_icons
    python tools/make_icon.py --out 某个目录
    python tools/make_icon.py --preview          # 额外存一张 256 的预览图

云端编译（.github/workflows/build-apk.yml）会自动调用它。
本机想先看看效果，需要 Pillow：`pip install pillow`。
"""

from __future__ import annotations

import argparse
import json
import os
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:  # pragma: no cover
    print("需要 Pillow 才能画图标：")
    print("    pip install pillow")
    print("（云端编译不需要你装，CI 里已经装好了）")
    sys.exit(2)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
IDENTITY = os.path.join(ROOT, "app_identity.json")

# 密度 → 传统图标边长 / 自适应前景边长（108dp）
DENSITIES = [
    ("mdpi", 48, 108),
    ("hdpi", 72, 162),
    ("xhdpi", 96, 216),
    ("xxhdpi", 144, 324),
    ("xxxhdpi", 192, 432),
]

FONT_CANDIDATES = [
    r"C:\Windows\Fonts\msyhbd.ttc",          # 微软雅黑 粗体
    r"C:\Windows\Fonts\msyh.ttc",
    r"C:\Windows\Fonts\simhei.ttf",          # 黑体
    r"C:\Windows\Fonts\Deng.ttf",            # 等线
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/System/Library/Fonts/PingFang.ttc",
]


def hex_rgb(s: str) -> tuple[int, int, int]:
    s = (s or "").strip().lstrip("#")
    if len(s) == 3:
        s = "".join(c * 2 for c in s)
    if len(s) != 6:
        raise ValueError(f"颜色格式不对：{s!r}，要 #RRGGBB")
    return int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16)


def pick_font(explicit: str) -> str:
    if explicit:
        if os.path.isfile(explicit):
            return explicit
        print(f"[警告] 指定的字体不存在：{explicit}")
    for p in FONT_CANDIDATES:
        if os.path.isfile(p):
            return p
    raise SystemExit("找不到可用字体，请在 app_identity.json 的 icon.font 里写一个字体文件路径")


def load_font(path: str, size: int) -> ImageFont.FreeTypeFont:
    size = max(6, int(size))
    try:
        return ImageFont.truetype(path, size, index=0)
    except Exception:
        return ImageFont.truetype(path, size)


def fit(draw: ImageDraw.ImageDraw, text: str, font_path: str,
        max_w: float, start: int) -> ImageFont.FreeTypeFont:
    """从 start 开始往小缩，直到这行字塞得进 max_w。"""
    size = max(6, int(start))
    while size > 6:
        f = load_font(font_path, size)
        if draw.textlength(text, font=f) <= max_w:
            return f
        size -= 1
    return load_font(font_path, 6)


def _text_h(draw: ImageDraw.ImageDraw, text: str, font) -> float:
    """一行字的实际高度（用字形包围盒，不含上下留白）。"""
    try:
        b = draw.textbbox((0, 0), text, font=font)
        return max(1.0, float(b[3] - b[1]))
    except Exception:
        return float(getattr(font, "size", 12))


def draw_icon(size: int, line1: str, line2: str, bg, fg,
              font_path: str, radius_ratio: float,
              content: float, rounded: bool) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    if bg is not None:
        if rounded and radius_ratio > 0:
            d.rounded_rectangle(
                [0, 0, size - 1, size - 1],
                radius=max(2, int(size * radius_ratio)),
                fill=bg,
            )
        else:
            d.rectangle([0, 0, size - 1, size - 1], fill=bg)

    box = size * content      # 可用的方形区域
    max_w = box * 0.90
    cx = size / 2.0

    if line2:
        f1 = fit(d, line1, font_path, max_w, box * 0.42)
        f2 = fit(d, line2, font_path, max_w, box * 0.27)
        h1 = _text_h(d, line1, f1)
        h2 = _text_h(d, line2, f2)
        gap = box * 0.10
        total = h1 + gap + h2
        top = (size - total) / 2.0
        # 两行当一整体垂直居中：上排中心、下排中心各算一次
        d.text((cx, top + h1 / 2.0), line1, font=f1, fill=fg, anchor="mm")
        d.text((cx, top + h1 + gap + h2 / 2.0), line2, font=f2, fill=fg, anchor="mm")
    else:
        f1 = fit(d, line1, font_path, max_w, box * 0.54)
        d.text((cx, size / 2), line1, font=f1, fill=fg, anchor="mm")

    return img


def main() -> int:
    ap = argparse.ArgumentParser(description="按 app_identity.json 生成启动图标")
    ap.add_argument("--out", default=os.path.join(ROOT, "build", "app_icons"),
                    help="输出目录（默认 build/app_icons）")
    ap.add_argument("--identity", default=IDENTITY)
    ap.add_argument("--preview", action="store_true", help="额外输出 256 预览图")
    args = ap.parse_args()

    with open(args.identity, encoding="utf-8") as f:
        cfg = json.load(f)

    icon = cfg.get("icon") or {}
    line1 = str(icon.get("line1") or cfg.get("name", "APP")).strip()
    line2 = str(icon.get("line2") or "").strip()
    bg = hex_rgb(icon.get("bg") or "#1B6EF3")
    fg = hex_rgb(icon.get("fg") or "#FFFFFF")
    radius_ratio = float(icon.get("radius", 0.22))
    font_path = pick_font(str(icon.get("font") or ""))

    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)

    print(f"字体  {font_path}")
    print(f"底色  {icon.get('bg','#1B6EF3')}   文字 {icon.get('fg','#FFFFFF')}")
    print(f"文字  {line1}" + (f" / {line2}" if line2 else ""))
    print(f"输出  {out}")

    for dense, size, fg_size in DENSITIES:
        folder = os.path.join(out, f"mipmap-{dense}")
        os.makedirs(folder, exist_ok=True)

        # 传统图标：带底色的圆角方块
        legacy = draw_icon(size, line1, line2, bg, fg, font_path,
                           radius_ratio, content=0.82, rounded=True)
        legacy.save(os.path.join(folder, "ic_launcher.png"))

        # 自适应图标前景：透明底，只留文字，内容缩到安全区内（不会被裁掉）
        fground = draw_icon(fg_size, line1, line2, None, fg, font_path,
                            radius_ratio, content=0.60, rounded=False)
        fground.save(os.path.join(folder, "ic_launcher_fg.png"))

        print(f"  mipmap-{dense:<8} {size:>3}px  + 前景 {fg_size:>3}px")

    # Android 8+ 的自适应图标声明
    anydpi = os.path.join(out, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w", encoding="utf-8") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@color/ic_launcher_background"/>\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_fg"/>\n'
            '</adaptive-icon>\n'
        )

    # 自适应图标用的底色
    values = os.path.join(out, "values")
    os.makedirs(values, exist_ok=True)
    with open(os.path.join(values, "colors.xml"), "w", encoding="utf-8") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<resources>\n"
            f'    <color name="ic_launcher_background">#{icon.get("bg", "#1B6EF3").lstrip("#")}</color>\n'
            "</resources>\n"
        )

    if args.preview:
        p = draw_icon(256, line1, line2, bg, fg, font_path, radius_ratio,
                      content=0.82, rounded=True)
        p.save(os.path.join(out, "preview.png"))
        print("  预览  preview.png")

    print("完成")
    return 0


if __name__ == "__main__":
    sys.exit(main())
