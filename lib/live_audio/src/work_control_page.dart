import 'dart:async';

import 'package:flutter/material.dart';

import 'sender_tcp.dart';

/// 工作状态控制页。
///
/// ## 两个动作
///
/// | 按钮 | 效果 | 可恢复 |
/// |---|---|---|
/// | **停止工作** | 释放麦克风、不录音，**服务保持在线** | ✅ 点"开始工作"恢复 |
/// | **停止并清空** | 停止 + 删光全部录音文件 | 录音 ❌ 不可恢复；服务 ✅ 仍在线 |
///
/// ## 为什么"停止"不代表程序退出
///
/// 如果程序彻底退出，手机就连不上了，也没法再远程启动它。
/// 所以"停止工作"只是**停止录音**，TCP/HTTP 服务照常运行。
///
/// ## 状态记忆
///
/// 开关状态写在发送端 `config.ini` 的 `work_enabled` 里，
/// **重启电脑后保持上次的状态**（停了就还是停的，不会自己恢复录音）。
class WorkControlPage extends StatefulWidget {
  final SenderTcp tcp;

  const WorkControlPage({super.key, required this.tcp});

  @override
  State<WorkControlPage> createState() => _WorkControlPageState();
}

class _WorkControlPageState extends State<WorkControlPage> {
  bool _loading = true;
  bool _working = true; // true = 正在工作
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final working = await widget.tcp.isWorking();
      if (!mounted) return;
      setState(() {
        _working = working;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _startWork() async {
    setState(() => _busy = true);
    try {
      await widget.tcp.startWork();
      if (!mounted) return;
      setState(() => _working = true);
      _snack('已开始工作，麦克风已打开');
    } catch (e) {
      _snack('启动失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 停止工作。purge=true 时同时清空录音。
  Future<void> _stopWork({required bool purge}) async {
    // 二次确认（清空录音时要求手输）
    final ctrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          purge ? Icons.delete_forever : Icons.pause_circle_outline,
          color: purge ? Colors.red : Colors.orange,
          size: 40,
        ),
        title: Text(purge ? '停止并清空全部录音' : '停止工作'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (purge) ...[
              const Text('将同时删除发送端上的：',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              const Text('· 原始录音（Seg）\n'
                  '· 5 秒切片（Live）\n'
                  '· 裁剪后音频（Trim）'),
              const SizedBox(height: 10),
              const Text(
                '⚠️ 录音删除后不可恢复。\n'
                '停止后程序仍在后台运行，可以随时用手机重新启动。',
                style: TextStyle(color: Colors.red, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                  labelText: '输入「清空」以确认',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ] else ...[
              const Text('发送端将停止录音：'),
              const SizedBox(height: 8),
              const Text('· 释放麦克风（系统录音提示消失）'),
              const Text('· 不再产生新录音'),
              const SizedBox(height: 10),
              const Text(
                '程序仍在后台运行，可以随时用手机重新启动。\n'
                '现有录音文件会保留。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          if (purge)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: ctrl,
              builder: (_, v, __) => FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: v.text.trim() == '清空'
                    ? () => Navigator.pop(ctx, true)
                    : null,
                child: const Text('确认清空'),
              ),
            )
          else
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.orange),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认停止'),
            ),
        ],
      ),
    );
    ctrl.dispose();

    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      final r = await widget.tcp.stopWork(purge: purge);
      if (!mounted) return;
      setState(() => _working = false);
      if (purge) {
        final p = r['purge'] as Map?;
        final n = p?['files'] ?? 0;
        final mb = p?['freed_mb'] ?? 0;
        _snack('已停止并清空：删除 $n 个文件，释放 $mb MB');
      } else {
        _snack('已停止工作，录音文件保留');
      }
    } catch (e) {
      _snack('操作失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(s), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('工作状态'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _loading || _busy ? null : _refresh,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            color: Colors.red, size: 40),
                        const SizedBox(height: 10),
                        Text('读取状态失败\n$_error',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.grey)),
                        const SizedBox(height: 14),
                        FilledButton(
                            onPressed: _refresh, child: const Text('重试')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _buildStatusCard(cs),
                    const SizedBox(height: 20),
                    _buildButtons(),
                    const SizedBox(height: 24),
                    _buildHelp(),
                  ],
                ),
    );
  }

  Widget _buildStatusCard(ColorScheme cs) {
    return Card(
      color: _working
          ? Colors.green.withOpacity(0.08)
          : Colors.orange.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(
              _working ? Icons.mic : Icons.mic_off,
              size: 56,
              color: _working ? Colors.green : Colors.orange,
            ),
            const SizedBox(height: 12),
            Text(
              _working ? '正在工作' : '已停止工作',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: _working ? Colors.green.shade700 : Colors.orange.shade800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _working ? '麦克风已打开，检测到声音就会录音' : '麦克风已释放，不会再产生新录音',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withOpacity(0.6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                '状态会保存，重启电脑后保持上次的开关',
                style: TextStyle(fontSize: 10, color: Colors.grey),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildButtons() {
    if (_working) {
      return Column(
        children: [
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.orange),
              onPressed: _busy ? null : () => _stopWork(purge: false),
              icon: const Icon(Icons.pause),
              label: const Text('停止工作（保留录音）', style: TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: _busy ? null : () => _stopWork(purge: true),
              icon: const Icon(Icons.delete_forever),
              label: const Text('停止并清空全部录音', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      );
    }
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: Colors.green),
        onPressed: _busy ? null : _startWork,
        icon: const Icon(Icons.play_arrow),
        label: const Text('开始工作', style: TextStyle(fontSize: 16)),
      ),
    );
  }

  Widget _buildHelp() {
    return Card(
      color: Colors.grey.withOpacity(0.06),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text('说明',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            SizedBox(height: 8),
            Text(
              '· 「停止工作」后程序不会退出，手机仍能连上并重新启动它\n'
              '· 「停止并清空」只删录音文件，不动程序和配置\n'
              '· 清空的录音无法恢复，没有回收站\n'
              '· 停止状态会记在发送端配置里，重启电脑后不会自动恢复录音',
              style: TextStyle(fontSize: 12, height: 1.7, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}
