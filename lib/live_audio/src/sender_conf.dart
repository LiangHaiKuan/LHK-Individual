import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

/// 发送端的一条可配置项（来自 `CFG_GET`）。
///
/// 发送端 `file_tcp.py: _cfg_get()` 返回的字段：
/// ```
/// {key, section, ini, label, value, type(min|max|editable)}
/// ```
/// `type` ∈ num / text / bool / list。
/// `editable=false` 表示**只能看不能远程改**（端口/口令/采样率/麦克风/存放路径）。
class RemoteConf {
  /// 点号分隔的键，如 `vad.rms_min`。
  final String key;

  /// 分组名，如 `vad` / `storage` / `guard`。
  final String section;

  /// ini 里的键名。
  final String ini;

  /// 中文说明（发送端 SCHEMA 里写的）。
  final String label;

  /// 当前值。
  final dynamic value;

  /// 类型：num / text / bool / list。
  final String type;

  /// 允许范围（数字项才有）。
  final num? min;
  final num? max;

  /// 能否远程修改。
  final bool editable;

  const RemoteConf({
    required this.key,
    required this.section,
    required this.ini,
    required this.label,
    required this.value,
    required this.type,
    this.min,
    this.max,
    this.editable = false,
  });

  factory RemoteConf.fromJson(Map<String, dynamic> j) {
    return RemoteConf(
      key: (j['key'] ?? '') as String,
      section: (j['section'] ?? '') as String,
      ini: (j['ini'] ?? '') as String,
      label: (j['label'] ?? '') as String,
      value: j['value'],
      type: (j['type'] ?? 'num') as String,
      min: j['min'] as num?,
      max: j['max'] as num?,
      editable: j['editable'] == true,
    );
  }

  String get valueText {
    final v = value;
    if (v == null) return '';
    if (v is List) return v.join(', ');
    return '$v';
  }

  bool get isNum => type == 'num';
  bool get isBool => type == 'bool';
  bool get isList => type == 'list';
}

/// `CFG_GET` 的整体结果。
class RemoteConfSnapshot {
  final List<RemoteConf> items;

  /// 发送端配置文件路径（只能看）。
  final String path;

  /// 发送端是否允许远程改（`remote_config`）。
  final bool remoteEnabled;

  const RemoteConfSnapshot({
    required this.items,
    required this.path,
    required this.remoteEnabled,
  });

  /// 按分组聚合，保持发送端返回的顺序。
  Map<String, List<RemoteConf>> get grouped {
    final m = <String, List<RemoteConf>>{};
    for (final it in items) {
      m.putIfAbsent(it.section, () => []).add(it);
    }
    return m;
  }
}

/// `CFG_SET` 的结果。
class RemoteConfResult {
  /// 成功写入的项：key → 新值。
  final Map<String, dynamic> applied;

  /// 被拒绝的项：key → 原因。
  final Map<String, String> rejected;

  final bool saved;

  /// 发送端备份文件路径（改之前自动备份）。
  final String? backup;

  const RemoteConfResult({
    required this.applied,
    required this.rejected,
    required this.saved,
    this.backup,
  });

  bool get ok => applied.isNotEmpty;
}

/// 发送端远程配置客户端（TCP 47801，`CFG_GET` / `CFG_SET`）。
///
/// ## 为什么走 TCP 不走 HTTP
/// 发送端只把「文件内容下发」放在 HTTP（47803），
/// 「配置读写」全在 TCP（47801）的 JSON 命令里。
///
/// ## 哪些能改
/// 发送端 `file_tcp.py: REMOTE_OK` 白名单里的才能改，其余只能看：
/// ```
/// 能改：vad.*, storage.*, guard.*, net.*, clean_interval_seconds, log_level,
///       console_status, live_slice_seconds(若在白名单)
/// 不能改：xor_key, rt_port, file_port, sample_rate, device, storage.root
///        （改了会断链或需重启，故意不放行）
/// ```
class SenderConfApi {
  final String ip;
  final int port;
  final Duration timeout;

  SenderConfApi(this.ip,
      {this.port = kFilePort, this.timeout = const Duration(seconds: 8)});

  Future<Map<String, dynamic>> _call(Map<String, dynamic> req) async {
    final sock = await Socket.connect(ip, port, timeout: timeout);
    try {
      sock.write(jsonEncode(req) + '\n');
      await sock.flush();

      final buf = StringBuffer();
      final done = Completer<Map<String, dynamic>>();
      late StreamSubscription<String> sub;

      sub = sock.cast<List<int>>().transform(utf8.decoder).listen(
        (chunk) {
          buf.write(chunk);
          final s = buf.toString();
          final nl = s.indexOf('\n');
          if (nl < 0) return;
          final line = s.substring(0, nl).trim();
          if (line.isEmpty) return;
          try {
            final obj = jsonDecode(line) as Map<String, dynamic>;
            if (!done.isCompleted) done.complete(obj);
          } catch (e) {
            if (!done.isCompleted) done.completeError(e);
          }
          sub.cancel();
        },
        onError: (e) {
          if (!done.isCompleted) done.completeError(e);
        },
        onDone: () {
          if (!done.isCompleted) {
            done.completeError(
                StateError('发送端在返回前关闭了连接（$ip:$port）'));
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

  /// 拉取发送端全部配置项。
  Future<RemoteConfSnapshot> get() async {
    final r = await _call({'cmd': 'CFG_GET'});
    if (r['ok'] != 1) {
      throw HttpException('CFG_GET 失败: ${r['err'] ?? r}');
    }
    final arr = (r['items'] as List?) ?? const [];
    final items = arr
        .whereType<Map>()
        .map((e) => RemoteConf.fromJson(e.cast<String, dynamic>()))
        .toList();
    return RemoteConfSnapshot(
      items: items,
      path: (r['path'] as String?) ?? '',
      remoteEnabled: r['remote_enabled'] != false,
    );
  }

  /// 提交修改。`changes` 形如 `{'vad.rms_min': 500, 'guard.enabled': true}`。
  ///
  /// 发送端会：备份原文件 → 只改等号右边的值（注释和顺序保留）→ 热应用。
  Future<RemoteConfResult> set(Map<String, dynamic> changes) async {
    final r = await _call({'cmd': 'CFG_SET', 'set': changes});
    final applied = <String, dynamic>{};
    final rejected = <String, String>{};

    final ap = r['applied'];
    if (ap is Map) {
      ap.forEach((k, v) => applied['$k'] = v);
    }
    final rj = r['rejected'];
    if (rj is Map) {
      rj.forEach((k, v) => rejected['$k'] = '$v');
    }
    return RemoteConfResult(
      applied: applied,
      rejected: rejected,
      saved: r['saved'] == true,
      backup: r['backup'] as String?,
    );
  }
}
