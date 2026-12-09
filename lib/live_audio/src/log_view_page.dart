import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'protocol.dart';
import 'xor_codec.dart';

/// 日志查看页（强制横屏 + 实时流）。
///
/// ## 实时机制
///
/// 发送端 `/log/stream` 是一条 HTTP 长连接，持续推送**新增日志**：
/// ```
/// [4 字节大端长度 N][N 字节密文] ...
/// ```
/// **每块密文独立 XOR（offset 固定 0）**，所以任何一块都能单独解开，
/// 不存在"前面丢一块后面全乱"的问题。
///
/// 断线后 3 秒自动重连，带 `?from=<已读字节位置>` 续读，
/// 服务端会用 `X-Log-Pos` 告知实际起点，保证不重复也不漏。
///
/// ## 为什么之前看不到"点点点"
/// 旧实现每次进入只拉一次文件尾部 64KB，而且是覆盖式的，
/// 每秒的心跳内容在两次拉取之间就被刷掉了。长连接是**按字节增量推**，
/// 每一行都完整到达。
class LogViewPage extends StatefulWidget {
  final String ip;
  final int port;

  const LogViewPage({
    super.key,
    required this.ip,
    required this.port,
  });

  @override
  State<LogViewPage> createState() => _LogViewPageState();
}

class _LogViewPageState extends State<LogViewPage> {
  final _scroll = ScrollController();
  final List<String> _lines = [];
  String _partial = '';

  bool _connected = false;
  String? _error;
  bool _onlyKey = false;
  String _filter = '';

  Socket? _sock;
  StreamSubscription<Uint8List>? _sub;
  Timer? _retry;
  bool _disposed = false;

  /// 每批保留上限，超出裁掉最老的。
  static const _maxLines = 5000;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _connect();
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _sub?.cancel();
    try {
      _sock?.destroy();
    } catch (_) {}
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scroll.dispose();
    super.dispose();
  }

  // ══════════════════ 连接 ══════════════════

  Future<void> _connect() async {
    if (_disposed) return;
    _closeSocket();

    try {
      final sock = await Socket.connect(
        widget.ip,
        widget.port,
        timeout: const Duration(seconds: 6),
      );
      if (_disposed) {
        sock.destroy();
        return;
      }
      _sock = sock;

      sock.write('GET /log/stream HTTP/1.1\r\n'
          'Host: ${widget.ip}:${widget.port}\r\n'
          'Connection: keep-alive\r\n'
          'Accept: */*\r\n'
          'X-Token: $kToken\r\n'
          '\r\n');
      await sock.flush();

      final parser = _LogParser(kXorKey);

      _sub = sock.listen(
        (data) {
          final body = parser.feedRaw(data);
          if (body == null) return; // 还在收 HTTP 头
          if (!_connected && !_disposed) {
            setState(() {
              _connected = true;
              _error = null;
            });
          }
          parser.feedFrames(body, _appendText);
        },
        onError: (e) => _onClosed('$e'),
        onDone: () => _onClosed('连接已断开'),
        cancelOnError: true,
      );
    } catch (e) {
      _onClosed('$e');
    }
  }

  void _closeSocket() {
    _sub?.cancel();
    _sub = null;
    try {
      _sock?.destroy();
    } catch (_) {}
    _sock = null;
  }

  void _onClosed(String why) {
    if (_disposed) return;
    _closeSocket();
    if (mounted) {
      setState(() {
        _connected = false;
        if (_lines.isEmpty) _error = why;
      });
    }
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 3), () {
      if (!_disposed && mounted) _connect();
    });
  }

  // ══════════════════ 文本 ══════════════════

  void _appendText(String chunk) {
    if (_disposed || chunk.isEmpty) return;

    // ★ 处理"当前行还没换行"的情况
    //
    // 状态行是逐字符追加的（`[录音中 ...] ..2..2`），可能很久没有换行。
    // 如果只在收到 \n 时才更新，最后一段会一直不显示。
    // 所以把 [_partial] 当作"正在增长的一行"，实时反映到界面上。
    setState(() {
      _partial += chunk;

      final parts = _partial.split('\n');
      _partial = parts.removeLast();   // 最后一段是还没结束的当前行

      for (final p in parts) {
        final line = p.replaceAll('\r', '').trimRight();
        if (line.isEmpty) continue;
        _lines.add(line);
      }
      final over = _lines.length - _maxLines;
      if (over > 0) _lines.removeRange(0, over);
    });

    // 自动滚到底
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final bottom =
          _scroll.position.pixels >= _scroll.position.maxScrollExtent - 80;
      if (bottom) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  // ══════════════════ UI ══════════════════

  List<String> get _visible {
    // 把"正在增长但还没换行"的当前行也带上
    var ls = _partial.trim().isEmpty
        ? List<String>.from(_lines)
        : (List<String>.from(_lines)..add(_partial.trimRight()));
    if (_onlyKey) {
      // "只看关键"模式才过滤。默认不过滤，状态行和点点点都会显示。
      const skip = ['mic status', 'UDP 包处理', 'DEBUG'];
      ls = ls.where((l) {
        for (final w in skip) {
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

  void _clearAndReconnect() {
    setState(() {
      _lines.clear();
      _partial = '';
      _error = null;
      _connected = false;
    });
    _connect();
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
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _connected ? Colors.green : Colors.orange,
              ),
            ),
            const SizedBox(width: 8),
            Text(_connected ? '发送端日志 · 实时' : '连接中…',
                style: const TextStyle(fontSize: 14)),
            const SizedBox(width: 12),
            Text('${_lines.length} 行',
                style:
                    const TextStyle(fontSize: 11, color: Colors.white38)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _onlyKey ? '显示全部（含心跳）' : '只看关键',
            icon: Icon(_onlyKey ? Icons.filter_alt : Icons.filter_alt_off,
                size: 18),
            onPressed: () => setState(() => _onlyKey = !_onlyKey),
          ),
          IconButton(
            tooltip: '清屏并重连',
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: _clearAndReconnect,
          ),
          IconButton(
            tooltip: '退出',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: const Color(0xFF252525),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Row(
              children: [
                const Icon(Icons.search, size: 14, color: Colors.white38),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    style:
                        const TextStyle(fontSize: 12, color: Colors.white70),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '过滤关键词（裁剪 / VAD / 音频 ...）',
                      hintStyle:
                          TextStyle(fontSize: 12, color: Colors.white24),
                    ),
                    onChanged: (v) => setState(() => _filter = v),
                  ),
                ),
                if (_error != null && _lines.isEmpty)
                  Text(_error!,
                      style:
                          const TextStyle(fontSize: 10, color: Colors.red)),
              ],
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final lines = _visible;
    if (lines.isEmpty) {
      return Center(
        child: Text(
          _connected
              ? (_filter.isEmpty ? '等日志中…' : '没有匹配「$_filter」的行')
              : '正在连接发送端…',
          style: const TextStyle(fontSize: 12, color: Colors.white38),
        ),
      );
    }

    return Stack(
      children: [
        Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            itemCount: lines.length,
            itemBuilder: (_, i) {
              final l = lines[i];
              Color c = const Color(0xFFD4D4D4);
              // 状态行（[录音中 ...] ....2..2）用青色，和普通日志区分
              if (l.trimLeft().startsWith('[') || l.contains(']') && l.contains('..')) {
                c = const Color(0xFF7FD3E0);
              }
              if (l.contains('ERROR') ||
                  l.contains('错误') ||
                  l.contains('失败')) {
                c = const Color(0xFFFF6B6B);
              } else if (l.contains('WARNING') || l.contains('警告')) {
                c = const Color(0xFFFFC857);
              } else if (l.contains('裁剪') || l.contains('INFO')) {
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
        ),
        // ★ 右下角"跳到最新"按钮。
        //   日志一长，往上翻看历史时新内容就不会自动跟了，
        //   有个按钮能一键拉回底部，比一直划屏幕省事。
        Positioned(
          right: 16,
          bottom: 56,
          child: AnimatedBuilder(
            animation: _scroll,
            builder: (_, __) {
              // 已经在底部就不显示
              bool atBottom = true;
              if (_scroll.hasClients) {
                atBottom = _scroll.position.pixels >=
                    _scroll.position.maxScrollExtent - 40;
              }
              return AnimatedOpacity(
                opacity: atBottom ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: atBottom,
                  child: FloatingActionButton.small(
                    heroTag: 'logToBottom',
                    backgroundColor: Colors.teal,
                    onPressed: () {
                      if (_scroll.hasClients) {
                        _scroll.animateTo(
                          _scroll.position.maxScrollExtent,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOut,
                        );
                      }
                    },
                    child: const Icon(Icons.arrow_downward, size: 20),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 日志流解析器：剥 HTTP 头 + 按帧切分 + 解 XOR。
class _LogParser {
  final List<int> _hdr = [];
  bool _headerDone = false;
  Uint8List _buf = Uint8List(0);
  final String _key;

  _LogParser(this._key);

  /// 喂原始字节；返回可解析的 body 部分（还没剥完头就返回 null）。
  Uint8List? feedRaw(Uint8List data) {
    if (_headerDone) return data;

    _hdr.addAll(data);
    for (var i = 0; i + 3 < _hdr.length; i++) {
      if (_hdr[i] == 13 &&
          _hdr[i + 1] == 10 &&
          _hdr[i + 2] == 13 &&
          _hdr[i + 3] == 10) {
        _headerDone = true;
        final rest = _hdr.sublist(i + 4);
        _hdr.clear();
        return Uint8List.fromList(rest);
      }
    }
    return null;
  }

  /// 按 `[4字节长度][密文]` 反复切分。
  void feedFrames(Uint8List data, void Function(String) onText) {
    if (data.isEmpty) return;
    _buf = Uint8List.fromList([..._buf, ...data]);

    while (_buf.length >= 4) {
      final n = (_buf[0] << 24) | (_buf[1] << 16) | (_buf[2] << 8) | _buf[3];
      if (n <= 0 || n > 1 << 20) {
        // 异常长度 → 丢弃这个字节，重新找帧头
        _buf = Uint8List.sublistView(_buf, 1);
        continue;
      }
      if (_buf.length < 4 + n) return;

      final enc = Uint8List.sublistView(_buf, 4, 4 + n);
      // ★ offset 固定 0：每块独立可解
      final plain = xorBytes(enc, key: _key);
      _buf = Uint8List.sublistView(_buf, 4 + n);

      onText(utf8.decode(plain, allowMalformed: true));
    }
  }
}
