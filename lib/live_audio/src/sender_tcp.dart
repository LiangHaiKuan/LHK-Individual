import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';
import 'sender_api.dart';

/// 发送端 TCP 文件服务客户端（端口 47801）。
///
/// 发送端 `core/file_tcp.py` 是基于**换行分隔 JSON** 的小协议：
/// ```
/// → {"cmd":"LIST"}
/// ← {"ok":1,"count":N,"items":[{"name":...,"size":...,"ts":...,"ms":...,"writing":false,"crc32":...}]}
/// ```
/// 其它命令：HELLO / GET / DEL / CFG_GET / CFG_SET / LOG / DIAG / STATUS / BYE。
///
/// HTTP 那套（47803）只负责下发文件内容，**列文件必须走这里**。
class SenderTcp {
  final String ip;
  final int port;
  final Duration timeout;

  SenderTcp(this.ip, {this.port = kFilePort, this.timeout = const Duration(seconds: 6)});

  /// 建连接 → 发一条命令 → 读一行 JSON 回复 → 断开。
  Future<Map<String, dynamic>> _call(Map<String, dynamic> req) async {
    final sock = await Socket.connect(ip, port, timeout: timeout);
    try {
      sock.write(jsonEncode(req) + '\n');
      await sock.flush();

      final buf = StringBuffer();
      final done = Completer<Map<String, dynamic>>();

      late StreamSubscription<String> sub;
      sub = sock
          .cast<List<int>>()
          .transform(utf8.decoder)
          .listen(
        (chunk) {
          buf.write(chunk);
          final s = buf.toString();
          final nl = s.indexOf('\n');
          if (nl >= 0) {
            final line = s.substring(0, nl).trim();
            if (line.isEmpty) return;
            try {
              final obj = jsonDecode(line) as Map<String, dynamic>;
              if (!done.isCompleted) done.complete(obj);
            } catch (e) {
              if (!done.isCompleted) done.completeError(e);
            }
            sub.cancel();
          }
        },
        onError: (e) {
          if (!done.isCompleted) done.completeError(e);
        },
        onDone: () {
          if (!done.isCompleted) {
            done.completeError(
                StateError('发送端在返回结果前关闭了连接（端口 $port 是否为文件服务？）'));
          }
        },
        cancelOnError: true,
      );

      return await done.future.timeout(timeout);
    } finally {
      try {
        sock.destroy();
      } catch (_) {}
    }
  }

  /// HELLO：握手，顺便确认端口对不对。
  Future<Map<String, dynamic>> hello() => _call({'cmd': 'HELLO'});

  /// LIST：列出全部完整录音。
  ///
  /// 每条含 `writing` 标记——true 表示还在录、还没有 WAV 头，**不要下**。
  Future<List<RemoteItem>> list() async {
    final r = await _call({'cmd': 'LIST'});
    if (r['ok'] != 1) {
      throw HttpException('LIST 失败: ${r['err'] ?? r}');
    }
    final arr = (r['items'] as List?) ?? const [];
    final items = arr
        .whereType<Map>()
        .map((e) => RemoteItem.fromJson(e.cast<String, dynamic>()))
        .toList();
    items.sort((a, b) => b.ts.compareTo(a.ts)); // 新的在前
    return items;
  }

  /// 探活：能 HELLO 就说明 47801 是发送端。
  static Future<bool> ping(String ip,
      {int port = kFilePort, Duration timeout = const Duration(seconds: 2)}) async {
    try {
      final r = await SenderTcp(ip, port: port, timeout: timeout).hello();
      return r['ok'] == 1;
    } catch (_) {
      return false;
    }
  }

  /// 停止工作（暂停录音，但发送端服务保持在线 —— 还能再启动）。
  ///
  /// [purge] = true 时，同时把现有录音文件全部删掉（不可恢复）。
  Future<Map<String, dynamic>> stopWork({bool purge = false}) async {
    final r = await _call({
      'cmd': 'WORK',
      'action': 'stop',
      if (purge) 'purge': 1,
    });
    if (r['ok'] != 1) {
      throw HttpException('停止工作失败: ${r['err'] ?? r}');
    }
    return r;
  }

  /// 开始工作（恢复录音）。
  Future<Map<String, dynamic>> startWork() async {
    final r = await _call({'cmd': 'WORK', 'action': 'start'});
    if (r['ok'] != 1) {
      throw HttpException('开始工作失败: ${r['err'] ?? r}');
    }
    return r;
  }

  /// 查询当前工作状态。
  Future<bool> isWorking() async {
    final r = await _call({'cmd': 'DIAG'});
    final paused = r['paused'] == true;
    return !paused;
  }
}
