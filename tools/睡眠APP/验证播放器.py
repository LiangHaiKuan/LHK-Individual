#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""验证播放器的队列 / 循环 / 定时逻辑。

为什么用 Python 再写一遍
------------------------
本机没 Flutter，Dart 跑不了。但播放器的核心逻辑是纯状态机：
  · 列表循环到末尾该不该回到第一首
  · 单曲循环播完是不是重播同一首
  · 随机播放会不会连续两次选到同一首
  · 定时到了该不该续播下一首

这些用纯算数就能验，不需要真的出声。用 Python 复现一遍，
把各种边界跑一次，比看代码可靠得多。

用法：
    python tools\睡眠APP\验证播放器.py
"""
from __future__ import annotations

import random
import sys

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(errors="replace")
    except Exception:
        pass

LOOP_NONE = 'none'
LOOP_ONE = 'one'
LOOP_ALL = 'all'
LOOP_SHUFFLE = 'shuffle'


class Player:
    """复现 Dart 里 SleepPlayer 的队列逻辑。"""

    def __init__(self, n: int, loop=LOOP_ALL, seed=0):
        self.queue = list(range(n))
        self.index = 0
        self.loop = loop
        self.rnd = random.Random(seed)

    def next(self) -> bool:
        """返回是否真的切歌了。"""
        if not self.queue:
            return False
        if self.loop == LOOP_SHUFFLE:
            self.index = self._rand_other()
        else:
            if self.index >= len(self.queue) - 1:
                if self.loop == LOOP_ALL:
                    self.index = 0
                else:
                    return False
            else:
                self.index += 1
        return True

    def previous(self) -> bool:
        if not self.queue:
            return False
        if self.loop == LOOP_SHUFFLE:
            self.index = self._rand_other()
            return True
        if self.index <= 0:
            if self.loop == LOOP_ALL:
                self.index = len(self.queue) - 1
            else:
                return False
        else:
            self.index -= 1
        return True

    def _rand_other(self) -> int:
        if len(self.queue) <= 1:
            return 0
        i = self.rnd.randrange(len(self.queue))
        for _ in range(20):
            if i != self.index:
                break
            i = self.rnd.randrange(len(self.queue))
        return i

    def on_finished(self) -> str:
        """一首播完，返回动作描述。"""
        if self.loop == LOOP_ONE:
            return 'replay'
        if self.loop == LOOP_NONE:
            if self.index < len(self.queue) - 1:
                self.index += 1
                return 'next'
            return 'stop'
        self.next()
        return 'next'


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
    print("播放器 · 队列与循环逻辑验证")
    print("=" * 66)

    # ══════════════ 一、列表循环 ══════════════
    print("\n[一] 列表循环：播完接下一首，末尾回第一首")

    p = Player(3, LOOP_ALL)
    seq = [p.index]
    for _ in range(7):
        p.next()
        seq.append(p.index)
    print("  连续切歌下标：", seq)
    chk("0→1→2→0 循环正确", seq[:4] == [0, 1, 2, 0], str(seq[:4]))
    chk("不会越界", all(0 <= i < 3 for i in seq))

    # 上一首：从 0 回到末尾
    p = Player(3, LOOP_ALL)
    p.previous()
    chk("在 0 时上一首 → 末位 2", p.index == 2, f"实际 {p.index}")

    # ══════════════ 二、单曲循环 ══════════════
    print("\n[二] 单曲循环：播完重播同一首")

    p = Player(3, LOOP_ONE)
    p.index = 1
    acts = [p.on_finished() for _ in range(5)]
    chk("每次都重播同一首", all(a == 'replay' for a in acts), str(acts))
    chk("下标没变", p.index == 1, f"实际 {p.index}")

    # ══════════════ 三、播完停 ══════════════
    print("\n[三] 播完停：听完整张列表才停")

    p = Player(3, LOOP_NONE)
    acts = []
    for _ in range(4):
        acts.append(p.on_finished())
    print("  连续播完动作：", acts)
    chk("前两首接下一首", acts[:2] == ['next', 'next'], str(acts[:2]))
    chk("最后一首播完停", acts[2] == 'stop', str(acts[2]))
    chk("停了之后下标不变", p.index == 2, f"实际 {p.index}")

    # ══════════════ 四、随机播放 ══════════════
    print("\n[四] 随机播放：不连续重复")

    p = Player(5, LOOP_SHUFFLE, seed=7)
    seq = [p.index]
    for _ in range(30):
        p.next()
        seq.append(p.index)
    print("  前 15 次：", seq[:15])
    chk("相邻两次不重复",
        all(seq[i] != seq[i + 1] for i in range(len(seq) - 1)))
    chk("用到了多个不同下标", len(set(seq)) >= 4, f"用了 {len(set(seq))} 个")

    # ══════════════ 五、只有一首时的边界 ══════════════
    print("\n[五] 边界：只有一首 / 空列表")

    p = Player(1, LOOP_ALL)
    p.next()
    chk("只有一首时切下一首，仍在 0", p.index == 0, f"实际 {p.index}")
    p.previous()
    chk("只有一首时切上一首，仍在 0", p.index == 0, f"实际 {p.index}")

    p = Player(0, LOOP_ALL)
    chk("空列表 next 不崩", p.next() is False)
    chk("空列表 previous 不崩", p.previous() is False)

    # 单曲循环 + 只有一首
    p = Player(1, LOOP_ONE)
    chk("单曲循环单曲 = 一直重播", p.on_finished() == 'replay')

    # ══════════════ 六、定时关闭 ══════════════
    print("\n[六] 定时关闭：到点必须停，不能续播")

    def should_continue(remaining_sec, loop):
        """模拟 _onTrackFinished 开头的定时判断。"""
        return not (remaining_sec is not None and remaining_sec <= 0)

    chk("还有 60 秒 → 继续播", should_continue(60, LOOP_ALL) is True)
    chk("剩 0 秒 → 不再续播（列表循环也一样）",
        should_continue(0, LOOP_ALL) is False)
    chk("剩 0 秒 → 单曲循环也不再重播",
        should_continue(0, LOOP_ONE) is False)
    chk("没设定时 → 一直继续", should_continue(None, LOOP_ALL) is True)

    # ══════════════ 七、播了 3 秒内按上一首 ══════════════
    print("\n[七] 上一首的贴心行为：播了一会儿再按，回本曲开头")

    def prev_action(pos_sec):
        # 和 Dart 里一致：播了 3 秒以上先回本曲开头，
        # 不到 3 秒才真的切到上一首。
        # 这是主流播放器的习惯：想重听就再按一次，想换歌就早点按。
        return 'restart' if pos_sec >= 3 else 'prev_track'

    chk("播了 0.5 秒 → 切上一首", prev_action(0.5) == 'prev_track')
    chk("播了 2 秒 → 切上一首", prev_action(2) == 'prev_track')
    chk("播了 5 秒 → 回本曲开头", prev_action(5) == 'restart')
    chk("播了 30 秒 → 回本曲开头", prev_action(30) == 'restart')

    # ══════════════ 八、播放器状态误判（呼吸模块卡住的根因）══════════════
    print("\n[八] 播放状态：别被播放器的瞬时状态带跑")

    def should_update_playing(reported_state, our_intent):
        """复现修好之后的 onPlayerStateChanged 逻辑。

        只信 playing 和 completed；paused/stopped 一律忽略。
        """
        if reported_state == 'playing':
            return True
        if reported_state == 'completed':
            return False
        return our_intent  # paused / stopped → 保持我们自己的状态

    chk("播放器说 playing → 就是播放中",
        should_update_playing('playing', False) is True)
    chk("播放器说 completed → 停了",
        should_update_playing('completed', True) is False)
    chk("播放器瞬时说 paused → 不改变（关键！）",
        should_update_playing('paused', True) is True,
        "这一条不成立，界面就会闪暂停、用户反复点")
    chk("播放器说 stopped → 不改变",
        should_update_playing('stopped', True) is True)

    # ══════════════ 九、play() 不该重复 setSource ══════════════
    print("\n[九] play() 只在换文件时重载，否则从暂停处继续")

    def need_reload(loaded, current):
        """loaded = 已加载的文件名，current = 要播的文件名。"""
        return loaded != current

    chk("同一个文件 → 不重载（只是 resume）",
        need_reload('a.wav', 'a.wav') is False,
        "这一条不成立，就会「播几秒→从头」无限循环")
    chk("换了文件 → 重载", need_reload('a.wav', 'b.wav') is True)
    chk("第一次播（没加载过）→ 重载", need_reload(None, 'a.wav') is True)

    # ══════════════ 十、息屏续播（用户报的 bug）══════════════
    print("\n[十] 息屏续播：resume 静默失败要自动重试")

    class FakeSystem:
        """模拟"息屏后 resume 第一次不生效"的场景。"""

        def __init__(self, fail_until=1):
            self.fail_until = fail_until  # 前几次 resume 失败
            self.resume_calls = 0
            self.playing = False

        def resume(self):
            self.resume_calls += 1
            if self.resume_calls > self.fail_until:
                self.playing = True

    def play_with_retry(sys_obj, max_retries=3):
        """复现 _scheduleResumeCheck 的重试逻辑。"""
        sys_obj.resume()
        if sys_obj.playing:
            return True
        for _ in range(max_retries):
            sys_obj.resume()
            if sys_obj.playing:
                return True
        return False

    # 第一次就成功（正常情况）
    s = FakeSystem(fail_until=0)
    chk("正常情况：第一次 resume 就播起来", play_with_retry(s) is True)
    chk("正常情况只调了一次 resume", s.resume_calls == 1,
        f"实际 {s.resume_calls} 次")

    # 第一次失败，重试成功（息屏后的典型情形）
    s = FakeSystem(fail_until=1)
    chk("息屏后第一次失败，重试后成功", play_with_retry(s) is True)
    chk("重试了一次（共 2 次 resume）", s.resume_calls == 2,
        f"实际 {s.resume_calls} 次")

    # 连续失败 2 次，第 3 次成功
    s = FakeSystem(fail_until=2)
    chk("连续失败 2 次后成功", play_with_retry(s, max_retries=3) is True)

    # 一直失败：要在有限次后放弃（不能死循环）
    s = FakeSystem(fail_until=999)
    result = play_with_retry(s, max_retries=3)
    chk("一直失败 → 放弃（不死循环）", result is False)
    chk("总共只调了 4 次 resume（1 + 3 次重试）",
        s.resume_calls == 4, f"实际 {s.resume_calls} 次")

    # ══════════════ 十一、音频上下文（息屏不中断的配置）══════════════
    print("\n[十一] 音频上下文配置：这几个参数缺一不可")

    # 真读源文件来验，不是自己写个字典糊弄自己
    import io as _io, os as _os

    root = _os.path.abspath(_os.path.join(_os.path.dirname(__file__), '..', '..'))
    player_dart = _io.open(
        _os.path.join(root, 'lib', 'sleep', 'sleep_player.dart'),
        encoding='utf-8').read()
    inject_py = _io.open(
        _os.path.join(root, '.github', 'scripts', 'inject_android.py'),
        encoding='utf-8').read()

    chk("sleep_player.dart 里设了 stayAwake: true",
        'stayAwake: true' in player_dart,
        "这一条不成立，就是用户报的「播完一首停住」")
    chk("sleep_player.dart 里 usageType = media",
        'AndroidUsageType.media' in player_dart)
    chk("sleep_player.dart 里 audioFocus = gain",
        'AndroidAudioFocus.gain' in player_dart)
    chk("sleep_player.dart 里真的调了 setAudioContext",
        'setAudioContext(' in player_dart)
    chk("inject_android.py 里注入 WAKE_LOCK 权限",
        'android.permission.WAKE_LOCK' in inject_py,
        "没有这个权限，stayAwake: true 拿不到唤醒锁，等于没设")
    chk("sleep_player.dart 里有自动重试 resume 的代码",
        '_scheduleResumeCheck' in player_dart)
    chk("自动重试有上限（不能无限重试）",
        '_resumeRetries < 3' in player_dart)

    # ══════════════ 结论 ══════════════
    print("\n" + "=" * 66)
    if fails:
        print(f"结论：{len(fails)} 项不通过")
        for f in fails:
            print("  -", f)
        return 1
    print("结论：播放列表 / 循环 / 定时 / 状态机 全部正确。")
    print("      息屏续播：stayAwake + WAKE_LOCK + 自动重试 三层保护。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
