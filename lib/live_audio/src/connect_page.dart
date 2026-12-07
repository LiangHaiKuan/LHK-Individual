import 'package:flutter/material.dart';

import 'live_config.dart';
import 'sender_api.dart';

/// 连接页：局域网扫描找发送端，或手动填 IP。
class ConnectPage extends StatefulWidget {
  final LiveConfigStore store;

  /// 连上后回调（返回选中的发送端）。
  final void Function(SenderHost host) onConnected;

  const ConnectPage({
    super.key,
    required this.store,
    required this.onConnected,
  });

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _ipCtrl = TextEditingController();
  bool _scanning = false;
  int _done = 0;
  int _total = 0;
  List<SenderHost> _found = [];
  String? _msg;

  @override
  void initState() {
    super.initState();
    _ipCtrl.text = widget.store.value.ip;
    // 一进来就自动扫一次
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _found = [];
      _done = 0;
      _total = 0;
      _msg = '正在扫描局域网...';
    });
    try {
      final list = await SenderApi.scan(
        onProgress: (d, t) {
          if (!mounted) return;
          setState(() {
            _done = d;
            _total = t;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _found = list;
        _scanning = false;
        _msg = list.isEmpty
            ? '没找到发送端。确认发送端在运行、和手机在同一 WiFi 下。'
            : '找到 ${list.length} 个发送端';
      });
      if (list.length == 1) {
        _connect(list.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _msg = '扫描出错：$e';
      });
    }
  }

  Future<void> _connect(SenderHost host) async {
    await widget.store.setIp(host.ip, port: host.port);
    if (!mounted) return;
    widget.onConnected(host);
  }

  Future<void> _manualConnect() async {
    final ip = _ipCtrl.text.trim();
    if (ip.isEmpty) return;
    setState(() => _msg = '正在连接 $ip ...');
    final port = widget.store.value.port;
    final ok = await SenderApi.ping(ip, port: port);
    if (!mounted) return;
    if (ok) {
      await _connect(SenderHost(ip, port));
    } else {
      setState(() => _msg = '$ip:$port 连不上，确认 IP 和端口是否正确');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ratio = _total > 0 ? _done / _total : 0.0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('连接发送端'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.router, size: 20),
                        const SizedBox(width: 8),
                        const Text('自动扫描（同一 WiFi）',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        if (_scanning)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_scanning) ...[
                      LinearProgressIndicator(value: ratio),
                      const SizedBox(height: 6),
                      Text('$_done / $_total',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey)),
                      const SizedBox(height: 8),
                    ],
                    OutlinedButton.icon(
                      onPressed: _scanning ? null : _scan,
                      icon: const Icon(Icons.search),
                      label: Text(_scanning ? '扫描中...' : '重新扫描'),
                    ),
                    if (_found.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ..._found.map((h) => ListTile(
                            dense: true,
                            leading: const Icon(Icons.computer,
                                color: Colors.green),
                            title: Text(h.ip),
                            subtitle: Text('端口 ${h.port}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _connect(h),
                          )),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.edit, size: 20),
                        SizedBox(width: 8),
                        Text('手动输入 IP',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _ipCtrl,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                        labelText: '发送端 IP',
                        hintText: '192.168.1.100',
                        border: const OutlineInputBorder(),
                        suffixText: ':${widget.store.value.port}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _manualConnect,
                      icon: const Icon(Icons.link),
                      label: const Text('连接'),
                    ),
                  ],
                ),
              ),
            ),
            if (_msg != null) ...[
              const SizedBox(height: 16),
              Text(_msg!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey)),
            ],
          ],
        ),
      ),
    );
  }
}
