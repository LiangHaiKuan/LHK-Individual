import 'dart:async';

import 'package:flutter/material.dart';

import 'live_config.dart';
import 'live_engine.dart';
import 'sender_api.dart';

/// 实时监听页：切片轮询播放 + 音量增益。
///
/// ## 一进来先静音
/// 按需求：进入页面**强制静音起步**，用户主动点"开启声音"才出声，
/// 避免突然爆音。
///
/// ## 音量滑条（增益）
/// 手机媒体音量调满还是听不清时，这条滑条会**继续放大 PCM 样本**
/// （1.0x ~ 4.0x），配合 tanh 软限幅，不会刺耳爆音。
class LivePage extends StatefulWidget {
  final SenderApi api;
  final LiveConfigStore store;

  const LivePage({super.key, required this.api, required this.store});

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  LiveEngine? _engine;
  StreamSubscription<LiveState>? _stateSub;
  StreamSubscription<RemoteItem>? _itemSub;

  LiveState _state = LiveState.idle;
  String? _error;
  RemoteItem? _last;
  int _count = 0;
  int _decryptUs = 0;
  bool _encMode = true;

  /// 当前增益（1.0 = 原始）。
  double _gain = 1.0;

  /// 声音是否已开启。
  bool _soundOn = false;

  @override
  void initState() {
    super.initState();
    _encMode = widget.store.value.liveMode != 'plain';
    _gain = widget.store.value.gain;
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
      gain: 1.0,
    );
    _stateSub = _engine!.states.listen((s) {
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

  Future<void> _start() async {
    _engine?.start();
    // 引擎起来后立刻静音（一进来不吓人）
    await _engine?.setGain(0);
  }

  Future<void> _stop() async {
    await _engine?.stop();
    if (!mounted) return;
    setState(() {
      _state = LiveState.idle;
      _last = null;
      _count = 0;
      _soundOn = false;
    });
  }

  Future<void> _toggleSound() async {
    final on = !_soundOn;
    setState(() => _soundOn = on);
    if (on) {
      await _engine?.setGain(_gain <= 0 ? 1.0 : _gain);
      widget.store.value.gain = _gain;
      await widget.store.save();
    } else {
      await _engine?.setGain(0);
    }
  }

  Future<void> _onGainChanged(double v) async {
    setState(() => _gain = v);
    if (_soundOn) {
      await _engine?.setGain(v);
    }
    widget.store.value.gain = v;
  }

  Future<void> _onGainEnd(double v) async {
    await widget.store.save();
    if (v > 1.0) {
      _snack('已放大 ${v.toStringAsFixed(1)}x（下一片起完全生效）');
    }
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(s), duration: const Duration(seconds: 2)),
    );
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
    await _start();
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _itemSub?.cancel();
    _engine?.dispose();
    super.dispose();
  }

  String _stateText() {
    switch (_state) {
      case LiveState.idle:
        return '已停止';
      case LiveState.connecting:
        return '等待第一片...\n（发送端每 5 秒切一片，最多等 5 秒）';
      case LiveState.playing:
        return _soundOn ? '正在收听' : '正在接收（已静音）';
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
        return _soundOn ? Colors.green : Colors.blueGrey;
      case LiveState.error:
        return Colors.red;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('接收'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: _stateColor().withOpacity(0.08),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Icon(
                      _state == LiveState.playing
                          ? (_soundOn ? Icons.graphic_eq : Icons.volume_off)
                          : _state == LiveState.error
                              ? Icons.error_outline
                              : Icons.hourglass_bottom,
                      size: 52,
                      color: _stateColor(),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _stateText(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: _stateColor()),
                    ),
                    if (_state == LiveState.error && _error != null) ...[
                      const SizedBox(height: 6),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 11, color: Colors.red)),
                    ],
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              _soundOn ? Colors.green : Colors.orange,
                        ),
                        icon: Icon(
                            _soundOn ? Icons.volume_up : Icons.volume_off,
                            size: 26),
                        label: Text(
                          _soundOn ? '声音已开 · 点击静音' : '点击开启声音',
                          style: const TextStyle(fontSize: 16),
                        ),
                        onPressed: _toggleSound,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.graphic_eq, size: 18),
                        const SizedBox(width: 6),
                        const Text('音量放大',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        Text('${_gain.toStringAsFixed(1)}x',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: _gain > 1.0
                                    ? Colors.deepOrange
                                    : Colors.grey)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      '手机音量已调满还听不清时，往右拖继续放大声音',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                    Slider(
                      value: _gain.clamp(0.0, 4.0),
                      min: 0.0,
                      max: 4.0,
                      divisions: 40,
                      label: '${_gain.toStringAsFixed(1)}x',
                      onChanged: _onGainChanged,
                      onChangeEnd: _onGainEnd,
                    ),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('静音',
                            style: TextStyle(
                                fontSize: 10, color: Colors.grey)),
                        Text('原始',
                            style: TextStyle(
                                fontSize: 10, color: Colors.grey)),
                        Text('放大 4 倍',
                            style: TextStyle(
                                fontSize: 10, color: Colors.grey)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('接收路径',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                          value: true,
                          label: Text('加密', style: TextStyle(fontSize: 12)),
                          icon: Icon(Icons.lock_outline, size: 16),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text('明文', style: TextStyle(fontSize: 12)),
                          icon: Icon(Icons.lock_open, size: 16),
                        ),
                      ],
                      selected: {_encMode},
                      onSelectionChanged: (s) => _toggleMode(s.first),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('运行状态',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    _kv('已收到切片', '$_count 片'),
                    _kv(
                        '解密耗时',
                        _decryptUs == 0
                            ? '—'
                            : '${(_decryptUs / 1000).toStringAsFixed(2)} ms'),
                    if (_last != null) ...[
                      _kv('最新切片', _last!.name),
                      _kv('时长',
                          '${(_last!.ms / 1000).toStringAsFixed(1)} 秒'),
                      _kv('加密方式', _last!.enc),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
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
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(k,
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ),
          Expanded(
            child: Text(v,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 12, fontFamily: 'monospace')),
          ),
        ],
      ),
    );
  }
}
