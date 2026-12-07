import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'audio_exporter.dart';
import 'live_engine.dart';
import 'sender_api.dart';

/// 会议录音页（合并后的精华音频）。
///
/// 发送端把 VAD 录到的内容去掉静音、接缝做 crossfade，合并成一条条
/// 「只含有人说话内容」的完整音频。本页负责：
/// - 列出这些合并音频（含"正在录制中"的实时状态）
/// - 下载（**全程密文**，手机端 XOR 解密）
/// - 播放 / 导出
/// - 长按多选 → 批量下载 / 批量导出
class MergedPage extends StatefulWidget {
  final SenderApi api;
  final String xorKey;

  const MergedPage({
    super.key,
    required this.api,
    this.xorKey = 'lhklhklhk',
  });

  @override
  State<MergedPage> createState() => _MergedPageState();
}

class _MergedPageState extends State<MergedPage> {
  bool _loading = true;
  String? _error;
  List<RemoteItem> _items = [];

  /// 发送端当前状态（是否正在拼、已拼多久、静音累计）。
  Map<String, dynamic> _status = {};

  final Map<String, double> _progress = {};
  final Map<String, File> _local = {};

  bool _selectMode = false;
  final Set<String> _selected = {};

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
      final (items, status) = await widget.api.mergedList();
      if (!mounted) return;
      setState(() {
        _items = items.reversed.toList(); // 新的在前
        _status = status;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取失败：$e';
      });
    }
  }

  String _baseName(RemoteItem it) =>
      stampName(it.ts > 0 ? it.ts : tsFromName(it.name));

  // ────────────── 下载 ──────────────

  Future<void> _download(RemoteItem it) async {
    if (_progress.containsKey(it.name)) return;
    setState(() => _progress[it.name] = -1);
    try {
      final f = await downloadMerged(
        widget.api,
        it.name,
        ts: it.ts > 0 ? it.ts : tsFromName(it.name),
        xorKey: widget.xorKey,
        onProgress: (got, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress[it.name] = got / total);
        },
      );
      if (!mounted) return;
      setState(() {
        _local[it.name] = f;
        _progress.remove(it.name);
      });
      _snack('已保存：${f.uri.pathSegments.last}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _progress.remove(it.name));
      _snack('下载失败：$e');
    }
  }

  Future<void> _downloadSelected() async {
    final targets = _items.where((e) => _selected.contains(e.name)).toList();
    var ok = 0;
    for (final it in targets) {
      if (!mounted) break;
      try {
        await _download(it);
        ok++;
      } catch (_) {}
    }
    if (!mounted) return;
    _snack('已下载 $ok / ${targets.length}');
  }

  Future<void> _exportSelected() async {
    final files = <File>[];
    for (final it in _items.where((e) => _selected.contains(e.name))) {
      final f = _local[it.name];
      if (f != null) files.add(f);
    }
    if (files.isEmpty) {
      _snack('选中的都还没下载');
      return;
    }
    await AudioExporter.share(context, files, title: '导出 ${files.length} 个会议录音');
  }

  // ────────────── 播放 ──────────────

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

  // ────────────── UI ──────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: _selectMode
            ? IconButton(icon: const Icon(Icons.close), onPressed: _exitSelect)
            : null,
        title: Text(_selectMode ? '已选 ${_selected.length}' : '会议录音'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          if (_selectMode)
            IconButton(
              tooltip: '全选',
              icon: const Icon(Icons.select_all),
              onPressed: () => setState(() {
                if (_selected.length == _items.length) {
                  _selected.clear();
                } else {
                  _selected.addAll(_items.map((e) => e.name));
                }
              }),
            )
          else
            IconButton(
              tooltip: '刷新',
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load,
            ),
        ],
      ),
      bottomNavigationBar: _selectMode ? _buildActionBar() : null,
      body: _buildBody(),
    );
  }

  Widget _buildActionBar() {
    final sel = _items.where((e) => _selected.contains(e.name)).toList();
    final notDown = sel.where((e) => _local[e.name] == null).length;
    final down = sel.where((e) => _local[e.name] != null).length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: notDown == 0 ? null : _downloadSelected,
                icon: const Icon(Icons.download),
                label: Text('下载($notDown)'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: down == 0 ? null : _exportSelected,
                icon: const Icon(Icons.ios_share),
                label: Text('导出($down)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _exitSelect() => setState(() {
        _selectMode = false;
        _selected.clear();
      });

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 12),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 90),
        children: [
          _buildStatusCard(),
          const SizedBox(height: 8),
          if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 60),
              child: Center(
                child: Text(
                  '还没有合并音频\n\n发送端检测到人说话才会开始拼，\n说完并静默一段时间后自动生成一条。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
              ),
            )
          else
            ..._items.map(_buildItem),
        ],
      ),
    );
  }

  /// 顶部状态卡：显示发送端正在拼的那一段。
  Widget _buildStatusCard() {
    final active = _status['active'] == true;
    final ms = (_status['ms'] as num?)?.toInt() ?? 0;
    final gapS = (_status['gap_s'] as num?)?.toDouble() ?? 0;
    final gapLimit = (_status['gap_limit_s'] as num?)?.toDouble() ?? 5;

    return Card(
      color: active
          ? Colors.green.withOpacity(0.08)
          : Colors.grey.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  active ? Icons.fiber_manual_record : Icons.pause_circle,
                  color: active ? Colors.red : Colors.grey,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Text(
                  active ? '正在录制中' : '待机（无人说话）',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: active ? Colors.green.shade800 : Colors.grey,
                  ),
                ),
                const Spacer(),
                if (active)
                  Text(
                    _fmtDur(ms),
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace'),
                  ),
              ],
            ),
            if (active) ...[
              const SizedBox(height: 8),
              // 静音进度：快到阈值时会自动收尾
              Row(
                children: [
                  const Text('静音',
                      style: TextStyle(fontSize: 11, color: Colors.grey)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: gapLimit > 0 ? (gapS / gapLimit).clamp(0.0, 1.0) : 0,
                      minHeight: 4,
                      backgroundColor: Colors.grey.shade300,
                      color: gapS > gapLimit * 0.7
                          ? Colors.orange
                          : Colors.blue,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('${gapS.toStringAsFixed(1)}/${gapLimit.toStringAsFixed(0)}s',
                      style: const TextStyle(
                          fontSize: 11, color: Colors.grey)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '超过 ${gapLimit.toStringAsFixed(0)} 秒没声音就自动生成一条',
                style: const TextStyle(fontSize: 10, color: Colors.grey),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildItem(RemoteItem it) {
    final local = _local[it.name];
    final prog = _progress[it.name];
    final selected = _selected.contains(it.name);
    final playing = _playing == it.name;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: selected
          ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.5)
          : null,
      child: InkWell(
        onTap: _selectMode
            ? () => _toggle(it.name)
            : (local != null ? () => _play(local, it.name) : null),
        onLongPress: () => setState(() {
          _selectMode = true;
          _selected.add(it.name);
        }),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              if (_selectMode) ...[
                Checkbox(
                  value: selected,
                  onChanged: (_) => _toggle(it.name),
                ),
                const SizedBox(width: 4),
              ] else ...[
                Icon(
                  local != null ? Icons.audiotrack : Icons.description_outlined,
                  color: local != null ? Colors.green : Colors.grey,
                  size: 26,
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _baseName(it),
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace'),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const Icon(Icons.timer_outlined,
                            size: 13, color: Colors.grey),
                        const SizedBox(width: 3),
                        Text(_fmtDur(it.ms),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey)),
                        const SizedBox(width: 10),
                        Text(_fmtSize(it.size),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey)),
                        if (local != null) ...[
                          const SizedBox(width: 8),
                          const Icon(Icons.check_circle,
                              size: 13, color: Colors.green),
                          const Text('已下载',
                              style: TextStyle(
                                  fontSize: 11, color: Colors.green)),
                        ],
                      ],
                    ),
                    if (prog != null) ...[
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                          value: prog < 0 ? null : prog, minHeight: 3),
                    ],
                  ],
                ),
              ),
              if (!_selectMode)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (local != null)
                      IconButton(
                        icon: Icon(
                          playing ? Icons.stop_circle : Icons.play_circle,
                          color: Colors.blue,
                          size: 32,
                        ),
                        onPressed: () => _play(local, it.name),
                      )
                    else
                      IconButton(
                        icon: const Icon(Icons.download),
                        onPressed: prog != null ? null : () => _download(it),
                      ),
                    IconButton(
                      tooltip: '导出',
                      icon: const Icon(Icons.ios_share, size: 20),
                      onPressed: local == null
                          ? null
                          : () =>
                              AudioExporter.share(context, [local], title: '导出'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggle(String name) {
    setState(() {
      if (_selected.contains(name)) {
        _selected.remove(name);
      } else {
        _selected.add(name);
      }
      if (_selected.isEmpty) _selectMode = false;
    });
  }

  String _fmtDur(int ms) {
    if (ms <= 0) return '—';
    final total = (ms / 1000).round();
    if (total < 60) return '$total 秒';
    final m = total ~/ 60;
    final s = total % 60;
    if (m < 60) return '$m 分 ${s.toString().padLeft(2, '0')} 秒';
    return '${m ~/ 60} 时 ${(m % 60).toString().padLeft(2, '0')} 分';
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
