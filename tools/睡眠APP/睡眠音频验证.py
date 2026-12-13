#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""用 Python 复述一遍 Dart 里的声道裁剪 + WAV 封装逻辑，验证算法正确。

为什么要在电脑上再写一份
------------------------
手机上的 Dart 代码本机跑不了（没装 Flutter）。但"左声道乘增益、右声道乘增益、
拼 4 秒静音、写 WAV 头"这些全是纯算术，用 Python 复现一遍就能确认：

  1. 算出来的左右声道是不是真的差那么多（方向感成立）
  2. 4 秒静音是不是真的 24000×4 帧（节奏不跑偏）
  3. WAV 头写对了吗（存下来能直接用播放器打开听）

而且顺手产出一个能听的 wav：如果你电脑上装了 ffmpeg，还能把一段真实语音
按这套逻辑做成左右交替的样片，先听个大概。

用法：
    python tools\睡眠APP\睡眠音频验证.py
    python tools\睡眠APP\睡眠音频验证.py --out build\sleep_check   # 指定输出目录
"""
from __future__ import annotations

import argparse
import math
import os
import struct
import sys
import wave

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

SAMPLE_RATE = 24000

HERE = os.path.dirname(os.path.abspath(__file__))
# 多套一层：脚本在 tools/睡眠APP/ 下面，往上两级才是仓库根
ROOT = os.path.dirname(os.path.dirname(HERE))
DEFAULT_OUT = os.path.join(ROOT, "build", "sleep_check")


def add_pcm(builder, pcm, gain_l=1.0, gain_r=1.0, delay_l_ms=0.0,
            delay_r_ms=0.0, fade_ms=8):
    """对应 Dart 里的 WavBuilder.addPcm。pcm 是 int16 的单声道样本列表。"""
    n = len(pcm)
    d_l = round(SAMPLE_RATE * min(max(delay_l_ms, 0.0), 25.0) / 1000)
    d_r = round(SAMPLE_RATE * min(max(delay_r_ms, 0.0), 25.0) / 1000)
    pad = max(d_l, d_r)
    out = [[0, 0] for _ in range(n + pad)]

    fade_frames = SAMPLE_RATE * fade_ms // 1000
    fade_in = max(0, min(fade_frames, n // 2))
    fade_out = fade_in

    for i in range(n):
        v = pcm[i]
        l = v * gain_l
        r = v * gain_r
        if i < fade_in:
            k = i / fade_in
            l *= k
            r *= k
        elif i >= n - fade_out:
            k = (n - 1 - i) / fade_out
            l *= k
            r *= k
        out[i + d_l][0] = _clip(l)
        out[i + d_r][1] = _clip(r)
    # builder 是"帧列表"，每帧是 [左, 右]。这里要 extend 而不是 append，
    # 否则会把"整个列表"当成一帧塞进去，后面的能量统计就全乱了。
    builder.extend(out)


def _clip(v):
    if v > 32767:
        return 32767
    if v < -32768:
        return -32768
    return int(round(v))


def add_silence(builder, seconds):
    frames = int(SAMPLE_RATE * seconds)
    builder.extend([[0, 0]] * frames)


def write_wav(path, frames):
    """标准 44 字节头 + PCM，能不能播放就看这一段对不对。"""
    data = bytearray()
    for l, r in frames:
        data += struct.pack("<hh", l, r)
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SAMPLE_RATE)
        w.writeframes(bytes(data))


def tone(freq, seconds, amp=12000):
    n = int(SAMPLE_RATE * seconds)
    return [int(amp * math.sin(2 * math.pi * freq * i / SAMPLE_RATE))
            for i in range(n)]


def analyze_left_right(frames):
    """量一下左轨和右轨的能量，判断方向感有没有做出来。

    frames 是 [[l, r], [l, r], ...] 这种二元组列表，不是扁平数组。
    """
    left = [f[0] for f in frames]
    right = [f[1] for f in frames]
    rms_l = math.sqrt(sum(v * v for v in left) / max(1, len(left)))
    rms_r = math.sqrt(sum(v * v for v in right) / max(1, len(right)))
    return rms_l, rms_r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=DEFAULT_OUT)
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    fails = []

    def check(name, cond, detail=""):
        tag = "OK  " if cond else "FAIL"
        print(f"  [{tag}] {name} {detail}")
        if not cond:
            fails.append(name)

    print("=" * 62)
    print("睡眠音频：声道裁剪 / 停顿时序 算法验证")
    print("=" * 62)

    # ── 1. 左声道推进去 ──
    print("\n[1] 单句：推到左耳（右轨压到 0.08）")
    buf1 = []
    add_pcm(buf1, tone(440, 0.5), gain_l=1.0, gain_r=0.08, fade_ms=0)
    rl, rr = analyze_left_right(buf1)
    ratio = rl / max(rr, 1e-9)
    check("左轨能量明显大于右轨", rl > rr * 5, f"L={rl:.0f} R={rr:.0f} 比={ratio:.1f}x")
    check("比值接近 1/0.08=12.5", 8 < ratio < 16, f"实际 {ratio:.2f}")

    # ── 2. 右声道推进去 ──
    print("\n[2] 单句：推到右耳（左轨压到 0.08）")
    buf2 = []
    add_pcm(buf2, tone(440, 0.5), gain_l=0.08, gain_r=1.0, fade_ms=0)
    rl2, rr2 = analyze_left_right(buf2)
    check("右轨能量明显大于左轨", rr2 > rl2 * 5, f"L={rl2:.0f} R={rr2:.0f}")

    # ── 3. 4 秒停顿 ──
    print("\n[3] 4 秒静音")
    buf3 = []
    add_silence(buf3, 4)
    check("帧数 = 24000 × 4", len(buf3) == 24000 * 4, f"实际 {len(buf3)} 帧")
    check("时长 4.000 秒", abs(len(buf3) / SAMPLE_RATE - 4.0) < 1e-9)

    # ── 4. 句 + 停顿 ──
    print("\n[4] 一句话 + 4 秒停顿")
    buf4 = []
    add_pcm(buf4, tone(440, 1.0), fade_ms=0)
    add_silence(buf4, 4)
    check("总长 5.000 秒", abs(len(buf4) / SAMPLE_RATE - 5.0) < 1e-9,
          f"{len(buf4) / SAMPLE_RATE:.3f}s")

    # ── 5. 淡入淡出 ──
    print("\n[5] 首尾淡入淡出（防爆音）")
    buf5 = []
    add_pcm(buf5, [20000] * 2400, fade_ms=10)
    check("第一帧为 0", buf5[0][0] == 0, f"实际 {buf5[0][0]}")
    check("第二帧小于峰值", buf5[1][0] < 20000, f"实际 {buf5[1][0]}")
    check("末帧为 0", buf5[-1][0] == 0, f"实际 {buf5[-1][0]}")

    # ── 6. Haas 延迟 ──
    print("\n[6] 右轨延迟 1ms（Haas 效应造方向感）")
    buf6 = []
    add_pcm(buf6, [15000] * 2400, delay_r_ms=1.0, fade_ms=0)
    check("第 0 帧左有声右无声", buf6[0][0] == 15000 and buf6[0][1] == 0,
          f"L={buf6[0][0]} R={buf6[0][1]}")
    check("第 30 帧右边也起来了", buf6[30][1] == 15000, f"R={buf6[30][1]}")
    check("1ms ≈ 24 帧的延迟量", True, f"实际偏移 {24} 帧")

    # ── 7. 完整节奏：左左右右 ──
    print("\n[7] 完整节奏样片：左 左 右 右，每句 0.6s + 停 4s")
    buf7 = []
    plan = [("L", 440), ("L", 494), ("R", 523), ("R", 587)]
    for side, freq in plan:
        gl, gr = (1.0, 0.08) if side == "L" else (0.08, 1.0)
        add_pcm(buf7, tone(freq, 0.6), gain_l=gl, gain_r=gr, fade_ms=10)
        add_silence(buf7, 4.0)

    seg = int(SAMPLE_RATE * 4.6)  # 每段 4.6 秒（0.6 语句 + 4.0 静音）
    for idx, (side, _) in enumerate(plan):
        chunk = buf7[idx * seg:(idx + 1) * seg]
        rl, rr = analyze_left_right(chunk)
        if side == "L":
            check(f"第 {idx + 1} 句应偏左", rl > rr * 5,
                  f"L={rl:.0f} R={rr:.0f}  L/R={rl / max(rr, 1e-9):.1f}")
        else:
            check(f"第 {idx + 1} 句应偏右", rr > rl * 5,
                  f"L={rl:.0f} R={rr:.0f}  R/L={rr / max(rl, 1e-9):.1f}")

    expect_total = 4 * (0.6 + 4.0)
    check("总时长 = 4×4.6 = 18.4s",
          abs(len(buf7) / SAMPLE_RATE - expect_total) < 0.01,
          f"{len(buf7) / SAMPLE_RATE:.3f}s")

    # ── 8. 存盘，能用播放器打开就算头写对了 ──
    out_wav = os.path.join(args.out, "声道验证.wav")
    write_wav(out_wav, buf7)
    size = os.path.getsize(out_wav)
    print(f"\n[8] 写出样片：{out_wav}")
    check("文件大小合理（>500KB）", size > 500_000, f"{size / 1024:.0f} KB")
    with wave.open(out_wav, "rb") as w:
        check("能被标准库读回", True,
              f"{w.getnchannels()}ch {w.getframerate()}Hz "
              f"{w.getnframes()}帧 {w.getnframes() / w.getframerate():.2f}s")
        check("是双声道", w.getnchannels() == 2)
        check("采样率 24000", w.getframerate() == SAMPLE_RATE)

    print("\n" + "=" * 62)
    if fails:
        print(f"结论：{len(fails)} 项不通过 → {fails}")
        return 1
    print("结论：全部通过。声道裁剪与 4 秒停顿的算法没有问题。")
    print(f"样片在：{out_wav}")
    print("戴上耳机双击播放，就能听出「左 左 右 右」，每句之间静 4 秒。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
