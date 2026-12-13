import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/env.dart';
import '../debug/heartbeat.dart';
import '../debug/log_bus.dart';
import '../debug/log_page.dart';
import '../debug/log_server.dart';
import 'help_page.dart';
import 'selftest_page.dart';

/// 首页：一眼看清「通道通不通」，并给出下一步动作。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    L.i('UI', '首页已就绪');
    // 2 秒刷一次：客户端数、广播时间这些是「外部状态」，不会自己触发重建
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _copyAddress() async {
    final s = LogServer.instance;
    await Clipboard.setData(ClipboardData(text: s.address));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${s.address}')),
    );
  }

  Future<void> _toggleChannel() async {
    final s = LogServer.instance;
    if (s.running) {
      await s.stop();
    } else {
      await s.start();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text(Env.displayName),
        actions: <Widget>[
          IconButton(
            tooltip: '日志',
            icon: const Icon(Icons.terminal_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const LogPage()),
            ),
          ),
          IconButton(
            tooltip: '说明',
            icon: const Icon(Icons.help_outline),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const HelpPage()),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          _channelCard(theme),
          const SizedBox(height: 12),
          _actionCard(theme),
          const SizedBox(height: 12),
          _howtoCard(theme),
          const SizedBox(height: 16),
          _footer(theme),
        ],
      ),
    );
  }

  // ───────────────────── 通道状态 ─────────────────────

  Widget _channelCard(ThemeData theme) {
    final s = LogServer.instance;
    final ok = s.running;
    final beacon = s.beaconAt;
    final beaconOk = beacon != null &&
        DateTime.now().difference(beacon).inSeconds < 10;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  ok ? Icons.wifi_tethering : Icons.wifi_tethering_off,
                  color: ok ? const Color(0xFF1B7F3B) : theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Text(
                  ok ? '日志通道运行中' : '日志通道已关闭',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Switch(value: ok, onChanged: (_) => _toggleChannel()),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: ok ? _copyAddress : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: SelectableText(
                        ok ? s.address : '— 未启动 —',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    if (ok) const Icon(Icons.copy, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: <Widget>[
                _kv('电脑连接数', '${s.clientCount}'),
                _kv('UDP 广播', beaconOk ? '正常' : '未发出'),
                _kv('缓冲行数', '${LogBus.instance.count}'),
                _kv('心跳',
                    Heartbeat.instance.running ? '#${Heartbeat.instance.count}' : '已暂停'),
              ],
            ),
            const SizedBox(height: 4),
            if (!ok)
              Text(
                '通道没开时，手机上还能看日志，但电脑收不到。',
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.error,
                ),
              ),
            if (ok && s.ip == null)
              Text(
                '没拿到局域网 IP：手机没连 WiFi？',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text('$k ', style: const TextStyle(fontSize: 12, color: Colors.grey)),
        Text(
          v,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  // ───────────────────── 动作 ─────────────────────

  Widget _actionCard(ThemeData theme) {
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.terminal_outlined),
            title: const Text('打开日志'),
            subtitle: const Text('手机上看全部日志，可筛选、复制'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const LogPage()),
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: const Text('运行自检'),
            subtitle: const Text('逐项定位：网络 / 端口 / 广播 / 存储 / 时钟'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SelfTestPage()),
            ),
          ),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.favorite_border),
            title: const Text('心跳日志（每秒一条）'),
            subtitle: Text(
              Heartbeat.instance.running
                  ? '在跑：#${Heartbeat.instance.count} · 已跑 ${Heartbeat.instance.uptime}'
                  : '已暂停',
              style: const TextStyle(fontSize: 12),
            ),
            value: Heartbeat.instance.running,
            onChanged: (_) {
              Heartbeat.instance.toggle();
              setState(() {});
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.bolt_outlined),
            title: const Text('写一条测试日志'),
            subtitle: const Text('除了心跳，还能手动打个点，看「手机 → 电脑」这条路'),
            onTap: () {
              L.i('TEST', '测试日志 ${DateTime.now().toIso8601String()}');
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已写入，去日志页/电脑端看看')),
              );
            },
          ),
        ],
      ),
    );
  }

  // ───────────────────── 三步上手 ─────────────────────

  Widget _howtoCard(ThemeData theme) {
    const steps = <String>[
      '手机和电脑连同一个 WiFi（同一个路由器）。',
      '电脑上双击「看日志.bat」，它会自动找到这台手机。',
      '这里出现「电脑连接数 1」就通了，之后所有日志实时同步到电脑。',
    ];
    return Card(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('三步上手', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            for (int i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${i + 1}.',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(child: Text(steps[i])),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _footer(ThemeData theme) {
    return Column(
      children: <Widget>[
        Text(
          'v${Env.version} · 构建 ${Env.buildTag} · 分支 ${Env.branch} · ${Env.modeName}',
          style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
        ),
        const SizedBox(height: 4),
        Text(
          Env.deviceName,
          style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
        ),
      ],
    );
  }
}
