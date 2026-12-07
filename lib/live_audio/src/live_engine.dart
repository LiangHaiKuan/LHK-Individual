import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'protocol.dart';
import 'sender_api.dart';
import 'wav_util.dart';
import 'xor_codec.dart';

/// 实时听引擎状态。
enum LiveState {
  /// 没启动。
  idle,

  /// 正在等第一片（发送端没在录音，或还没攒够一片）。
  connecting,

  /// 正在正常播放。
  playing,

  /// 出错了，[lastError] 有原因。
  error,
}

/// 一个播放槽位。
class _Slot {
  final AudioPlayer player = AudioPlayer();
  File? file;
  String? name;
  bool ready = false;

  Future<void> dispose() async {
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }
}

/// 切片实时听引擎。
///
/// ## 消掉 100ms 卡顿的原理（双播放器 A/B 轮换）
///
/// 旧做法：每片都是 `stop()` → `play()` 同一个播放器。
/// `play()` 在 Android 内部要**新建 MediaPlayer + prepare + start**，
/// 加起来 80~150ms，这正是你听到的卡顿。
///
/// 新做法：
/// ```
/// [A 正在出声 第 N 片]      [B 已 prepare 好 第 N+1 片]
///        A 播完 ──► B.resume()  ◄── 只有几毫秒，听不出空隙
///                         同时 A 去 prepare 第 N+2 片
/// ```
/// 关键点：**下一片在切换之前就已经 prepare 完**。
///
/// ## 下载 / 解密 / 播放三条线互不阻塞
/// - 解密：切片只有 32KB（1 秒片），Dart 里 XOR 不到 1ms，直接在主 isolate 做
/// - 下载：异步 IO，走事件循环，不占 CPU
/// - 播放：交给原生播放器自己的线程
///
/// 所以**不需要开 isolate**，强行开反而因为拷贝数据更慢。
class LiveEngine {
  final SenderApi api;
  final String xorKey;

  /// `enc` = 加密路径（`/live/`），`plain` = 明文路径（`/plain/`）。
  final String mode;

  /// 轮询间隔毫秒。
  final int pollMs;

  /// 播放增益：1.0 = 原始，>1.0 = 放大 PCM 样本。
  double gain;

  LiveEngine({
    required this.api,
    this.xorKey = kXorKey,
    this.mode = 'enc',
    this.pollMs = 1500,
    this.gain = 1.0,
  });

  final _stateCtrl = StreamController<LiveState>.broadcast();
  final _itemCtrl = StreamController<RemoteItem>.broadcast();

  Stream<LiveState> get states => _stateCtrl.stream;
  Stream<RemoteItem> get items => _itemCtrl.stream;

  LiveState _state = LiveState.idle;
  LiveState get state => _state;

  String? _lastError;
  String? get lastError => _lastError;

  final _a = _Slot();
  final _b = _Slot();

  /// 当前在出声的槽位是 A 还是 B。
  bool _aActive = true;

  _Slot get _active => _aActive ? _a : _b;
  _Slot get _standby => _aActive ? _b : _a;

  Timer? _timer;
  bool _busy = false;
  bool _stopped = true;

  /// 接力任务是否在跑（防止重复挂）。
  bool _handoffRunning = false;

  /// 代次：每次 start/stop 递增，用来让旧的接力任务自动退出。
  int _generation = 0;

  /// 处理过的片名。
  final Set<String> _seen = {};

  /// 是否已完成首次列表初始化（用于跳过历史切片）。
  bool _bootstrapped = false;

  /// 已下好、等备播槽空出来的片。
  final Queue<({File file, String name})> _queue = Queue();

  /// 统计。
  int downloadedCount = 0;
  int decryptedBytes = 0;
  int lastDecryptMicros = 0;
  int playedCount = 0;

  /// 临时文件（用于清理）。
  final List<File> _tmpFiles = [];

  void _emit(LiveState s, {String? error}) {
    _state = s;
    if (error != null) _lastError = error;
    if (!_stateCtrl.isClosed) _stateCtrl.add(s);
  }

  // ══════════════════════════ 生命周期 ══════════════════════════

  void start() {
    if (!_stopped) return;
    _stopped = false;
    _generation++;
    _seen.clear();
    _queue.clear();
    _handoffRunning = false;
    _bootstrapped = false;
    playedCount = 0;
    _emit(LiveState.connecting);

    _pollOnce();
    _timer = Timer.periodic(Duration(milliseconds: pollMs), (_) => _pollOnce());
  }

  Future<void> stop() async {
    _stopped = true;
    _generation++;
    _handoffRunning = false;
    _timer?.cancel();
    _timer = null;
    _queue.clear();
    try {
      await _a.player.stop();
      await _b.player.stop();
    } catch (_) {}
    _a.ready = false;
    _b.ready = false;
    await _cleanupTmp(keep: 0);
    _emit(LiveState.idle);
  }

  Future<void> dispose() async {
    await stop();
    await _a.dispose();
    await _b.dispose();
    await _stateCtrl.close();
    await _itemCtrl.close();
  }

  /// 调音量。
  ///
  /// `setVolume` 上限是 1.0，想超过原始音量靠 `amplifyWav` 在写盘前抬样本，
  /// 所以改了 gain 后**新到的片**才会真正变响。
  Future<void> setGain(double g) async {
    gain = g.clamp(0.0, 8.0);
    final v = gain.clamp(0.0, 1.0);
    for (final s in [_a, _b]) {
      try {
        await s.player.setVolume(v);
      } catch (_) {}
    }
  }

  // ══════════════════════════ 轮询 ══════════════════════════

  Future<void> _pollOnce() async {
    if (_busy || _stopped) return;
    _busy = true;
    try {
      final (enc, list) = mode == 'plain'
          ? await api.plainList()
          : await api.liveList();

      if (list.isEmpty) {
        if (_state != LiveState.connecting) _emit(LiveState.connecting);
        return;
      }

      // ★ 首次进入：发送端列表里可能堆着 20 片历史切片（100 秒）。
      //   全下会白等好几秒、白占磁盘，所以只从**最新 2 片**开始，
      //   之后每轮只处理真正新出现的片。
      if (!_bootstrapped) {
        _bootstrapped = true;
        // 只在历史超过 2 片时裁掉旧的
        if (list.length > 2) {
          for (final old in list.sublist(0, list.length - 2)) {
            _seen.add(old.name); // 标记为已处理，不再下载
          }
        }
        debugPrint('[LiveEngine] 首次进入，跳过 ${list.length > 2 ? list.length - 2 : 0} 片历史，'
            '从最近 2 片开始');
      }

      // 按时间顺序处理新片
      for (final it in list) {
        if (_stopped) break;
        if (_seen.contains(it.name) || it.writing) continue;
        _seen.add(it.name);
        await _prepare(it, enc);
      }

      // 有货就试着塞进备播槽 / 起播
      _tryPlay();
    } catch (e) {
      _emit(LiveState.error, error: '$e');
    } finally {
      _busy = false;
    }
  }

  /// 下载 + 解密 +（放大）→ 落盘 → 入队。
  Future<void> _prepare(RemoteItem item, String serverEnc) async {
    final Uint8List raw = mode == 'plain'
        ? await api.downloadLivePlain(item.name)
        : await api.downloadLiveCipher(item.name);
    downloadedCount++;

    Uint8List? wav;
    if (mode == 'plain') {
      wav = fixWav(raw);
    } else {
      final sw = Stopwatch()..start();
      wav = _decryptSlice(raw, item, serverEnc);
      sw.stop();
      lastDecryptMicros = sw.elapsedMicroseconds;
      decryptedBytes += raw.length;
    }

    if (wav == null || wav.isEmpty) {
      debugPrint('[LiveEngine] 切片 ${item.name} 解出来是空的，跳过');
      return;
    }

    if (gain > 1.0) {
      wav = amplifyWav(wav, gain);
    }

    final dir = await getTemporaryDirectory();
    final dirLive = Directory('${dir.path}/live');
    if (!await dirLive.exists()) await dirLive.create(recursive: true);
    final f = File('${dirLive.path}/${item.name}');
    await f.writeAsBytes(wav, flush: true);
    _tmpFiles.add(f);

    _queue.add((file: f, name: item.name));
    if (!_itemCtrl.isClosed) _itemCtrl.add(item);
  }

  /// 解一片密文 → 可播 WAV。
  Uint8List? _decryptSlice(Uint8List raw, RemoteItem item, String serverEnc) {
    final enc = item.enc.isNotEmpty ? item.enc : serverEnc;
    if (enc == 'aes') {
      throw UnsupportedError(
          '发送端用的是 AES（live_enc=aes），本 App 只实现 XOR。'
          ' 请把发送端 config.ini 的 live_enc 改回 xor。');
    }
    final plain = Uint8List.fromList(raw);
    xorInPlace(plain, key: xorKey);
    return fixWav(plain);
  }

  // ══════════════════════════ 播放 ══════════════════════════

  /// 队列有货就推进：起播第一片，或塞进空的备播槽。
  void _tryPlay() {
    if (_stopped || _queue.isEmpty) return;

    // 还没起播 → 播第一片，并开始接力
    if (!_active.ready) {
      final first = _queue.removeFirst();
      () async {
        await _startOn(_active, first.file, first.name);
        _emit(LiveState.playing);
        _ensureHandoff();
      }();
      return;
    }

    // 已在播 → 塞进空的备播槽
    final sb = _standby;
    if (!sb.ready) {
      final next = _queue.removeFirst();
      () async {
        try {
          await _loadInto(sb, next.file, next.name);
        } catch (e) {
          debugPrint('[LiveEngine] 备播入槽失败: $e');
        }
      }();
    }
  }

  /// 启动接力循环（只跑一份）。
  void _ensureHandoff() {
    if (_handoffRunning || _stopped) return;
    _handoffRunning = true;
    final gen = _generation;

    () async {
      while (!_stopped && _generation == gen) {
        final act = _active;
        // 等当前片播完
        await _waitComplete(act);
        if (_stopped || _generation != gen) break;

        // 备播槽没准备好 → 最多等 3 秒（5 秒片下载+解密的合理上限）
        final sb = _standby;
        var waited = 0;
        while (!sb.ready && waited < 3000 && !_stopped && _generation == gen) {
          await Future.delayed(const Duration(milliseconds: 40));
          waited += 40;
          _tryPlay(); // 队列里有货就赶紧塞进去
        }
        if (_stopped || _generation != gen) break;
        if (!sb.ready) continue; // 还是没片，回到等当前片（其实已播完，会立刻过）

        // ★ 接力：只剩一次 resume，几毫秒
        try {
          await sb.player.resume();
          playedCount++;
        } catch (e) {
          debugPrint('[LiveEngine] 接力失败: $e');
          break;
        }

        // 身份互换：刚播完的变备播，清空等下一片
        final finished = act;
        _aActive = !_aActive;
        finished.ready = false;
        finished.file = null;
        finished.name = null;

        _tryPlay(); // 立刻补下一片进新的备播槽
        await _cleanupTmp(keep: 10);
      }
      _handoffRunning = false;
    }();
  }

  /// 把一片装进槽位并 prepare（不 resume）。
  Future<void> _loadInto(_Slot slot, File f, String name) async {
    await slot.player.setReleaseMode(ReleaseMode.stop);
    await slot.player.setVolume(gain.clamp(0.0, 1.0));
    await slot.player.setSource(DeviceFileSource(f.path));
    slot.file = f;
    slot.name = name;
    slot.ready = true;
  }

  /// 在槽位上直接起播。
  Future<void> _startOn(_Slot slot, File f, String name) async {
    try {
      await slot.player.stop();
      await _loadInto(slot, f, name);
      await slot.player.resume();
      playedCount++;
    } catch (e) {
      debugPrint('[LiveEngine] 起播失败: $e');
    }
  }

  /// 等槽位播完（带超时保护，防止事件丢失卡死）。
  ///
  /// 超时按当前片时长估算：`file.size / 32000 * 1000 + 3s`。
  Future<void> _waitComplete(_Slot slot) {
    final done = Completer<void>();
    late StreamSubscription sub;
    var finished = false;

    void finish() {
      if (finished) return;
      finished = true;
      if (!done.isCompleted) done.complete();
    }

    sub = slot.player.onPlayerComplete.listen((_) => finish());

    // 估算超时：文件大小 → 时长，加 3 秒冗余
    int guardMs = 12000;
    try {
      final sz = slot.file?.lengthSync() ?? 0;
      if (sz > 44) {
        guardMs = ((sz - 44) / (kSampleRate * 2) * 1000).round() + 3000;
      }
    } catch (_) {}
    final guard = Timer(Duration(milliseconds: guardMs), finish);

    return done.future.whenComplete(() {
      guard.cancel();
      sub.cancel();
    });
  }

  // ══════════════════════════ 清理 ══════════════════════════

  Future<void> _cleanupTmp({int keep = 8}) async {
    try {
      while (_tmpFiles.length > keep) {
        final f = _tmpFiles.removeAt(0);
        if (await f.exists()) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  // ══════════════════════════ 静态工具 ══════════════════════════

  /// 下载完整录音 → **手机端解密** → 落盘，按时间戳重命名。
  ///
  /// ## 传输全程密文（硬要求）
  /// 走 `GET /raw/<name>` 拿**原始密文**，绝不用 `/f/`（那是发送端解好下发的明文）。
  ///
  /// ## 解密规则（与发送端 `segwriter.py` 严格对齐）
  /// ```python
  /// f.write(xor_bytes(frame, 44 + self._data))   # PCM
  /// hdr = xor_bytes(wav_header(data), 0)         # 44 字节头
  /// ```
  /// 也就是说：**整个文件（头 + PCM）从 offset 0 连续 XOR**。
  /// 因为 `44 + 已写字数` 正是 PCM 在整个文件里的绝对偏移。
  ///
  /// 所以这里只需 `xorBytes(raw, offset: 0)` 一次即可还原整个 WAV。
  ///
  /// ## 命名
  /// 发送端原名是 `随机串_时间戳`（如 `a1b2c3d4_1796652982112`）。
  /// 这里统一改成 `2026-12-07_21-30-45.wav`（[ts] 优先，取不到用当前时间）。
  static Future<File> downloadFull(
    SenderApi api,
    String name, {
    void Function(int received, int total)? onProgress,
    int? ts,
    String xorKey = kXorKey,
  }) async {
    // 1) 下密文
    final raw = await api.downloadFullRaw(name, onProgress: onProgress);

    // 2) 本地解密（整个文件从 offset 0）
    final plain = xorBytes(raw, offset: 0, key: xorKey);

    // 3) 校验 + 修头（防止文件还在写、头长度不自洽）
    final wav = fixWav(plain) ?? plain;

    // 4) 落盘，用时间戳命名
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}/接收录音');
    if (!await outDir.exists()) await outDir.create(recursive: true);

    final base = stampName(ts ?? tsFromName(name));
    var f = File('${outDir.path}/$base.wav');
    // 重名就加序号，不覆盖已有录音
    var i = 2;
    while (await f.exists()) {
      f = File('${outDir.path}/$base($i).wav');
      i++;
    }
    await f.writeAsBytes(wav, flush: true);
    return f;
  }
}

/// 从发送端文件名里抽出时间戳（毫秒）。
///
/// 发送端命名规则见 `paths.rand_name()`：`<随机串>_<毫秒时间戳>`。
/// 取不到返回 null。
int? tsFromName(String name) {
  // 去掉扩展名
  var s = name;
  final dot = s.lastIndexOf('.');
  if (dot > 0) s = s.substring(0, dot);
  // 取最后一段下划线之后的内容
  final us = s.lastIndexOf('_');
  final tail = us >= 0 ? s.substring(us + 1) : s;
  final n = int.tryParse(tail);
  // 合理范围校验：2001 年 ~ 2100 年（毫秒）
  if (n == null || n < 1000000000000 || n > 4102444800000) return null;
  return n;
}

/// 下载**合并音频**（`/merged/<name>`）→ 手机端解密 → 落盘。
///
/// 与完整录音同一套加密规则：整个文件从 offset 0 XOR。
/// 上传/下载全程密文，绝不经明文。
Future<File> downloadMerged(
  SenderApi api,
  String name, {
  void Function(int received, int total)? onProgress,
  int? ts,
  String xorKey = kXorKey,
}) async {
  final raw = await api.downloadMerged(name, onProgress: onProgress);
  final plain = xorBytes(raw, offset: 0, key: xorKey);
  final wav = fixWav(plain) ?? plain;

  final dir = await getApplicationDocumentsDirectory();
  final outDir = Directory('${dir.path}/会议录音');
  if (!await outDir.exists()) await outDir.create(recursive: true);

  final base = stampName(ts ?? tsFromName(name));
  var f = File('${outDir.path}/$base.wav');
  var i = 2;
  while (await f.exists()) {
    f = File('${outDir.path}/$base($i).wav');
    i++;
  }
  await f.writeAsBytes(wav, flush: true);
  return f;
}

/// 时间戳 → 易读文件名（不含扩展名），如 `2026-12-07_21-30-45`。
String stampName(int? ts) {
  final dt = (ts != null && ts > 0)
      ? DateTime.fromMillisecondsSinceEpoch(ts)
      : DateTime.now();
  String p(int v) => v.toString().padLeft(2, '0');
  return '${dt.year}-${p(dt.month)}-${p(dt.day)}_'
      '${p(dt.hour)}-${p(dt.minute)}-${p(dt.second)}';
}

/// 取扩展名（含点），异常时退回 `.wav`。
String extOf(String name) {
  final i = name.lastIndexOf('.');
  if (i < 0 || i == name.length - 1) return '.wav';
  final e = name.substring(i);
  return e.length <= 6 ? e : '.wav';
}
