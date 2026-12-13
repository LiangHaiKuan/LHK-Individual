import 'dart:typed_data';

/// 立体声 WAV 的封装与拼接。
///
/// 为什么自己写、不用 ffmpeg
/// -------------------------
/// 手机上不可能带 ffmpeg（几十 MB，且要 native so）。而这个 Demo 需要的
/// 音频加工只有三件事，全是纯算术，Dart 里几十行就能写完：
///
///   1. 把单声道 PCM 复制成"左右完全一样"的立体声；
///   2. 给左/右声道各乘一个增益系数（这就是"裁剪声道"，把另一只耳朵压低）；
///   3. 在句子之间插入一段纯静音（4 秒停顿）。
///
/// "把左声道压低、右声道抬高"本质上就是一次乘法：
///     新左轨[i] = 旧左轨[i] × gainLeft      (gainLeft 取 0.0 就完全静音)
///     新右轨[i] = 旧右轨[i] × gainRight
/// 所以不需要任何音频库，也就没有 native 依赖、没有版权、没有体积问题。
///
/// 关于负增益（真的把声像推到一侧）
/// -------------------------------
/// 只把对侧压到 0，声音还在正中间（只是变轻）。
/// 想让它"偏到右边"，得用 mid/side 弱化相反相位：
///     L' = L·gL − R·k,  R' = R·gR − L·k
/// 当 L = R（TTS 出来的假立体声）时，L' = L(gL−k)，两轨内容还是同相，
/// 所以**只能变轻，不能真的偏过去**。这是这种"单轨增益"法的物理上限，
/// 也是本 Demo 必须靠"另一轨压到 0.05"来制造左右感的原因。
class WavBuilder {
  WavBuilder(this.sampleRate);

  final int sampleRate;

  /// 累积的立体声帧（每帧 2 个 int16：左、右）。
  final List<Int16List> _chunks = <Int16List>[];

  /// 当前总帧数。
  int get frameCount {
    int n = 0;
    for (final Int16List c in _chunks) {
      n += c.length >> 1;
    }
    return n;
  }

  /// 时长。
  Duration get duration =>
      Duration(microseconds: frameCount * 1000000 ~/ sampleRate);

  /// 追加一段静音。
  void addSilence(Duration d) {
    final int frames = (d.inMicroseconds * sampleRate) ~/ 1000000;
    if (frames <= 0) return;
    _chunks.add(Int16List(frames * 2)); // 全 0 就是静音
  }

  /// 追加一段单声道/立体声 PCM，并按左右增益加工。
  ///
  /// [pcm] 是 16 bit 小端有符号整数。如果是单声道（[channels] == 1），
  /// 左右两轨内容相同；如果是双声道，按原样取左右。
  ///
  /// [gainLeft] / [gainRight] 取值 0.0 ~ 1.5，1.0 表示不改变。
  /// 超过 1.0 会提升该侧音量（有削波风险，内部做了软限幅）。
  ///
  /// [fadeMs] 是首尾淡入淡出，默认 8ms。**这一步不能省**：拼接处如果不做
  /// 淡入淡出，波形从非零直接跳变，听感上是"咔哒"一声爆音，深夜戴耳机会
  /// 非常刺耳。
  /// [delayLeftMs] / [delayRightMs]：把某一轨整体往后推几毫秒。
  ///
  /// 这是"左右稍微错开"的实现。原理是 Haas 效应（先入为主）：
  /// 两耳听到同一段声音、但一只耳朵早 0.5~1ms，大脑会判定声源在**早的那侧**，
  /// 而且不会听成回声。0.5~1.5ms 是可听出方向又不破坏音色的甜区；
  /// 超过 ~25ms 就会开始被听成两个声音，所以这里有上限保护。
  ///
  /// 延迟那一轨的前 [delayFrames] 帧补 0，整段因此变长一点点（几毫秒），
  /// 对 4 秒停顿的节奏没有影响。
  void addPcm(
    Int16List pcm, {
    int channels = 1,
    double gainLeft = 1.0,
    double gainRight = 1.0,
    double delayLeftMs = 0.0,
    double delayRightMs = 0.0,
    int fadeMs = 8,
  }) {
    if (pcm.isEmpty) return;

    final int srcFrames = pcm.length ~/ channels;

    int msToFrames(double ms) {
      final double capped = ms.clamp(0.0, 25.0);
      return (sampleRate * capped / 1000).round();
    }

    final int dL = msToFrames(delayLeftMs);
    final int dR = msToFrames(delayRightMs);
    final int pad = dL > dR ? dL : dR;

    // 补零让两条轨都有地方放延迟头
    final int totalFrames = srcFrames + pad;
    final Int16List out = Int16List(totalFrames * 2);

    final int fadeFrames = (sampleRate * fadeMs) ~/ 1000;
    final int fadeIn = fadeFrames.clamp(0, srcFrames ~/ 2);
    final int fadeOut = fadeFrames.clamp(0, srcFrames ~/ 2);

    for (int i = 0; i < srcFrames; i++) {
      double l;
      double r;
      if (channels >= 2) {
        l = pcm[i * channels].toDouble();
        r = pcm[i * channels + 1].toDouble();
      } else {
        l = pcm[i].toDouble();
        r = pcm[i].toDouble();
      }

      l *= gainLeft;
      r *= gainRight;

      // 淡入淡出：只在首尾几十毫秒内生效
      if (i < fadeIn) {
        final double k = i / fadeIn;
        l *= k;
        r *= k;
      } else if (i >= srcFrames - fadeOut) {
        final double k = (srcFrames - 1 - i) / fadeOut;
        l *= k;
        r *= k;
      }

      out[(i + dL) * 2] = _clip(l);
      out[(i + dR) * 2 + 1] = _clip(r);
    }
    _chunks.add(out);
  }

  /// 软限幅：超出 int16 范围就截断，避免溢出翻成反相噪音。
  static int _clip(double v) {
    if (v > 32767) return 32767;
    if (v < -32768) return -32768;
    return v.round();
  }

  /// 输出完整 WAV 字节（44 字节头 + PCM 数据）。
  Uint8List build() {
    final int totalFrames = frameCount;
    final int dataBytes = totalFrames * 2 * 2; // 帧数 × 2 声道 × 2 字节
    final Uint8List out = Uint8List(44 + dataBytes);
    // 必须带上 offsetInBytes。虽然这里新建的 Uint8List offset 一定是 0，
    // 但漏掉这个参数是个定时炸弹：一旦哪天有人改成从大 buffer 里切一段，
    // 写出来的就是满屏乱码，而且症状是"文件能打开但内容全是噪音"，极难排查。
    final ByteData bd = ByteData.view(out.buffer, out.offsetInBytes);

    void ascii(int offset, String s) {
      for (int i = 0; i < s.length; i++) {
        out[offset + i] = s.codeUnitAt(i);
      }
    }

    ascii(0, 'RIFF');
    bd.setUint32(4, 36 + dataBytes, Endian.little);
    ascii(8, 'WAVE');

    ascii(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little); // fmt 块大小
    bd.setUint16(20, 1, Endian.little); // PCM
    bd.setUint16(22, 2, Endian.little); // 双声道
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, sampleRate * 2 * 2, Endian.little); // 字节率
    bd.setUint16(32, 4, Endian.little); // 块对齐
    bd.setUint16(34, 16, Endian.little); // 位深

    ascii(36, 'data');
    bd.setUint32(40, dataBytes, Endian.little);

    int offset = 44;
    for (final Int16List c in _chunks) {
      for (int i = 0; i < c.length; i++) {
        bd.setInt16(offset, c[i], Endian.little);
        offset += 2;
      }
    }
    return out;
  }

  /// 清空（复用同一个 builder 重排时间轴时用）。
  void clear() => _chunks.clear();
}
