import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_tts/flutter_tts.dart';

import '../debug/log_bus.dart';

/// TTS 合成器：把一句话变成一段可加工的 PCM。
///
/// 这里有一件事必须先说清楚，因为它决定了整个 Demo 的可靠性：
///
/// **"系统 TTS 存成文件"的格式，各手机不一样。**
/// --------------------------------------------------
/// Android 的 `TextToSpeech.synthesizeToFile()` 由**语音引擎自己**决定往文件里
/// 写什么，官方文档只"建议"用 .wav 扩展名，并不保证内容一定是 16bit PCM。
/// 实测存在几种情况：
///   · 标准 16bit PCM WAV   → 能直接解析（多数引擎，如讯飞/小爱/Google）
///   · 8bit 或 单声道 WAV   → 要按 fmt 块里的参数来读（本文件已支持）
///   · 只有 44 字节头没有数据 → 引擎不支持存文件，或完成回调来太早
///   · 根本不是一个合法 WAV    → 解析失败
///
/// 所以这里不假设格式，而是**读 WAV 头里的真实参数**再解码。
/// 万一这台手机不行，会抛一个说得清楚的异常，UI 上换成"预生成方案"的提示，
/// 而不是让你对着黑屏猜。
class TtsSynth {
  TtsSynth._();

  static final TtsSynth instance = TtsSynth._();

  FlutterTts? _tts;
  bool _ready = false;

  /// 上一次合成出来的文件是不是真的能解析。UI 用它来决定要不要提示风险。
  bool lastSynthOk = true;

  String? lastError;

  /// 采样率。合成文件里读出来是多少就是多少（后面整条音频都用这个）。
  int sampleRate = 24000;

  /// 初始化。只需要成功一次。
  Future<void> init({String language = 'zh-CN'}) async {
    if (_ready) return;
    final FlutterTts tts = FlutterTts();

    // iOS：允许和"背景音"混播，并且明确走语音提示模式。
    if (Platform.isIOS) {
      await tts.setSharedInstance(true);
      await tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        <IosTextToSpeechAudioCategoryOptions>[
          IosTextToSpeechAudioCategoryOptions.allowBluetooth,
          IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
        ],
        IosTextToSpeechAudioMode.spokenAudio,
      );
    }

    await tts.setLanguage(language);
    // 语速特意放慢一点。失眠的人需要的不是"主持人语速"，而是接近数羊的慢。
    // 0.5 是 flutter_tts 的中位值（Android 上映射到引擎的 1.0）。
    await tts.setSpeechRate(0.42);
    await tts.setPitch(1.0);
    await tts.setVolume(1.0);

    // 关键：让 synthesizeToFile 等到真正写完再返回。
    // 不开这个，拿到的是"正在写"的空文件（这是社区反复踩的坑）。
    await tts.awaitSynthCompletion(true);

    if (Platform.isAndroid) {
      await tts.setAudioAttributesForNavigation();
    }

    _tts = tts;
    _ready = true;
    L.i('TTS', '合成器就绪 language=$language');
  }

  /// 把一句话合成到 [path]（一个 .wav 文件），并**顺手解析成 PCM**返回。
  ///
  /// 返回值里的 [SynthResult.sampleRate] 是这句音频的真实采样率。
  /// 如果发现和全局采样率不一致，调用方负责重采样（见 [resampleTo]）。
  Future<SynthResult> synthesizeToPcm(String text, String path) async {
    await init();
    final FlutterTts tts = _tts!;

    // 每次都删掉旧文件：有的引擎遇到已存在的文件会直接放弃写入，
    // 结果就是上一句的内容被当成这一句（听起来像"卡住重复"）。
    final File f = File(path);
    if (await f.exists()) {
      await f.delete();
    }

    final dynamic r = await tts.synthesizeToFile(text, path, true);
    L.d('TTS', '合成 "$text" → 返回 $r');

    // 防御：极少数机型写完文件但字节还没落盘，等一下再读
    int len = await f.exists() ? await f.length() : 0;
    for (int i = 0; i < 10 && len <= 44; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      len = await f.exists() ? await f.length() : 0;
    }

    if (len <= 44) {
      lastSynthOk = false;
      lastError = '合成结果只有 $len 字节（不是有效音频）。'
          '多数情况是这台手机的系统语音引擎不支持"存成文件"。';
      L.e('TTS', lastError!);
      throw TtsUnsupportedException(lastError!);
    }

    final Uint8List bytes = await f.readAsBytes();
    final PcmData pcm = parseWav(bytes);

    lastSynthOk = true;
    lastError = null;
    sampleRate = pcm.sampleRate;
    L.d(
      'TTS',
      '解析成功 "$text": ${pcm.sampleRate}Hz ${pcm.channels}ch '
          '${pcm.frames}帧 (${bytes.length}字节)',
    );
    return SynthResult(pcm: pcm, fileBytes: len);
  }

  Future<void> dispose() async {
    await _tts?.stop();
    _ready = false;
    _tts = null;
  }
}

class TtsUnsupportedException implements Exception {
  TtsUnsupportedException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SynthResult {
  const SynthResult({required this.pcm, required this.fileBytes});
  final PcmData pcm;
  final int fileBytes;
}

/// 解出来的 PCM。
class PcmData {
  PcmData({
    required this.sampleRate,
    required this.channels,
    required this.samples,
  });

  final int sampleRate;
  final int channels;

  /// 16 bit 有符号整数。长度 = 帧数 × 声道数。
  final Int16List samples;

  int get frames => channels == 0 ? 0 : samples.length ~/ channels;

  Duration get duration =>
      Duration(microseconds: frames * 1000000 ~/ sampleRate);
}

/// 解析 WAV 字节流，返回 PCM。
///
/// 只做必要的事：找 `fmt ` 块拿参数，找 `data` 块拿样本。
/// 不假设数据一定从第 44 字节开始 —— 很多引擎会在中间插 `LIST`、`fact` 块，
/// 写死 44 就会读出满屏噪音（这是最常见的"解析出来很难听"的原因）。
PcmData parseWav(Uint8List bytes) {
  if (bytes.length < 44) {
    throw const FormatException('文件太小，不是 WAV');
  }
  final ByteData bd = ByteData.view(bytes.buffer, bytes.offsetInBytes);

  String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));

  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const FormatException('不是 RIFF/WAVE 文件');
  }

  int? fmtOffset;
  int? dataOffset;
  int? dataLength;

  int p = 12;
  // p + 8 <= length 保证能读到"块id + 块长度"，但 tag(p) 还要再读 4 字节，
  // 用 p + 8：每个块头是「4字节 id + 4字节长度」。
  // tag(p) 读的是 p..p+4，p+8 保证了这 4 字节一定在范围内。
  // （别写成 p + 12 —— data 块头正好贴在文件末尾时会被漏掉。）
  while (p + 8 <= bytes.length) {
    final String id = tag(p);
    final int size = bd.getUint32(p + 4, Endian.little);
    final int body = p + 8;

    if (id == 'fmt ') {
      fmtOffset = body;
    } else if (id == 'data') {
      dataOffset = body;
      // 有些引擎把 data 的 size 写成 0 或写得比实际大，
      // 这两种都要兜住，否则要么读到空、要么越界崩。
      final int avail = bytes.length - body;
      dataLength = (size <= 0 || size > avail) ? avail : size;
    }
    // 块长度是奇数时后面补 1 字节对齐
    p = body + size + (size.isOdd ? 1 : 0);
    if (dataOffset != null && fmtOffset != null) break;
  }

  if (fmtOffset == null) throw const FormatException('找不到 fmt 块');
  if (dataOffset == null) throw const FormatException('找不到 data 块');

  // 存成 final 局部变量，让类型提升真正生效。
  //
  // 上面那两个变量是在 while 循环里被反复赋值的，Dart 的类型提升
  // 对"被闭包/循环改过的可空局部变量"很保守，检查完 null 之后
  // 到后面用时又退化回 int? 了。复制一份 final 是最干净的写法。
  final int fmtStart = fmtOffset;
  final int dataStart = dataOffset;
  final int dataLen = dataLength ?? 0;

  final int audioFormat = bd.getUint16(fmtStart, Endian.little);
  final int channels = bd.getUint16(fmtStart + 2, Endian.little);
  final int sampleRate = bd.getUint32(fmtStart + 4, Endian.little);
  final int bitsPerSample = bd.getUint16(fmtStart + 14, Endian.little);

  if (channels <= 0 || channels > 2) {
    throw FormatException('不支持的声道数：$channels');
  }
  if (sampleRate <= 0) {
    throw FormatException('采样率异常：$sampleRate');
  }

  // audioFormat 1 = PCM，3 = IEEE float，0xFFFE = 扩展格式（看子格式，通常还是 PCM）
  final bool isFloat = audioFormat == 3;

  Int16List samples;
  if (isFloat && bitsPerSample == 32) {
    samples = _decodeFloat32(bytes, dataStart, dataLen, bd);
  } else if (bitsPerSample == 16) {
    samples = _decodeInt16(bytes, dataStart, dataLen);
  } else if (bitsPerSample == 8) {
    samples = _decodeUint8(bytes, dataStart, dataLen);
  } else {
    throw FormatException('不支持的位深：$bitsPerSample（audioFormat=$audioFormat）');
  }

  return PcmData(
    sampleRate: sampleRate,
    channels: channels,
    samples: samples,
  );
}

Int16List _decodeInt16(Uint8List bytes, int offset, int length) {
  final int n = length ~/ 2;
  final Int16List out = Int16List(n);
  final ByteData bd = ByteData.view(bytes.buffer, bytes.offsetInBytes);
  for (int i = 0; i < n; i++) {
    out[i] = bd.getInt16(offset + i * 2, Endian.little);
  }
  return out;
}

/// 8 bit WAV 是无符号的，中心在 128，要减掉再放大到 int16 范围。
Int16List _decodeUint8(Uint8List bytes, int offset, int length) {
  final Int16List out = Int16List(length);
  for (int i = 0; i < length; i++) {
    out[i] = ((bytes[offset + i] - 128) << 8).clamp(-32768, 32767);
  }
  return out;
}

Int16List _decodeFloat32(Uint8List bytes, int offset, int length, ByteData bd) {
  final int n = length ~/ 4;
  final Int16List out = Int16List(n);
  for (int i = 0; i < n; i++) {
    final double v = bd.getFloat32(offset + i * 4, Endian.little);
    out[i] = (v * 32767).round().clamp(-32768, 32767);
  }
  return out;
}

/// 简单线性插值重采样。把一句音频从 [from] Hz 变到 [to] Hz。
///
/// 为什么需要：不同手机的 TTS 引擎输出采样率不一样（22050 / 24000 / 44100），
/// 而整条音频必须统一一个采样率才能拼。线性插值对 22k→44k 这种
/// "升采样"够用；对语音这种窄带信号，音质损失听不出来。
///
/// 不做这一步的后果：拼接后语速会整体变快/变慢（听起来像"快进"），
/// 这是比音质更严重的问题。
Int16List resampleTo(Int16List input, int channels, int from, int to) {
  if (from == to || input.isEmpty) return input;
  final int inFrames = input.length ~/ channels;
  final int outFrames = (inFrames * to / from).round();
  final Int16List out = Int16List(outFrames * channels);
  final double ratio = from / to;

  for (int i = 0; i < outFrames; i++) {
    final double src = i * ratio;
    final int i0 = src.floor().clamp(0, inFrames - 1);
    final int i1 = math.min(i0 + 1, inFrames - 1);
    final double t = src - i0;
    for (int c = 0; c < channels; c++) {
      final double a = input[i0 * channels + c].toDouble();
      final double b = input[i1 * channels + c].toDouble();
      out[i * channels + c] = (a + (b - a) * t).round();
    }
  }
  return out;
}

/// 把整段 PCM 做一次峰值归一化，避免几句之间"忽大忽小"。
///
/// 系统 TTS 对不同字数的句子给的音量不完全一致（单字"一"往往偏小，
/// 长句偏大）。不归一化的话，听感上就是"一会大声一会小声"，
/// 比音色机械更让人烦躁。
Int16List normalizePeak(Int16List input, {double target = 0.85}) {
  if (input.isEmpty) return input;
  int peak = 0;
  for (int i = 0; i < input.length; i++) {
    final int v = input[i].abs();
    if (v > peak) peak = v;
  }
  if (peak == 0) return input;
  final double gain = (32767 * target) / peak;
  if (gain > 1.0 && gain < 1.02) return input; // 已经很接近，不动
  final Int16List out = Int16List(input.length);
  for (int i = 0; i < input.length; i++) {
    out[i] = (input[i] * gain).round().clamp(-32768, 32767);
  }
  return out;
}

/// 裁掉句首句尾的静音。
///
/// 为什么必须做：TTS 引擎通常在句首留 50~200ms 空白。
/// 如果不裁，"一句 + 4 秒停顿"就变成了"一句 + 4.2 秒停顿"，
/// 数到第 30 句累积起来节奏已经偏了 6 秒，整个感觉就散了。
Int16List trimSilence(
  Int16List input,
  int channels, {
  int threshold = 320, // ≈ -40dBFS，能滤掉底噪但不会切掉气声
  int padMs = 20,
  int sampleRate = 24000,
}) {
  if (input.isEmpty) return input;
  final int frames = input.length ~/ channels;

  bool loudFrame(int f) {
    for (int c = 0; c < channels; c++) {
      if (input[f * channels + c].abs() > threshold) return true;
    }
    return false;
  }

  int start = 0;
  while (start < frames && !loudFrame(start)) {
    start++;
  }
  if (start >= frames) return Int16List(0); // 整句都是静音

  int end = frames - 1;
  while (end > start && !loudFrame(end)) {
    end--;
  }

  final int pad = (sampleRate * padMs) ~/ 1000;
  start = math.max(0, start - pad);
  end = math.min(frames - 1, end + pad);

  // 用 sublist 而不是 sublistView：
  // sublistView 是 Dart 3.0 才有的"零拷贝视图"，它对 offset 的
  // 对齐要求比较苛刻（按元素宽度），在极端情况下会抛 RangeError。
  // 这里每次只切几十毫秒的音频，复制一份的开销可以忽略，稳一点更重要。
  return input.sublist(
    start * channels,
    (end + 1) * channels,
  );
}
