import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../debug/log_bus.dart';
import 'audio_generator.dart';
import 'script.dart';
import 'tts_synth.dart';

/// 睡眠 Demo 页：数数 + 左右声道。
///
/// 界面设计原则（这不是审美问题，是功能问题）：
///   · **暗**：半夜看亮屏会让褪黑素再掉一截。背景用近黑，文字用低亮度灰白。
///   · **静**：只有一两个按钮。你躺下时不想到处找。
///   · **大字**：不用眯着眼看。
///   · **盲操作**：整块屏幕点一下就能开始/停止，不用精准点按钮。
class SleepPage extends StatefulWidget {
  const SleepPage({super.key});

  @override
  State<SleepPage> createState() => _SleepPageState();
}

/// 页面状态机。用枚举而不是一堆 bool，避免出现"两个按钮都亮着"这种鬼状态。
enum Phase {
  idle, // 还没生成
  generating, // 正在合成 + 拼接
  playing, // 正在播
  error,
}

class _SleepPageState extends State<SleepPage> {
  final AudioPlayer _player = AudioPlayer();
  final AudioGenerator _gen = AudioGenerator();

  Phase _phase = Phase.idle;
  double _progress = 0;
  String _stage = '';
  String? _errorMsg;
  String? _audioPath;
  Duration _audioDuration = Duration.zero;
  Duration _position = Duration.zero;

  // ── 参数 ──
  int _linesPerSide = 2; // 2 = 左"一二" 右"三四"
  int _gapSeconds = 4;
  int _minutes = 3; // Demo 短一点，方便反复试
  int _stylePreset = 1; // 0软 1中 2硬
  bool _withReminder = true;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<void>? _completeSub;

  static const List<int> _gapOptions = <int>[2, 3, 4, 5, 6];
  static const List<int> _minuteOptions = <int>[1, 3, 5, 10, 30];
  static const List<String> _styleNames = <String>['轻', '中', '重'];

  static const List<String> _reminders = <String>[
    '你还在吗',
    '请不要走神',
    '请你认真听一下',
    '跟着数字走',
    '你乖',
    '不要想别的事情',
  ];

  @override
  void initState() {
    super.initState();
    _player.setReleaseMode(ReleaseMode.stop);
    _posSub = _player.onPositionChanged.listen((Duration p) {
      if (mounted) setState(() => _position = p);
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      L.i('PLAY', '播放结束');
      if (mounted) {
        setState(() {
          _phase = Phase.idle;
          _position = Duration.zero;
        });
      }
    });
    _loadPrefs();
  }

  // ── 参数持久化 ──
  //
  // 为什么要存：这几项是"调一次、用很久"的个人偏好。
  // 如果每次打开 App 都回到默认值，你每天躺下都要重新点一遍，
  // 半夜摸黑点错一次就想砸手机。存下来之后，打开就是上次的设定。
  static const String _kLines = 'sleep_lines_per_side';
  static const String _kGap = 'sleep_gap_seconds';
  static const String _kMinutes = 'sleep_minutes';
  static const String _kStyle = 'sleep_style_preset';
  static const String _kReminder = 'sleep_with_reminder';

  Future<void> _loadPrefs() async {
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _linesPerSide = p.getInt(_kLines) ?? _linesPerSide;
        _gapSeconds = p.getInt(_kGap) ?? _gapSeconds;
        _minutes = p.getInt(_kMinutes) ?? _minutes;
        _stylePreset = p.getInt(_kStyle) ?? _stylePreset;
        _withReminder = p.getBool(_kReminder) ?? _withReminder;
      });
      L.d('PLAY', '读取偏好：每侧$_linesPerSide句 停$_gapSeconds秒 '
          '$_minutes分 强度$_stylePreset 提醒$_withReminder');
    } catch (e) {
      // 读不到就用默认值，不影响能听
      // 注意：L.w 只接受 (tag, msg) 两个参数，要带异常就用 L.e 或者拼进字符串
      L.w('PLAY', '读取偏好失败，用默认值：$e');
    }
  }

  Future<void> _savePrefs() async {
    try {
      final SharedPreferences p = await SharedPreferences.getInstance();
      await p.setInt(_kLines, _linesPerSide);
      await p.setInt(_kGap, _gapSeconds);
      await p.setInt(_kMinutes, _minutes);
      await p.setInt(_kStyle, _stylePreset);
      await p.setBool(_kReminder, _withReminder);
    } catch (e) {
      L.w('PLAY', '保存偏好失败：$e');
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _completeSub?.cancel();
    _player.dispose();
    _gen.cancel();
    super.dispose();
  }

  ChannelStyle get _currentStyle => switch (_stylePreset) {
        0 => ChannelStyle.soft,
        2 => ChannelStyle.hard,
        _ => ChannelStyle.medium,
      };

  Future<void> _start() async {
    if (_phase == Phase.generating) {
      _gen.cancel();
      return;
    }

    setState(() {
      _phase = Phase.generating;
      _progress = 0;
      _stage = '准备…';
      _errorMsg = null;
    });

    // 稿子：这一步是纯文本运算，瞬间完成。
    // "每天换口味"以后就改这里 —— 把 cfg 的 unit 换成"羊/星星/水滴"。
    final ScriptConfig cfg = ScriptConfig(
      gap: Duration(seconds: _gapSeconds),
      linesPerSide: _linesPerSide,
      totalDuration: Duration(minutes: _minutes),
      reminderEveryN: _withReminder ? 6 : 0,
      reminders: _reminders,
    );
    final List<ScriptLine> lines = buildScript(cfg);
    L.i('PLAY', '稿子 ${lines.length} 句，'
        '每侧 $_linesPerSide 句换边，停顿 $_gapSeconds 秒');

    _gen.onProgress = (double p, String s) {
      if (mounted) {
        setState(() {
          _progress = p;
          _stage = s;
        });
      }
    };

    try {
      // 文件名带上时间戳。
      //
      // 不能只用 'demo_${_minutes}m.wav'：改了停顿/强度/每侧句数之后
      // 文件名不变，播放器（和系统媒体库）可能还拿着上一次的缓存，
      // 听起来就是"我明明改了啊怎么没变"。
      // 每次生成一个新文件最省心，旧的由 work 目录清理兜住。
      final String stamp =
          DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      final GenerateResult r = await _gen.generate(
        lines,
        style: _currentStyle,
        fileName: 'sleep_${_minutes}m_$stamp.wav',
      );
      if (!mounted) return;

      setState(() {
        _audioPath = r.path;
        _audioDuration = r.duration;
        _phase = Phase.playing;
        _position = Duration.zero;
      });

      // 关键：不用 setSource+resume，直接用 play(DeviceFileSource)。
      // 这样一次性走完"加载→播放"，减少锁屏瞬间被打断的概率。
      await _player.play(DeviceFileSource(_audioPath!));
      L.i('PLAY', '开始播放 $_audioPath 时长 $_audioDuration');
    } on GenerateCancelled {
      if (mounted) setState(() => _phase = Phase.idle);
    } on TtsUnsupportedException catch (e) {
      if (mounted) {
        setState(() {
          _phase = Phase.error;
          _errorMsg = e.message;
        });
      }
    } catch (e, st) {
      L.e('PLAY', '生成失败', e, st);
      if (mounted) {
        setState(() {
          _phase = Phase.error;
          _errorMsg = '$e';
        });
      }
    }
  }

  Future<void> _stop() async {
    await _player.stop();
    if (mounted) {
      setState(() {
        _phase = Phase.idle;
        _position = Duration.zero;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 近黑背景。不用纯黑是为了让 OLED 上也不出现"死黑斑"，
    // 同时避免和刘海区域完全融合导致边缘看不出来。
    const Color bg = Color(0xFF08090C);
    const Color dim = Color(0xFF5A6070);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: GestureDetector(
          // 盲操作：整屏点一下就开始/停止
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_phase == Phase.playing) {
              _stop();
            } else if (_phase == Phase.idle || _phase == Phase.error) {
              _start();
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const SizedBox(height: 8),
                Text(
                  '数数',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.88),
                    fontSize: 26,
                    fontWeight: FontWeight.w400,
                    letterSpacing: 4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '戴耳机 · 左右交替',
                  style: TextStyle(color: dim, fontSize: 13, letterSpacing: 1),
                ),
                const Spacer(),
                _center(),
                const Spacer(),
                if (_phase == Phase.idle || _phase == Phase.error) _settings(),
                SizedBox(height: 12),
                Text(
                  _phase == Phase.playing
                      ? '轻点屏幕停止'
                      : (_phase == Phase.generating ? '生成中，轻点取消' : '轻点屏幕开始'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: dim.withOpacity(0.7),
                    fontSize: 12,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _center() {
    const Color accent = Color(0xFF7C8CA8);
    const Color dim = Color(0xFF5A6070);

    switch (_phase) {
      case Phase.generating:
        return Column(
          children: <Widget>[
            SizedBox(
              width: 56,
              height: 56,
              child: CircularProgressIndicator(
                value: _progress == 0 ? null : _progress,
                strokeWidth: 2,
                backgroundColor: Colors.white.withOpacity(0.06),
                valueColor: const AlwaysStoppedAnimation<Color>(accent),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              _stage,
              textAlign: TextAlign.center,
              style: const TextStyle(color: dim, fontSize: 13),
            ),
          ],
        );

      case Phase.error:
        return Column(
          children: <Widget>[
            Icon(Icons.error_outline,
                color: const Color(0xFFB07A5A), size: 34),
            const SizedBox(height: 18),
            Text(
              _errorMsg ?? '出错了',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFB0A090),
                fontSize: 13,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '轻点屏幕重试',
              style: TextStyle(
                color: dim.withOpacity(0.8),
                fontSize: 12,
              ),
            ),
          ],
        );

      case Phase.playing:
        return Column(
          children: <Widget>[
            Text(
              _fmt(_position),
              style: const TextStyle(
                color: Color(0xFFD8DEE8),
                fontSize: 52,
                fontWeight: FontWeight.w200,
                letterSpacing: 2,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '共 ${_fmt(_audioDuration)}',
              style: const TextStyle(color: dim, fontSize: 12),
            ),
          ],
        );

      case Phase.idle:
        return Column(
          children: <Widget>[
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: accent.withOpacity(0.35),
                  width: 1,
                ),
              ),
              child: const Icon(Icons.play_arrow_rounded,
                  color: Color(0xFF9AA8BE), size: 44),
            ),
            const SizedBox(height: 18),
            Text(
              '$_minutes 分钟',
              style: const TextStyle(
                color: Color(0xFF8A94A6),
                fontSize: 15,
                letterSpacing: 3,
              ),
            ),
          ],
        );
    }
    // 兜底：四个 Phase 分支都 return 了，理论上到不了这里。
    // 但 switch 语句的所有 case 都 return 时，Dart 分析器在部分版本上
    // 仍会认为"函数可能正常走完"并报错，加一行空的保险最省事。
    return const SizedBox.shrink();
  }

  Widget _settings() {
    const Color dim = Color(0xFF5A6070);
    return Column(
      children: <Widget>[
        _row<int>(
          label: '每侧连报',
          value: _linesPerSide,
          options: const <int>[1, 2, 3],
          display: (int v) => '$v 句',
          onPick: (int v) {
            setState(() => _linesPerSide = v);
            _savePrefs();
          },
        ),
        const SizedBox(height: 10),
        _row<int>(
          label: '句后停顿',
          value: _gapSeconds,
          options: _gapOptions,
          display: (int v) => '$v 秒',
          onPick: (int v) {
            setState(() => _gapSeconds = v);
            _savePrefs();
          },
        ),
        const SizedBox(height: 10),
        _row<int>(
          label: '时长',
          value: _minutes,
          options: _minuteOptions,
          display: (int v) => '$v 分',
          onPick: (int v) {
            setState(() => _minutes = v);
            _savePrefs();
          },
        ),
        const SizedBox(height: 10),
        _row<int>(
          label: '左右强度',
          value: _stylePreset,
          options: const <int>[0, 1, 2],
          display: (int v) => _styleNames[v],
          onPick: (int v) {
            setState(() => _stylePreset = v);
            _savePrefs();
          },
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Text('走神提醒',
                style: TextStyle(color: dim, fontSize: 12, letterSpacing: 1)),
            const Spacer(),
            Switch(
              value: _withReminder,
              onChanged: (bool v) {
                setState(() => _withReminder = v);
                _savePrefs();
              },
              // 用 activeColor / inactiveThumbColor：这三个参数从 Flutter 2.x
              // 就存在，比 3.31 才有的 activeThumbColor 稳妥得多。
              activeColor: const Color(0xFF7C8CA8),
              inactiveThumbColor: const Color(0xFF3A3F4A),
              inactiveTrackColor: const Color(0xFF1A1D24),
            ),
          ],
        ),
      ],
    );
  }

  Widget _row<T>({
    required String label,
    required T value,
    required List<T> options,
    required String Function(T) display,
    required void Function(T) onPick,
  }) {
    const Color dim = Color(0xFF5A6070);
    const Color accent = Color(0xFF9AA8BE);
    return Row(
      children: <Widget>[
        SizedBox(
          width: 68,
          child: Text(label,
              style: TextStyle(color: dim, fontSize: 12, letterSpacing: 0.5)),
        ),
        Expanded(
          child: Wrap(
            spacing: 6,
            alignment: WrapAlignment.end,
            children: options.map((T o) {
              final bool on = o == value;
              return GestureDetector(
                onTap: () => onPick(o),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: on
                        ? const Color(0xFF1E2530)
                        : Colors.white.withOpacity(0.03),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: on
                          ? accent.withOpacity(0.5)
                          : Colors.white.withOpacity(0.06),
                      width: 0.5,
                    ),
                  ),
                  child: Text(
                    display(o),
                    style: TextStyle(
                      color: on ? accent : dim,
                      fontSize: 12,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  static String _fmt(Duration d) {
    final String m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final String s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
