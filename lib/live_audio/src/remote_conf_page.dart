import 'package:flutter/material.dart';

import 'sender_api.dart';
import 'sender_conf.dart';

/// 发送端远程配置页。
///
/// 通过 TCP 47801 的 `CFG_GET` / `CFG_SET` 读写发送端 config.ini。
/// 发送端只放行白名单里的项（`REMOTE_OK`），其余显示为只读。
class RemoteConfPage extends StatefulWidget {
  final SenderHost host;

  const RemoteConfPage({super.key, required this.host});

  @override
  State<RemoteConfPage> createState() => _RemoteConfPageState();
}

class _RemoteConfPageState extends State<RemoteConfPage> {
  late final SenderConfApi _api = SenderConfApi(widget.host.ip);

  bool _loading = true;
  String? _error;
  RemoteConfSnapshot? _snap;

  /// 待提交的改动：key → 新值。
  final Map<String, dynamic> _dirty = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _dirty.clear();
    });
    try {
      final s = await _api.get();
      if (!mounted) return;
      setState(() {
        _snap = s;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (_dirty.isEmpty) {
      _snack('没有改动');
      return;
    }
    final n = _dirty.length;
    try {
      final r = await _api.set(_dirty);
      if (!mounted) return;
      if (r.applied.isNotEmpty) {
        _snack('已保存 $n 项（发送端已热生效）');
      }
      if (r.rejected.isNotEmpty) {
        _snack('${r.rejected.length} 项被拒绝：${r.rejected.entries.first.value}');
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      _snack('保存失败：$e');
    }
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('发送端配置'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            tooltip: '重新加载',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      floatingActionButton: (_dirty.isEmpty || _loading)
          ? null
          : FloatingActionButton.extended(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: Text('保存 ${_dirty.length} 项'),
            ),
      body: _buildBody(),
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
              Text('读取配置失败\n$_error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }

    final snap = _snap!;
    if (!snap.remoteEnabled) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            '发送端已关闭远程配置\n（config.ini 里 remote_config = false）',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Colors.grey),
          ),
        ),
      );
    }

    final groups = snap.grouped;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
      children: [
        Card(
          color: Colors.blue.withOpacity(0.06),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('发送端：${widget.host.ip}:${widget.host.port}',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(snap.path,
                    style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: Colors.grey)),
                const SizedBox(height: 6),
                const Text(
                  '改动即时生效，发送端会自动备份原文件。\n'
                  '端口 / 口令 / 采样率 / 麦克风这类会断链的项只能看不能改。',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        ...groups.entries.map((e) => _buildSection(e.key, e.value)),
      ],
    );
  }

  Widget _buildSection(String section, List<RemoteConf> items) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        initiallyExpanded: section == 'vad' || section == 'network',
        title: Text(_sectionTitle(section),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        subtitle: Text('${items.length} 项',
            style: const TextStyle(fontSize: 11, color: Colors.grey)),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        children: items.map(_buildItem).toList(),
      ),
    );
  }

  String _sectionTitle(String sec) {
    const map = {
      'network': '网络',
      'vad': '语音检测（VAD）',
      'storage': '存储',
      'guard': '麦克风守卫',
      'discovery': '发现',
      'misc': '杂项',
    };
    return map[sec] ?? sec;
  }

  Widget _buildItem(RemoteConf it) {
    final dirty = _dirty.containsKey(it.key);
    final cur = dirty ? _dirty[it.key] : it.value;

    if (!it.editable) {
      return ListTile(
        dense: true,
        enabled: false,
        title: Text(it.key,
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace')),
        subtitle: Text('${it.label}  ·  ${it.valueText}',
            style: const TextStyle(fontSize: 11)),
        trailing: const Icon(Icons.lock_outline, size: 16),
      );
    }

    if (it.isBool) {
      final v = cur == true;
      return SwitchListTile(
        dense: true,
        value: v,
        title: Text(it.key,
            style: TextStyle(
                fontSize: 13,
                fontFamily: 'monospace',
                color: dirty ? Colors.orange.shade800 : null)),
        subtitle: Text(it.label, style: const TextStyle(fontSize: 11)),
        onChanged: (nv) => setState(() => _dirty[it.key] = nv),
      );
    }

    // 数字 / 文本：点开对话框编辑
    return ListTile(
      dense: true,
      title: Text(it.key,
          style: TextStyle(
              fontSize: 13,
              fontFamily: 'monospace',
              color: dirty ? Colors.orange.shade800 : null)),
      subtitle: Text(
        '${it.label}\n当前：${_text(cur)}'
        '${it.isNum && it.min != null ? '  (${it.min}~${it.max})' : ''}',
        style: const TextStyle(fontSize: 11),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dirty)
            const Icon(Icons.edit, size: 14, color: Colors.orange),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, size: 18),
        ],
      ),
      onTap: () => _edit(it, cur),
    );
  }

  String _text(dynamic v) {
    if (v == null) return '(空)';
    if (v is List) return v.join(', ');
    return '$v';
  }

  Future<void> _edit(RemoteConf it, dynamic cur) async {
    final ctrl = TextEditingController(text: _text(cur));
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(it.key, style: const TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(it.label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if (it.isNum && it.min != null) ...[
              const SizedBox(height: 4),
              Text('范围 ${it.min} ~ ${it.max}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType:
                  it.isNum ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              maxLines: it.isList ? 4 : 1,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (res == null) return;

    dynamic val;
    if (it.isNum) {
      final n = num.tryParse(res.trim());
      if (n == null) {
        _snack('不是合法数字');
        return;
      }
      val = n;
    } else if (it.isList) {
      val = res
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else {
      val = res.trim();
    }
    setState(() => _dirty[it.key] = val);
  }
}
