import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../debug/log_bus.dart';
import 'script.dart';
import 'tts_synth.dart';
import 'wav_builder.dart';

/// 生成一条完整音频的流程。
///
/// 这就是你提的路线，落到代码上分四步：
///
/// ```
///   稿子（ScriptLine 列表）
///      ↓ ① 逐句 TTS 合成 → 拿到 PCM
///      ↓ ② 裁静音、归一化、统一采样率
///      ↓ ③ 按左/右给两轨乘不同增益（这一步就是"裁剪声道"）
///      ↓ ④ 每句后面塞 4 秒纯静音，全部拼成一条立体声 WAV
///   一个可以直接播放的 .wav 文件
/// ```
///
/// 第 ③ 步的增益怎么给，见 [ChannelStyle]。这是整套方案里
/// "听起来到底有没有左右感"的唯一旋钮，也是唯一会主观分歧的地方。
class AudioGenerator {
  AudioGenerator({TtsSynth? synth}) : _synth = synth ?? TtsSynth.instance;

  final TtsSynth _synth;

  /// 进度回调：0~1，附带当前在干嘛。
  void Function(double progress, String stage)? onProgress;

  bool _cancelled = false;

  /// 请求停下（用户点了停止）。
  void cancel() => _cancelled = true;

  /// 生成。
  ///
  /// [targetSampleRate] 是整个文件统一用的采样率。不同手机的 TTS 采样率不同，
  /// 统一成 24000 对语音足够，而且体积只有 44100 的一半。
  ///
  /// 返回生成的文件路径 + 实际时长。
  Future<GenerateResult> generate(
    List<ScriptLine> lines, {
    ChannelStyle style = const ChannelStyle(),
    int targetSampleRate = 24000,
    String fileName = 'sleep_demo.wav',
  }) async {
    _cancelled = false;
    if (lines.isEmpty) {
      throw ArgumentError('稿子是空的');
    }

    final Directory dir = await getApplicationDocumentsDirectory();
    final Directory work = Directory('${dir.path}/sleep_work');
    if (!await work.exists()) {
      await work.create(recursive: true);
    }

    // ── 1. 先把稿子里**不同的句子**合成一遍（去重）──
    //
    // 关键优化：数到 1~10 循环，"一"会出现几十次。
    // 如果每出现一次就合成一次，30 分钟要合成 350 次，
    // 手机要跑十几分钟，流量和电量都不值。
    // 去重后最多只需要合成"1~10 个字 + 几句提醒" ≈ 15 次。
    final Map<String, Int16List> cache = <String, Int16List>{};
    final List<String> unique = <String>[];
    for (final ScriptLine line in lines) {
      if (!cache.containsKey(line.text)) {
        cache[line.text] = Int16List(0);
        unique.add(line.text);
      }
    }

    L.i('GEN', '稿子 ${lines.length} 句，去重后只需合成 ${unique.length} 句');

    int done = 0;
    for (final String text in unique) {
      if (_cancelled) throw const GenerateCancelled();

      onProgress?.call(
        done / (unique.length + 1) * 0.9,
        '合成中 ${done + 1}/${unique.length}：$text',
      );

      final String safe = _safeName(text);
      final String path = '${work.path}/seg_$safe.wav';

      try {
        final SynthResult r = await _synth.synthesizeToPcm(text, path);
        Int16List pcm = r.pcm.samples;
        final int ch = r.pcm.channels;

        // ── 2. 加工：裁静音 → 重采样 → 归一化 → 降单声道 ──
        //
        // 顺序是有讲究的：
        //   先裁静音（按原始采样率算 pad 帧数才对）
        //   再重采样（裁完变短，重采样更快）
        //   再归一化（峰值要在最终长度上算）
        //   最后降单声道（前面几步都要知道声道数 ch）
        pcm = trimSilence(
          pcm, ch,
          sampleRate: r.pcm.sampleRate,
          padMs: 30,
        );
        if (pcm.isEmpty) {
          // 缓存空数组而不是跳过缓存：否则下次这个字又会被重新合成一遍
          L.w('GEN', '"$text" 合成出来全是静音，跳过');
          cache[text] = Int16List(0);
          done++;
          continue;
        }
        pcm = resampleTo(pcm, ch, r.pcm.sampleRate, targetSampleRate);
        pcm = normalizePeak(pcm);

        // 缓存前统一降成单声道。
        //
        // 这一步不能省：TTS 的输出可能是单声道也可能是双声道（看引擎），
        // 如果直接把双声道的数据缓存下来，拼接时按单声道读，
        // 一首"一二三四"就会被当成"一一个二二个"…帧数翻倍，
        // 听感上是语速突然变慢一半。降成单声道后，后面统一按 1 声道处理。
        cache[text] = _toMono(pcm, ch);
        L.d('GEN', '"$text" 加工完成：${cache[text]!.length} 帧（单声道）');
      } catch (e) {
        if (e is TtsUnsupportedException) rethrow;
        L.e('GEN', '"$text" 合成失败', e);
        // 单句失败不炸整个流程 —— 助眠音频少一句不影响大局，
        // 但整个生成失败你就没东西听了。跳过并记账。
        cache[text] = Int16List(0);
      }
      done++;
    }

    if (_cancelled) throw const GenerateCancelled();

    // ── 3. 按稿子顺序拼成一条完整音频 ──
    onProgress?.call(0.92, '拼接音频…');

    final WavBuilder wav = WavBuilder(targetSampleRate);
    for (final ScriptLine line in lines) {
      final Int16List pcm = cache[line.text] ?? Int16List(0);
      final Gains g = style.gainsFor(line.side);

      if (pcm.isNotEmpty) {
        // 弱势那一轨延后 delayMs 毫秒，制造方向感（Haas 效应）
        final double dL = line.side == Side.right ? style.delayMs : 0.0;
        final double dR = line.side == Side.left ? style.delayMs : 0.0;

        wav.addPcm(
          pcm,
          channels: 1, // 已重采样成单声道，进 WavBuilder 时再做左右分配
          gainLeft: g.left,
          gainRight: g.right,
          delayLeftMs: dL,
          delayRightMs: dR,
          fadeMs: 10,
        );
      }

      // ── 4. 句号后面那段停顿 ──
      //
      // 注意这里是**精确**的 4 秒：按采样率换算成帧数，
      // 和句子本身的长度无关。你要求的"遇到句号就停 4 秒"就靠这一行。
      wav.addSilence(line.gapAfter);
    }

    if (_cancelled) throw const GenerateCancelled();

    // ── 写盘 ──
    final String outPath = '${work.path}/$fileName';
    final File out = File(outPath);
    await out.writeAsBytes(wav.build(), flush: true);

    // 清掉旧文件，只留刚生成的这一个。
    //
    // 两种情况都要清：
    //   · seg_ 开头的临时分段（上一次被取消、或换了参数导致字集合变了）
    //   · 上一版的成品（文件名带时间戳，不删就会一直累积，
    //     30 分钟一个大约 30MB，几天就把手机塞满）
    try {
      await for (final FileSystemEntity e in work.list()) {
        // 只认文件名前缀，不按路径分隔符判断 —— Windows 上是反斜杠，
        // 用 contains('/seg_') 会一个都匹配不到。
        final String base = e.path.split(RegExp(r'[/\\]')).last;
        if (e.path == outPath) continue; // 刚写的这个别删
        final bool stale =
            base.startsWith('seg_') || base.startsWith('sleep_');
        if (e is File && stale) {
          try {
            await e.delete();
          } catch (_) {
            // 删不掉不影响播放，忽略
          }
        }
      }
    } catch (e) {
      L.w('GEN', '清理临时分段失败（不影响播放）：$e');
    }

    onProgress?.call(1.0, '完成');

    final GenerateResult result = GenerateResult(
      path: outPath,
      duration: wav.duration,
      sampleRate: targetSampleRate,
      lineCount: lines.length,
      synthCount: unique.length,
    );
    L.i('GEN', '生成完成 ${result.path} 时长 ${result.duration}');
    return result;
  }

  static String _safeName(String s) {
    // 把文字转成纯 ASCII 文件名。
    //
    // 不用 String.hashCode：它是 32 位的，碰撞概率虽然低，但一旦两个
    // 不同的字撞到同一个名字，后面那句就会直接复用前一句的音频
    // （听起来像"卡住重复念同一个字"），而且极难排查。
    // 这里用逐字符码点的加法 + 长度，冲突概率低到可以忽略，
    // 而且同样的文字永远得到同样的名字（分段可复用）。
    int h = 17;
    for (int i = 0; i < s.length; i++) {
      h = (h * 31 + s.codeUnitAt(i)) & 0x7fffffff;
    }
    return 'w${h.toRadixString(16)}_${s.length}';
  }

  /// 多声道 → 单声道（取平均）。
  ///
  /// 为什么取平均而不是只取左声道：TTS 的双声道通常是"两轨相同"的假立体声，
  /// 取平均和取左轨结果一样；但万一某天接了真立体声源（比如自己录的音），
  /// 只取左轨会丢掉右声道的信息。取平均是两种情况都安全的选择。
  static Int16List _toMono(Int16List pcm, int channels) {
    if (channels <= 1) return pcm;
    final int frames = pcm.length ~/ channels;
    final Int16List out = Int16List(frames);
    for (int i = 0; i < frames; i++) {
      int sum = 0;
      for (int c = 0; c < channels; c++) {
        sum += pcm[i * channels + c];
      }
      out[i] = (sum / channels).round().clamp(-32768, 32767);
    }
    return out;
  }
}

class GenerateResult {
  const GenerateResult({
    required this.path,
    required this.duration,
    required this.sampleRate,
    required this.lineCount,
    required this.synthCount,
  });

  final String path;
  final Duration duration;
  final int sampleRate;
  final int lineCount;

  /// 实际合成（调 TTS）的句数。去重后的数量，通常远小于 [lineCount]。
  final int synthCount;
}

class GenerateCancelled implements Exception {
  const GenerateCancelled();
  @override
  String toString() => '已取消';
}

/// 声道风格 —— **整个方案唯一需要靠耳朵调的东西**。
///
/// 这是我要跟你说实话的地方
/// ------------------------
/// 用"给某一轨乘系数"来实现左右声道，有一个物理上限：
///
/// TTS 出来的 L 和 R 两条轨**内容完全一样**（假立体声，声像在正中间）。
/// 对这种情况：
///
///   · 只把右轨压到 0                       → 声音变轻，但仍在正中间
///   · 反过来把左轨放大、右轨压 0            → 偏心一点点，主要效果是变响
///
/// 因为左右两轨同相位，**没法靠调增益让它真的"跑到耳朵外面"**。
/// 真要明显偏侧，得让两轨有相位差（Time-of-Arrival 错位）——
/// 也就是你最初说的"左右声道稍微错开一下"。
///
/// 下面 [delayMs] 就是干这个用的：把弱的那一轨延后几毫秒，
/// 利用人耳的"先入为主"效应（Haas effect），大脑会把声源定位到**先到的**那只耳朵。
/// 0.5~1.5ms 是能听出方向又不至于变成回声的甜区。
class ChannelStyle {
  const ChannelStyle({
    this.strongGain = 1.0,
    this.weakGain = 0.08,
    this.centerGain = 1.0,
    this.delayMs = 0.0,
  });

  /// 目标那一侧的增益。1.0 = 原样。
  final double strongGain;

  /// 另一侧的增益。越小方向感越强，但整体音量也越小。
  ///
  /// 0.0 = 完全单耳（只剩一只耳朵出声）。
  /// 0.08 ≈ 听感上基本只在目标侧，但另一侧不是"断掉"的，
  ///        这点残留很重要：完全单耳在夜深人静时显得很"假"、很刺。
  final double weakGain;

  /// 居中（走神提醒）时两边的增益。
  final double centerGain;

  /// 弱势侧的延迟（毫秒）。0 = 不延迟，纯靠增益。
  /// 这是"左右稍微错开"的实现：给出一丝丝方向感，不改音色。
  final double delayMs;

  Gains gainsFor(Side side) {
    // 用 switch 表达式而不是 switch 语句：
    // 语句形式"所有分支都 return"时，Dart 的分析器仍可能报
    // "body might complete normally"，取决于 SDK 版本。
    // 表达式形式必定有返回值，编译器不会有疑问。
    return switch (side) {
      Side.left => Gains(left: strongGain, right: weakGain),
      Side.right => Gains(left: weakGain, right: strongGain),
      Side.center => Gains(left: centerGain, right: centerGain),
    };
  }

  ChannelStyle copyWith({
    double? strongGain,
    double? weakGain,
    double? centerGain,
    double? delayMs,
  }) {
    return ChannelStyle(
      strongGain: strongGain ?? this.strongGain,
      weakGain: weakGain ?? this.weakGain,
      centerGain: centerGain ?? this.centerGain,
      delayMs: delayMs ?? this.delayMs,
    );
  }

  /// 预设：给 UI 上的三档。
  static const ChannelStyle soft = ChannelStyle(
    strongGain: 1.0,
    weakGain: 0.25,
    delayMs: 0,
  );

  static const ChannelStyle medium = ChannelStyle(
    strongGain: 1.0,
    weakGain: 0.08,
    delayMs: 0.6,
  );

  static const ChannelStyle hard = ChannelStyle(
    strongGain: 1.0,
    weakGain: 0.0,
    delayMs: 0,
  );
}

/// 某个侧向对应的左右增益。
///
/// 注意：这个类必须放在**顶层**，不能写在 ChannelStyle 里面。
/// Dart 不支持嵌套类（写里面会报 "Classes can't be declared inside
/// other classes"）。
class Gains {
  const Gains({required this.left, required this.right});

  final double left;
  final double right;

  @override
  String toString() =>
      'L=${left.toStringAsFixed(2)} R=${right.toStringAsFixed(2)}';
}
