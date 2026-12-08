import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

/// 音频播放条：播放/暂停 + 进度条（可拖动）+ 时间显示。
///
/// ## 为什么单独做一个组件
///
/// 之前每个页面各写一套 `AudioPlayer`，结果都只做了"点一下播、再点一下停"，
/// 没有进度显示，也不能拖动，只能从头听到尾。
///
/// 这个组件把播放状态、进度监听、seek 都收在一起，页面上只要给一个 File 就能用。
class AudioBar extends StatefulWidget {
  /// 要播放的文件。
  final File file;

  /// 标题（显示在进度条上方）。
  final String? title;

  /// 播放结束时回调。
  final VoidCallback? onCompleted;

  /// 初始音量（0~1）。
  final double volume;

  const AudioBar({
    super.key,
    required this.file,
    this.title,
    this.onCompleted,
    this.volume = 1.0,
  });

  @override
  State<AudioBar> createState() => _AudioBarState();
}

class _AudioBarState extends State<AudioBar> {
  final AudioPlayer _player = AudioPlayer();

  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _playing = false;
  bool _ready = false;

  /// 拖动时暂存位置（松手才真正 seek，避免拖动中跳动）
  double? _dragValue;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _compSub;
  StreamSubscription<PlayerState>? _stateSub;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void didUpdateWidget(covariant AudioBar old) {
    super.didUpdateWidget(old);
    // 换文件 → 重新准备
    if (old.file.path != widget.file.path) {
      _player.stop();
      setState(() {
        _pos = Duration.zero;
        _dur = Duration.zero;
        _playing = false;
        _ready = false;
        _dragValue = null;
      });
      _setup();
    }
  }

  Future<void> _setup() async {
    try {
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setVolume(widget.volume);
      await _player.setSource(DeviceFileSource(widget.file.path));

      _posSub = _player.onPositionChanged.listen((p) {
        if (!mounted) return;
        if (_dragValue != null) return; // 拖动中不更新
        setState(() => _pos = p);
      });
      _durSub = _player.onDurationChanged.listen((d) {
        if (!mounted) return;
        setState(() => _dur = d);
      });
      _compSub = _player.onPlayerComplete.listen((_) {
        if (!mounted) return;
        setState(() {
          _playing = false;
          _pos = _dur;
        });
        widget.onCompleted?.call();
      });
      _stateSub = _player.onPlayerStateChanged.listen((s) {
        if (!mounted) return;
        setState(() => _playing = s == PlayerState.playing);
      });

      // 读一次总时长（有些机型 onDurationChanged 来得晚）
      final d = await _player.getDuration();
      if (mounted && d != null && d.inMilliseconds > 0) {
        setState(() {
          _dur = d;
          _ready = true;
        });
      } else if (mounted) {
        setState(() => _ready = true);
      }
    } catch (e) {
      debugPrint('[AudioBar] 准备失败: $e');
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _compSub?.cancel();
    _stateSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    try {
      if (_playing) {
        await _player.pause();
      } else {
        // 播完了再点 → 从头来
        if (_dur > Duration.zero && _pos >= _dur) {
          await _player.seek(Duration.zero);
        }
        await _player.resume();
      }
    } catch (e) {
      debugPrint('[AudioBar] 播放操作失败: $e');
    }
  }

  String _fmt(Duration d) {
    final total = d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final maxMs = _dur.inMilliseconds.toDouble();
    final curMs = (_dragValue ?? _pos.inMilliseconds.toDouble())
        .clamp(0.0, maxMs <= 0 ? 1.0 : maxMs);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              widget.title!,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        Row(
          children: [
            // 播放 / 暂停
            IconButton(
              onPressed: _ready ? _togglePlay : null,
              iconSize: 34,
              color: cs.primary,
              icon: Icon(_playing
                  ? Icons.pause_circle_filled
                  : Icons.play_circle_filled),
            ),
            const SizedBox(width: 4),

            // 当前时间
            SizedBox(
              width: 40,
              child: Text(
                _fmt(Duration(milliseconds: curMs.round())),
                style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: Colors.grey),
                textAlign: TextAlign.right,
              ),
            ),

            // ★ 进度条（可拖动）
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 14),
                ),
                child: Slider(
                  value: maxMs <= 0 ? 0 : curMs,
                  min: 0,
                  max: maxMs <= 0 ? 1 : maxMs,
                  // 拖动中只更新本地值，不 seek（避免卡顿）
                  onChanged: maxMs <= 0
                      ? null
                      : (v) => setState(() => _dragValue = v),
                  // 松手才真正跳转
                  onChangeEnd: maxMs <= 0
                      ? null
                      : (v) async {
                          try {
                            await _player
                                .seek(Duration(milliseconds: v.round()));
                            if (mounted) {
                              setState(() => _pos = Duration(
                                  milliseconds: v.round()));
                            }
                          } catch (e) {
                            debugPrint('[AudioBar] seek 失败: $e');
                          } finally {
                            if (mounted) setState(() => _dragValue = null);
                          }
                        },
                ),
              ),
            ),

            // 总时长
            SizedBox(
              width: 40,
              child: Text(
                _fmt(_dur),
                style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: Colors.grey),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
