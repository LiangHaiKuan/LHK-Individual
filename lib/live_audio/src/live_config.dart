import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 应用配置（落盘到 App 私有目录，跨启动保持）。
///
/// ## ⚠️ 加密口令不在这里
///
/// XOR 口令是**硬编码在代码里的常量**（`protocol.dart: kXorKey`），
/// 不写进配置文件、不在任何界面上显示、也不允许用户修改。
///
/// 原因：
/// - 口令一旦能被 UI 看到，就暴露了整个加密体系
/// - 落到 json 里就是明文存盘，反而多一个泄漏点
/// - 用户明确表示"没有修改口令的需求"
///
/// 所以本配置文件只存 IP、端口、音量这些**非敏感**参数。
class LiveConfig {
  /// 上次选定的发送端 IP（空 = 还没选过）。
  String ip;

  /// 下载端口（发送端 `http_port`，默认 47803）。
  int port;

  /// 实时听走哪条路：`enc` = 加密切片（本地解），`plain` = 明文切片（仅调试）。
  String liveMode;

  /// 轮询间隔毫秒。
  int pollMs;

  /// 播放增益（1.0 = 原始，>1.0 = 放大）。手机音量满还不够响时用。
  double gain;

  LiveConfig({
    this.ip = '',
    this.port = 47803,
    this.liveMode = 'enc',
    this.pollMs = 1500,
    this.gain = 1.0,
  });

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'port': port,
        'liveMode': liveMode,
        'pollMs': pollMs,
        'gain': gain,
      };

  factory LiveConfig.fromJson(Map<String, dynamic> j) => LiveConfig(
        ip: (j['ip'] as String?) ?? '',
        port: (j['port'] as num?)?.toInt() ?? 47803,
        liveMode: (j['liveMode'] as String?) ?? 'enc',
        pollMs: (j['pollMs'] as num?)?.toInt() ?? 1500,
        gain: (j['gain'] as num?)?.toDouble() ?? 1.0,
      );
}

/// 配置仓库：读写 App 私有目录下的 `live_config.json`。
class LiveConfigStore {
  LiveConfig _cfg = LiveConfig();
  bool _loaded = false;

  LiveConfig get value => _cfg;

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/live_config.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (await f.exists()) {
        final txt = await f.readAsString();
        if (txt.trim().isNotEmpty) {
          _cfg = LiveConfig.fromJson(jsonDecode(txt) as Map<String, dynamic>);
        }
      }
    } catch (_) {
      // 读失败就用默认值，不阻塞启动
    }
  }

  Future<void> save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(_cfg.toJson()));
    } catch (_) {}
  }

  Future<void> setIp(String ip, {int? port}) async {
    _cfg.ip = ip;
    if (port != null) _cfg.port = port;
    await save();
  }
}
