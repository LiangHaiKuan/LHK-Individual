import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sleep_guide/sleep/script.dart';
import 'package:sleep_guide/sleep/tts_synth.dart';
import 'package:sleep_guide/sleep/wav_builder.dart';

/// 音频引擎 + 稿子逻辑的单元测试。
///
/// 测的都是"不测就会出事、出事还听不出来"的地方：
/// 声道增益算错、4 秒停顿变成 4.2 秒、WAV 头写错文件打不开、
/// 数到 100 变成"一百、一百"。
void main() {
  group('WavBuilder —— 声道与停顿', () {
    test('文件头合法，能被解析回来', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(100);
      for (int i = 0; i < 100; i++) {
        pcm[i] = (8000 * (i / 100)).round();
      }
      b.addPcm(pcm, channels: 1, fadeMs: 0);

      final PcmData parsed = parseWav(b.build());
      expect(parsed.sampleRate, 24000);
      expect(parsed.channels, 2);
      expect(parsed.frames, 100);
    });

    test('推左耳：右声道应该明显更小', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(200);
      for (int i = 0; i < 200; i++) {
        pcm[i] = 10000;
      }
      b.addPcm(pcm, channels: 1, gainLeft: 1.0, gainRight: 0.08, fadeMs: 0);

      final PcmData parsed = parseWav(b.build());
      final int l = parsed.samples[100].abs();
      final int r = parsed.samples[101].abs();
      expect(l, 10000);
      expect(r, 800);
      expect(l, greaterThan(r * 5));
    });

    test('推右耳：左声道应该明显更小', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(200);
      for (int i = 0; i < 200; i++) {
        pcm[i] = 10000;
      }
      b.addPcm(pcm, channels: 1, gainLeft: 0.0, gainRight: 1.0, fadeMs: 0);

      final PcmData parsed = parseWav(b.build());
      expect(parsed.samples[100].abs(), 0);
      expect(parsed.samples[101].abs(), 10000);
    });

    test('4 秒停顿必须精确是 4 秒', () {
      final WavBuilder b = WavBuilder(24000);
      b.addSilence(const Duration(seconds: 4));

      final PcmData parsed = parseWav(b.build());
      expect(parsed.frames, 24000 * 4);
      expect(parsed.duration.inMilliseconds, 4000);
    });

    test('句子 + 4 秒停顿 = 两者相加', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(24000);
      for (int i = 0; i < pcm.length; i++) {
        pcm[i] = 3000;
      }
      b.addPcm(pcm, channels: 1, fadeMs: 0);
      b.addSilence(const Duration(seconds: 4));

      final PcmData parsed = parseWav(b.build());
      expect(parsed.duration.inMilliseconds, 5000);
    });

    test('首尾淡入淡出：第一样本必须是 0', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(2400);
      for (int i = 0; i < pcm.length; i++) {
        pcm[i] = 20000;
      }
      b.addPcm(pcm, channels: 1, fadeMs: 10);

      final PcmData parsed = parseWav(b.build());
      expect(parsed.samples[0], 0, reason: '第一帧从 0 开始，否则接缝爆音');
      expect(parsed.samples[1], lessThan(20000));
    });

    test('延迟：右轨延后 1ms，开头应该是零', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(2400);
      for (int i = 0; i < pcm.length; i++) {
        pcm[i] = 15000;
      }
      b.addPcm(pcm, channels: 1, delayRightMs: 1.0, fadeMs: 0);

      final PcmData parsed = parseWav(b.build());
      expect(parsed.samples[0], 15000);
      expect(parsed.samples[1], 0);
      expect(parsed.samples[30 * 2 + 1], 15000);
    });

    test('空输入不崩', () {
      final WavBuilder b = WavBuilder(24000);
      b.addPcm(Int16List(0), channels: 1);
      b.addSilence(Duration.zero);
      expect(parseWav(b.build()).frames, 0);
    });

    test('双声道输入按帧数算，不翻倍', () {
      // 模拟"TTS 输出双声道"这个坑：如果按单声道读，
      // 帧数会翻倍，语速减半。
      final WavBuilder b = WavBuilder(24000);
      final Int16List stereo = Int16List(2000);
      for (int i = 0; i < 2000; i++) {
        stereo[i] = 8000;
      }
      b.addPcm(stereo, channels: 2, fadeMs: 0);
      expect(parseWav(b.build()).frames, 1000);
    });
  });

  group('parseWav —— 兼容各种引擎输出', () {
    Uint8List makeWav({
      required int sampleRate,
      required int channels,
      required int bits,
      required Int16List samples,
    }) {
      final int bytesPerSample = bits ~/ 8;
      final int dataBytes = samples.length * bytesPerSample;
      // 故意在 fmt 和 data 之间插一个 LIST 块。
      // 如果实现里写死"数据从 44 字节开始"，这条测试就会失败。
      const int extraLen = 12;
      final Uint8List out = Uint8List(44 + extraLen + dataBytes);
      final ByteData bd = ByteData.view(out.buffer, out.offsetInBytes);
      void tag(int o, String s) {
        for (int i = 0; i < s.length; i++) {
          out[o + i] = s.codeUnitAt(i);
        }
      }

      tag(0, 'RIFF');
      bd.setUint32(4, out.length - 8, Endian.little);
      tag(8, 'WAVE');
      tag(12, 'fmt ');
      bd.setUint32(16, 16, Endian.little);
      bd.setUint16(20, 1, Endian.little);
      bd.setUint16(22, channels, Endian.little);
      bd.setUint32(24, sampleRate, Endian.little);
      bd.setUint32(28, sampleRate * channels * bytesPerSample, Endian.little);
      bd.setUint16(32, channels * bytesPerSample, Endian.little);
      bd.setUint16(34, bits, Endian.little);

      tag(36, 'LIST');
      bd.setUint32(40, 4, Endian.little);
      tag(44, 'INFO');

      tag(48, 'data');
      bd.setUint32(52, dataBytes, Endian.little);

      int o = 56;
      for (int i = 0; i < samples.length; i++) {
        bd.setInt16(o, samples[i], Endian.little);
        o += 2;
      }
      return out;
    }

    test('能跳过中间夹的 LIST 块找到 data', () {
      final Int16List s = Int16List.fromList(<int>[100, 200, 300, 400]);
      final Uint8List w = makeWav(
        sampleRate: 22050,
        channels: 1,
        bits: 16,
        samples: s,
      );
      final PcmData p = parseWav(w);
      expect(p.sampleRate, 22050);
      expect(p.channels, 1);
      expect(p.samples[0], 100);
      expect(p.samples[3], 400);
    });

    test('双声道文件能正确读出左右', () {
      final Int16List s = Int16List.fromList(<int>[111, 222, 333, 444]);
      final Uint8List w = makeWav(
        sampleRate: 44100,
        channels: 2,
        bits: 16,
        samples: s,
      );
      final PcmData p = parseWav(w);
      expect(p.channels, 2);
      expect(p.frames, 2);
      expect(p.samples[0], 111);
      expect(p.samples[1], 222);
    });

    test('不是 WAV 要报错', () {
      expect(() => parseWav(Uint8List(100)), throwsFormatException);
    });

    test('0 帧的合法 WAV 不崩', () {
      final Uint8List w = makeWav(
        sampleRate: 24000,
        channels: 1,
        bits: 16,
        samples: Int16List(0),
      );
      expect(parseWav(w).frames, 0);
    });
  });

  group('resampleTo —— 采样率统一', () {
    test('22050 → 44100 帧数翻倍', () {
      final Int16List out = resampleTo(Int16List(22050), 1, 22050, 44100);
      expect(out.length, 44100);
    });

    test('44100 → 24000 时长不变', () {
      final Int16List out = resampleTo(Int16List(44100), 1, 44100, 24000);
      expect((out.length - 24000).abs(), lessThanOrEqualTo(2));
    });

    test('采样率相同就原样返回', () {
      final Int16List a = Int16List.fromList(<int>[1, 2, 3]);
      expect(identical(resampleTo(a, 1, 24000, 24000), a), isTrue);
    });
  });

  group('trimSilence / normalizePeak', () {
    test('前后静音被裁掉', () {
      final Int16List pcm = Int16List(1000);
      for (int i = 400; i < 600; i++) {
        pcm[i] = 5000;
      }
      final Int16List out = trimSilence(pcm, 1, sampleRate: 24000, padMs: 0);
      expect(out.length, 200);
      expect(out[0], 5000);
    });

    test('全静音返回空', () {
      expect(trimSilence(Int16List(1000), 1, sampleRate: 24000).isEmpty, isTrue);
    });

    test('小声那句被提到和大句同级', () {
      final Int16List quiet = Int16List(100);
      for (int i = 0; i < 100; i++) {
        quiet[i] = 3000;
      }
      final Int16List loud = Int16List(100);
      for (int i = 0; i < 100; i++) {
        loud[i] = 30000;
      }
      final Int16List nq = normalizePeak(quiet);
      final Int16List nl = normalizePeak(loud);
      expect(nq[50].abs(), greaterThan(20000));
      expect((nq[50].abs() - nl[50].abs()).abs(), lessThan(3000));
    });
  });

  group('chineseNumber —— 中文读法', () {
    test('1~20 正确', () {
      expect(chineseNumber(1), '一');
      expect(chineseNumber(10), '十');
      expect(chineseNumber(11), '十一');
      expect(chineseNumber(20), '二十');
    });

    test('20~100 正确', () {
      expect(chineseNumber(21), '二十一');
      expect(chineseNumber(99), '九十九');
      expect(chineseNumber(100), '一百');
    });

    test('超范围不崩', () {
      expect(chineseNumber(1001), '1001');
      expect(chineseNumber(-1), '-1');
    });

    test('1~100 全部是中文，没有阿拉伯数字', () {
      for (int n = 1; n <= 100; n++) {
        final String s = chineseNumber(n);
        expect(s.isNotEmpty, isTrue, reason: '$n 是空串');
        expect(RegExp(r'\d').hasMatch(s), isFalse, reason: '$n 读成了 $s');
      }
    });
  });

  group('ScriptBuilder.count —— 数数往返', () {
    List<int> numbersOf(List<ScriptLine> lines) {
      final List<int> out = <int>[];
      for (final ScriptLine l in lines) {
        if (l.isReminder) continue;
        for (int n = 0; n <= 200; n++) {
          if (chineseNumber(n) == l.text) {
            out.add(n);
            break;
          }
        }
      }
      return out;
    }

    test('从 1 开始，严格递增到上限', () {
      final ScriptResult r = ScriptBuilder(seed: 1).count(CountConfig(
        peak: 20,
        minutes: 3,
        reminderEvery: const NumOption.fixed(0),
      ));
      final List<int> nums = numbersOf(r.lines);
      expect(nums.isNotEmpty, isTrue);
      expect(nums.first, 1);
      expect(nums.take(20).toList(), List<int>.generate(20, (int i) => i + 1));
    });

    test('到顶后倒回来，没有相邻重复', () {
      final ScriptResult r = ScriptBuilder(seed: 2).count(CountConfig(
        peak: 10,
        minutes: 5,
        reminderEvery: const NumOption.fixed(0),
      ));
      final List<int> nums = numbersOf(r.lines);
      expect(nums.contains(10), isTrue);
      for (int i = 0; i < nums.length - 1; i++) {
        expect(nums[i], isNot(nums[i + 1]),
            reason: '第 $i 和 ${i + 1} 个都是 ${nums[i]}，连着念了同一个数');
      }
      final int i10 = nums.indexOf(10);
      expect(nums[i10 + 1], 9);
    });

    test('倒回 1 之后重新往上', () {
      final ScriptResult r = ScriptBuilder(seed: 3).count(CountConfig(
        peak: 10,
        minutes: 5,
        reminderEvery: const NumOption.fixed(0),
      ));
      final List<int> nums = numbersOf(r.lines);
      int secondOne = -1;
      int seen = 0;
      for (int i = 0; i < nums.length; i++) {
        if (nums[i] == 1) {
          seen++;
          if (seen == 2) {
            secondOne = i;
            break;
          }
        }
      }
      expect(secondOne, greaterThan(0), reason: '应该倒数回到 1');
      expect(nums[secondOne + 1], 2, reason: '回到 1 之后要重新往上');
    });

    test('每句后面的停顿就是设定的秒数', () {
      final ScriptResult r = ScriptBuilder(seed: 4).count(const CountConfig(
        gap: NumOption.fixed(4),
        minutes: 2,
      ));
      for (final ScriptLine l in r.lines) {
        expect(l.gapAfter.inMicroseconds, 4000000);
      }
    });

    test('随机停顿落在 3~6 秒', () {
      final ScriptResult r = ScriptBuilder(seed: 5).count(const CountConfig(
        gap: NumOption.random(),
        minutes: 5,
      ));
      final Set<int> gaps = <int>{
        for (final ScriptLine l in r.lines) l.gapAfter.inSeconds,
      };
      expect(gaps.every((int g) => g >= 3 && g <= 6), isTrue);
    });

    test('数到 100 时"一百"不会连着念两次', () {
      final ScriptResult r = ScriptBuilder(seed: 6).count(CountConfig(
        peak: 100,
        minutes: 20,
        reminderEvery: const NumOption.fixed(0),
      ));
      final List<int> nums = numbersOf(r.lines);
      for (int i = 0; i < nums.length - 1; i++) {
        expect(nums[i] == 100 && nums[i + 1] == 100, isFalse);
      }
    });
  });

  group('ScriptBuilder.body —— 身体感受', () {
    test('固定四个：只有脚和手', () {
      final ScriptResult r = ScriptBuilder(seed: 11).body(BodyConfig(
        useFullList: false,
        minutes: 3,
        reminderEvery: const NumOption.fixed(0),
      ));
      final Set<String> texts = <String>{
        for (final ScriptLine l in r.lines) l.text,
      };
      expect(texts, containsAll(<String>['左脚', '右脚', '左手', '右手']));
      expect(texts.contains('左膝盖'), isFalse, reason: '固定模式不该出现膝盖');
    });

    test('完整 15 对：所有部位都出现', () {
      final ScriptResult r = ScriptBuilder(seed: 12).body(BodyConfig(
        useFullList: true,
        minutes: 30,
        reminderEvery: const NumOption.fixed(0),
      ));
      final Set<String> texts = <String>{
        for (final ScriptLine l in r.lines) l.text,
      };
      for (final BodyPair p in bodyFull) {
        expect(texts, contains(p.left), reason: '缺少 ${p.left}');
        expect(texts, contains(p.right), reason: '缺少 ${p.right}');
      }
    });

    test('部位表正好 15 对 30 个，且都能分出左右', () {
      expect(bodyFull.length, 15);
      expect(bodyFullPairCount, 15);
      for (final BodyPair p in bodyFull) {
        expect(p.left.startsWith('左'), isTrue, reason: '${p.left} 不是左侧');
        expect(p.right.startsWith('右'), isTrue, reason: '${p.right} 不是右侧');
        // 左右必须指同一个位置：去掉"左/右"之后名字要一样
        expect(p.left.substring(1), p.right.substring(1),
            reason: '${p.left} 和 ${p.right} 不是同一个部位');
      }
    });

    test('左侧部位一律走左声道', () {
      final ScriptResult r = ScriptBuilder(seed: 13).body(BodyConfig(
        useFullList: true,
        minutes: 10,
        reminderEvery: const NumOption.fixed(0),
      ));
      for (final ScriptLine l in r.lines) {
        if (l.isReminder) continue;
        if (l.text.startsWith('左')) {
          expect(l.side, Side.left, reason: '${l.text} 应该走左声道');
        }
        if (l.text.startsWith('右')) {
          expect(l.side, Side.right, reason: '${l.text} 应该走右声道');
        }
      }
    });

    test('固定四个时左右严格交替', () {
      final ScriptResult r = ScriptBuilder(seed: 14).body(BodyConfig(
        useFullList: false,
        minutes: 3,
        reminderEvery: const NumOption.fixed(0),
      ));
      final List<Side> sides = <Side>[
        for (final ScriptLine l in r.lines)
          if (!l.isReminder) l.side,
      ];
      for (int i = 0; i < sides.length - 1; i++) {
        expect(sides[i], isNot(sides[i + 1]), reason: '第 $i 句没有换边');
      }
    });
  });

  group('ScriptBuilder.randomNumbers —— 随机数字', () {
    List<int> valuesOf(List<ScriptLine> lines) {
      final List<int> out = <int>[];
      for (final ScriptLine l in lines) {
        if (l.isReminder) continue;
        for (int n = 0; n <= 10; n++) {
          if (chineseNumber(n) == l.text) {
            out.add(n);
            break;
          }
        }
      }
      return out;
    }

    test('值始终在 0~10', () {
      final ScriptResult r = ScriptBuilder(seed: 21)
          .randomNumbers(const RandomConfig(minutes: 10));
      for (final int v in valuesOf(r.lines)) {
        expect(v, inInclusiveRange(0, 10));
      }
    });

    test('相邻不重复', () {
      final ScriptResult r = ScriptBuilder(seed: 22)
          .randomNumbers(const RandomConfig(minutes: 10));
      final List<int> vals = valuesOf(r.lines);
      for (int i = 0; i < vals.length - 1; i++) {
        expect(vals[i], isNot(vals[i + 1]),
            reason: '第 $i 和 ${i + 1} 个都是 ${vals[i]}');
      }
    });

    test('大部分是小步变动（可猜）', () {
      final ScriptResult r = ScriptBuilder(seed: 23).randomNumbers(
        const RandomConfig(minutes: 20, stepMax: 3, jumpChance: 0.15),
      );
      final List<int> vals = valuesOf(r.lines);
      int small = 0;
      for (int i = 0; i < vals.length - 1; i++) {
        final int d = (vals[i + 1] - vals[i]).abs();
        if (d >= 1 && d <= 3) small++;
      }
      final double ratio = small / (vals.length - 1);
      expect(ratio, greaterThan(0.7), reason: '小步比例 ${ratio * 100}%');
    });

    test('用到了很多不同的数', () {
      final ScriptResult r = ScriptBuilder(seed: 24)
          .randomNumbers(const RandomConfig(minutes: 20));
      expect(valuesOf(r.lines).toSet().length, greaterThanOrEqualTo(8));
    });
  });

  group('ScriptBuilder.breath —— 呼吸训练', () {
    test('严格交替：吸气、呼气、吸气…', () {
      final ScriptResult r = ScriptBuilder(seed: 41).breath(const BreathConfig(
        inhale: NumOption.fixed(2),
        exhale: NumOption.fixed(2),
        minutes: 5,
      ));
      expect(r.lines.length, greaterThan(10));
      for (int i = 0; i < r.lines.length; i++) {
        expect(r.lines[i].text, i.isEven ? '吸气' : '呼气',
            reason: '第 $i 句应该是${i.isEven ? "吸气" : "呼气"}');
      }
    });

    test('不会连着两个吸气', () {
      final ScriptResult r = ScriptBuilder(seed: 42).breath(const BreathConfig(
        inhale: NumOption.fixed(2),
        exhale: NumOption.fixed(2),
        minutes: 5,
      ));
      for (int i = 0; i < r.lines.length - 1; i++) {
        expect(r.lines[i].text == r.lines[i + 1].text, isFalse,
            reason: '第 $i 和第 ${i + 1} 句都是 ${r.lines[i].text}');
      }
    });

    test('全部居中播放（不做左右交替）', () {
      final ScriptResult r = ScriptBuilder(seed: 43).breath(const BreathConfig(
        minutes: 3,
      ));
      for (final ScriptLine l in r.lines) {
        expect(l.side, Side.center, reason: '呼吸不该有左右方向');
      }
    });

    test('一轮总长精确等于 吸气+呼气', () {
      final ScriptResult r = ScriptBuilder(seed: 44).breath(const BreathConfig(
        inhale: NumOption.fixed(2),
        exhale: NumOption.fixed(2),
        holdAfterInhale: NumOption.fixed(0),
        holdAfterExhale: NumOption.fixed(0),
        minutes: 3,
      ));
      // 每两句一轮。念一个字约 0.6 秒 + gapAfter 应等于设定秒数。
      // 所以一整轮（吸+呼）的"字时长+静音时长"应 = 4 秒。
      for (int i = 0; i + 1 < r.lines.length; i += 2) {
        final int total =
            r.lines[i].gapAfter.inMilliseconds +
                r.lines[i + 1].gapAfter.inMilliseconds +
                1200; // 两个词各 0.6 秒
        expect((total - 4000).abs(), lessThanOrEqualTo(2),
            reason: '第 ${i ~/ 2} 轮是 $total 毫秒，应为 4000');
      }
    });

    test('屏息会加进静音里', () {
      final ScriptResult noHold =
          ScriptBuilder(seed: 45).breath(const BreathConfig(
        inhale: NumOption.fixed(2),
        exhale: NumOption.fixed(2),
        holdAfterInhale: NumOption.fixed(0),
        minutes: 3,
      ));
      final ScriptResult withHold =
          ScriptBuilder(seed: 45).breath(const BreathConfig(
        inhale: NumOption.fixed(2),
        exhale: NumOption.fixed(2),
        holdAfterInhale: NumOption.fixed(1),
        minutes: 3,
      ));
      expect(withHold.lines[0].gapAfter.inMilliseconds,
          noHold.lines[0].gapAfter.inMilliseconds + 1000);
    });

    test('随机呼吸长度落在 1~3 秒', () {
      final ScriptResult r = ScriptBuilder(seed: 46).breath(const BreathConfig(
        inhale: NumOption.random(),
        exhale: NumOption.random(),
        minutes: 10,
      ));
      final Set<int> lengths = <int>{
        for (final ScriptLine l in r.lines)
          ((l.gapAfter.inMilliseconds + 600) / 1000).round(),
      };
      expect(lengths.every((int v) => v >= 1 && v <= 3), isTrue,
          reason: '实际长度 $lengths');
    });

    test('时长越长句子越多', () {
      final int one = ScriptBuilder(seed: 47)
          .breath(const BreathConfig(minutes: 1))
          .lines
          .length;
      final int five = ScriptBuilder(seed: 47)
          .breath(const BreathConfig(minutes: 5))
          .lines
          .length;
      expect(five, greaterThan(one * 3));
    });
  });

  group('NumOption / 时长', () {
    test('固定值不受随机影响', () {
      const NumOption o = NumOption.fixed(4);
      for (int i = 0; i < 20; i++) {
        expect(o.resolve(Random(i), 1, 10), 4);
      }
    });

    test('随机值落在区间内', () {
      const NumOption o = NumOption.random();
      for (int i = 0; i < 50; i++) {
        final int v = o.resolve(Random(i), 3, 6);
        expect(v, inInclusiveRange(3, 6));
      }
    });

    test('isOff 只对固定 0 成立', () {
      expect(const NumOption.fixed(0).isOff, isTrue);
      expect(const NumOption.fixed(4).isOff, isFalse);
      expect(const NumOption.random().isOff, isFalse);
    });

    test('1 分钟大约 12 句（停顿 4 秒）', () {
      final ScriptResult r = ScriptBuilder(seed: 31).count(const CountConfig(
        minutes: 1,
        reminderEvery: NumOption.fixed(0),
      ));
      expect(r.lines.length, inInclusiveRange(8, 16),
          reason: '实际 ${r.lines.length} 句');
    });

    test('时长越大句子越多', () {
      final int one = ScriptBuilder(seed: 32)
          .count(const CountConfig(
              minutes: 1, reminderEvery: NumOption.fixed(0)))
          .lines
          .length;
      final int five = ScriptBuilder(seed: 32)
          .count(const CountConfig(
              minutes: 5, reminderEvery: NumOption.fixed(0)))
          .lines
          .length;
      expect(five, greaterThan(one * 3));
    });
  });
}
