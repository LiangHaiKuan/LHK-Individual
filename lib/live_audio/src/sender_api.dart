import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

/// 发送端的一条文件/切片记录。
class RemoteItem {
  /// 文件名（发送端生成的，如 `20261207_213045_a1b2.wav`）。
  final String name;

  /// 创建时间戳（毫秒）。
  final int ts;

  /// 文件字节数（密文全长）。
  final int size;

  /// 时长毫秒（发送端按明文字节算好的）。
  final int ms;

  /// 加密方式：`xor` / `aes` / `none`。`/live/list` 每片都带。
  final String enc;

  /// true 表示发送端还在写这个文件，没有 WAV 头，**不要下**。
  final bool writing;

  const RemoteItem({
    required this.name,
    required this.ts,
    required this.size,
    required this.ms,
    this.enc = 'xor',
    this.writing = false,
  });

  factory RemoteItem.fromJson(Map<String, dynamic> j) {
    return RemoteItem(
      name: (j['name'] ?? '') as String,
      ts: (j['ts'] as num?)?.toInt() ?? 0,
      size: (j['size'] as num?)?.toInt() ?? 0,
      ms: (j['ms'] as num?)?.toInt() ?? 0,
      enc: (j['enc'] as String?) ?? 'xor',
      writing: j['writing'] == true,
    );
  }

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(ts);

  @override
  String toString() => 'RemoteItem($name, ${size}B, ${ms}ms, $enc)';
}

/// 一次扫描命中的发送端。
class SenderHost {
  final String ip;
  final int port;

  const SenderHost(this.ip, this.port);

  String get baseUrl => 'http://$ip:$port';

  @override
  String toString() => '$ip:$port';
}

/// 发送端 HTTP 接口客户端（端口 47803）。
///
/// 全部接口见发送端 `core/http_file.py` 顶部注释：
/// - `GET /ping`            健康检查，返回 `ok`
/// - `GET /f/<name>`        **完整录音，服务端已解密**，可直接播放
/// - `GET /live/list`       5 秒加密切片列表
/// - `GET /live/<name>`     5 秒**密文**切片（手机端自己 XOR 解）
/// - `GET /plain/list`      5 秒明文切片列表
/// - `GET /plain/<name>`    5 秒明文切片，可直接播
class SenderApi {
  final SenderHost host;
  final Duration timeout;

  SenderApi(this.host, {this.timeout = const Duration(seconds: 8)});

  HttpClient _client() {
    final c = HttpClient();
    c.connectionTimeout = timeout;
    return c;
  }

  /// 给请求加上 token 头。
  ///
  /// 发送端开了 `token_auth` 后，没有这个头一律 401。
  /// token 由 xor_key 派生（和发送端同一算法），不需要用户输入。
  static void _auth(HttpClientRequest req) {
    req.headers.set('X-Token', kToken);
  }

  /// 健康检查：返回 true 表示这个 IP:port 确实是发送端。
  static Future<bool> ping(String ip,
      {int port = kHttpPort, Duration timeout = const Duration(seconds: 2)}) async {
    final c = HttpClient();
    c.connectionTimeout = timeout;
    try {
      final req = await c
          .getUrl(Uri.parse('http://$ip:$port/ping'))
          .timeout(timeout);
      _auth(req);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) return false;
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      return body.trim() == 'ok';
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }

  /// 局域网扫描：并发探测 `x.x.x.1~254` 的 [port]，命中 `/ping` 的就是发送端。
  ///
  /// [prefix] 形如 `192.168.1`；为 null 时自动取本机网卡推断。
  /// [onProgress] 每完成一个 IP 回调一次（0..254），用来做进度条。
  static Future<List<SenderHost>> scan({
    String? prefix,
    int port = kHttpPort,
    int concurrency = 64,
    void Function(int done, int total)? onProgress,
  }) async {
    final prefixes = prefix != null ? [prefix] : await _localPrefixes();
    final targets = <String>[];
    for (final p in prefixes) {
      for (var i = 1; i <= 254; i++) {
        targets.add('$p.$i');
      }
    }
    if (targets.isEmpty) return [];

    final found = <SenderHost>[];
    var done = 0;
    var idx = 0;

    Future<void> worker() async {
      while (true) {
        final my = idx++;
        if (my >= targets.length) return;
        final ip = targets[my];
        final ok = await ping(ip, port: port);
        if (ok) found.add(SenderHost(ip, port));
        done++;
        onProgress?.call(done, targets.length);
      }
    }

    final n = concurrency.clamp(1, targets.length);
    await Future.wait(List.generate(n, (_) => worker()));
    found.sort((a, b) => _ipKey(a.ip).compareTo(_ipKey(b.ip)));
    return found;
  }

  static int _ipKey(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.any((e) => e == null)) return 0;
    return (p[0]! << 24) | (p[1]! << 16) | (p[2]! << 8) | p[3]!;
  }

  /// 猜本机所在网段（形如 `192.168.1`）。
  static Future<List<String>> _localPrefixes() async {
    final out = <String>{};
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (final f in ifaces) {
        for (final a in f.addresses) {
          final parts = a.address.split('.');
          if (parts.length == 4) {
            out.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }
    } catch (_) {}
    // 一个网卡都没拿到时，退回最常见的家用网段
    if (out.isEmpty) out.add('192.168.1');
    return out.toList();
  }

  /// 拉 JSON 列表。返回 (enc, items)。
  Future<(String, List<RemoteItem>)> _listJson(String path) async {
    final c = _client();
    try {
      final req = await c.getUrl(Uri.parse('${host.baseUrl}$path')).timeout(timeout);
      _auth(req);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode} $path');
      }
      final text =
          await resp.transform(utf8.decoder).join().timeout(timeout);
      final map = jsonDecode(text) as Map<String, dynamic>;
      final enc = (map['enc'] as String?) ?? 'xor';
      final arr = (map['items'] as List?) ?? const [];
      final items = arr
          .whereType<Map>()
          .map((e) => RemoteItem.fromJson(e.cast<String, dynamic>()))
          .toList();
      return (enc, items);
    } finally {
      c.close(force: true);
    }
  }

  /// 5 秒加密切片列表（按时间升序）。
  Future<(String, List<RemoteItem>)> liveList() => _listJson('/live/list');

  /// 5 秒明文切片列表。
  Future<(String, List<RemoteItem>)> plainList() => _listJson('/plain/list');

  /// 合并后的完整会议音频列表（`/trim/list`）。
  ///
  /// 发送端返回里还带一个 `status` 字段，说明当前正在拼的那一段有多长、
  /// 静音累计多少秒（用来显示"正在录制中"）。
  Future<(List<RemoteItem>, Map<String, dynamic>)> trimList() async {
    final c = _client();
    try {
      final req =
          await c.getUrl(Uri.parse('${host.baseUrl}/trim/list')).timeout(timeout);
      _auth(req);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode} /trim/list');
      }
      final text = await resp.transform(utf8.decoder).join().timeout(timeout);
      final map = jsonDecode(text) as Map<String, dynamic>;
      final arr = (map['items'] as List?) ?? const [];
      final items = arr
          .whereType<Map>()
          .map((e) => RemoteItem.fromJson(e.cast<String, dynamic>()))
          .toList();
      final status = (map['status'] as Map?)?.cast<String, dynamic>() ?? {};
      return (items, status);
    } finally {
      c.close(force: true);
    }
  }

  /// 下载任意路径的字节（内部用）。
  Future<Uint8List> _download(String path,
      {void Function(int received, int total)? onProgress}) async {
    final c = _client();
    try {
      final req = await c.getUrl(Uri.parse('${host.baseUrl}$path')).timeout(timeout);
      _auth(req);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode} $path');
      }
      final total = resp.contentLength;
      final chunks = <List<int>>[];
      var got = 0;
      await for (final chunk in resp.timeout(timeout)) {
        chunks.add(chunk);
        got += chunk.length;
        onProgress?.call(got, total);
      }
      final out = Uint8List(got);
      var off = 0;
      for (final ch in chunks) {
        out.setRange(off, off + ch.length, ch);
        off += ch.length;
      }
      return out;
    } finally {
      c.close(force: true);
    }
  }

  /// 下载 5 秒切片的**密文**（`/live/<name>`）。需要调用方自行 XOR 解密。
  Future<Uint8List> downloadLiveCipher(String name,
          {void Function(int, int)? onProgress}) =>
      _download('/live/${Uri.encodeComponent(name)}', onProgress: onProgress);

  /// 下载 5 秒明文切片（`/plain/<name>`），可直接播。
  Future<Uint8List> downloadLivePlain(String name,
          {void Function(int, int)? onProgress}) =>
      _download('/plain/${Uri.encodeComponent(name)}', onProgress: onProgress);

  /// 下载完整录音（`/f/<name>`）——**服务端已解密**，返回可直接播放的 WAV。
  Future<Uint8List> downloadFullDecrypted(String name,
          {void Function(int, int)? onProgress}) =>
      _download('/f/${Uri.encodeComponent(name)}', onProgress: onProgress);

  /// 下载完整录音的**原始密文**（`/raw/<name>`）。
  ///
  /// ★ 这是完整录音的**唯一合法路径**：传输全程密文，
  /// 解密只在本机按固定口令做（`xorBytes(data, offset: 0)`）。
  /// 不用 `/f/`——那条是发送端解密后下发的明文，违反要求。
  Future<Uint8List> downloadFullRaw(String name,
          {void Function(int, int)? onProgress}) =>
      _download('/raw/${Uri.encodeComponent(name)}', onProgress: onProgress);

  /// 下载**裁剪后音频的密文**（`/trim/<name>`）。
  ///
  /// 与 `/raw/` 同一套加密：整个文件从 offset 0 XOR。
  Future<Uint8List> downloadTrimmed(String name,
          {void Function(int, int)? onProgress}) =>
      _download('/trim/${Uri.encodeComponent(name)}', onProgress: onProgress);

  /// 通用下载：给定完整路径（如 `/log/enc`）拿原始字节。
  ///
  /// 日志接口用它（日志也是加密下发的，调用方负责解密）。
  Future<Uint8List> downloadRawPath(String path,
          {void Function(int, int)? onProgress}) =>
      _download(path, onProgress: onProgress);

  /// 清空发送端的全部录音文件（`/purge`）。
  ///
  /// ## 只删录音，不动别的
  /// 发送端会删掉 Seg / Live / LivePlain / Trim 四个目录里的所有文件，
  /// **不删程序、不删配置、不删日志**。
  ///
  /// ## 不可逆
  /// 删除没有回收站，调用方必须做二次确认。
  ///
  /// 返回：`{'files': 删了几个, 'freed_mb': 释放多少MB, 'dirs': [...]}`
  Future<Map<String, dynamic>> purgeRecordings() async {
    final c = _client();
    try {
      final req = await c
          .getUrl(Uri.parse('${host.baseUrl}/purge'))
          .timeout(const Duration(seconds: 60));
      _auth(req);
      final resp = await req.close().timeout(const Duration(seconds: 60));
      final text = await resp.transform(utf8.decoder).join();
      final map = jsonDecode(text) as Map<String, dynamic>;
      if (map['ok'] != 1) {
        throw Exception(map['err'] ?? '清空失败');
      }
      return map;
    } finally {
      c.close(force: true);
    }
  }
}
