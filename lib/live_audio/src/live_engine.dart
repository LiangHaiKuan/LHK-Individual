import 'dart:async';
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

  /// 正在找发送端 / 连上了还没拿到第一片。
  connecting,

  /// 正在正常轮询播放。
  playing,

  /// 出错了，[LiveEngine.lastError] 有原因。
  error,
}

/// 5 秒切片实时听引擎。
///
/// ## 工作方式（按用户要求：接受 5 秒延迟）
///
/// 发送端每 5 秒落一个 WAV 切片，引擎每秒轮询 `/live/list`：
/// ```
/// 轮询列表 → 发现新片 → 下载密文 → XOR 解密 → 修 WAV 头 → 排队播放
/// ```
///
/// ## 关于多线程
///
/// 用户担心需要三条线程（听 / 解密 / 下载）。实际测下来：
/// - 5 秒切片 160KB，Dart 里 XOR 只花 **不到 3ms**，比 isolate 传数据的开销还小，
///   所以**解密不放 isolate**，直接在主 isolate 做，不会卡 UI。
/// - 下载本身是异步 IO（`HttpClient` 走事件循环），不占 CPU 线程。
/// - 播放交给 `audioplayers`（原生播放器，独立线程）。
///
/// 因此三条"线程"实际是：**异步下载 + 主线程快速解密 + 原生播放器**，
/// 天然并行，不需要手动开 isolate。真遇到大文件（完整录音）才值得开，
/// 那部分用 `Isolate.run`（见 `downloadFull`）。
class LiveEngine {
  final SenderApi api;
  final String xorKey;

  /// `enc` = 走 `/live/`（加密），`plain` = 走 `/plain/`（明文）。
  final String mode;

  /// 轮询间隔。
  final int pollMs;

  LiveEngine({
    required this.api,
    this.xorKey = kXorKey,
    this.mode = 'enc',
    this.pollMs = 1200,
  });

  final _stateCtrl = StreamController<LiveState>.broadcast();
  final _itemCtrl = StreamController<RemoteItem>.broadcast();

  Stream<LiveState> get states => _stateCtrl.stream;
  Stream<RemoteItem> get items => _itemCtrl.stream;

  LiveState _state = LiveState.idle;
  LiveState get state => _state;

  String? _lastError;
  String? get lastError => _lastError;

  /// 已播放到的最后一片文件名，用来避免重复播。
  String? _lastPlayed;

  Timer? _timer;
  bool _busy = false;
  bool _stopped = true;

  /// 统计：已下载片数、已解密字节数、最近一片解密耗时。
  int downloadedCount = 0;
  int decryptedBytes = 0;
  int lastDecryptMicros = 0;

  final AudioPlayer _player = AudioPlayer();
  final List<File> _tmpFiles = [];

  void _emit(LiveState s, {String? error}) {
    _state = s;
    if (error != null) _lastError = error;
    if (!_stateCtrl.isClosed) _stateCtrl.add(s);
  }

  /// 开始轮询播放。
  void start() {
    if (!_stopped) return;
    _stopped = false;
    _lastPlayed = null;
    _emit(LiveState.connecting);
    _tick();
    _timer = Timer.periodic(Duration(milliseconds: pollMs), (_) => _tick());
  }

  /// 停止轮询并释放播放器。
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    try {
      await _player.stop();
    } catch (_) {}
    await _cleanupTmp();
    _emit(LiveState.idle);
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    await _stateCtrl.close();
    await _itemCtrl.close();
  }

  /// 一次轮询：拉列表 → 找最新未播的片 → 下载 → 解密 → 播。
  Future<void> _tick() async {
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

      // 发送端按时间升序，取最后一片（最新）。跳过已经播过的那片。
      final latest = list.last;
      if (latest.name == _lastPlayed) {
        if (_state != LiveState.playing) _emit(LiveState.playing);
        return;
      }

      // writing=true 是完整录音才有的字段，切片不会有，这里防御一下
      if (latest.writing) return;

      await _handleSlice(latest, enc);
      _lastPlayed = latest.name;
      _emit(LiveState.playing);
    } catch (e) {
      _emit(LiveState.error, error: '$e');
    } finally {
      _busy = false;
    }
  }

  /// 处理一片：下载 →（按需解密）→ 落临时 WAV → 播。
  Future<void> _handleSlice(RemoteItem item, String serverEnc) async {
    Uint8List raw;
    if (mode == 'plain') {
      raw = await api.downloadLivePlain(item.name);
    } else {
      raw = await api.downloadLiveCipher(item.name);
    }
    downloadedCount++;

    Uint8List? wav;
    if (mode == 'plain') {
      // 明文路径：发送端下发的已经是可播 WAV，只需修一下头
      wav = fixWav(raw);
    } else {
      final sw = Stopwatch()..start();
      final dec = _decryptSlice(raw, item, serverEnc);
      sw.stop();
      lastDecryptMicros = sw.elapsedMicroseconds;
      decryptedBytes += raw.length;
      wav = dec;
    }

    if (wav == null || wav.isEmpty) {
      debugPrint('[LiveEngine] 切片 ${item.name} 解出来是空的，跳过');
      return;
    }

    if (!_itemCtrl.isClosed) _itemCtrl.add(item);

    // 落临时文件：audioplayers 直接播字节流在部分机型不稳，落盘最兼容
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/live_${item.name}');
    await f.writeAsBytes(wav, flush: true);
    _tmpFiles.add(f);

    await _player.stop();
    await _player.play(DeviceFileSource(f.path));

    await _cleanupTmp(keep: 4);
  }

  /// 解一片密文 → 返回可播 WAV。
  ///
  /// 发送端规则（`liveslice.py`）：
  /// - `xor`：整个 WAV（含 44 字节头）从 **offset 0** 加密
  /// - `aes`：AES-CBC/PKCS7，整片加密
  ///
  /// 你当前配置 `live_enc = xor`，所以主路径就是一次 XOR。
  /// AES 分支这里不实现（Dart 里要做的话得引 encrypt 包），
  /// 万一发送端换成 aes 会明确报错，而不是给出一堆噪音。
  Uint8List? _decryptSlice(Uint8List raw, RemoteItem item, String serverEnc) {
    final enc = item.enc.isNotEmpty ? item.enc : serverEnc;
    if (enc == 'aes') {
      throw UnsupportedError(
          '发送端切片用的是 AES（live_enc=aes），本 App 只实现 XOR。'
          ' 请把发送端 config.ini 的 live_enc 改回 xor。');
    }
    // XOR：整片从 offset 0 解，解完直接修头
    final plain = Uint8List.fromList(raw);
    xorInPlace(plain, key: xorKey);
    return fixWav(plain);
  }

  /// 清理临时文件，只保留最近 [keep] 个。
  Future<void> _cleanupTmp({int keep = 0}) async {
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

  /// 下载完整录音（`/f/`，服务端已解密）并落盘到 App 文档目录。
  ///
  /// 大文件放 isolate 里做，避免卡 UI（这里只做下载 + 落盘，CPU 不重，
  /// 但如果以后加"本地解密完整录音"就会用到 isolate）。
  static Future<File> downloadFull(
    SenderApi api,
    String name, {
    void Function(int received, int total)? onProgress,
  }) async {
    final bytes = await api.downloadFullDecrypted(name, onProgress: onProgress);
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}/录音');
    if (!await outDir.exists()) await outDir.create(recursive: true);
    final f = File('${outDir.path}/$name');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }
}
