import 'dart:io';

import 'package:flutter/material.dart';

import 'audio_bar.dart';
import 'protocol.dart';
import 'audio_exporter.dart';
import 'live_engine.dart';
import 'sender_api.dart';

/// 会议录音页（裁剪后的精华音频）。
///
/// 发送端把 VAD 录的原始录音去掉超过阈值的静音、接缝做 crossfade，
/// 产出只含有人说话内容的音频。本页负责：
/// - 列出裁剪后的音频 + 发送端裁剪器状态
/// - 下载（**全程密文**，手机端 XOR 解密）
/// - 播放 / 导出
/// - 长按多选 → 批量下载 / 批量导出
class TrimmedPage extends StatefulWidget {
  final SenderApi api;

  const TrimmedPage({
    super.key,
    required this.api,
  });

  @override
  State<TrimmedPage> createState() => _TrimmedPageState();
}

class _TrimmedPageState extends State<TrimmedPage> {
  bool _loading = true;
  String? _error;
  List<RemoteItem> _items = [];

  /// 发送端当前状态（是否正在拼、已拼多久、静音累计）。
  Map<String, dynamic> _status = {};

  final Map<String, double> _progress = {};
  final Map<String, File> _local = {};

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

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (items, status) = await widget.api.trimList();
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
      final f = await downloadTrimmed(
        widget.api,
        it.name,
        ts: it.ts > 0 ? it.ts : tsFromName(it.name),
        xorKey: kXorKey,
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

  /// 播放：弹出底部播放条（带进度拖动）。
  void _openPlayer(File f, String name) {
    setState(() => _playingPath = f.path);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isDismissible: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AudioBar(
                file: f,
                title: _baseName(it0(name)),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _playingPath = null);
    });
  }

  /// 按名字找记录（给播放条取标题用）。
  RemoteItem it0(String name) {
    for (final e in _items) {
      if (e.name == name) return e;
    }
    return RemoteItem(name: name, ts: 0, size: 0, ms: 0);
  }

  /// 二次确认后清空发送端全部录音。
  ///
  /// 删除不可逆，所以要求两件事：
  /// 1. 弹窗明确说明删什么、不删什么
  /// 2. 必须**输入"删除"两个字**才能确认（防误触）
  Future<void> _confirmPurge() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded,
            color: Colors.red, size: 40),
        title: const Text('清空发送端录音'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '将从发送端删除：',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            const Text('· 原始录音（Seg）\n'
                '· 5 秒切片（Live）\n'
                '· 裁剪后音频（Trim）\n'
                '· 裁剪进度表'),
            const SizedBox(height: 10),
            const Text(
              '不删除：程序本身、配置文件、日志。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            const Text(
              '⚠️ 删除不可恢复，没有回收站。',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                labelText: '输入「删除」以确认',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: ctrl,
            builder: (_, v, __) => FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: v.text.trim() == '删除'
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('确认删除'),
            ),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (ok != true) return;

    try {
      final r = await widget.api.purgeRecordings();
      final n = r['files'] ?? 0;
      final mb = r['freed_mb'] ?? 0;
      _snack('已删除 $n 个文件，释放 $mb MB');
      // 本地已下载的也清掉（避免列表里还显示"已下载"）
      _local.clear();
      await _load();
    } catch (e) {
      _snack('清空失败：$e');
    }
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
            PopupMenuButton<String>(
              tooltip: '更多',
              onSelected: (v) async {
                if (v == 'purge') await _confirmPurge();
                if (v == 'reload') await _load();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'reload', child: Text('刷新列表')),
                PopupMenuItem(
                  value: 'purge',
                  child: Row(
                    children: [
                      Icon(Icons.delete_forever, size: 18, color: Colors.red),
                      SizedBox(width: 8),
                      Text('清空发送端录音', style: TextStyle(color: Colors.red)),
                    ],
                  ),
                ),
              ],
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
                  '还没有裁剪后的录音\n\n需要满足两个条件才会自动开始：\n① VAD 没在录音  ② 鼠标静止几分钟\n裁完会出现在这里。',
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

  /// 顶部状态卡：显示发送端裁剪器的实时状态。
  Widget _buildStatusCard() {
    final busy = _status['busy'] == true;
    final waiting = (_status['waiting'] as num?)?.toInt() ?? 0;
    final doneCount = (_status['state_done'] as num?)?.toInt() ?? 0;
    final idleSec = (_status['idle_seconds'] as num?)?.toInt() ?? 180;
    final lastStop = (_status['last_stop'] as String?) ?? '';
    final current = (_status['current'] as String?) ?? '';

    return Card(
      color: busy
          ? Colors.blue.withOpacity(0.08)
          : Colors.grey.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  busy ? Icons.content_cut : Icons.pause_circle_outline,
                  color: busy ? Colors.blue : Colors.grey,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Text(
                  busy ? '正在裁剪' : '待机',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: busy ? Colors.blue.shade800 : Colors.grey.shade700,
                  ),
                ),
                const Spacer(),
                if (waiting > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('待裁 $waiting',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.orange)),
                  ),
              ],
            ),
            if (busy && current.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(current,
                  style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: Colors.grey)),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.check_circle_outline,
                    size: 13, color: Colors.green),
                const SizedBox(width: 4),
                Text('已裁剪 $doneCount 个',
                    style: const TextStyle(fontSize: 11)),
                const SizedBox(width: 12),
                const Icon(Icons.mouse, size: 13, color: Colors.grey),
                const SizedBox(width: 4),
                Text('鼠标静止 ${idleSec}s 才开工',
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
              ],
            ),
            if (lastStop.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('上次：$lastStop',
                  style: const TextStyle(fontSize: 10, color: Colors.grey)),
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
    final playing = _playingPath == local?.path;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: selected
          ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.5)
          : null,
      child: InkWell(
        onTap: _selectMode
            ? () => _toggle(it.name)
            : (local != null ? () => _openPlayer(local, it.name) : null),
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
                        onPressed: () => _openPlayer(local, it.name),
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
