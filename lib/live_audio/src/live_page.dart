import 'dart:async';

import 'package:flutter/material.dart';

import 'live_config.dart';
import 'live_engine.dart';
import 'sender_api.dart';

/// 实时监听页：5 秒切片轮询播放。
class LivePage extends StatefulWidget {
  final SenderApi api;
  final LiveConfigStore store;

  const LivePage({super.key, required this.api, required this.store});

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  LiveEngine? _engine;
  StreamSubscription<LiveState>? _sub;
  StreamSubscription<RemoteItem>? _itemSub;

  LiveState _state = LiveState.idle;
  String? _error;
  RemoteItem? _last;
  int _count = 0;
  int _decryptUs = 0;
  bool _encMode = true;

  @override
  void initState() {
    super.initState();
    _encMode = widget.store.value.liveMode != 'plain';
    _buildEngine();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _buildEngine() {
    _engine?.dispose();
    _engine = LiveEngine(
      api: widget.api,
      xorKey: widget.store.value.xorKey,
      mode: _encMode ? 'enc' : 'plain',
      pollMs: widget.store.value.pollMs,
    );
    _sub = _engine!.states.listen((s) {
      if (!mounted) return;
      setState(() {
        _state = s;
        _error = _engine!.lastError;
        _count = _engine!.downloadedCount;
        _decryptUs = _engine!.lastDecryptMicros;
      });
    });
    _itemSub = _engine!.items.listen((it) {
      if (!mounted) return;
      setState(() => _last = it);
    });
  }

  void _start() => _engine?.start();

  Future<void> _stop() async {
    await _engine?.stop();
    if (!mounted) return;
    setState(() {
      _state = LiveState.idle;
      _last = null;
      _count = 0;
    });
  }

  Future<void> _toggleMode(bool enc) async {
    await _stop();
    widget.store.value.liveMode = enc ? 'enc' : 'plain';
    await widget.store.save();
    if (!mounted) return;
    setState(() {
      _encMode = enc;
      _buildEngine();
    });
    _start();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _itemSub?.cancel();
    _engine?.dispose();
    super.dispose();
  }

  String _stateText() {
    switch (_state) {
      case LiveState.idle:
        return '已停止';
      case LiveState.connecting:
        return '等待音频...（发送端没在录音，或还没到 5 秒）';
      case LiveState.playing:
        return '正在收听';
      case LiveState.error:
        return '出错';
    }
  }

  Color _stateColor() {
    switch (_state) {
      case LiveState.idle:
        return Colors.grey;
      case LiveState.connecting:
        return Colors.orange;
      case LiveState.playing:
        return Colors.green;
      case LiveState.error:
        return Colors.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('实时听'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            tooltip: '重新扫描发送端',
            icon: const Icon(Icons.router),
            onPressed: () async {
              await _stop();
              if (!mounted) return;
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 状态卡
            Card(
              color: _stateColor().withOpacity(0.08),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Icon(
                      _state == LiveState.playing
                          ? Icons.graphic_eq
                          : _state == LiveState.error
                              ? Icons.error_outline
                              : Icons.hourglass_bottom,
                      size: 56,
                      color: _stateColor(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _stateText(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: _stateColor()),
                    ),
                    if (_state == LiveState.error && _error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style:
                              const TextStyle(fontSize: 12, color: Colors.red)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 模式切换
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('实时路径',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    const Text(
                      '加密：下载密文，手机端 XOR 解密（推荐）\n明文：直接下明文件，不耗算力',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                          value: true,
                          label: Text('加密切片'),
                          icon: Icon(Icons.lock_outline, size: 18),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text('明文切片'),
                          icon: Icon(Icons.lock_open, size: 18),
                        ),
                      ],
                      selected: {_encMode},
                      onSelectionChanged: (s) => _toggleMode(s.first),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 统计
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('运行状态',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 10),
                    _kv('已播放切片', '$_count 片'),
                    _kv('最近解密耗时',
                        _decryptUs == 0 ? '—' : '${(_decryptUs / 1000).toStringAsFixed(2)} ms'),
                    if (_last != null) ...[
                      _kv('最新切片', _last!.name),
                      _kv('切片时长', '${(_last!.ms / 1000).toStringAsFixed(1)} 秒'),
                      _kv('加密方式', _last!.enc),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // 控制按钮
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _state == LiveState.idle ? _start : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('开始'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _state == LiveState.idle ? null : _stop,
                    icon: const Icon(Icons.stop),
                    label: const Text('停止'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(k,
                style: const TextStyle(fontSize: 13, color: Colors.grey)),
          ),
          Expanded(
            child: Text(v,
                style: const TextStyle(
                    fontSize: 13, fontFamily: 'monospace')),
          ),
        ],
      ),
    );
  }
}
