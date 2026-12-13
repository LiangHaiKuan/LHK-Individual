/// 节奏脚本：把「数几、往哪只耳朵、隔多久」变成一条可执行的时间轴。
///
/// 这是整个 App 的"稿子"。所有音频都必须从这份稿子生成 —— 换句话说：
/// **改听感 = 改稿子，不是改播放器。**
///
/// 三个概念要分清
/// --------------
/// 1. 单位（unit）：这次数的是"一、二、三"还是"一只羊、两颗星星"。
///    骨架永远是 1、2、3…，换的只是说法。这是"每天换口味"的入口。
/// 2. 声道（side）：这句话推到左耳、右耳，还是两边一样（居中）。
/// 3. 停顿（gap）：句号后面停几秒。这个是全局参数，默认 4 秒。
library;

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

/// 生成脚本的参数。
class ScriptConfig {
  const ScriptConfig({
    this.gap = const Duration(seconds: 4),
    this.linesPerSide = 2,
    this.startAt = 1,
    this.maxCount = 10,
    this.totalDuration = const Duration(minutes: 3),
    this.reminderEveryN = 0,
    this.reminders = const <String>[],
    this.useChineseNumerals = true,
  });

  /// 每句后面的停顿。
  final Duration gap;

  /// **同一个耳朵连报几句再换边**。
  /// 2 = 左"一、二" → 右"三、四" → 左"五、六"（你原话的 B 型）
  /// 1 = 左"一" → 右"二" → 左"三"（A 型）
  final int linesPerSide;

  /// 从几开始数。
  final int startAt;

  /// 数到几归零重来。失眠的人听"三千只羊"会出戏，所以默认 10 就归零。
  final int maxCount;

  /// 总时长，到了就结束。
  final Duration totalDuration;

  /// 每隔几个计数插一句提醒。0 = 不插。
  final int reminderEveryN;

  /// 提醒语池子（轮流取，不重复相邻）。
  final List<String> reminders;

  /// 用中文数字（一二三）还是阿拉伯数字（123）。TTS 对两者读法一致，
  /// 但中文数字在部分引擎上读得更自然。
  final bool useChineseNumerals;

  ScriptConfig copyWith({
    Duration? gap,
    int? linesPerSide,
    int? startAt,
    int? maxCount,
    Duration? totalDuration,
    int? reminderEveryN,
    List<String>? reminders,
    bool? useChineseNumerals,
  }) {
    return ScriptConfig(
      gap: gap ?? this.gap,
      linesPerSide: linesPerSide ?? this.linesPerSide,
      startAt: startAt ?? this.startAt,
      maxCount: maxCount ?? this.maxCount,
      totalDuration: totalDuration ?? this.totalDuration,
      reminderEveryN: reminderEveryN ?? this.reminderEveryN,
      reminders: reminders ?? this.reminders,
      useChineseNumerals: useChineseNumerals ?? this.useChineseNumerals,
    );
  }
}

const List<String> _cnDigits = <String>[
  '零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十',
];

/// 整数转中文读法（1~99，覆盖了实际需要的范围）。
///
/// 超过 99 的情况在助眠场景里不会出现（数到 10 就归零了），
/// 但为了不崩，超范围时退回阿拉伯数字。
String chineseNumber(int n) {
  if (n < 0 || n > 99) return '$n';
  if (n <= 10) return _cnDigits[n];
  if (n < 20) return '十${_cnDigits[n - 10]}';
  final int tens = n ~/ 10;
  final int ones = n % 10;
  return ones == 0 ? '${_cnDigits[tens]}十' : '${_cnDigits[tens]}十${_cnDigits[ones]}';
}

/// 生成节奏脚本。
///
/// 逻辑很直白：一边加句子一边累加时长，直到超过 [totalDuration] 就停。
/// 因为每次循环都会真实累加 `句子时长 + 停顿`，所以生成的脚本一放到底，
/// 时长正好等于设定值（误差在一句以内）。
List<ScriptLine> buildScript(ScriptConfig cfg) {
  final List<ScriptLine> out = <ScriptLine>[];
  if (cfg.gap.inMilliseconds < 0) return out;

  // 估算一句的时长：这个值只影响"生成多少句"，不影响实际播放
  // （播放器以真实音频长度为准，静音段是精确按 cfg.gap 生成的）。
  // 中文 TTS 正常语速约 4~5 字/秒，这里按每句 1.3 秒估。
  const Duration estPerLine = Duration(milliseconds: 1300);

  final int lineTotalMs = estPerLine.inMilliseconds + cfg.gap.inMilliseconds;
  final int wantLines =
      (cfg.totalDuration.inMilliseconds / lineTotalMs).ceil();

  int count = cfg.startAt;
  int sideRun = 0; // 当前这只耳朵已经报了几句
  int lineIndex = 0; // 已经生成了几句（用来判断什么时候插提醒）
  int reminderIdx = 0;
  Side currentSide = Side.left;

  // 防御：万一参数给得离谱（gap=0、时长超长），别把内存撑爆
  final int hardLimit = wantLines.clamp(0, 4000);

  while (out.length < hardLimit) {
    // ── 1. 判断这一句该不该插提醒 ──
    final bool needReminder = cfg.reminderEveryN > 0 &&
        cfg.reminders.isNotEmpty &&
        lineIndex > 0 &&
        lineIndex % cfg.reminderEveryN == 0;

    if (needReminder) {
      out.add(ScriptLine(
        text: cfg.reminders[reminderIdx % cfg.reminders.length],
        side: Side.center, // 提醒语走双耳，不制造方向感
        gapAfter: cfg.gap,
        isReminder: true,
      ));
      reminderIdx++;
      lineIndex++;
      if (out.length >= hardLimit) break;
    }

    // ── 2. 换边 ──
    if (sideRun >= cfg.linesPerSide) {
      sideRun = 0;
      currentSide =
          currentSide == Side.left ? Side.right : Side.left;
    }

    // ── 3. 出一句数字 ──
    final String text =
        cfg.useChineseNumerals ? chineseNumber(count) : '$count';
    out.add(ScriptLine(
      text: text,
      side: currentSide,
      gapAfter: cfg.gap,
    ));
    sideRun++;
    lineIndex++;

    // ── 4. 计数前进，到顶归零 ──
    count++;
    if (count > cfg.maxCount) count = cfg.startAt;
  }

  return out;
}

/// 一条脚本里各类句子的数量，用于 UI 显示和自检。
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
