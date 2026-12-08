import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'sender_api.dart';
import 'xor_codec.dart';

/// 日志查看页（强制横屏）。
///
/// 发送端把 `sender.log` 尾部加密（同一个 XOR 口令）下发到 `/log/enc`，
/// 本页下载后本地解密，横屏显示。
///
/// ## 为什么横屏
/// 日志行很长（时间戳 + 模块名 + 内容），竖屏看不全，横屏能一屏看到更多。
class LogViewPage extends StatefulWidget {
  final SenderApi api;
  final String xorKey;

  const LogViewPage({
    super.key,
    required this.api,
    this.xorKey = 'lhklhklhk',
  });

  @override
  State<LogViewPage> createState() => _LogViewPageState();
}

class _LogViewPageState extends State<LogViewPage> {
  bool _loading = true;
  String? _error;
  String _text = '';
  final _scroll = ScrollController();

  /// 只看某类日志：all / 关键（去噪）
  bool _onlyKey = false;

  /// 关键词过滤
  String _filter = '';

  @override
  void initState() {
    super.initState();
    // ★ 强制横屏
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _load();
  }

  @override
  void dispose() {
    // 恢复竖屏
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final enc = await _fetchEncrypted();
      // 解密：整段从 offset 0
      final plain = xorBytes(enc, key: widget.xorKey);
      // 尝试 UTF-8；失败就用 latin1 兜底（防止半截中文导致整页空白）
      String text;
      try {
        text = utf8.decode(plain, allowMalformed: true);
      } catch (_) {
        text = latin1.decode(plain, allowInvalid: true);
      }
      if (!mounted) return;
      setState(() {
        _text = text;
        _loading = false;
      });
      // 滚到底（最新日志在末尾）
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<Uint8List> _fetchEncrypted() async {
    // 直接用 SenderApi 的下载通道（内部带 timeout / HttpClient 管理）
    return await widget.api.downloadRawPath('/log/enc');
  }

  List<String> get _lines {
    var ls = const LineSplitter().convert(_text);
    if (_onlyKey) {
      // 去掉心跳/逐帧这类噪音，只看关键动作
      const skipWords = [
        '心跳', 'mic status', 'UDP 包处理', '准实时切片',
        'debug', 'DEBUG',
      ];
      ls = ls.where((l) {
        if (l.trim().isEmpty) return false;
        for (final w in skipWords) {
          if (l.contains(w)) return false;
        }
        return true;
      }).toList();
    }
    if (_filter.trim().isNotEmpty) {
      final f = _filter.trim().toLowerCase();
      ls = ls.where((l) => l.toLowerCase().contains(f)).toList();
    }
    return ls;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E1E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2D2D2D),
        foregroundColor: Colors.white70,
        titleSpacing: 8,
        title: Row(
          children: [
            const Icon(Icons.article_outlined, size: 18),
            const SizedBox(width: 6),
            const Text('发送端日志', style: TextStyle(fontSize: 14)),
            const SizedBox(width: 12),
            if (!_loading && _error == null)
              Text('${_lines.length} 行',
                  style: const TextStyle(
                      fontSize: 11, color: Colors.white38)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _onlyKey ? '显示全部' : '只看关键',
            icon: Icon(_onlyKey ? Icons.filter_alt : Icons.filter_alt_off,
                size: 18),
            onPressed: () => setState(() => _onlyKey = !_onlyKey),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: _loading ? null : _load,
          ),
          IconButton(
            tooltip: '退出横屏',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      body: Column(
        children: [
          // 关键词过滤条
          Container(
            color: const Color(0xFF252525),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.search, size: 14, color: Colors.white38),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    style: const TextStyle(
                        fontSize: 12, color: Colors.white70),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '过滤关键词（裁剪 / VAD / 错误 ...）',
                      hintStyle:
                          TextStyle(fontSize: 12, color: Colors.white24),
                    ),
                    onChanged: (v) => setState(() => _filter = v),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white54),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 40),
              const SizedBox(height: 10),
              Text('读取日志失败\n$_error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.white54)),
              const SizedBox(height: 14),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final lines = _lines;
    if (lines.isEmpty) {
      return Center(
        child: Text(_filter.isEmpty ? '日志是空的' : '没有匹配「$_filter」的行',
            style: const TextStyle(fontSize: 12, color: Colors.white38)),
      );
    }

    return Scrollbar(
      controller: _scroll,
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        itemCount: lines.length,
        itemBuilder: (_, i) {
          final l = lines[i];
          // 按级别着色
          Color c = const Color(0xFFD4D4D4);
          if (l.contains('ERROR') || l.contains('错误') || l.contains('失败')) {
            c = const Color(0xFFFF6B6B);
          } else if (l.contains('WARNING') || l.contains('警告')) {
            c = const Color(0xFFFFC857);
          } else if (l.contains('裁剪') || l.contains('info') || l.contains('INFO')) {
            c = const Color(0xFF8FE388);
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: SelectableText(
              l,
              style: TextStyle(
                fontSize: 11,
                height: 1.4,
                fontFamily: 'monospace',
                color: c,
              ),
            ),
          );
        },
      ),
    );
  }
}
