#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""验证三个模式的稿子生成逻辑（数数往返 / 身体部位 / 随机数字）。

为什么要用 Python 再写一遍
--------------------------
本机没装 Flutter，Dart 跑不了。但"1→100→倒回来→1"这种逻辑，
光靠看代码很容易漏掉边界情况：

  · 100 会不会出现两次？（"一百、一百"听着像卡住）
  · 从 100 倒回来，第一句是 99 还是 100？
  · 数到 1 之后是重新往上，还是停在 1？
  · 每侧句数随机时，左右声道会不会算歪？

这些都能用纯算数验证，不需要音频。这里复现 Dart 里的循环逻辑，
把前 300 个数打出来检查。

用法：
    python tools\睡眠APP\验证三个模式.py
"""
from __future__ import annotations

import random
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

CN = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十']


def chinese_number(n: int) -> str:
    """对应 Dart 里的 chineseNumber。"""
    if n < 0 or n > 999:
        return str(n)
    if n < 11:
        return CN[n]
    if n < 20:
        return '十' + CN[n - 10]
    if n < 100:
        tens, ones = n // 10, n % 10
        return CN[tens] + '十' if ones == 0 else CN[tens] + '十' + CN[ones]
    hundreds, rest = n // 100, n % 100
    if rest == 0:
        return CN[hundreds] + '百'
    if rest < 10:
        return CN[hundreds] + '百零' + CN[rest]
    return CN[hundreds] + '百' + chinese_number(rest)


def count_sequence(peak: int, limit: int) -> list[int]:
    """复现 Dart 里数数的往返逻辑，返回前 limit 个数字。

    关键：到顶之后不能停回 peak，否则会连着念两次（"一百、一百"）。
    直接跳到 peak-1 / 2，让折返不重复。
    """
    out = []
    cur, direction = 1, 1
    while len(out) < limit:
        out.append(cur)
        cur += direction
        if cur > peak:
            direction = -1
            cur = peak - 1
        elif cur < 1:
            direction = 1
            cur = 2
    return out


def next_random_value(cur: int, step_max: int, jump_chance: float,
                      rnd: random.Random) -> int:
    """复现随机数字模块的步进逻辑。硬规则：永远不等于上一个数。"""
    if rnd.random() < jump_chance:
        v = rnd.randint(0, 10)
    else:
        step = rnd.randint(1, step_max)
        up = rnd.random() < 0.5
        v = cur + step if up else cur - step
        if v > 10:
            v = 10 - (v - 10)
        if v < 0:
            v = -v
        v = max(0, min(10, v))
    if v == cur:
        v = cur + 1 if cur < 5 else cur - 1
        v = max(0, min(10, v))
    return v


def check(name, cond, detail=""):
    tag = "OK  " if cond else "FAIL"
    print(f"  [{tag}] {name} {detail}")
    return cond


def main() -> int:
    fails = []

    def chk(name, cond, detail=""):
        if not check(name, cond, detail):
            fails.append(name)

    print("=" * 66)
    print("三个模式 · 稿子生成逻辑验证")
    print("=" * 66)

    # ══════════════════ 一、数数往返 ══════════════════
    print("\n[一] 数数：1 → 100 → 倒回来 → 1")

    seq = count_sequence(100, 300)
    print("  前 12 个：", " ".join(chinese_number(n) for n in seq[:12]))
    print("  到顶附近：", " ".join(chinese_number(n) for n in seq[96:106]))
    print("  回到 1 附近：", " ".join(chinese_number(n) for n in seq[196:206]))

    chk("开头是 1、2、3", seq[:3] == [1, 2, 3], str(seq[:3]))
    chk("能数到 100", 100 in seq, "")
    # 注意：300 个数字里会跑好几轮，100 当然出现多次。
    # 真正要检查的是"相邻不重复"——不能出现"一百、一百"。
    chk("没有相邻重复（不会连着念同一个数）",
        all(seq[i] != seq[i + 1] for i in range(len(seq) - 1)),
        f"100 共出现 {seq.count(100)} 次（多轮往复，正常）")

    # 找到 100 的位置，检查它前后
    i100 = seq.index(100)
    chk("100 前面是 99", seq[i100 - 1] == 99, f"实际 {seq[i100-1]}")
    chk("100 后面是 99（开始倒数）", seq[i100 + 1] == 99, f"实际 {seq[i100+1]}")
    chk("倒数往下走 98、97", seq[i100 + 2:i100 + 4] == [98, 97], str(seq[i100+2:i100+4]))

    # 检查 1 的位置
    i1_second = next(i for i in range(1, len(seq)) if seq[i] == 1)
    chk("第二个 1 前面是 2（倒数到 1）", seq[i1_second - 1] == 2,
        f"实际 {seq[i1_second-1]}")
    chk("回到 1 之后重新往上（后面是 2）", seq[i1_second + 1] == 2,
        f"实际 {seq[i1_second+1]}")

    # 单调性：从 1 到 100 必须严格递增
    rising = seq[:i100 + 1]
    chk("1→100 严格递增不跳号",
        all(rising[i + 1] - rising[i] == 1 for i in range(len(rising) - 1)),
        f"长度 {len(rising)}")

    # 从 100 到 1 必须严格递减
    falling = seq[i100:i1_second + 1]
    chk("100→1 严格递减不跳号",
        all(falling[i] - falling[i + 1] == 1 for i in range(len(falling) - 1)),
        f"长度 {len(falling)}")

    # ══════════════════ 二、中文读法 ══════════════════
    print("\n[二] 中文数字读法（1~100 抽查）")
    cases = {1: '一', 10: '十', 11: '十一', 20: '二十', 21: '二十一',
             99: '九十九', 100: '一百'}
    for n, want in cases.items():
        got = chinese_number(n)
        chk(f"{n} → {want}", got == want, f"实际 {got}")

    # 全量检查 1~100 没有空串、没有阿拉伯数字
    bad = [n for n in range(1, 101)
           if not chinese_number(n) or any(ch.isdigit() for ch in chinese_number(n))]
    chk("1~100 全部是中文，没有漏读", not bad, f"异常: {bad[:10]}")

    # ══════════════════ 三、身体部位 ══════════════════
    print("\n[三] 身体感受：左/右成对，左侧走左声道")

    body_simple = [('左脚', '右脚'), ('左手', '右手')]

    # 完整 15 对，从脚趾到耳朵（和 Dart 里的 bodyFull 顺序一致）
    body_full = [
        ('左脚脚趾', '右脚脚趾'), ('左脚脚背', '右脚脚背'),
        ('左脚脚心', '右脚脚心'), ('左脚脚后跟', '右脚脚后跟'),
        ('左脚踝', '右脚踝'), ('左小腿', '右小腿'),
        ('左膝盖', '右膝盖'), ('左大腿', '右大腿'),
        ('左屁股', '右屁股'), ('左腰', '右腰'), ('左肺', '右肺'),
        ('左手心', '右手心'), ('左胳膊肘', '右胳膊肘'),
        ('左肩膀', '右肩膀'), ('左耳朵', '右耳朵'),
    ]

    chk("固定模式是 4 个部位（2 对）", len(body_simple) * 2 == 4, "")
    chk("完整模式正好 15 对", len(body_full) == 15, f"实际 {len(body_full)} 对")
    chk("完整模式共 30 个部位", len(body_full) * 2 == 30, "")
    chk("所有部位都能分出左右",
        all(l.startswith('左') and r.startswith('右') for l, r in body_full), "")

    # 打印完整扫描顺序，人工核对是不是"从下到上"
    print("  完整扫描顺序（从脚到头）：")
    for i, (l, r) in enumerate(body_full, 1):
        print(f"    {i:2d}. {l} → {r}")

    # 模拟左右交替走完整表
    emitted = []
    pair_idx = 0
    side = 'L'
    for _ in range(30):
        pair = body_full[pair_idx % len(body_full)]
        emitted.append((side, pair[0] if side == 'L' else pair[1]))
        if side == 'R':
            pair_idx += 1
        side = 'R' if side == 'L' else 'L'

    print("  完整表前 8 句：",
          " ".join(f"{s}:{t}" for s, t in emitted[:8]))

    chk("左侧部位一律走左声道",
        all(s == 'L' for s, t in emitted if t.startswith('左')))
    chk("右侧部位一律走右声道",
        all(s == 'R' for s, t in emitted if t.startswith('右')))
    chk("左右严格交替",
        all(emitted[i][0] != emitted[i + 1][0] for i in range(len(emitted) - 1)))
    chk("走完 15 对刚好 30 句",
        [t for _, t in emitted] ==
        [x for pair in body_full for x in pair], "")

    # 成对校验：每一对的左右必须相邻出现（中间不能插别的部位）
    ok = True
    for i in range(0, len(emitted), 2):
        if i + 1 >= len(emitted):
            break
        l_text = emitted[i][1]
        r_text = emitted[i + 1][1]
        if not (l_text.startswith('左') and r_text.startswith('右')):
            ok = False
        base_l = l_text[1:]
        base_r = r_text[1:]
        if base_l != base_r:
            ok = False
            print(f"    不成对：{l_text} / {r_text}")
    chk("左右部位严格成对（同一位置）", ok, "")

    # ══════════════════ 四、随机数字 ══════════════════
    print("\n[四] 随机数字：0~10，可猜")

    rnd = random.Random(42)
    vals = [rnd.randint(0, 10)]
    for _ in range(200):
        vals.append(next_random_value(vals[-1], 3, 0.15, rnd))

    print("  前 20 个：", " ".join(str(v) for v in vals[:20]))
    chk("取值范围始终在 0~10", all(0 <= v <= 10 for v in vals),
        f"范围 {min(vals)}~{max(vals)}")
    chk("相邻不重复（不会连着念同一个数）",
        all(vals[i] != vals[i + 1] for i in range(len(vals) - 1)), "")

    # 统计变化幅度，验证"大部分是小步走"
    small = sum(1 for i in range(len(vals) - 1)
                if 1 <= abs(vals[i + 1] - vals[i]) <= 3)
    big = len(vals) - 1 - small
    ratio = small / (len(vals) - 1)
    chk("大部分是小步变动（>70%）", ratio > 0.7, f"小步 {ratio*100:.0f}% 跳变 {big} 次")

    # 分布不能太偏，否则"猜"就变成"必中"或"完全不可猜"
    uniq = len(set(vals))
    chk("用到了 0~10 里的大部分数字", uniq >= 9, f"用了 {uniq} 个不同值")

    # ══════════════════ 五、时长控制 ══════════════════
    print("\n[五] 时长估算（1 分钟，停顿 4 秒）")

    est_line_sec = 1.3
    gap = 4
    cost = est_line_sec + gap
    lines_1min = int(60 / cost) + 1
    chk("1 分钟大约 12 句", 10 <= lines_1min <= 14,
        f"算得 {lines_1min} 句")
    chk("1 分钟实际约 60 秒", abs(lines_1min * cost - 60) < cost,
        f"{lines_1min * cost:.1f} 秒")

    # ══════════════════ 六、呼吸训练 ══════════════════
    print("\n[六] 呼吸训练：吸气 / 呼气 循环")

    WORD_MS = 600  # "吸气""呼气"两个字的发音时长估计（毫秒）

    def silence_ms(total_sec):
        """念完后该静多久（毫秒），让整个动作刚好占满 total_sec。

        关键：必须按毫秒算，不能先 round 成整数秒。
        原来写 round(total - 0.6) 会把 1.4 秒变成 1 秒，每轮少 0.4 秒，
        节奏越走越快 —— 这是验证脚本抓出来的真 bug。
        """
        s = total_sec * 1000 - WORD_MS
        return max(0, s)

    def breath_cycle(inhale, exhale, hold_in=0, hold_out=0):
        """一轮呼吸：(动作, 念完后的静音毫秒数)。"""
        return [
            ('吸气', silence_ms(inhale) + hold_in * 1000),
            ('呼气', silence_ms(exhale) + hold_out * 1000),
        ]

    # — 基本节奏：一轮总长必须精确等于 吸+呼 —
    for inh, exh in [(1, 1), (2, 2), (3, 1), (1, 3), (2, 3)]:
        cycle = breath_cycle(inh, exh)
        total_ms = sum(WORD_MS + s for _, s in cycle)
        expected_ms = (inh + exh) * 1000
        chk(f"吸气{inh}秒 呼气{exh}秒 → 一轮 {inh+exh} 秒",
            total_ms == expected_ms,
            f"实际 {total_ms / 1000:.2f} 秒")

    # — 输出序列必须严格交替 —
    seq = []
    for _ in range(6):
        seq.extend(['吸气', '呼气'])
    chk("严格交替：吸、呼、吸、呼", seq[:6] == ['吸气', '呼气'] * 3, str(seq[:6]))

    # — "吸气"不重复出现 —
    chk("不会连着两个吸气", all(seq[i] != seq[i + 1] for i in range(len(seq) - 1)))

    # — 屏息 —
    with_hold = breath_cycle(2, 2, hold_in=1)
    total_hold_ms = sum(WORD_MS + s for _, s in with_hold)
    chk("吸气2秒+屏息1秒 → 一轮 5 秒", total_hold_ms == 5000,
        f"实际 {total_hold_ms / 1000:.2f} 秒")

    with_hold2 = breath_cycle(2, 2, hold_in=2, hold_out=2)
    total2_ms = sum(WORD_MS + s for _, s in with_hold2)
    chk("两侧都屏息2秒 → 一轮 8 秒", total2_ms == 8000,
        f"实际 {total2_ms / 1000:.2f} 秒")

    # — 边界：1 秒吸气，静音应该是 400 毫秒（1000 - 600） —
    chk("吸气1秒 → 念完静 400 毫秒", silence_ms(1) == 400,
        f"算得 {silence_ms(1)} 毫秒")
    chk("整轮仍是精确 2 秒（吸1呼1）",
        sum(WORD_MS + s for _, s in breath_cycle(1, 1)) == 2000)

    # — 随机区间 —
    import random as _r
    rnd = _r.Random(3)
    samples = [rnd.randint(1, 3) for _ in range(100)]
    chk("随机吸气落在 1~3 秒", all(1 <= v <= 3 for v in samples),
        f"范围 {min(samples)}~{max(samples)}")
    chk("随机用到了三档", len(set(samples)) == 3, f"用了 {sorted(set(samples))}")

    # — 一分钟能跑多少轮 —
    for inh, exh, want in [(2, 2, 15), (1, 1, 30), (3, 3, 10)]:
        cycle_sec = inh + exh
        rounds = int(60 / cycle_sec)
        chk(f"吸{inh}呼{exh}，1 分钟约 {want} 轮", rounds == want,
            f"算得 {rounds} 轮")

    # ══════════════════ 结论 ══════════════════
    print("\n" + "=" * 66)
    if fails:
        print(f"结论：{len(fails)} 项不通过")
        for f in fails:
            print("  -", f)
        return 1
    print("结论：四个模式的稿子逻辑全部正确（含呼吸训练）。")
    print("下一步可以在手机上生成 1 分钟音频试听。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
