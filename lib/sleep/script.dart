/// 节奏稿子：把「说什么、往哪只耳朵、隔多久」变成一条可执行的时间轴。
///
/// 所有音频都从这份稿子生成 —— **改听感 = 改稿子，不是改播放器。**
///
/// 三个模块共用这一套结构：
///
/// ```
///   CountScript    数数     1 → 100 → 倒回来 → 1，往复
///   BodyScript     身体感受 左/右侧部位交替，左侧走左声道
///   RandomScript   随机数字 0~10 伪随机可猜，留空档让你猜下一个
/// ```
///
/// 它们的区别只在"每一句出什么字、放哪只耳朵"，其余（停顿、换边、提醒、
/// 声道加工）完全一样。所以先定义统一的 [ScriptLine]，再各自产出。
library;

import 'dart:math';

/// 一句话推到哪只耳朵。
enum Side {
  /// 左耳：右声道压很低，声音偏左。
  left,

  /// 右耳：左声道压很低，声音偏右。
  right,

  /// 居中：两耳音量一样。用于"走神提醒"这种不需要方向的句子。
  center,
}

/// 稿子里的一句。
class ScriptLine {
  const ScriptLine({
    required this.text,
    required this.side,
    required this.gapAfter,
    this.isReminder = false,
  });

  /// 要念出来的字。
  final String text;

  final Side side;

  /// 这句念完停多久（到下一句开始）。
  final Duration gapAfter;

  /// 是不是"走神提醒"（UI 上单独标色，统计时也算另一类）。
  final bool isReminder;

  @override
  String toString() {
    final String s = switch (side) {
      Side.left => 'L',
      Side.right => 'R',
      Side.center => 'C',
    };
    return '$s "$text" +${gapAfter.inMilliseconds}ms';
  }
}

// ────────────────────────────────────────────────────────────
// 固定 or 随机
// ────────────────────────────────────────────────────────────

/// 一个可配置的数字项：要么固定成某个值，要么每次随机。
///
/// 用户的原话是"每一个选项都需要加入一个随机"。
/// 所以**每个**配置项都是这个类型，UI 上呈现为「一组固定值 + 最后一个随机」。
class NumOption {
  const NumOption.fixed(this.value) : isRandom = false;
  const NumOption.random([this.value = 0])
      : isRandom = true; // 随机模式下 value 不参与计算，只是给 UI 占位

  /// 固定模式下是实际取值；随机模式下只是给 UI 显示用的占位。
  final int value;

  final bool isRandom;

  /// 在这个区间里取值。随机模式用，固定模式直接返回 [value]。
  int resolve(Random rnd, int min, int max) {
    if (!isRandom) return value;
    return min + rnd.nextInt(max - min + 1);
  }

  /// 是否等于"关"（0 表示不插提醒这类语义）。
  bool get isOff => !isRandom && value == 0;

  // ── 值相等，不是引用相等 ──
  //
  // 这两个方法**必须有**，否则 UI 会出一个非常迷惑的 bug：
  //
  //   界面上判断"哪一项被选中"用的是 `o == value`。
  //   如果没写 ==，Dart 默认按**对象引用**比较。
  //   而每次 setState 重建界面时，numOptions() 会 new 一批全新的
  //   NumOption 对象，和 state 里存的那个永远不是同一个实例 ——
  //   于是**永远判断为没选中**。
  //
  //   表现出来的现象就是用户说的：
  //   "点的那一瞬间闪了一下，后面就没有了"。
  //   闪的是点按水波纹，选中态其实一次都没生效过。
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is NumOption &&
        other.isRandom == isRandom &&
        other.value == value;
  }

  @override
  int get hashCode => Object.hash(isRandom, value);

  @override
  String toString() => isRandom ? 'random' : '$value';
}

// ────────────────────────────────────────────────────────────
// 三个模块的配置
// ────────────────────────────────────────────────────────────

/// 数数：1 → 上限 → 倒回来 → 1，往复。
class CountConfig {
  const CountConfig({
    this.gap = const NumOption.fixed(4),
    this.linesPerSide = const NumOption.fixed(2),
    this.peak = 100,
    this.minutes = 1,
    this.reminderEvery = const NumOption.fixed(6),
    this.reminders = const <String>[],
  });

  /// 句后停顿（秒）。
  final NumOption gap;

  /// 每侧连报几句。随机时 1~3 句。
  final NumOption linesPerSide;

  /// 数到几开始往回数。
  final int peak;

  /// 总时长（分钟）。
  final int minutes;

  /// 每几句插一句提醒。0 = 不插。随机时 4~8 句。
  final NumOption reminderEvery;

  final List<String> reminders;
}

/// 身体感受：左/右侧部位交替。左侧走左声道。
class BodyConfig {
  const BodyConfig({
    this.gap = const NumOption.fixed(4),
    this.linesPerSide = const NumOption.fixed(1),
    this.minutes = 1,
    this.useFullList = false,
    this.reminderEvery = const NumOption.fixed(6),
    this.reminders = const <String>[],
  });

  final NumOption gap;
  final NumOption linesPerSide;
  final int minutes;

  /// false = 只循环"左脚右脚左手右手"（用户说的"固定四个"）
  /// true  = 走完整七对：脚、膝盖、屁股、腰、肺、手、胳膊肘
  final bool useFullList;

  final NumOption reminderEvery;
  final List<String> reminders;
}

/// 随机数字：0~10 伪随机可猜。
class RandomConfig {
  const RandomConfig({
    this.gap = const NumOption.fixed(4),
    this.linesPerSide = const NumOption.fixed(1),
    this.minutes = 1,
    this.stepMax = 3,
    this.jumpChance = 0.15,
    this.reminderEvery = const NumOption.fixed(6),
    this.reminders = const <String>[],
  });

  final NumOption gap;
  final NumOption linesPerSide;
  final int minutes;

  /// 每次最多变动多少（±1 ~ ±stepMax）。
  final int stepMax;

  /// 偶尔"跳一下"的概率。让规律不至于被完全摸透。
  final double jumpChance;

  final NumOption reminderEvery;
  final List<String> reminders;
}

/// 呼吸训练：吸气 → 呼气，循环引导。
///
/// 用户原话："引导我训练呼吸，什么呼气吸气，呼气吸气。
/// 呼气隔多少秒？假设吸气两秒，呼气两秒，这个两秒钟可以改，
/// 可以改成吸气一秒、呼气两秒，或者随机都可以。一秒两秒三秒，
/// 再久了就憋不住了。"
///
/// 所以：
///   · 吸气和呼气各 1~3 秒，可分别设，也可随机
///   · 可选屏息（吸气后停一下）—— 用户说"再久了就憋不住"，
///     所以屏息上限只给 1~2 秒，默认关
///   · **没有句后停顿的概念**，因为呼吸本身就是节奏，
///     再加停顿会打乱呼吸节律
class BreathConfig {
  const BreathConfig({
    this.inhale = const NumOption.fixed(2),
    this.exhale = const NumOption.fixed(2),
    this.holdAfterInhale = const NumOption.fixed(0),
    this.holdAfterExhale = const NumOption.fixed(0),
    this.minutes = 1,
  });

  /// 吸气时长（秒）。随机时 1~3。
  final NumOption inhale;

  /// 呼气时长（秒）。随机时 1~3。
  final NumOption exhale;

  /// 吸满后屏息（秒）。0 = 不屏息。随机时 1~2。
  ///
  /// 上限只到 2 秒：用户明确说"再久了就憋不住了"，
  /// 助眠场景让人憋气反而会紧张。
  final NumOption holdAfterInhale;

  /// 呼完后空一拍（秒）。0 = 不停。随机时 1~2。
  final NumOption holdAfterExhale;

  final int minutes;
}

// ────────────────────────────────────────────────────────────
// 中文数字
// ────────────────────────────────────────────────────────────

const List<String> _cnDigits = <String>[
  '零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十',
];

/// 整数转中文读法（0~999）。
///
/// 数数要数到 100 再倒回来，所以至少得支持到 100。
/// 超过 999 的概率为零（上限就是 100），但为了不崩还是兜一下。
String chineseNumber(int n) {
  if (n < 0 || n > 999) return '$n';
  if (n < 11) return _cnDigits[n];
  if (n < 20) return '十${_cnDigits[n - 10]}';
  if (n < 100) {
    final int tens = n ~/ 10;
    final int ones = n % 10;
    return ones == 0
        ? '${_cnDigits[tens]}十'
        : '${_cnDigits[tens]}十${_cnDigits[ones]}';
  }
  final int hundreds = n ~/ 100;
  final int rest = n % 100;
  if (rest == 0) return '${_cnDigits[hundreds]}百';
  if (rest < 10) return '${_cnDigits[hundreds]}百零${_cnDigits[rest]}';
  return '${_cnDigits[hundreds]}百${chineseNumber(rest)}';
}

// ────────────────────────────────────────────────────────────
// 身体部位表
// ────────────────────────────────────────────────────────────

/// 一对部位：左侧名字 + 右侧名字。
class BodyPair {
  const BodyPair(this.left, this.right);
  final String left;
  final String right;
}

/// 用户说的"固定四个"：脚 + 手。
const List<BodyPair> bodySimple = <BodyPair>[
  BodyPair('左脚', '右脚'),
  BodyPair('左手', '右手'),
];

/// 完整扫描表：**15 对，从脚到头**。
///
/// 为什么是这 15 个
/// ----------------
/// 选部位有三条硬标准，缺一条就不该出现在这张表里：
///
///   1. **能明确分出左右**。像"后背""肚子"这种居中的部位，
///      听到"左后背"大多数人根本感觉不到区别，占了位置还没用。
///   2. **听名字就知道在哪**。不用想、不用回忆解剖学。
///      "左腓肠肌"是准确的，但半夜听到得先翻译一遍，注意力就散了。
///   3. **能真的"感觉到"**。胳膊肘、膝盖、脚趾这种有明确触感的位置，
///      跟着指令把注意力放过去，才有"被引导"的效果；
///      纯抽象的部位（比如"左肩胛骨内侧缘"）做不到。
///
/// 排列顺序严格按**身体扫描**的惯例：从脚指头开始往上走，
/// 一直到额头。这是正念/身体扫描里最通用的方向 ——
/// 从最远端开始，注意力一路往上收，人容易慢慢沉下来。
/// 反过来从上往下会让人越来越"清醒"，不适合助眠。
///
/// 原来那 7 个是用户随口给的，现在按上面的标准补齐到 15 对。
const List<BodyPair> bodyFull = <BodyPair>[
  // ── 脚（最远端，从这里开始）──
  BodyPair('左脚脚趾', '右脚脚趾'),
  BodyPair('左脚脚背', '右脚脚背'),
  BodyPair('左脚脚心', '右脚脚心'),
  BodyPair('左脚脚后跟', '右脚脚后跟'),
  BodyPair('左脚踝', '右脚踝'),
  // ── 腿 ──
  BodyPair('左小腿', '右小腿'),
  BodyPair('左膝盖', '右膝盖'),
  BodyPair('左大腿', '右大腿'),
  // ── 躯干 ──
  BodyPair('左屁股', '右屁股'),
  BodyPair('左腰', '右腰'),
  BodyPair('左肺', '右肺'),
  // ── 上肢 ──
  BodyPair('左手心', '右手心'),
  BodyPair('左胳膊肘', '右胳膊肘'),
  BodyPair('左肩膀', '右肩膀'),
  // ── 头（最后一站）──
  BodyPair('左耳朵', '右耳朵'),
];

/// 这张表的对数（= 15），方便别处引用时不会数错。
const int bodyFullPairCount = 15;

// ────────────────────────────────────────────────────────────
// 生成结果
// ────────────────────────────────────────────────────────────

/// 生成结果：稿子 + 实际用到的随机参数（方便回看这一版到底随机成了什么）。
class ScriptResult {
  const ScriptResult({required this.lines, required this.params});

  final List<ScriptLine> lines;

  /// 例如 {'停顿': '4 秒', '每侧句数': '随机 1~3'}，纯给人看的。
  final Map<String, String> params;
}

/// 一句大约多长（秒）。只用于估算"生成多少句"，不影响实际播放。
/// 播放器以真实音频长度为准，静音段是精确按配置生成的。
const double _estSecPerLine = 1.3;

// ────────────────────────────────────────────────────────────
// 生成器
// ────────────────────────────────────────────────────────────

class ScriptBuilder {
  ScriptBuilder({int? seed}) : _rnd = seed == null ? Random() : Random(seed);

  final Random _rnd;

  /// 一句占用的估计时长（毫秒），包含停顿。
  int _lineCostMs(int gapSec) => ((_estSecPerLine + gapSec) * 1000).round();

  // ── 数数 ──

  /// 1 → [peak] → 倒回来 → 1，往复。
  ///
  /// 为什么这么绕：用户是重度失眠，需要**一点点脑力运算**才能把注意力
  /// 从胡思乱想里拉回来。正数到 100 太顺、不用脑子；到顶倒回来，
  /// 大脑要开始做减法，那点运算量正好够"占住"，又不至于让人紧张。
  ScriptResult count(CountConfig cfg) {
    final int gapSec = cfg.gap.resolve(_rnd, 2, 6);
    final int peak = cfg.peak.clamp(10, 999);
    final int minutes = cfg.minutes.clamp(1, 170);
    final int totalMs = minutes * 60 * 1000;
    final int remindEvery =
        cfg.reminderEvery.isOff ? 0 : cfg.reminderEvery.resolve(_rnd, 4, 8);
    final int lineCost = _lineCostMs(gapSec);

    final List<ScriptLine> out = <ScriptLine>[];
    final Duration gap = Duration(seconds: gapSec);

    int current = 1; // 当前数到几
    int direction = 1; // +1 往上数，-1 往下数
    int sideRun = 0;
    int linesPerSideNow = cfg.linesPerSide.resolve(_rnd, 1, 3);
    Side side = Side.left;
    int lineIndex = 0;
    int reminderIdx = 0;
    int accumulated = 0;

    while (accumulated < totalMs) {
      // ── 插提醒 ──
      if (remindEvery > 0 &&
          cfg.reminders.isNotEmpty &&
          lineIndex > 0 &&
          lineIndex % remindEvery == 0) {
        out.add(ScriptLine(
          text: cfg.reminders[reminderIdx % cfg.reminders.length],
          side: Side.center,
          gapAfter: gap,
          isReminder: true,
        ));
        reminderIdx++;
        lineIndex++;
        accumulated += lineCost;
        if (accumulated >= totalMs) break;
      }

      // ── 换边 ──
      if (sideRun >= linesPerSideNow) {
        sideRun = 0;
        side = side == Side.left ? Side.right : Side.left;
        // 换边时重新掷一次"每侧几句"，让节奏忽快忽慢
        linesPerSideNow = cfg.linesPerSide.resolve(_rnd, 1, 3);
      }

      // ── 出一句 ──
      out.add(ScriptLine(
        text: chineseNumber(current),
        side: side,
        gapAfter: gap,
      ));
      sideRun++;
      lineIndex++;
      accumulated += lineCost;

      // ── 前进 / 到顶折返 ──
      //
      // 注意这里的写法：到顶之后**不能让 current 停在 peak**，
      // 否则下一轮又会输出一次 peak，听起来就是"一百、一百"，
      // 像卡住了。正确做法是直接跳到 peak-1，让折返不重复。
      current += direction;
      if (current > peak) {
        direction = -1;
        current = peak - 1; // 一百念过了，下一句直接九十九
      } else if (current < 1) {
        direction = 1;
        current = 2; // 一念过了，下一句直接二
      }
    }

    return ScriptResult(
      lines: out,
      params: <String, String>{
        '停顿': '$gapSec 秒',
        '每侧句数':
            cfg.linesPerSide.isRandom ? '随机 1~3' : '$linesPerSideNow 句',
        '上限': '$peak（到顶折返）',
        '时长': '$minutes 分钟',
        '提醒': remindEvery == 0 ? '关' : '每 $remindEvery 句',
      },
    );
  }

  // ── 身体感受 ──

  ScriptResult body(BodyConfig cfg) {
    final int gapSec = cfg.gap.resolve(_rnd, 2, 6);
    final int minutes = cfg.minutes.clamp(1, 170);
    final int totalMs = minutes * 60 * 1000;
    final int remindEvery =
        cfg.reminderEvery.isOff ? 0 : cfg.reminderEvery.resolve(_rnd, 4, 8);
    final int lineCost = _lineCostMs(gapSec);

    // 用户说的"固定四个"= 脚 + 手；"其他"= 完整 15 对（从脚趾到耳朵）
    //
    // 这里有个容易搞错的细节：pairIdx 只在**右侧报完**时才 +1，
    // 保证"左脚 → 右脚"始终是同一对，不会出现"左脚 → 右膝盖"。
    // 每侧连报 2 句时是"左脚 左脚 → 右脚 右脚"，仍然成对。
    final List<BodyPair> pairs = cfg.useFullList ? bodyFull : bodySimple;

    final List<ScriptLine> out = <ScriptLine>[];
    final Duration gap = Duration(seconds: gapSec);

    int pairIdx = 0;
    int sideRun = 0;
    int linesPerSideNow = cfg.linesPerSide.resolve(_rnd, 1, 2);
    Side side = Side.left;
    int lineIndex = 0;
    int reminderIdx = 0;
    int accumulated = 0;

    while (accumulated < totalMs) {
      if (remindEvery > 0 &&
          cfg.reminders.isNotEmpty &&
          lineIndex > 0 &&
          lineIndex % remindEvery == 0) {
        out.add(ScriptLine(
          text: cfg.reminders[reminderIdx % cfg.reminders.length],
          side: Side.center,
          gapAfter: gap,
          isReminder: true,
        ));
        reminderIdx++;
        lineIndex++;
        accumulated += lineCost;
        if (accumulated >= totalMs) break;
      }

      if (sideRun >= linesPerSideNow) {
        sideRun = 0;
        side = side == Side.left ? Side.right : Side.left;
        linesPerSideNow = cfg.linesPerSide.resolve(_rnd, 1, 2);
      }

      // 左侧部位配左声道，右侧部位配右声道 —— 这是身体感受模块的核心
      final BodyPair pair = pairs[pairIdx % pairs.length];
      final bool isLeft = side == Side.left;
      out.add(ScriptLine(
        text: isLeft ? pair.left : pair.right,
        side: side,
        gapAfter: gap,
      ));

      sideRun++;
      lineIndex++;
      accumulated += lineCost;

      // 一左一右成对走完，才轮到下一个部位
      if (side == Side.right) {
        pairIdx++;
      }
    }

    return ScriptResult(
      lines: out,
      params: <String, String>{
        '停顿': '$gapSec 秒',
        '每侧句数':
            cfg.linesPerSide.isRandom ? '随机 1~2' : '$linesPerSideNow 句',
        '部位': cfg.useFullList
            ? '完整 $bodyFullPairCount 对（${bodyFullPairCount * 2} 个）'
            : '固定 4 个（脚/手）',
        '时长': '$minutes 分钟',
        '提醒': remindEvery == 0 ? '关' : '每 $remindEvery 句',
      },
    );
  }

  // ── 随机数字 ──

  /// 0~10 伪随机，但**可以猜**。
  ///
  /// 纯随机会让人放弃猜（"反正瞎猜"），脑力就占不住了。
  /// 所以这里的规则是：
  ///   大部分时候，下一个数 = 当前数 ± (1~stepMax)
  ///   少部分时候（jumpChance），直接跳到任意数
  ///
  /// 这样听的人能摸到大致的走向（"它在往上走"），但算不准具体是几，
  /// 正好需要动一下脑子。用户的原话就是"我就去猜你可能下一个数说什么"。
  ScriptResult randomNumbers(RandomConfig cfg) {
    final int gapSec = cfg.gap.resolve(_rnd, 2, 6);
    final int minutes = cfg.minutes.clamp(1, 170);
    final int totalMs = minutes * 60 * 1000;
    final int remindEvery =
        cfg.reminderEvery.isOff ? 0 : cfg.reminderEvery.resolve(_rnd, 4, 8);
    final int lineCost = _lineCostMs(gapSec);

    final List<ScriptLine> out = <ScriptLine>[];
    final Duration gap = Duration(seconds: gapSec);

    int current = _rnd.nextInt(11); // 0~10
    int sideRun = 0;
    int linesPerSideNow = cfg.linesPerSide.resolve(_rnd, 1, 2);
    Side side = Side.left;
    int lineIndex = 0;
    int reminderIdx = 0;
    int accumulated = 0;

    while (accumulated < totalMs) {
      if (remindEvery > 0 &&
          cfg.reminders.isNotEmpty &&
          lineIndex > 0 &&
          lineIndex % remindEvery == 0) {
        out.add(ScriptLine(
          text: cfg.reminders[reminderIdx % cfg.reminders.length],
          side: Side.center,
          gapAfter: gap,
          isReminder: true,
        ));
        reminderIdx++;
        lineIndex++;
        accumulated += lineCost;
        if (accumulated >= totalMs) break;
      }

      if (sideRun >= linesPerSideNow) {
        sideRun = 0;
        side = side == Side.left ? Side.right : Side.left;
        linesPerSideNow = cfg.linesPerSide.resolve(_rnd, 1, 2);
      }

      out.add(ScriptLine(
        text: chineseNumber(current),
        side: side,
        gapAfter: gap,
      ));
      sideRun++;
      lineIndex++;
      accumulated += lineCost;

      current = _nextRandomValue(current, cfg.stepMax, cfg.jumpChance);
    }

    return ScriptResult(
      lines: out,
      params: <String, String>{
        '停顿': '$gapSec 秒',
        '每侧句数':
            cfg.linesPerSide.isRandom ? '随机 1~2' : '$linesPerSideNow 句',
        '步长': '±1~${cfg.stepMax}',
        '跳变概率': '${(cfg.jumpChance * 100).round()}%',
        '时长': '$minutes 分钟',
        '提醒': remindEvery == 0 ? '关' : '每 $remindEvery 句',
      },
    );
  }

  // ── 呼吸训练 ──

  /// 吸气 → 呼气，循环引导。
  ///
  /// 和前三个模式有个本质区别：**不用"停顿"参数**。
  ///
  /// 因为呼吸本身就是节奏。数数/身体/随机数字靠"念一句 + 停 4 秒"
  /// 制造空隙，但呼吸训练里，吸气那段时间就是"该吸气"，
  /// 中间再插静音会把节律打碎，人反而乱了。
  ///
  /// 关键是怎么算"念完'吸气'之后还要静多久"：
  ///
  ///   用户设的"吸气 2 秒"指的是**整个吸气动作**持续 2 秒，
  ///   不是"念完'吸气'两个字再停 2 秒"（那样一轮就变 2.6 秒了）。
  ///
  ///   所以 gapAfter = 吸气秒数 - 这两个字的发音时长。
  ///   "吸气"两个字念出来大约 0.6 秒（实测中文 TTS 一般语速），
  ///   减完至少留 0 —— 设成 1 秒时基本等于"念完立刻换呼气"。
  ///
  /// 屏息是可选的两处（吸满后 / 呼完后），用额外静音实现：
  /// 那段时间本来就不说话，只是保持。
  ScriptResult breath(BreathConfig cfg) {
    final int minutes = cfg.minutes.clamp(1, 170);
    final int totalMs = minutes * 60 * 1000;

    final List<ScriptLine> out = <ScriptLine>[];
    int accumulated = 0;

    // side 用 center：呼吸引导不需要左右方向感，
    // 两边一样响，人更容易放松。
    const Side s = Side.center;

    // "吸气"/"呼气"两个字的实际发音时长估计（秒）。
    const double wordSec = 0.6;

    while (accumulated < totalMs) {
      // 每一轮都重新掷（随机模式下每口呼吸长度不同，更自然）
      final int inhaleSec = cfg.inhale.resolve(_rnd, 1, 3);
      final int exhaleSec = cfg.exhale.resolve(_rnd, 1, 3);
      final int holdIn = cfg.holdAfterInhale.isOff
          ? 0
          : cfg.holdAfterInhale.resolve(_rnd, 1, 2);
      final int holdOut = cfg.holdAfterExhale.isOff
          ? 0
          : cfg.holdAfterExhale.resolve(_rnd, 1, 2);

      // 吸气：念完"吸气"→ 静到吸气动作结束 → 再加屏息
      final int inSilenceMs = _silenceMs(inhaleSec, wordSec) + holdIn * 1000;
      out.add(ScriptLine(
        text: '吸气',
        side: s,
        gapAfter: Duration(milliseconds: inSilenceMs),
      ));
      accumulated += inhaleSec * 1000 + holdIn * 1000;
      if (accumulated >= totalMs) break;

      // 呼气：同理
      final int outSilenceMs = _silenceMs(exhaleSec, wordSec) + holdOut * 1000;
      out.add(ScriptLine(
        text: '呼气',
        side: s,
        gapAfter: Duration(milliseconds: outSilenceMs),
      ));
      accumulated += exhaleSec * 1000 + holdOut * 1000;
    }

    final String inText =
        cfg.inhale.isRandom ? '随机' : '${cfg.inhale.value}秒';
    final String outText =
        cfg.exhale.isRandom ? '随机' : '${cfg.exhale.value}秒';

    return ScriptResult(
      lines: out,
      params: <String, String>{
        '吸气': inText,
        '呼气': outText,
        '屏息': cfg.holdAfterInhale.isOff && cfg.holdAfterExhale.isOff
            ? '关'
            : '开',
        '时长': '$minutes 分钟',
      },
    );
  }

  /// 念完一个词之后该静多久（**毫秒**），让整个动作刚好占满 [totalSec] 秒。
  ///
  /// 必须用毫秒，不能先算成整数秒。
  ///
  /// 踩过的坑：原来写成
  ///   `(totalSec - wordSec).round()`  ← 单位是"秒"，还四舍五入
  /// 吸气 2 秒会算成 `2 - 0.6 = 1.4 → round → 1` 秒，
  /// 于是每一轮实际只有 `0.6 + 1 = 1.6` 秒，**每轮少 0.4 秒**。
  /// 听感上就是节奏偏快、越走越急 —— 助眠场景里这是致命的。
  ///
  /// 现在按毫秒算，2 秒吸气 = 念 0.6 + 静 1.4 = 2.0 秒，分毫不差。
  static int _silenceMs(int totalSec, double wordSec) {
    final int totalMs = totalSec * 1000;
    final int wordMs = (wordSec * 1000).round();
    final int s = totalMs - wordMs;
    if (s <= 0) return 0; // 设 1 秒时基本就是念完立刻换
    return s;
  }

  /// 算出下一个数。大部分时候小步走，偶尔跳。
  ///
  /// 有一条硬规则：**永远不等于当前值**。
  /// 连着念两个一样的数（"五、五"）听着像卡带，而且会让"猜下一个"
  /// 这个游戏直接失效。所以最后统一兜一道：撞了就换。
  int _nextRandomValue(int current, int stepMax, double jumpChance) {
    int v;
    if (_rnd.nextDouble() < jumpChance) {
      // 跳一下：直接在 0~10 里取
      v = _rnd.nextInt(11);
    } else {
      // 小步走：+1~stepMax 或 -1~stepMax，出界就反弹
      final int step = 1 + _rnd.nextInt(stepMax);
      final bool up = _rnd.nextBool();
      v = up ? current + step : current - step;
      // 出界反弹（0~10）
      if (v > 10) v = 10 - (v - 10);
      if (v < 0) v = -v;
      v = v.clamp(0, 10);
    }

    // 兜底：不允许和上一个数相同。
    // 反弹后恰好落回原值（比如 9 +1 出界反弹回 9）就在这里被推开。
    if (v == current) {
      v = current < 5 ? current + 1 : current - 1;
      v = v.clamp(0, 10);
    }
    return v;
  }
}

/// 一条稿子里的分类统计，用于 UI 显示和自检。
class ScriptStats {
  const ScriptStats({
    required this.total,
    required this.left,
    required this.right,
    required this.center,
    required this.estimatedDuration,
  });

  final int total;
  final int left;
  final int right;
  final int center;
  final Duration estimatedDuration;

  static ScriptStats of(List<ScriptLine> lines, Duration avgLine) {
    int l = 0;
    int r = 0;
    int c = 0;
    Duration d = Duration.zero;
    for (final ScriptLine line in lines) {
      switch (line.side) {
        case Side.left:
          l++;
        case Side.right:
          r++;
        case Side.center:
          c++;
      }
      d += avgLine + line.gapAfter;
    }
    return ScriptStats(
      total: lines.length,
      left: l,
      right: r,
      center: c,
      estimatedDuration: d,
    );
  }
}
