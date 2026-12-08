import 'package:flutter/material.dart';

import 'live_audio/live_audio.dart';
import 'widgets/rx_logo.dart';

void main() {
  runApp(const RxApp());
}

class RxApp extends StatelessWidget {
  const RxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '接收',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5B4BE0),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// 上次连接的发送端（有就直接显示快捷入口）。
  SenderHost? _lastHost;
  bool _booting = true;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    await LiveAudio.config.load();
    final ip = LiveAudio.config.value.ip;
    if (ip.isNotEmpty) {
      _lastHost = SenderHost(ip, LiveAudio.config.value.port);
    }
    if (!mounted) return;
    setState(() => _booting = false);
    debugPrint('=== 接收 App 启动，上次发送端：${_lastHost ?? "无"} ===');
  }

  /// 扫描/选择发送端，然后进主菜单。
  Future<void> _connect() async {
    final host = await LiveAudio.connect(context);
    if (host == null || !mounted) return;
    setState(() => _lastHost = host);
    if (!mounted) return;
    await _openMenu(host);
  }

  /// 直接用上次的发送端进主菜单。
  Future<void> _quickOpen() async {
    final h = _lastHost;
    if (h == null) return;
    await _openMenu(h);
  }

  /// 主菜单：实时听 / 完整录音 / 发送端配置。
  Future<void> _openMenu(SenderHost host) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      // ★ 关键：内容可能超过屏幕高度，必须是可滚动的
      //
      // 之前用 Column + mainAxisSize.min，选项一多（6 个）就会顶到屏幕外，
      // 底部那几个（工作状态 / 查看日志）被挤出去，表现为"点了没反应"
      // 或"看不见"。改成 Column + Flexible + ListView 就能正常滚动。
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.75,
          ),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: [
                  const Icon(Icons.computer, size: 18, color: Colors.green),
                  const SizedBox(width: 8),
                  Text('${host.ip}:${host.port}',
                      style: const TextStyle(
                          fontSize: 14, fontFamily: 'monospace')),
                ],
              ),
            ),
            const Divider(height: 1),
            // ★ 选项区可滚动：选项再多也不会被切掉
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
            ListTile(
              leading: const Icon(Icons.auto_awesome, color: Colors.deepPurple),
              title: const Text('会议录音'),
              subtitle: const Text('只留有人说话的内容 · 已去静音'),
              onTap: () => Navigator.pop(ctx, 'merged'),
            ),
            ListTile(
              leading: const Icon(Icons.graphic_eq, color: Colors.blueGrey),
              title: const Text('实时听'),
              subtitle: const Text('切片轮询，调试用'),
              onTap: () => Navigator.pop(ctx, 'live'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open, color: Colors.blue),
              title: const Text('原始录音'),
              subtitle: const Text('发送端完整录音（含静音）'),
              onTap: () => Navigator.pop(ctx, 'rec'),
            ),
            ListTile(
              leading: const Icon(Icons.settings, color: Colors.grey),
              title: const Text('发送端配置'),
              subtitle: const Text('远程修改发送端参数'),
              onTap: () => Navigator.pop(ctx, 'conf'),
            ),
            ListTile(
              leading: const Icon(Icons.power_settings_new, color: Colors.orange),
              title: const Text('工作状态'),
              subtitle: const Text('停止工作 / 停止并清空录音'),
              onTap: () => Navigator.pop(ctx, 'work'),
            ),
            ListTile(
              leading: const Icon(Icons.article_outlined, color: Colors.teal),
              title: const Text('查看日志'),
              subtitle: const Text('横屏看发送端在干什么'),
              onTap: () => Navigator.pop(ctx, 'log'),
            ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'merged':
        await LiveAudio.openTrimmed(context, host);
        break;
      case 'live':
        await LiveAudio.openLive(context, host);
        break;
      case 'rec':
        await LiveAudio.openRecordings(context, host);
        break;
      case 'conf':
        await LiveAudio.openRemoteConf(context, host);
        break;
      case 'work':
        await LiveAudio.openWorkControl(context, host);
        break;
      case 'log':
        await LiveAudio.openLogView(context, host);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: _booting
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const RxLogo(size: 128),
                      const SizedBox(height: 28),
                      const Text(
                        '接收',
                        style: TextStyle(
                            fontSize: 34, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '实时音频接收',
                        style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 44),
                      SizedBox(
                        width: double.infinity,
                        height: 56,
                        child: FilledButton.icon(
                          icon: const Icon(Icons.wifi_tethering, size: 24),
                          label: const Text('连接发送端',
                              style: TextStyle(fontSize: 17)),
                          onPressed: _connect,
                        ),
                      ),
                      if (_lastHost != null) ...[
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.history, size: 20),
                            label: Text(
                              '上次：${_lastHost!.ip}',
                              style: const TextStyle(fontSize: 15),
                            ),
                            onPressed: _quickOpen,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '点上面「连接发送端」可重新扫描',
                          style: TextStyle(
                              fontSize: 11, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
