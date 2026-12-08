import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'audio_bar.dart';
import 'audio_exporter.dart';
import 'live_engine.dart';
import 'sender_api.dart';
import 'sender_tcp.dart';

/// 完整录音页。
///
/// - **列表**走 TCP 47801 的 `LIST`（HTTP 没列表接口）
/// - **下载**走 `GET /raw/<name>` 拿**密文**，手机端 XOR 解密（传输全程密文）
/// - **命名**统一按时间戳重新命名（发送端原名是 `随机串_时间戳`）
/// - **长按** 多选 → 批量下载 / 批量导出
class RecordingsPage extends StatefulWidget {
  final SenderApi api;
  final String xorKey;

  const RecordingsPage({
    super.key,
    required this.api,
    this.xorKey = 'lhklhklhk',
  });

  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecordingsPageState extends State<RecordingsPage> {
  bool _loading = true;
  String? _error;
  List<RemoteItem> _items = [];

  /// 下载进度：name → 0..1（-1 = 长度未知）。
  final Map<String, double> _progress = {};

  /// 已下载：name → 本地文件。
  final Map<String, File> _local = {};

  /// 已存在本地（之前下过）的文件，按**时间戳名**索引。
  final Map<String, File> _existing = {};

  /// 多选模式。
  bool _selectMode = false;
  final Set<String> _selected = {};

  /// 当前正在播的文件路径（底部播放条用）。
  String? _playingPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    super.dispose();
  }

  // ────────────────────── 数据 ──────────────────────

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tcp = SenderTcp(widget.api.host.ip);
      final list = await tcp.list();
      await _scanLocal();
      if (!mounted) return;
      setState(() {
        // writing=true 还在录、没有 WAV 头，下过来解不开
        _items = list.where((e) => !e.writing).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '拉取列表失败：$e\n（发送端 TCP 47801 是否可达？）';
      });
    }
  }

  /// 扫描本地已下载的录音（按时间戳名匹配）。
  Future<void> _scanLocal() async {
    _existing.clear();
    try {
      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}/接收录音');
      if (!await outDir.exists()) return;
      await for (final e in outDir.list()) {
        if (e is File && e.path.toLowerCase().endsWith('.wav')) {
          final base = e.uri.pathSegments.last.replaceAll('.wav', '');
          _existing[base] = e;
        }
      }
    } catch (_) {}
  }

  /// 这条记录的本地时间戳文件名（不含扩展名）。
  String _baseName(RemoteItem it) =>
      stampName(it.ts > 0 ? it.ts : tsFromName(it.name));

  /// 已下载的本地文件（本次下的或以前下的）。
  File? _localOf(RemoteItem it) {
    if (_local.containsKey(it.name)) return _local[it.name];
    return _existing[_baseName(it)];
  }

  // ────────────────────── 下载 ──────────────────────

  Future<void> _download(RemoteItem it) async {
    if (_progress.containsKey(it.name)) return;
    setState(() => _progress[it.name] = -1);
    try {
      final f = await LiveEngine.downloadFull(
        widget.api,
        it.name,
        ts: it.ts > 0 ? it.ts : tsFromName(it.name),
        xorKey: widget.xorKey,
        onProgress: (got, total) {
          if (!mounted) return;
          if (total > 0) {
            setState(() => _progress[it.name] = got / total);
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _local[it.name] = f;
        _existing[_baseName(it)] = f;
        _progress.remove(it.name);
      });
      _snack('已保存：${f.uri.pathSegments.last}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _progress.remove(it.name));
      _snack('下载失败：$e');
    }
  }

  /// 批量下载选中的。
  Future<void> _downloadSelected() async {
    final targets = _items.where((e) => _selected.contains(e.name)).toList();
    if (targets.isEmpty) return;
    _snack('开始下载 ${targets.length} 个录音...');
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

  /// 批量导出选中的。
  Future<void> _exportSelected() async {
    final files = <File>[];
    for (final it in _items.where((e) => _selected.contains(e.name))) {
      final f = _localOf(it);
      if (f != null) files.add(f);
    }
    if (files.isEmpty) {
      _snack('选中的都还没下载，先下载再导出');
      return;
    }
    await AudioExporter.share(context, files,
        title: '导出 ${files.length} 个录音');
  }

  // ────────────────────── 播放 ──────────────────────

  /// 播放：弹出底部播放条（带进度拖动）。
  void _openPlayer(File f, String name) {
    setState(() => _playingPath = f.path);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AudioBar(file: f, title: _baseName(it0(name))),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _playingPath = null);
    });
  }

  /// 按名字找记录。
  RemoteItem it0(String name) {
    for (final e in _items) {
      if (e.name == name) return e;
    }
    return RemoteItem(name: name, ts: 0, size: 0, ms: 0);
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  // ────────────────────── 多选 ──────────────────────

  void _toggleSelect(String name) {
    setState(() {
      if (_selected.contains(name)) {
        _selected.remove(name);
      } else {
        _selected.add(name);
      }
      if (_selected.isEmpty) _selectMode = false;
    });
  }

  void _exitSelect() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  void _selectAll() {
    setState(() {
      if (_selected.length == _items.length) {
        _selected.clear();
      } else {
        _selected.addAll(_items.map((e) => e.name));
      }
    });
  }

  // ────────────────────── 构建 ──────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: _selectMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: _exitSelect,
              )
            : null,
        title: Text(_selectMode ? '已选 ${_selected.length}' : '完整录音'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          if (_selectMode) ...[
            IconButton(
              tooltip: '全选',
              icon: const Icon(Icons.select_all),
              onPressed: _selectAll,
            ),
          ] else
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
    final notDownloaded =
        sel.where((e) => _localOf(e) == null).length;
    final downloaded = sel.where((e) => _localOf(e) != null).length;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: notDownloaded == 0 ? null : _downloadSelected,
                icon: const Icon(Icons.download),
                label: Text('下载($notDownloaded)'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: downloaded == 0 ? null : _exportSelected,
                icon: const Icon(Icons.ios_share),
                label: Text('导出($downloaded)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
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
    if (_items.isEmpty) {
      return const Center(
        child: Text('发送端没有录音',
            style: TextStyle(fontSize: 14, color: Colors.grey)),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 90),
        itemCount: _items.length,
        itemBuilder: (_, i) => _buildItem(_items[i]),
      ),
    );
  }

  Widget _buildItem(RemoteItem it) {
    final local = _localOf(it);
    final prog = _progress[it.name];
    final selected = _selected.contains(it.name);
    final playing = _playingPath == local?.path;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: selected
          ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.5)
          : null,
      child: InkWell(
        onTap: _selectMode
            ? () => _toggleSelect(it.name)
            : (local != null ? () => _openPlayer(local, it.name) : null),
        onLongPress: () {
          setState(() {
            _selectMode = true;
            _selected.add(it.name);
          });
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              if (_selectMode) ...[
                Checkbox(
                  value: selected,
                  onChanged: (_) => _toggleSelect(it.name),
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

              // 主体：时间 + 时长
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _baseName(it),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const Icon(Icons.timer_outlined,
                            size: 13, color: Colors.grey),
                        const SizedBox(width: 3),
                        Text(
                          _fmtDur(it.ms),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _fmtSize(it.size),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey),
                        ),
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
                        value: prog < 0 ? null : prog,
                        minHeight: 3,
                      ),
                    ],
                  ],
                ),
              ),

              // 右侧操作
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
                        onPressed: () => _openPlayer(local, it.name),
                      )
                    else
                      IconButton(
                        icon: const Icon(Icons.download),
                        onPressed:
                            prog != null ? null : () => _download(it),
                      ),
                    IconButton(
                      tooltip: '导出',
                      icon: const Icon(Icons.ios_share, size: 20),
                      onPressed: local == null
                          ? null
                          : () => AudioExporter.share(context, [local],
                              title: '导出录音'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 时长格式化：`3分25秒` / `12秒` / `1时02分`。
  String _fmtDur(int ms) {
    if (ms <= 0) return '—';
    final total = (ms / 1000).round();
    if (total < 60) return '$total 秒';
    final m = total ~/ 60;
    final s = total % 60;
    if (m < 60) return '$m 分 ${s.toString().padLeft(2, '0')} 秒';
    final h = m ~/ 60;
    final mm = m % 60;
    return '$h 时 ${mm.toString().padLeft(2, '0')} 分';
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
