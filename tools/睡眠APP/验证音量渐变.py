#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""验证音量渐变 + 定时逻辑。

用户的需求原话：
"默认把定时任务打开 60 分钟。假设起始音量是 50%，
第 60 分钟结束时要把音量降 30%，就是说在 50% 的基础上再降 30%，
应该是 35% 的音量。"

⚠️ 这里有个我第一版理解错的地方：

  "降 30%" 有两种理解，差别巨大：
    ① 变成原来的 30%   →  50% × 0.3 = 15%   ← 我第一版写错了
    ② 减少 30%         →  50% × 0.7 = 35%   ← 用户真正要的

  用户明确确认是 ②：剩 70%，也就是在起始音量基础上下降 30%。

要验的关键点：
  · 50% 起始 → 结束时正好 35%
  · 80% 起始 → 结束时正好 56%（按比例降，不是固定减 30）
  · 全程平滑单调，不能忽大忽小
  · 中途改音量后，从新值重新算，到点仍是新值的 70%
  · 不会降到负数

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

# 这一轮总共"下降"多少（相对起始音量）。
# 0.3 = 降 30%，剩 70%。
DROP_RATIO = 0.3
# 结束时剩下的比例 = 1 - 0.3 = 0.7
END_RATIO = 1.0 - DROP_RATIO


def volume_at(base: float, elapsed_sec: float, total_sec: float) -> float:
    """复现 Dart 里 _tickFade 的公式。

    ratio = 1 - 0.3 * t       → 线性从 1.0 降到 0.7
    volume = base * ratio
    """
    if total_sec <= 0:
        return base
    t = max(0.0, min(1.0, elapsed_sec / total_sec))
    ratio = 1.0 - DROP_RATIO * t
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
    print(f"算法：在起始音量基础上下降 {DROP_RATIO*100:.0f}%，"
          f"剩 {END_RATIO*100:.0f}%")
    print("=" * 68)

    # ══════════════ 一、基本曲线（用户给的核心例子）══════════════
    print("\n[一] 60 分钟，起始音量 50% → 结束应该是 35%")

    base = 0.5
    total = 60 * 60  # 秒

    print("  时间点       音量      说明")
    points = [
        (0, 0.50, "开始"),
        (15 * 60, None, "15 分钟"),
        (30 * 60, None, "30 分钟"),
        (45 * 60, None, "45 分钟"),
        (60 * 60, 0.35, "结束"),
    ]
    for sec, want, label in points:
        v = volume_at(base, sec, total)
        print(f"  {label:10s}  {v*100:5.1f}%")
        if want is not None:
            chk(f"{label} = {want*100:.0f}%", abs(v - want) < 0.001,
                f"实际 {v*100:.1f}%")

    # 中点：50% 和 35% 的中间 = 42.5%
    mid = volume_at(base, 30 * 60, total)
    chk("30 分钟正好是中点 42.5%", abs(mid - 0.425) < 0.001,
        f"实际 {mid*100:.1f}%")

    # ══════════════ 二、80% 起始（验证按比例降）══════════════
    print("\n[二] 起始 80% → 结束应该是 56%（按比例，不是固定减 30）")

    v80 = volume_at(0.8, total, total)
    print(f"  80% × 70% = {0.8*END_RATIO*100:.1f}%，实测 {v80*100:.1f}%")
    chk("80% → 56%", abs(v80 - 0.56) < 0.001, f"实际 {v80*100:.1f}%")
    chk("不是固定减 30 个点（那样会是 50%）", abs(v80 - 0.50) > 0.01,
        "如果这里是 50% 说明走错算法了")

    # ══════════════ 三、单调递减 ══════════════
    print("\n[三] 全程单调递减（不能忽大忽小）")

    prev = volume_at(base, 0, total)
    monotone = True
    for sec in range(1, total + 1, 30):
        v = volume_at(base, sec, total)
        if v > prev + 1e-9:
            monotone = False
            print(f"    反弹：{sec} 秒处 {prev:.4f} → {v:.4f}")
            break
        prev = v
    chk("1200 个采样点全部单调不增", monotone)

    # ══════════════ 四、平滑度 ══════════════
    print("\n[四] 平滑度：每秒的变化量")

    max_step = 0.0
    prev = volume_at(base, 0, total)
    for sec in range(1, total + 1):
        v = volume_at(base, sec, total)
        max_step = max(max_step, abs(v - prev))
        prev = v

    print(f"  每秒最大变化：{max_step*100:.4f}%")
    chk("每秒变化小于 0.01%（听不出台阶）", max_step < 0.0001,
        f"{max_step*100:.4f}%")

    # ══════════════ 五、中途改音量 ══════════════
    print("\n[五] 第 20 分钟手动调到 80%，从新值重算")

    v20 = volume_at(base, 20 * 60, total)
    print(f"  第 20 分钟原本是 {v20*100:.1f}%")
    new_base = 0.8
    remain = 40 * 60

    v_end = volume_at(new_base, remain, remain)
    print(f"  改完之后跳到 80%，剩余 40 分钟继续降")
    print(f"  结束时应该是 80% × 70% = {new_base*END_RATIO*100:.1f}%，"
          f"实测 {v_end*100:.1f}%")
    chk("中途改音量后，结束时仍是新值的 70%",
        abs(v_end - new_base * END_RATIO) < 0.001,
        f"实际 {v_end*100:.1f}%")

    v_now = volume_at(new_base, 0, remain)
    chk("改的瞬间音量立刻等于新值（不跳变）", abs(v_now - 0.8) < 0.001,
        f"实际 {v_now*100:.1f}%")

    # ══════════════ 六、边界 ══════════════
    print("\n[六] 边界情况")

    chk("起始 100% → 结束 70%",
        abs(volume_at(1.0, total, total) - 0.70) < 0.001,
        f"{volume_at(1.0, total, total)*100:.1f}%")

    chk("起始 20% → 结束 14%",
        abs(volume_at(0.2, total, total) - 0.14) < 0.001,
        f"{volume_at(0.2, total, total)*100:.1f}%")

    chk("永远不为负", all(volume_at(0.5, s, total) >= 0
                       for s in range(0, total + 1, 60)))

    chk("零时长不崩", volume_at(0.5, 0, 0) == 0.5)

    # ══════════════ 七、10 分钟版本 ══════════════
    print("\n[七] 如果定时改成 10 分钟（起始 50%）")

    t10 = 10 * 60
    v5 = volume_at(0.5, 5 * 60, t10)
    v10 = volume_at(0.5, t10, t10)
    print(f"  5 分钟 {v5*100:.1f}% / 10 分钟 {v10*100:.1f}%")
    chk("10 分钟时降到 35%", abs(v10 - 0.35) < 0.001,
        f"实际 {v10*100:.1f}%")
    chk("5 分钟时是中点 42.5%", abs(v5 - 0.425) < 0.001,
        f"实际 {v5*100:.1f}%")

    # ══════════════ 结论 ══════════════
    print("\n" + "=" * 68)
    if fails:
        print(f"结论：{len(fails)} 项不通过")
        for f in fails:
            print("  -", f)
        return 1
    print("结论：音量渐变逻辑正确。")
    print("  起始 50% → 60 分钟后 35%（降 30%，剩 70%）")
    print("  起始 80% → 60 分钟后 56%（按比例降，不是固定减 30 个点）")
    print("  中途改音量会以新值为基准重算。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
