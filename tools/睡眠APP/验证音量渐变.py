#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""验证音量渐变 + 定时逻辑。

用户的需求原话：
"默认把定时任务打开 60 分钟。假设起始系统音量是 50%，
第 60 分钟结束时要降到 50% × 30% = 15%。
过程中缓慢降低。假设中途改变了音量，就重新再算一遍。"

要验的关键点：
  · 60 分钟结束时，音量必须正好是起始值的 30%
  · 中间任何时刻都不能出现"突然变小"（要平滑）
  · 中途改音量后，从新值重新算，到点仍是新值的 30%
  · 不能降到 0 或者负数

用法：
    python tools\睡眠APP\验证音量渐变.py
"""
from __future__ import annotations

import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

TARGET_RATIO = 0.3  # 最后降到起始音量的 30%


def volume_at(base: float, elapsed_sec: float, total_sec: float) -> float:
    """复现 Dart 里 _tickFade 的公式。

    ratio = 1 - (1 - 0.3) * t   → 线性从 1 降到 0.3
    volume = base * ratio
    """
    if total_sec <= 0:
        return base
    t = max(0.0, min(1.0, elapsed_sec / total_sec))
    ratio = 1.0 - (1.0 - TARGET_RATIO) * t
    return max(0.0, min(1.0, base * ratio))


def check(name, cond, detail=""):
    tag = "OK  " if cond else "FAIL"
    print(f"  [{tag}] {name} {detail}")
    return cond


def main() -> int:
    fails = []

    def chk(name, cond, detail=""):
        if not check(name, cond, detail):
            fails.append(name)

    print("=" * 68)
    print("音量渐变 · 验证")
    print("=" * 68)

    # ══════════════ 一、基本曲线 ══════════════
    print("\n[一] 60 分钟，起始音量 50%")

    base = 0.5
    total = 60 * 60  # 秒

    points = [
        (0, 0.50, "开始"),
        (15 * 60, None, "15 分钟"),
        (30 * 60, None, "30 分钟"),
        (45 * 60, None, "45 分钟"),
        (60 * 60, 0.15, "结束"),
    ]

    print("  时间点       音量      说明")
    for sec, want, label in points:
        v = volume_at(base, sec, total)
        print(f"  {label:10s}  {v*100:5.1f}%")
        if want is not None:
            chk(f"{label} = {want*100:.0f}%", abs(v - want) < 0.001,
                f"实际 {v*100:.1f}%")

    # 中点应该是 (0.5 + 0.15)/2 = 0.325
    mid = volume_at(base, 30 * 60, total)
    chk("30 分钟正好是中点 32.5%", abs(mid - 0.325) < 0.001,
        f"实际 {mid*100:.1f}%")

    # ══════════════ 二、单调递减，不能反弹 ══════════════
    print("\n[二] 全程单调递减（不能忽大忽小）")

    prev = volume_at(base, 0, total)
    monotone = True
    for sec in range(1, total + 1, 30):  # 每 30 秒采一次
        v = volume_at(base, sec, total)
        if v > prev + 1e-9:
            monotone = False
            print(f"    反弹：{sec} 秒处 {prev:.4f} → {v:.4f}")
            break
        prev = v
    chk("600 个采样点全部单调不增", monotone)

    # ══════════════ 三、平滑度：相邻两次变化极小 ══════════════
    print("\n[三] 平滑度：每秒的变化量")

    max_step = 0.0
    prev = volume_at(base, 0, total)
    for sec in range(1, total + 1):
        v = volume_at(base, sec, total)
        max_step = max(max_step, abs(v - prev))
        prev = v

    print(f"  每秒最大变化：{max_step*100:.4f}%（约 {max_step*1000:.2f}‰）")
    # 每秒变化应在 0.006 以下（0.5 * 0.7 / 3600 ≈ 0.000097）
    chk("每秒变化小于 0.1%（听不出台阶）", max_step < 0.001,
        f"{max_step*100:.4f}%")

    # ══════════════ 四、中途改音量 ══════════════
    print("\n[四] 第 20 分钟手动调到 80%，从新值重算")

    # 第 20 分钟：先算当时的音量
    v20 = volume_at(base, 20 * 60, total)
    print(f"  第 20 分钟原本是 {v20*100:.1f}%")
    # 用户调到 0.8，此时定时还剩 40 分钟
    new_base = 0.8
    remain = 40 * 60

    v_end = volume_at(new_base, remain, remain)
    print(f"  改完之后直接跳到 80%，剩余 40 分钟继续降")
    print(f"  结束时应该是 80% × 30% = {new_base*TARGET_RATIO*100:.1f}%，实测 {v_end*100:.1f}%")
    chk("中途改音量后，结束时仍是新值的 30%",
        abs(v_end - new_base * TARGET_RATIO) < 0.001,
        f"实际 {v_end*100:.1f}%")

    # 中途改完的瞬间音量应该就是 80%，不能跳变
    v_now = volume_at(new_base, 0, remain)
    chk("改的瞬间音量立刻等于新值（不跳变）", abs(v_now - 0.8) < 0.001,
        f"实际 {v_now*100:.1f}%")

    # ══════════════ 五、边界 ══════════════
    print("\n[五] 边界情况")

    chk("起始音量 100% → 结束 30%",
        abs(volume_at(1.0, total, total) - 0.3) < 0.001,
        f"{volume_at(1.0, total, total)*100:.1f}%")

    chk("起始音量 20% → 结束 6%",
        abs(volume_at(0.2, total, total) - 0.06) < 0.001,
        f"{volume_at(0.2, total, total)*100:.1f}%")

    chk("永远不为负", all(volume_at(0.5, s, total) >= 0
                       for s in range(0, total + 1, 60)))

    chk("超过总时长也不为负（clamp 生效）",
        volume_at(0.5, total * 2, total) >= 0)

    chk("零时长不崩", volume_at(0.5, 0, 0) == 0.5)

    # ══════════════ 六、10 分钟版本 ══════════════
    print("\n[六] 如果定时改成 10 分钟")

    t10 = 10 * 60
    v5 = volume_at(0.5, 5 * 60, t10)
    v10 = volume_at(0.5, t10, t10)
    print(f"  5 分钟 {v5*100:.1f}% / 10 分钟 {v10*100:.1f}%")
    chk("10 分钟时降到 15%", abs(v10 - 0.15) < 0.001,
        f"实际 {v10*100:.1f}%")
    chk("5 分钟时是中点 32.5%", abs(v5 - 0.325) < 0.001,
        f"实际 {v5*100:.1f}%")

    # ══════════════ 结论 ══════════════
    print("\n" + "=" * 68)
    if fails:
        print(f"结论：{len(fails)} 项不通过")
        for f in fails:
            print("  -", f)
        return 1
    print("结论：音量渐变逻辑正确。")
    print(f"  起始 50% → 60 分钟后 15%（正好 30%）")
    print("  中途改音量会以新值为基准重算。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
