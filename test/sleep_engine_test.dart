import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sleep_guide/sleep/script.dart';
import 'package:sleep_guide/sleep/tts_synth.dart';
import 'package:sleep_guide/sleep/wav_builder.dart';

/// 音频引擎的核心逻辑测试。
///
/// 这几条测的都是"不测就会出事、出事还听不出来"的地方：
/// 声道增益算错、4 秒停顿变成 4.2 秒、WAV 头写错导致文件打不开。
void main() {
  group('WavBuilder —— 声道与停顿', () {
    test('文件头合法，能被解析回来', () {
      final WavBuilder b = WavBuilder(24000);
      // 造 100 帧的正弦波
      final Int16List pcm = Int16List(100);
      for (int i = 0; i < 100; i++) {
        pcm[i] = (8000 * (i / 100)).round();
      }
      b.addPcm(pcm, channels: 1, fadeMs: 0);

      final Uint8List bytes = b.build();
      final PcmData parsed = parseWav(bytes);

      expect(parsed.sampleRate, 24000);
      expect(parsed.channels, 2); // 输出一定是立体声
      expect(parsed.frames, 100);
    });

    test('左声道推进去，右声道应该明显更小', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(200);
      for (int i = 0; i < 200; i++) {
        pcm[i] = 10000; // 恒定值，方便算
      }
      b.addPcm(pcm, channels: 1, gainLeft: 1.0, gainRight: 0.08, fadeMs: 0);

      final PcmData parsed = parseWav(b.build());
      final int l = parsed.samples[100].abs();
      final int r = parsed.samples[101].abs();

      expect(l, 10000);
      expect(r, 800); // 10000 × 0.08
      expect(l, greaterThan(r * 5)); // 方向感必须成立
    });

    test('右声道推进去，左声道应该明显更小', () {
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

    test('句子 + 4 秒停顿，总长要等于两者相加', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(24000); // 1 秒
      for (int i = 0; i < pcm.length; i++) {
        pcm[i] = 3000;
      }
      b.addPcm(pcm, channels: 1, fadeMs: 0);
      b.addSilence(const Duration(seconds: 4));

      final PcmData parsed = parseWav(b.build());
      expect(parsed.duration.inMilliseconds, 5000);
    });

    test('首尾淡入淡出：第一样本必须是 0，不能直接跳变', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(2400); // 100ms
      for (int i = 0; i < pcm.length; i++) {
        pcm[i] = 20000;
      }
      b.addPcm(pcm, channels: 1, fadeMs: 10);

      final PcmData parsed = parseWav(b.build());
      expect(parsed.samples[0], 0, reason: '第一帧必须从 0 开始，否则接缝会爆音');
      expect(parsed.samples[1], lessThan(20000));
    });

    test('延迟：右轨延后 1ms，右轨开头应该是零', () {
      final WavBuilder b = WavBuilder(24000);
      final Int16List pcm = Int16List(2400);
      for (int i = 0; i < pcm.length; i++) {
        pcm[i] = 15000;
      }
      b.addPcm(
        pcm,
        channels: 1,
        delayRightMs: 1.0, // 24 帧
        fadeMs: 0,
      );

      final PcmData parsed = parseWav(b.build());
      // 第 0 帧：左已经有声，右还是 0
      expect(parsed.samples[0], 15000);
      expect(parsed.samples[1], 0);
      // 第 30 帧：右边也起来了
      expect(parsed.samples[30 * 2 + 1], 15000);
    });

    test('空输入不崩', () {
      final WavBuilder b = WavBuilder(24000);
      b.addPcm(Int16List(0), channels: 1);
      b.addSilence(Duration.zero);
      final PcmData parsed = parseWav(b.build());
      expect(parsed.frames, 0);
    });
  });

  group('parseWav —— 兼容各种引擎输出', () {
    /// 造一个指定参数的 WAV，模拟不同 TTS 引擎的输出。
    Uint8List makeWav({
      required int sampleRate,
      required int channels,
      required int bits,
      required Int16List samples,
    }) {
      final int bytesPerSample = bits ~/ 8;
      final int dataBytes = samples.length * bytesPerSample;
      // 故意在 fmt 和 data 之间插一个 LIST 块，模拟真实文件。
      // 如果实现里写死"数据从 44 字节开始"，这条测试就会失败。
      const int extraLen = 12;
      final Uint8List out = Uint8List(44 + extraLen + dataBytes);
      final ByteData bd = ByteData.view(out.buffer);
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

    test('不是 WAV 要报错，而不是返回一堆噪音', () {
      final Uint8List junk = Uint8List(100);
      expect(() => parseWav(junk), throwsFormatException);
    });

    test('只有 44 字节空头要报错', () {
      final Uint8List w = makeWav(
        sampleRate: 24000,
        channels: 1,
        bits: 16,
        samples: Int16List(0),
      );
      // 应该是合法的（0 帧）而不是崩
      final PcmData p = parseWav(w);
      expect(p.frames, 0);
    });
  });

  group('resampleTo —— 采样率统一', () {
    test('22050 → 44100 帧数翻倍', () {
      final Int16List in22050 = Int16List(22050); // 1 秒
      final Int16List out = resampleTo(in22050, 1, 22050, 44100);
      expect(out.length, 44100);
    });

    test('44100 → 24000 时长不变（帧数按比例缩）', () {
      final Int16List in44100 = Int16List(44100);
      final Int16List out = resampleTo(in44100, 1, 44100, 24000);
      expect((out.length - 24000).abs(), lessThanOrEqualTo(2));
    });

    test('采样率相同就原样返回，不做无谓插值', () {
      final Int16List a = Int16List.fromList(<int>[1, 2, 3]);
      expect(identical(resampleTo(a, 1, 24000, 24000), a), isTrue);
    });
  });

  group('trimSilence —— 裁掉句首空白', () {
    test('前后静音被裁掉，中间的有声段保住', () {
      final Int16List pcm = Int16List(1000);
      // 中间 400~600 有声音
      for (int i = 400; i < 600; i++) {
        pcm[i] = 5000;
      }
      final Int16List out = trimSilence(pcm, 1, sampleRate: 24000, padMs: 0);
      expect(out.length, 200);
      expect(out[0], 5000);
    });

    test('全静音返回空，调用方应跳过这句', () {
      final Int16List pcm = Int16List(1000);
      final Int16List out = trimSilence(pcm, 1, sampleRate: 24000);
      expect(out.isEmpty, isTrue);
    });
  });

  group('normalizePeak —— 句间音量拉平', () {
    test('小声的那句被提上来，和大句电平接近', () {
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
      expect(nl[50].abs(), greaterThan(20000));
      // 归一化后两者峰值应该在同一量级
      expect((nq[50].abs() - nl[50].abs()).abs(), lessThan(3000));
    });
  });

  group('buildScript —— 节奏稿子', () {
    test('每侧 2 句：左 左 右 右 左 左', () {
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          linesPerSide: 2,
          totalDuration: Duration(seconds: 30),
          reminderEveryN: 0,
        ),
      );

      expect(lines[0].side, Side.left);
      expect(lines[1].side, Side.left);
      expect(lines[2].side, Side.right);
      expect(lines[3].side, Side.right);
      expect(lines[4].side, Side.left);
      expect(lines[5].side, Side.left);

      // 数字确实在递增
      expect(lines[0].text, '一');
      expect(lines[1].text, '二');
      expect(lines[2].text, '三');
    });

    test('每侧 1 句：左 右 左 右（A 型）', () {
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          linesPerSide: 1,
          totalDuration: Duration(seconds: 20),
          reminderEveryN: 0,
        ),
      );
      expect(lines[0].side, Side.left);
      expect(lines[1].side, Side.right);
      expect(lines[2].side, Side.left);
      expect(lines[3].side, Side.right);
    });

    test('每句后面的停顿就是设定的 4 秒', () {
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          gap: Duration(seconds: 4),
          totalDuration: Duration(seconds: 10),
        ),
      );
      for (final ScriptLine l in lines) {
        expect(l.gapAfter.inMicroseconds, 4000000);
      }
    });

    test('数到 10 归零重来', () {
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          linesPerSide: 2,
          maxCount: 10,
          totalDuration: Duration(minutes: 5),
          reminderEveryN: 0,
        ),
      );
      expect(lines[9].text, '十');
      expect(lines[10].text, '一', reason: '数到 10 之后必须回到 1');
    });

    test('提醒句走双耳居中，且不破坏左右交替', () {
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          linesPerSide: 2,
          totalDuration: Duration(minutes: 2),
          reminderEveryN: 6,
          reminders: <String>['请不要走神'],
        ),
      );
      final List<ScriptLine> reminders =
          lines.where((ScriptLine l) => l.isReminder).toList();
      expect(reminders.isNotEmpty, isTrue);
      for (final ScriptLine r in reminders) {
        expect(r.side, Side.center);
        expect(r.text, '请不要走神');
      }
    });

    test('生成总时长要接近设定值（误差不超过一句）', () {
      const Duration target = Duration(minutes: 3);
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          gap: Duration(seconds: 4),
          totalDuration: target,
          reminderEveryN: 0,
        ),
      );
      // 按估计的每句 1.3 秒 + 4 秒 = 5.3 秒算
      final Duration est = Duration(
        milliseconds: lines.length * 5300,
      );
      expect(
        (est.inSeconds - target.inSeconds).abs(),
        lessThan(10),
        reason: '生成句数应当刚好填满设定时长',
      );
    });

    test('参数离谱也不爆内存', () {
      final List<ScriptLine> lines = buildScript(
        const ScriptConfig(
          gap: Duration(seconds: 1),
          totalDuration: Duration(hours: 5),
        ),
      );
      expect(lines.length, lessThanOrEqualTo(4000));
    });
  });

  group('chineseNumber', () {
    test('1~20 读法正确', () {
      expect(chineseNumber(1), '一');
      expect(chineseNumber(10), '十');
      expect(chineseNumber(11), '十一');
      expect(chineseNumber(20), '二十');
    });

    test('超范围退回阿拉伯数字，不崩', () {
      expect(chineseNumber(101), '101');
    });
  });
}
