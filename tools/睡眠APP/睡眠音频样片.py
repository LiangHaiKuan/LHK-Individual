#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成一个"能听的"左右交替样片（用合成音模拟人声节奏）。

为什么用合成音而不是真语音
--------------------------
这台电脑上取不到中文 TTS（系统策略限制），所以没法生成真正的中文念白。
但这不影响验证**你想验证的那件事**：

    戴上耳机，能不能听出"左 左 右 右"在换边？每句之间静 4 秒对不对？

合成音（短促的"嘀"）反而有个好处：它没有语义，你的注意力不会被
"这个字念得怪不怪"带走，只会注意"声音在哪边"。

等手机 App 装上真机、用系统 TTS 念中文，再听一遍就知道真语音下
这个节奏舒不舒服。
"""
from __future__ import annotations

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

SR = 24000
HERE = os.path.dirname(os.path.abspath(__file__))
# 多套一层：脚本在 tools/睡眠APP/ 下面，往上两级才是仓库根
ROOT = os.path.dirname(os.path.dirname(HERE))
OUT_DIR = os.path.join(ROOT, "build", "sleep_check")


def click_tone(freq: float, seconds: float, amp: int = 9000):
    """一个带包络的短音，模仿"一个字"的音量轮廓。"""
    n = int(SR * seconds)
    out = []
    for i in range(n):
        t = i / SR
        # 起音 20ms、收尾 80ms 的梯形包络，听起来像"哒"而不是"嗡"
        env = 1.0
        if t < 0.02:
            env = t / 0.02
        elif t > seconds - 0.08:
            env = max(0.0, (seconds - t) / 0.08)
        out.append(int(amp * env * math.sin(2 * math.pi * freq * t)))
    return out


class Builder:
    def __init__(self):
        self.frames = []

    def add(self, pcm, gain_l=1.0, gain_r=1.0, fade_ms=8):
        n = len(pcm)
        ff = SR * fade_ms // 1000
        fi = max(0, min(ff, n // 2))
        for i in range(n):
            l = pcm[i] * gain_l
            r = pcm[i] * gain_r
            if i < fi and fi > 0:
                k = i / fi
                l *= k
                r *= k
            elif i >= n - fi and fi > 0:
                k = (n - 1 - i) / fi
                l *= k
                r *= k
            self.frames.append([max(-32768, min(32767, int(round(l)))),
                                max(-32768, min(32767, int(round(r))))])

    def silence(self, seconds):
        self.frames.extend([[0, 0]] * int(SR * seconds))

    def save(self, path):
        data = bytearray()
        for l, r in self.frames:
            data += struct.pack("<hh", l, r)
        with wave.open(path, "wb") as w:
            w.setnchannels(2)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes(bytes(data))


def main():
    os.makedirs(OUT_DIR, exist_ok=True)

    # 规则：每侧 2 句，句后停 4 秒（和 App 里的默认参数一致）
    # 音高按数字递增，方便你听出"在数数"而不是"重复同一个音"
    base = [392.0, 440.0, 494.0, 523.0]  # G4 A4 B4 C5

    print("=" * 62)
    print("生成左右交替样片（模拟每侧 2 句，句后静 4 秒）")
    print("=" * 62)

    for mode_name, strong, weak, delay in [
        ("强度-轻", 1.0, 0.25, 0.0),
        ("强度-中", 1.0, 0.08, 0.6),
        ("强度-重", 1.0, 0.0, 0.0),
    ]:
        b = Builder()
        plan = ["L", "L", "R", "R", "L", "L", "R", "R"]

        for idx, side in enumerate(plan):
            freq = base[idx % len(base)] * (1.0 if side == "L" else 1.06)
            pcm = click_tone(freq, 0.5)
            if side == "L":
                b.add(pcm, gain_l=strong, gain_r=weak)
            else:
                b.add(pcm, gain_l=weak, gain_r=strong)
            b.silence(4.0)

        path = os.path.join(OUT_DIR, f"交替_{mode_name}.wav")
        b.save(path)
        dur = len(b.frames) / SR
        size = os.path.getsize(path) / 1024
        print(f"  {mode_name:8s} → {os.path.basename(path)}  "
              f"{dur:.1f}s  {size:.0f}KB  弱侧={weak}  延迟={delay}ms")

    print()
    print("三个文件只有「弱侧音量」不同，听感差别就是：")
    print("  轻 —— 两边都听得见，只是偏一边（最接近真立体声）")
    print("  中 —— 基本只在一边（推荐先试这个）")
    print("  重 —— 完全单耳，另一边彻底没声")
    print()
    print(f"文件在：{OUT_DIR}")
    print("戴上耳机，从「中」开始听，先用 3 分钟版本判断节奏。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
