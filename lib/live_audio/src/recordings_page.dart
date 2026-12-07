import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'live_engine.dart';
import 'sender_api.dart';
import 'sender_tcp.dart';

/// 完整录音页：列出发送端录音 → 选中下载 → 本地播放。
///
/// 列表走 TCP 47801 的 `LIST` 命令（HTTP 没有列表接口），
/// 下载走 HTTP `GET /f/<name>`：**服务端已经解密**，返回的就是可播 WAV，
/// 手机端不需要做任何解密，直接落盘播放。
class RecordingsPage extends StatefulWidget {
  final SenderApi api;

  const RecordingsPage({super.key, required this.api});

  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecordingsPageState extends State<RecordingsPage> {
  bool _loading = true;
  String? _error;
  List<RemoteItem> _items = [];

  /// 正在下载的文件名 → 进度（0..1，-1 表示总长度未知）。
  final Map<String, double> _progress = {};

  /// 已下载到本地的文件：name → File。
  final Map<String, File> _local = {};

  final AudioPlayer _player = AudioPlayer();
  String? _playing;

  @override
  void initState() {
    super.initState();
    _player.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() => _playing = null);
    });
    _load();
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tcp = SenderTcp(widget.api.host.ip);
      final list = await tcp.list();
      if (!mounted) return;
      setState(() {
        // writing=true 的还在录、没有 WAV 头，下过来也解不开，先不显示出来
        _items = list.where((e) => !e.writing).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '拉取列表失败：$e\n（TCP ${widget.api.host.ip}:47801 是否可达？）';
      });
    }
  }

  Future<void> _download(String name) async {
    if (_progress.containsKey(name)) return;
    setState(() => _progress[name] = -1);
    try {
      // 找到这条的发送端时间戳，用于本地重命名（不用发送端的随机名）
      final ts = _items
          .firstWhere(
            (e) => e.name == name,
            orElse: () => RemoteItem(name: name, ts: 0, size: 0, ms: 0),
          )
          .ts;

      final f = await LiveEngine.downloadFull(
        widget.api,
        name,
        ts: ts,
        onProgress: (got, total) {
          if (!mounted) return;
          if (total > 0) {
            setState(() => _progress[name] = got / total);
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _local[name] = f;
        _progress.remove(name);
      });
      _snack('已保存：${f.uri.pathSegments.last}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _progress.remove(name));
      _snack('下载失败：$e');
    }
  }

  Future<void> _play(File f, String name) async {
    if (_playing == name) {
      await _player.stop();
      if (!mounted) return;
      setState(() => _playing = null);
      return;
    }
    await _player.stop();
    await _player.play(DeviceFileSource(f.path));
    if (!mounted) return;
    setState(() => _playing = name);
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _manualInput() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('输入录音文件名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '20261207_213045_a1b2.wav',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('下载')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    setState(() => _items = [
          RemoteItem(name: name, ts: 0, size: 0, ms: 0),
          ..._items,
        ]);
    await _download(name);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('完整录音'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.info_outline,
                                  size: 18, color: Colors.blue),
                              const SizedBox(width: 6),
                              const Text('下载 = 服务端解密后传输',
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '走 /f/<name> 接口，发送端把 XOR 解密好的 WAV 直接下发，'
                            '手机端不需要做任何解密运算，下载完就能播。',
                            style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _manualInput,
                    icon: const Icon(Icons.download),
                    label: const Text('输入文件名并下载'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(color: Colors.red, fontSize: 13)),
                  ],
                  if (_items.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    ..._items.map(_buildItem),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildItem(RemoteItem it) {
    final local = _local[it.name];
    final prog = _progress[it.name];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          local != null ? Icons.audiotrack : Icons.description_outlined,
          color: local != null ? Colors.green : Colors.grey,
        ),
        title: Text(it.name,
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace')),
        subtitle: prog != null
            ? LinearProgressIndicator(
                value: prog < 0 ? null : prog,
                minHeight: 3,
              )
            : Text(
                local != null
                    ? '已下载 · ${(local.lengthSync() / 1024).toStringAsFixed(0)} KB'
                    : it.ms > 0
                        ? '${(it.ms / 1000).toStringAsFixed(1)} 秒'
                        : '未下载',
                style: const TextStyle(fontSize: 12),
              ),
        trailing: local != null
            ? IconButton(
                icon: Icon(
                  _playing == it.name ? Icons.stop_circle : Icons.play_circle,
                  color: Colors.blue,
                  size: 30,
                ),
                onPressed: () => _play(local, it.name),
              )
            : IconButton(
                icon: const Icon(Icons.download),
                onPressed:
                    prog != null ? null : () => _download(it.name),
              ),
      ),
    );
  }
}
