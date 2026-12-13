import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../debug/log_bus.dart';
import 'audio_generator.dart';
import 'script.dart';
import 'sleep_widgets.dart';
import 'tts_synth.dart';

/// 三个配置页共用的"生成 + 播放"控制器。
///
/// 为什么抽出来
/// -----------
/// 数数 / 身体 / 随机数字三个页面，差别只在**怎么产出稿子**，
/// 而"生成音频 → 播放 → 停止 → 出错提示"这一整套流程完全一样。
/// 三个页面各写一遍会有三份 bug。所以统一放在这里，
/// 子类只需要实现 [SleepModePageState.buildScript] 一件事。
///
/// 注意两点（都是踩过的坑）：
///   1. title / modeKey 用**构造参数**传，不写成 abstract getter。
///      StatefulWidget 的子类必须能 const 构造，abstract getter 会让
///      子类没法只传 super.key 就完事。
///   2. 泛型 T 必须约束成 SleepModePage，否则 State<T> 里拿不到 title。
abstract class SleepModePage extends StatefulWidget {
  const SleepModePage({
    super.key,
    required this.title,
    required this.modeKey,
  });

  /// 页面标题（AppBar）。
  final String title;

  /// 这个模式的名字，用于日志和生成的文件名。
  final String modeKey;
}

abstract class SleepModePageState<T extends SleepModePage>
    extends State<T> {
  // ── 播放器 ──
  final AudioPlayer player = AudioPlayer();
  final AudioGenerator gen = AudioGenerator();

  // ── 状态 ──
  bool generating = false;
  bool playing = false;
  double progress = 0;
  String stage = '';
  String? errorMsg;
  Duration audioDuration = Duration.zero;
  Duration position = Duration.zero;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<void>? _completeSub;

  // ── 子类必须实现 ──

  /// 产出这个模式的稿子。
  ScriptResult buildScript();

  /// 当前选定的左右强度等声道参数。
  ChannelStyle get channelStyle;

  /// 提醒语池子。
  List<String> get reminders => const <String>[
        '你还在吗',
        '请不要走神',
        '请你认真听一下',
        '跟着数字走',
        '你乖',
        '不要想别的事情',
        '别想了，跟着数',
        '回到刚才的数上',
      ];

  @override
  void initState() {
    super.initState();
    player.setReleaseMode(ReleaseMode.stop);
    _posSub = player.onPositionChanged.listen((Duration p) {
      if (mounted) setState(() => position = p);
    });
    _completeSub = player.onPlayerComplete.listen((_) {
      L.i('PLAY', '播放结束');
      if (mounted) {
        setState(() {
          playing = false;
          position = Duration.zero;
        });
      }
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _completeSub?.cancel();
    player.dispose();
    gen.cancel();
    super.dispose();
  }

  // ── 生成 + 播放 ──

  Future<void> startGenerate() async {
    if (generating) {
      gen.cancel();
      return;
    }
    if (playing) {
      await stopPlay();
    }

    setState(() {
      generating = true;
      progress = 0;
      stage = '准备稿子…';
      errorMsg = null;
      position = Duration.zero;
    });

    // 稿子是纯文本运算，瞬间完成
    final ScriptResult script = buildScript();
    L.i('MODE', '[${widget.modeKey}] 稿子 ${script.lines.length} 句 '
        '参数 ${script.params}');

    if (script.lines.isEmpty) {
      setState(() {
        generating = false;
        errorMsg = '稿子是空的，检查一下配置';
      });
      return;
    }

    gen.onProgress = (double p, String s) {
      if (mounted) {
        setState(() {
          progress = p;
          stage = s;
        });
      }
    };

    try {
      final String stamp =
          DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      final GenerateResult r = await gen.generate(
        script.lines,
        style: channelStyle,
        fileName: '${widget.modeKey}_$stamp.wav',
      );
      if (!mounted) return;

      setState(() {
        audioDuration = r.duration;
        generating = false;
        playing = true;
      });

      await player.play(DeviceFileSource(r.path));
      L.i('PLAY', '开始播放 ${r.path}');
    } on GenerateCancelled {
      if (mounted) setState(() => generating = false);
    } on TtsUnsupportedException catch (e) {
      if (mounted) {
        setState(() {
          generating = false;
          errorMsg = e.message;
        });
      }
    } catch (e, st) {
      L.e('PLAY', '生成失败', e, st);
      if (mounted) {
        setState(() {
          generating = false;
          errorMsg = '$e';
        });
      }
    }
  }

  Future<void> stopPlay() async {
    await player.stop();
    if (mounted) {
      setState(() {
        playing = false;
        position = Duration.zero;
      });
    }
  }

  // ── 共用 UI 片段 ──

  /// 底部的生成 / 停止按钮。
  Widget buildActionArea() {
    if (playing) {
      return Column(
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                _fmt(position),
                style: const TextStyle(
                  color: SleepTheme.text,
                  fontSize: 34,
                  fontWeight: FontWeight.w200,
                  letterSpacing: 2,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '/ ${_fmt(audioDuration)}',
                style: const TextStyle(color: SleepTheme.dim, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton(
              onPressed: stopPlay,
              style: ElevatedButton.styleFrom(
                backgroundColor: SleepTheme.selected,
                foregroundColor: SleepTheme.accentBright,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: const BorderSide(
                    color: SleepTheme.accent,
                    width: 1.1,
                  ),
                ),
              ),
              child: const Text(
                '停 止',
                style: TextStyle(
                  fontSize: 15,
                  letterSpacing: 3,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: <Widget>[
        if (errorMsg != null) ...<Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF3A2A20),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: const Color(0xFFC08A68),
                width: 0.8,
              ),
            ),
            child: Text(
              errorMsg!,
              style: const TextStyle(
                color: Color(0xFFE0C8B4),
                fontSize: 12,
                height: 1.6,
              ),
            ),
          ),
        ],
        GenerateButton(
          onPressed: startGenerate,
          busy: generating,
          label: generating ? '取消' : '生 成 并 播 放',
          progress: progress,
          stage: stage,
        ),
      ],
    );
  }

  /// 页面骨架：深色背景 + 标题 + 可滚动配置 + 底部操作区。
  Widget buildScaffold({
    required List<Widget> settingCards,
    String? subtitle,
  }) {
    return Scaffold(
      backgroundColor: SleepTheme.bg,
      appBar: AppBar(
        backgroundColor: SleepTheme.bg,
        elevation: 0,
        titleSpacing: 20,
        iconTheme: const IconThemeData(color: SleepTheme.accentBright),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.title,
              style: const TextStyle(
                color: SleepTheme.text,
                fontSize: 18,
                fontWeight: FontWeight.w400,
                letterSpacing: 3,
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle,
                style: const TextStyle(
                  color: SleepTheme.dim,
                  fontSize: 11,
                  letterSpacing: 1,
                ),
              ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: <Widget>[
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
                children: <Widget>[
                  ...settingCards,
                ],
              ),
            ),
            // 操作区固定在底部，不用滚到底才找得到按钮
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
              decoration: const BoxDecoration(
                // 底部操作区用比背景更深的一层，和滚动区分开，
                // 让人一眼看出"这块不跟着滚"。
                color: SleepTheme.bgDeep,
                border: Border(
                  top: BorderSide(
                    // 这里用 cardBorder 而不是 chipBorder：
                    // chipBorder 现在是给"选项按钮"用的，很亮（5E6878），
                    // 拿来画分隔线会抢眼睛。
                    color: SleepTheme.cardBorder,
                    width: 1.0,
                  ),
                ),
              ),
              child: buildActionArea(),
            ),
          ],
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final String m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final String s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
