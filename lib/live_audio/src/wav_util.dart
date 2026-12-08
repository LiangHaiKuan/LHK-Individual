import 'dart:typed_data';

import 'protocol.dart';

/// 构造 44 字节标准 WAV 头（与发送端 `segwriter.py: wav_header()` 一致）。
///
/// ```python
/// struct.pack("<4sI4s4sIHHIIHH4sI",
///             b"RIFF", 36 + data_bytes, b"WAVE",
///             b"fmt ", 16, 1, ch, sr, byte_rate, block_align, bits,
///             b"data", data_bytes)
/// ```
Uint8List wavHeader(
  int dataBytes, {
  int sr = kSampleRate,
  int ch = kChannels,
  int bits = 16,
}) {
  final blockAlign = ch * bits ~/ 8;
  final byteRate = sr * blockAlign;
  final b = ByteData(44);

  b.setUint8(0, 0x52); // R
  b.setUint8(1, 0x49); // I
  b.setUint8(2, 0x46); // F
  b.setUint8(3, 0x46); // F
  b.setUint32(4, 36 + dataBytes, Endian.little);

  b.setUint8(8, 0x57); // W
  b.setUint8(9, 0x41); // A
  b.setUint8(10, 0x56); // V
  b.setUint8(11, 0x45); // E

  b.setUint8(12, 0x66); // f
  b.setUint8(13, 0x6D); // m
  b.setUint8(14, 0x74); // t
  b.setUint8(15, 0x20); // (空格)
  b.setUint32(16, 16, Endian.little); // fmt 块长度
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, ch, Endian.little);
  b.setUint32(24, sr, Endian.little);
  b.setUint32(28, byteRate, Endian.little);
  b.setUint16(32, blockAlign, Endian.little);
  b.setUint16(34, bits, Endian.little);

  b.setUint8(36, 0x64); // d
  b.setUint8(37, 0x61); // a
  b.setUint8(38, 0x74); // t
  b.setUint8(39, 0x61); // a
  b.setUint32(40, dataBytes, Endian.little);

  return b.buffer.asUint8List();
}

/// 判断一段字节是不是以 RIFF 开头（即看起来像 WAV）。
bool looksLikeWav(Uint8List d) {
  if (d.length < 12) return false;
  return d[0] == 0x52 && d[1] == 0x49 && d[2] == 0x46 && d[3] == 0x46;
}

/// 从 WAV 头里读 `data` 块声明的长度；读不到返回 null。
int? wavDataLength(Uint8List d) {
  if (d.length < 44) return null;
  final b = ByteData.sublistView(d, 0, 44);
  final riffSize = b.getUint32(4, Endian.little);
  final dataSize = b.getUint32(40, Endian.little);
  // 头里声明的总长应该比实际文件小 8（RIFF 规矩），差太多就是头不可信
  if (riffSize + 8 > d.length + 16) return null;
  return dataSize;
}

/// WAV 头的打乱掩码（与发送端 `proto.HEADER_MASK` 一致）。
///
/// ## 为什么会有"打乱的头"
///
/// 发送端存盘时把 44 字节 WAV 头的每个字节都异或了 0xA5，
/// 这样文件里看不到 `RIFF` 标识，不显眼。
/// 拿到数据后必须先还原，否则会把头当成 PCM 播成一段噪音。
const int kHeaderMask = 0xA5;

/// 判断并还原被打乱的 WAV 头。
///
/// - 本来就是标准 WAV（前 4 字节 `RIFF`）→ 原样返回
/// - 打乱过的（前 4 字节 ^ 0xA5 后是 `RIFF`）→ 还原前 44 字节
/// - 都不是 → 原样返回（交给 `fixWav` 当纯 PCM 处理）
Uint8List unscrambleWav(Uint8List d) {
  if (d.length < kWavHeaderSize) return d;
  if (d[0] == 0x52 && d[1] == 0x49 && d[2] == 0x46 && d[3] == 0x46) {
    return d; // "RIFF" 正常
  }
  // 检查 ^0xA5 后是否变成 RIFF
  if ((d[0] ^ kHeaderMask) == 0x52 &&
      (d[1] ^ kHeaderMask) == 0x49 &&
      (d[2] ^ kHeaderMask) == 0x46 &&
      (d[3] ^ kHeaderMask) == 0x46) {
    final out = Uint8List.fromList(d);
    for (var i = 0; i < kWavHeaderSize && i < out.length; i++) {
      out[i] ^= kHeaderMask;
    }
    return out;
  }
  return d;
}

/// 修复一段 WAV：头可信就按头截断，头不可信就用实际 PCM 长度重算头。
///
/// 对齐发送端 `http_file.py: _fix_wav()` 的思路，但更宽松：
/// 手机端只是播放，只要能拿到一段长度自洽的 WAV 就能出声。
///
/// 返回 null 表示这段数据没有可用音频。
Uint8List? fixWav(Uint8List raw, {int sr = kSampleRate}) {
  if (raw.isEmpty) return null;

  // ★ 先还原被打乱的头（发送端存盘时打乱过）
  final d = unscrambleWav(raw);

  Uint8List pcm;
  if (looksLikeWav(d)) {
    final declared = wavDataLength(d);
    final available = d.length - kWavHeaderSize;
    if (declared != null && declared > 0 && declared <= available + 1) {
      // 头可信：按声明长度截断（文件可能还在增长，后面是多余字节）
      final end = kWavHeaderSize + declared.clamp(0, available);
      pcm = Uint8List.sublistView(d, kWavHeaderSize, end);
    } else {
      // 头不可信（长度对不上）：44 字节之后全当 PCM，重算头
      pcm = Uint8List.sublistView(d, kWavHeaderSize);
    }
  } else {
    // 根本没有头：整段当 PCM
    pcm = d;
  }

  // 16bit 单声道，奇数长度末尾要丢掉半字节，否则播放器报错
  if (pcm.length.isOdd) {
    pcm = Uint8List.sublistView(pcm, 0, pcm.length - 1);
  }
  if (pcm.isEmpty) return null;

  final out = Uint8List(kWavHeaderSize + pcm.length);
  out.setRange(0, kWavHeaderSize, wavHeader(pcm.length, sr: sr));
  out.setRange(kWavHeaderSize, out.length, pcm);
  return out;
}

/// 估算一段 PCM 的毫秒时长。
int pcmMs(int bytes, {int sr = kSampleRate}) {
  if (bytes <= 0) return 0;
  return (bytes / (sr * 2) * 1000).round();
}

/// 放大 WAV 的样本电平（16bit 单声道）。
///
/// ## 为什么需要这个
///
/// 手机媒体音量拉到 100% 后，播放器层面的 `setVolume` 已经没有余量了
/// （Android 的 `AudioPlayer.setVolume` 上限就是 1.0）。
/// 如果录音本身电平偏低（发送端 `mic_gain` 没开够、对方说话小声、
/// 或者 5 秒切片压得比较轻），你听到的就会"调到最大还是小"。
///
/// 想突破这个上限，只能在**解码后、写盘前**直接抬 PCM 样本值。
///
/// ## 软限幅（关键，不然会刺耳爆音）
///
/// 直接乘 [gain] 再硬截断到 ±32767 会产生方波失真（很难听）。
/// 这里用 **tanh 软饱和**曲线：
/// ```
/// y = tanh(x * g) / tanh(g) * 32767
/// ```
/// - 小信号近似线性放大（听感自然）
/// - 大信号平滑压缩，不会突然"糊掉"
///
/// 返回新数组，不修改入参。
Uint8List amplifyWav(Uint8List wav, double gain) {
  if (gain <= 1.0 || wav.length <= kWavHeaderSize) return wav;

  final out = Uint8List.fromList(wav);
  final n = out.length;
  final bd = ByteData.sublistView(out);

  // 归一化系数：保证 tanh 曲线在 g 倍时刚好到满刻度
  final norm = 1.0 / _tanh(gain);

  for (var i = kWavHeaderSize; i + 1 < n; i += 2) {
    final v = bd.getInt16(i, Endian.little);
    // 峰值 32768 归一化到 -1..1
    final x = v / 32768.0;
    final y = _tanh(x * gain) * norm;
    var s = (y * 32767.0);
    if (s > 32767) s = 32767;
    if (s < -32768) s = -32768;
    bd.setInt16(i, s.toInt(), Endian.little);
  }
  return out;
}

/// tanh 的快速近似（Dart 没有内置 tanh）。
///
/// 用有理函数近似，误差 < 0.001，足够音频用：
/// ```
/// tanh(x) ≈ x * (27 + x²) / (27 + 9x²)
/// ```
double _tanh(double x) {
  // 先把输入压到 -3..3，超出范围 tanh 已饱和到 ±1
  if (x < -3.0) return -1.0;
  if (x > 3.0) return 1.0;
  final x2 = x * x;
  return x * (27.0 + x2) / (27.0 + 9.0 * x2);
}
