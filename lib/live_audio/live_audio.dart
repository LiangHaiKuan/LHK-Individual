import 'package:flutter/material.dart';

import 'src/connect_page.dart';
import 'src/live_config.dart';
import 'src/live_engine.dart';
import 'src/live_page.dart';
import 'src/log_view_page.dart';
import 'src/trimmed_page.dart';
import 'src/work_control_page.dart';
import 'src/protocol.dart';
import 'src/recordings_page.dart';
import 'src/remote_conf_page.dart';
import 'src/sender_api.dart';
import 'src/sender_conf.dart';
import 'src/sender_tcp.dart';
import 'src/wav_util.dart';
import 'src/xor_codec.dart';

export 'src/live_config.dart' show LiveConfig, LiveConfigStore;
export 'src/live_engine.dart'
    show LiveEngine, LiveState, downloadTrimmed, stampName, tsFromName;
export 'src/protocol.dart';
export 'src/sender_api.dart' show RemoteItem, SenderApi, SenderHost;
export 'src/sender_conf.dart'
    show RemoteConf, RemoteConfResult, RemoteConfSnapshot, SenderConfApi;
export 'src/sender_tcp.dart' show SenderTcp;
export 'src/wav_util.dart'
    show amplifyWav, fixWav, unscrambleWav, wavHeader, kHeaderMask;
export 'src/xor_codec.dart' show xorBytes, xorInPlace;

/// ═══════════════════════════════════════════════════════════════════
/// 实时音频接收模块（黑箱子）——对接发送端的三条链路。
///
/// 用法（宿主 App 里只需这几行）：
/// ```dart
/// await LiveAudio.config.load();
/// final host = await LiveAudio.connect(context);   // 返回 null = 用户取消
/// if (host != null) {
///   LiveAudio.openLive(context, host);             // 实时听（5 秒切片）
///   LiveAudio.openRecordings(context, host);       // 完整录音下载
/// }
/// ```
///
/// ## 三条链路（对应发送端能力）
///
/// | 路径 | 接口 | 加密 | 手机端要做 |
/// |---|---|---|---|
/// | 完整录音下载播放 | `GET /f/<name>` (47803) | 服务端已解 | 无 |
/// | 5 秒加密切片实时听 | `GET /live/<name>` | XOR (offset 0) | XOR 解密 |
/// | 5 秒明文切片实时听 | `GET /plain/<name>` | 无 | 无 |
/// | 完整录音列表 | TCP `LIST` (47801) | — | 无 |
///
/// ## 加密说明（与发送端对齐）
///
/// 发送端 `proto.py` 只有一种加密：**XOR 循环异或**，口令 `xor_key`
/// （config.ini 里默认 `lhklhklhk`）。5 秒切片整片从 offset 0 加密。
/// 之前 uni-app 卡死是因为 JS/Native 桥接编组 16 万个元素，
/// **不是算法慢**——Dart 里同样的 XOR 只要 2~3ms。
///
/// 发送端还支持 `live_enc = aes`（历史遗留），本模块**只实现 XOR**；
/// 如果检测到 aes 会明确报错提示改配置，不会静默放噪音。
/// ═══════════════════════════════════════════════════════════════════
class LiveAudio {
  LiveAudio._();

  /// 全局配置仓库（自动落盘）。
  static final LiveConfigStore config = LiveConfigStore();

  /// 打开连接页：局域网自动扫描 + 手动填 IP。
  /// 返回选中的发送端；用户取消返回 null。
  static Future<SenderHost?> connect(BuildContext context) {
    return Navigator.of(context).push<SenderHost>(
      MaterialPageRoute(
        builder: (_) => ConnectPage(
          store: config,
          onConnected: (h) => Navigator.of(context).pop(h),
        ),
      ),
    );
  }

  /// 直接连已知主机（不做 UI）。
  static SenderApi apiFor(SenderHost host) => SenderApi(host);

  /// 打开实时听页（5 秒切片轮询播放）。
  static Future<void> openLive(BuildContext context, SenderHost host) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LivePage(api: SenderApi(host), store: config),
      ),
    );
  }

  /// 打开**会议录音页**（合并后的精华音频，推荐主入口）。
  static Future<void> openTrimmed(BuildContext context, SenderHost host) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TrimmedPage(
          api: SenderApi(host),
        ),
      ),
    );
  }

  /// 打开完整录音页（列表 + 下载 + 播放 + 多选导出）。
  static Future<void> openRecordings(BuildContext context, SenderHost host) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecordingsPage(
          api: SenderApi(host),
        ),
      ),
    );
  }

  /// 打开发送端远程配置页（通过 TCP 读写发送端 config.ini）。
  static Future<void> openRemoteConf(BuildContext context, SenderHost host) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RemoteConfPage(host: host),
      ),
    );
  }

  /// 打开工作状态控制页（停止 / 开始 / 停止并清空）。
  static Future<void> openWorkControl(BuildContext context, SenderHost host) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        // ★ 必须用 TCP 端口（kFilePort = 47801），不能用 host.port！
        //
        // host.port 是扫描/连接时用的端口，通常是 HTTP 的 47803。
        // DIAG 是 TCP 协议命令，发到 HTTP 端口会被当成非法请求，
        // 服务端返回一个 HTML 错误页 → 手机端 JSON 解析失败：
        //   FormatException: Unexpected character (at character 1)
        //   <!DOCTYPE HTML PUBLIC ...
        builder: (_) => WorkControlPage(tcp: SenderTcp(host.ip)),
      ),
    );
  }

  /// 打开日志查看页（横屏 + 实时流，日志加密传输 + 本地解密）。
  static Future<void> openLogView(BuildContext context, SenderHost host) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LogViewPage(
          ip: host.ip,
          port: host.port,
        ),
      ),
    );
  }

  /// 一步到位：连接成功后让用户选「实时听」还是「完整录音」。
  static Future<void> openMenu(BuildContext context, SenderHost host) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.graphic_eq),
              title: const Text('实时听'),
              subtitle: const Text('5 秒切片，轮询播放'),
              onTap: () => Navigator.pop(ctx, 'live'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: const Text('完整录音'),
              subtitle: const Text('下载后本地播放'),
              onTap: () => Navigator.pop(ctx, 'rec'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'live') {
      await openLive(context, host);
    } else {
      await openRecordings(context, host);
    }
  }
}
