import 'dart:typed_data';

import 'protocol.dart';

/// 与发送端 `发送端/core/proto.py: xor_bytes()` 完全一致。
///
/// 发送端规则（关键，别改）：
/// ```python
/// ks = key[(arange(size) + offset) % len(key)]
/// out = data ^ ks
/// ```
/// 也就是**循环取口令，偏移可续**。同一份数据分成多块、按绝对偏移分别加密，
/// 解出来的结果和一次性加密完全相同。
///
/// [offset] 是这段 data 在**原始文件里的绝对偏移**：
/// - 5 秒切片 `/live/<name>`：整片（含 44 字节 WAV 头）从 **offset 0** 开始加密
///   （发送端 `liveslice.py: proto.xor_bytes(plain, 0)`）
/// - 完整录音 `/f/<name>`：PCM 按 `44 + 已写字节数` 加密，WAV 头按 offset 0 加密
///   （发送端 `segwriter.py`）。但 `/f/` 由服务端解好再下发，手机端**不用解**。
Uint8List xorBytes(Uint8List data, {int offset = 0, String key = kXorKey}) {
  if (data.isEmpty) return data;
  final k = key.codeUnits;
  final n = k.length;
  if (n == 0) return data;

  final out = Uint8List(data.length);
  // 先算好起点在口令里的下标，循环里只做加法，比每次取模快
  var ki = offset % n;
  if (ki < 0) ki += n;
  for (var i = 0; i < data.length; i++) {
    out[i] = data[i] ^ k[ki];
    ki++;
    if (ki == n) ki = 0;
  }
  return out;
}

/// 就地把 [data] 按 XOR 解一遍（省一次内存拷贝）。
///
/// 用在 5 秒切片上：解出来的就是完整可播的 WAV 字节。
void xorInPlace(Uint8List data, {int offset = 0, String key = kXorKey}) {
  if (data.isEmpty) return;
  final k = key.codeUnits;
  final n = k.length;
  if (n == 0) return;
  var ki = offset % n;
  if (ki < 0) ki += n;
  for (var i = 0; i < data.length; i++) {
    data[i] = data[i] ^ k[ki];
    ki++;
    if (ki == n) ki = 0;
  }
}
