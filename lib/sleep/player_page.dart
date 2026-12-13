import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../debug/log_bus.dart';
import 'audio_library.dart';
import 'sleep_player.dart';
import 'sleep_widgets.dart';

/// 播放界面。
///
/// 用户要求："生成之后直接就跳转到播放界面，播放界面就是一个滚动条
/// 可以拖进度快慢，然后播放暂停，然后定时，单曲循环、列表循环。
/// 播放器该有的功能都有。"
///
/// 所以这里的布局按主流播放器的习惯来：
///   上：曲目信息（哪一版、什么参数、什么时候生成的）
///   中：进度条 + 时间
///   下：上一首 / 播放暂停 / 下一首
///   再下：循环模式 + 定时
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  /// 路由名。给 pushReplacement 用，避免栈里叠多个播放页。
  static const String routeName = '/sleep/player';

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final SleepPlayer _p = SleepPlayer.instance;

  /// 拖动进度条时的临时位置。拖动过程中不要被播放进度覆盖，
  /// 否则手指还没松开，滑块就被拽回去了。
  double? _dragging;

  @override
  void initState() {
    super.initState();
    _p.addListener(_onChanged);

    // 用户要求："默认把定时任务打开 60 分钟，默认打开。"
    //
    // 放在播放页首次进入时设，而不是 app 启动就设：
    //   · 启动就设定时，用户只是进来看看配置，倒计时也在跑，没意义
    //   · 进了播放页才说明真要听了，这时候开定时才合理
    // 如果已经有定时在跑（比如用户手动设过 30 分钟），不覆盖。
    if (_p.sleepTotal == null) {
      // 等第一帧之后再设，避免 initState 里 notifyListeners 触发重建警告
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _p.sleepTotal == null) {
          _p.setSleepTimer(SleepPlayer.defaultSleepTimer);
        }
      });
    }
  }

  @override
  void dispose() {
    _p.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final AudioTrack? t = _p.current;

    return Scaffold(
      backgroundColor: SleepTheme.bg,
      appBar: AppBar(
        backgroundColor: SleepTheme.bg,
        elevation: 0,
        iconTheme: const IconThemeData(color: SleepTheme.accentBright),
        title: const Text(
          '正在播放',
          style: TextStyle(
            color: SleepTheme.text,
            fontSize: 16,
            letterSpacing: 3,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
      body: SafeArea(
        child: t == null
            ? const Center(
                child: Text(
                  '播放列表是空的\n去生成一段音频吧',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: SleepTheme.textDim,
                    fontSize: 13,
                    height: 2,
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Column(
                  children: <Widget>[
                    const Spacer(flex: 2),
                    _cover(t),
                    const Spacer(flex: 2),
                    _progressArea(),
                    const SizedBox(height: 22),
                    _controls(),
                    const SizedBox(height: 22),
                    _volumeBar(),
                    const SizedBox(height: 18),
                    _bottomBar(),
                    const Spacer(flex: 2),
                    // 播放列表入口放在最底部，做成整条宽按钮。
                    // 原来缩在右上角一个小图标，用户说"太小了、找不到"。
                    _openQueueBar(),
                  ],
                ),
              ),
      ),
    );
  }

  // ── 音量条 ──

  /// 音量条。
  ///
  /// 这条不只是调音量，它同时是"渐变基准"的重置入口：
  /// 用户拖动它，音量渐变就从新位置重新计时、重新往 30% 降。
  /// （用户原话："假设中途改变了音量，你就重新再算一遍。"）
  Widget _volumeBar() {
    final bool hasTimer = _p.sleepTotal != null;
    final int shownPct = (_p.volume * 100).round();

    return Row(
      children: <Widget>[
        Icon(
          shownPct == 0
              ? Icons.volume_off_rounded
              : (shownPct < 40
                  ? Icons.volume_down_rounded
                  : Icons.volume_up_rounded),
          size: 19,
          color: SleepTheme.dim,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              activeTrackColor: SleepTheme.accent,
              inactiveTrackColor: SleepTheme.chipIdle,
              thumbColor: SleepTheme.accentBright,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
              overlayColor: SleepTheme.accent.withOpacity(0.12),
            ),
            child: Slider(
              value: _p.volume.clamp(0.0, 1.0),
              // 拖动时实时改，这样能听到变化
              onChanged: (double v) => _p.setVolume(v),
            ),
          ),
        ),
        SizedBox(
          width: 74,
          child: Text(
            // 有定时在跑时，直接显示"现在 → 最终会降到多少"。
            //
            // 只标个 ↓ 说得不清楚，用户会以为"是不是一直在掉"。
            // 写成 "50→35%" 一眼就知道：现在是 50，会降到 35，降幅 30%。
            hasTimer
                ? '$shownPct→${(_p.volumeEndTarget * 100).round()}%'
                : '$shownPct%',
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: SleepTheme.textDim,
              fontSize: 11,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  // ── 封面 / 曲目信息 ──

  Widget _cover(AudioTrack t) {
    return Column(
      children: <Widget>[
        // 用一块渐变方块代替专辑封面。
        // 不放图：这是工具，不是音乐 App，放张抽象图只是干扰。
        Container(
          width: 150,
          height: 150,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF2C3A4E), Color(0xFF1A1F27)],
            ),
            border: Border.all(color: SleepTheme.chipBorder, width: 1),
          ),
          child: Center(
            child: Icon(
              _iconFor(t.modeKey),
              size: 52,
              color: SleepTheme.accent.withOpacity(0.55),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Text(
          t.modeName,
          style: const TextStyle(
            color: SleepTheme.text,
            fontSize: 20,
            letterSpacing: 4,
            fontWeight: FontWeight.w400,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          t.summary,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: SleepTheme.dim,
            fontSize: 12,
            height: 1.6,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${t.createdText} · ${t.durationText}',
          style: const TextStyle(color: SleepTheme.textDim, fontSize: 11),
        ),
      ],
    );
  }

  static IconData _iconFor(String modeKey) => switch (modeKey) {
        'count' => Icons.filter_list_rounded,
        'body' => Icons.self_improvement_rounded,
        'random' => Icons.casino_outlined,
        'breath' => Icons.air_rounded,
        _ => Icons.graphic_eq_rounded,
      };

  // ── 进度条 ──

  Widget _progressArea() {
    final Duration total = _p.duration;
    final double shown = _dragging ?? _p.progress;
    final Duration pos = _dragging == null
        ? _p.position
        : Duration(milliseconds: (total.inMilliseconds * shown).round());

    return Column(
      children: <Widget>[
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: SleepTheme.accent,
            inactiveTrackColor: SleepTheme.chipIdle,
            thumbColor: SleepTheme.accentBright,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
            overlayColor: SleepTheme.accent.withOpacity(0.12),
          ),
          child: Slider(
            value: shown.clamp(0.0, 1.0),
            onChangeStart: (double v) {
              setState(() => _dragging = v);
            },
            onChanged: (double v) {
              // 拖动中只更新 UI，不 seek —— seek 太频繁会卡
              setState(() => _dragging = v);
            },
            onChangeEnd: (double v) async {
              final Duration target = Duration(
                milliseconds: (total.inMilliseconds * v).round(),
              );
              await _p.seek(target);
              if (mounted) setState(() => _dragging = null);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                _fmt(pos),
                style: const TextStyle(
                  color: SleepTheme.dim,
                  fontSize: 12,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
              Text(
                _fmt(total),
                style: const TextStyle(
                  color: SleepTheme.textDim,
                  fontSize: 12,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── 上一首 / 播放 / 下一首 ──

  Widget _controls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _roundButton(
          icon: Icons.skip_previous_rounded,
          size: 34,
          enabled: _p.hasPrevious,
          onTap: _p.previous,
        ),
        const SizedBox(width: 34),
        // 主按钮：大一圈，实心
        GestureDetector(
          onTap: _p.toggle,
          child: Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: SleepTheme.selected,
              border: Border.all(color: SleepTheme.accent, width: 1.4),
            ),
            child: Icon(
              _p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 42,
              color: SleepTheme.accentBright,
            ),
          ),
        ),
        const SizedBox(width: 34),
        _roundButton(
          icon: Icons.skip_next_rounded,
          size: 34,
          enabled: _p.hasNext,
          onTap: _p.next,
        ),
      ],
    );
  }

  Widget _roundButton({
    required IconData icon,
    required double size,
    required bool enabled,
    required Future<void> Function() onTap,
  }) {
    return InkResponse(
      onTap: enabled ? () => onTap() : null,
      radius: 28,
      child: Icon(
        icon,
        size: size,
        color: enabled
            ? SleepTheme.accentBright
            : SleepTheme.dim.withOpacity(0.35),
      ),
    );
  }

  // ── 循环模式 / 定时 ──

  Widget _bottomBar() {
    final String? left = _p.sleepRemainingText;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: <Widget>[
        _pill(
          icon: _loopIcon(_p.loopMode),
          label: _p.loopMode.label,
          active: _p.loopMode != LoopMode.none,
          onTap: () {
            _p.cycleLoopMode();
          },
        ),
        _pill(
          icon: Icons.bedtime_outlined,
          label: left == null ? '定时关闭' : left,
          active: left != null,
          onTap: _pickSleepTimer,
        ),
      ],
    );
  }

  static IconData _loopIcon(LoopMode m) => switch (m) {
        LoopMode.none => Icons.arrow_forward_rounded,
        LoopMode.one => Icons.repeat_one_rounded,
        LoopMode.all => Icons.repeat_rounded,
        LoopMode.shuffle => Icons.shuffle_rounded,
      };

  Widget _pill({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? SleepTheme.selected : SleepTheme.chipIdle,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: active ? SleepTheme.accentBright : SleepTheme.chipBorder,
              width: active ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 17,
                color: active ? SleepTheme.accentBright : SleepTheme.dim,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: active ? SleepTheme.accentBright : SleepTheme.dim,
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickSleepTimer() async {
    // 常用档位。用户睡前最常设 15/30/60 分钟。
    final int? minutes = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: SleepTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) {
        final bool hasTimer = _p.sleepTotal != null;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Text(
                  '定时关闭',
                  style: TextStyle(
                    color: SleepTheme.text,
                    fontSize: 15,
                    letterSpacing: 2,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  hasTimer
                      ? '已设定 ${_p.sleepTotal!.inMinutes} 分钟，剩余 ${_p.sleepRemainingText}'
                      : '到时间自动暂停，不影响已生成的音频',
                  style: const TextStyle(
                    color: SleepTheme.textDim,
                    fontSize: 11.5,
                    height: 1.6,
                  ),
                ),
              ),
              // 关掉定时
              ListTile(
                leading: Icon(
                  Icons.timer_off_outlined,
                  color: hasTimer ? SleepTheme.accentBright : SleepTheme.dim,
                ),
                title: Text(
                  '关闭定时',
                  style: TextStyle(
                    color: hasTimer ? SleepTheme.text : SleepTheme.dim,
                    fontSize: 14,
                  ),
                ),
                onTap: () => Navigator.of(ctx).pop(-1),
              ),
              const Divider(height: 1, color: SleepTheme.chipBorder),
              for (final int m in <int>[10, 15, 20, 30, 45, 60, 90])
                ListTile(
                  title: Text(
                    '$m 分钟',
                    style: const TextStyle(
                      color: SleepTheme.text,
                      fontSize: 14,
                    ),
                  ),
                  trailing: _p.sleepTotal?.inMinutes == m
                      ? const Icon(Icons.check,
                          color: SleepTheme.accentBright, size: 18)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(m),
                ),
            ],
          ),
        );
      },
    );

    if (!mounted || minutes == null) return;
    if (minutes == -1) {
      _p.setSleepTimer(null);
    } else {
      _p.setSleepTimer(Duration(minutes: minutes));
    }
  }

  // ── 播放列表 ──

  void _openQueue() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const QueuePage()),
    );
  }

  /// 底部的"播放列表"整条按钮。
  ///
  /// 用户反馈：原来缩在右上角一个小图标，"太小了、找不到"。
  /// 现在做成整宽的一条，跟主流播放器的"播放列表"位置一致（底部）。
  /// 顺便把"第几首 / 共几首"和总时长也带上，一眼知道点进去有什么。
  Widget _openQueueBar() {
    final int total = _p.queue.length;
    final int idx = _p.index + 1;
    return Material(
      color: SleepTheme.chipIdle,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: _openQueue,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: SleepTheme.chipBorder, width: 1.0),
          ),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.queue_music_rounded,
                size: 21,
                color: SleepTheme.accentBright,
              ),
              const SizedBox(width: 12),
              const Text(
                '播放列表',
                style: TextStyle(
                  color: SleepTheme.text,
                  fontSize: 14,
                  letterSpacing: 1.5,
                ),
              ),
              const Spacer(),
              Text(
                total > 0 ? '$idx / $total' : '空',
                style: const TextStyle(
                  color: SleepTheme.dim,
                  fontSize: 12,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: SleepTheme.dim,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final int m = d.inMinutes;
    final int s = d.inSeconds.remainder(60);
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// 播放列表页。
class QueuePage extends StatefulWidget {
  const QueuePage({super.key});

  @override
  State<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends State<QueuePage> {
  final SleepPlayer _p = SleepPlayer.instance;

  /// 多选模式下选中的 id。空集合 = 普通模式。
  ///
  /// 用 id 而不是下标：删掉几条之后下标全变了，
  /// 存下标会把"选中的"和"实际删掉的"错开。
  final Set<String> _selected = <String>{};
  bool _selecting = false;

  @override
  void initState() {
    super.initState();
    _p.addListener(_onChanged);
  }

  @override
  void dispose() {
    _p.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _exitSelecting() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<AudioTrack> list = _p.queue;

    return Scaffold(
      backgroundColor: SleepTheme.bg,
      appBar: AppBar(
        backgroundColor: SleepTheme.bg,
        elevation: 0,
        iconTheme: const IconThemeData(color: SleepTheme.accentBright),
        leading: _selecting
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: _exitSelecting,
              )
            : null,
        title: Text(
          _selecting
              ? '已选 ${_selected.length} 段'
              : '播放列表（${list.length}）',
          style: const TextStyle(
            color: SleepTheme.text,
            fontSize: 16,
            letterSpacing: 2,
            fontWeight: FontWeight.w400,
          ),
        ),
        actions: <Widget>[
          if (!_selecting)
            IconButton(
              tooltip: '导入音频',
              icon: const Icon(Icons.add_rounded, size: 23),
              onPressed: _importAudio,
            ),
          if (list.isNotEmpty && !_selecting)
            IconButton(
              tooltip: '多选',
              icon: const Icon(Icons.checklist_rounded, size: 21),
              onPressed: () => setState(() => _selecting = true),
            ),
          if (list.isNotEmpty && !_selecting)
            IconButton(
              tooltip: '清空',
              icon: const Icon(Icons.delete_outline_rounded, size: 21),
              onPressed: _confirmClear,
            ),
          if (_selecting && list.isNotEmpty)
            TextButton(
              // 全选 / 取消全选
              onPressed: () {
                setState(() {
                  if (_selected.length == list.length) {
                    _selected.clear();
                  } else {
                    _selected
                      ..clear()
                      ..addAll(list.map((AudioTrack t) => t.id));
                  }
                });
              },
              child: Text(
                _selected.length == list.length ? '取消全选' : '全选',
                style: const TextStyle(
                  color: SleepTheme.accentBright,
                  fontSize: 13,
                ),
              ),
            ),
        ],
      ),
      body: list.isEmpty
          ? const Center(
              child: Text(
                '还没有生成的音频',
                style: TextStyle(color: SleepTheme.textDim, fontSize: 13),
              ),
            )
          : Column(
              children: <Widget>[
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (BuildContext ctx, int i) =>
                        _tile(list, i),
                  ),
                ),
                // 多选模式下底部出现删除条
                if (_selecting)
                  _deleteBar(total: list.length),
              ],
            ),
    );
  }

  Widget _tile(List<AudioTrack> list, int i) {
    final AudioTrack t = list[i];
    final bool on = i == _p.index;
    final bool picked = _selected.contains(t.id);

    return Material(
      color: picked
          ? SleepTheme.selected
          : (on ? SleepTheme.selected : SleepTheme.surface),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () async {
          if (_selecting) {
            // 多选模式：点一下即勾选/取消，不播放
            setState(() {
              if (picked) {
                _selected.remove(t.id);
              } else {
                _selected.add(t.id);
              }
            });
            return;
          }
          await _p.playAt(i);
          if (mounted) Navigator.of(context).pop();
        },
        onLongPress: _selecting
            ? null
            : () {
                // 长按进入多选，并顺手选上这一条
                setState(() {
                  _selecting = true;
                  _selected.add(t.id);
                });
              },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: picked
                  ? SleepTheme.accentBright
                  : (on ? SleepTheme.accentBright : SleepTheme.cardBorder),
              width: picked || on ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: <Widget>[
              if (_selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(
                    picked
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color:
                        picked ? SleepTheme.accentBright : SleepTheme.dim,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(
                    on && _p.playing
                        ? Icons.graphic_eq_rounded
                        : Icons.music_note_rounded,
                    size: 18,
                    color: on ? SleepTheme.accentBright : SleepTheme.dim,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${t.modeName} · ${t.durationText}',
                      style: TextStyle(
                        color: (on || picked)
                            ? SleepTheme.accentBright
                            : SleepTheme.text,
                        fontSize: 13.5,
                        fontWeight:
                            (on || picked) ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${t.summary}　${t.createdText}　${t.sizeText}',
                      style: const TextStyle(
                        color: SleepTheme.textDim,
                        fontSize: 11,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (!_selecting)
                IconButton(
                  tooltip: '删除',
                  icon: const Icon(Icons.close_rounded, size: 17),
                  color: SleepTheme.dim,
                  onPressed: () => _confirmDelete(t),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 多选模式下的底部删除条。
  Widget _deleteBar({required int total}) {
    final bool any = _selected.isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
      decoration: const BoxDecoration(
        color: SleepTheme.bgDeep,
        border: Border(
          top: BorderSide(color: SleepTheme.cardBorder, width: 1.0),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: <Widget>[
            Text(
              any ? '已选 ${_selected.length} / $total' : '点条目勾选',
              style: TextStyle(
                color: any ? SleepTheme.dim : SleepTheme.textDim,
                fontSize: 12,
              ),
            ),
            const Spacer(),
            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: any ? _confirmDeleteMany : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      any ? SleepTheme.selected : SleepTheme.chipIdle,
                  foregroundColor:
                      any ? SleepTheme.accentBright : SleepTheme.textDim,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                    side: BorderSide(
                      color: any ? SleepTheme.accent : SleepTheme.chipBorder,
                      width: any ? 1.2 : 1.0,
                    ),
                  ),
                ),
                child: Text(
                  any ? '删除 ${_selected.length} 段' : '删除',
                  style: const TextStyle(fontSize: 13.5, letterSpacing: 1),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 从手机里导入音频（背景噪声、纯音乐）。
  ///
  /// 用户要求："播放列表里面可以做一个接口，可以导入音频，
  /// 我有一些好的背景噪声、纯音乐这些我可以导入进来，混着一起听。"
  ///
  /// 用 file_picker 挑文件，可以多选。导入后复制进库目录，
  /// 之后即使原文件被删了也能播。
  Future<void> _importAudio() async {
    try {
      final FilePickerResult? picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.audio,
        withData: false, // 只要路径，不要读进内存（音频文件可能很大）
      );
      if (picked == null || picked.files.isEmpty) return;

      int ok = 0;
      int fail = 0;
      for (final PlatformFile f in picked.files) {
        final String? path = f.path;
        if (path == null) {
          fail++;
          continue;
        }
        final AudioTrack? t = await AudioLibrary.instance.importFile(
          sourcePath: path,
          displayName: f.name,
        );
        if (t == null) {
          fail++;
        } else {
          ok++;
        }
      }

      // 导入完刷新队列，新导入的排在前面
      _p.setQueue(AudioLibrary.instance.tracks);
      if (!mounted) return;
      setState(() {});

      final String msg = fail == 0
          ? '已导入 $ok 个文件'
          : '导入 $ok 个，$fail 个失败';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: SleepTheme.selected,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      L.e('LIB', '导入流程出错', e);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('导入失败：$e'),
          backgroundColor: const Color(0xFF3A2A20),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmDeleteMany() async {
    final List<AudioTrack> picked = _p.queue
        .where((AudioTrack t) => _selected.contains(t.id))
        .toList();
    if (picked.isEmpty) return;

    final int bytes =
        picked.fold(0, (int s, AudioTrack t) => s + t.sizeBytes);
    final String sizeText = bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(0)} KB'
        : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: SleepTheme.surface,
        title: Text(
          '删除选中的 ${picked.length} 段？',
          style: const TextStyle(color: SleepTheme.text, fontSize: 15),
        ),
        content: Text(
          '共 $sizeText，文件会一起删掉，不能恢复。',
          style: const TextStyle(
              color: SleepTheme.dim, fontSize: 12, height: 1.7),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消',
                style: TextStyle(color: SleepTheme.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除',
                style: TextStyle(color: Color(0xFFE0A080))),
          ),
        ],
      ),
    );
    if (ok != true) return;

    // 正在播的那一首被删了，先停，避免播放器抓着不存在的文件
    final AudioTrack? playing = _p.current;
    if (playing != null && _selected.contains(playing.id)) {
      await _p.pause();
    }

    final int removed = await AudioLibrary.instance.removeMany(picked);
    _p.setQueue(AudioLibrary.instance.tracks);
    if (mounted) {
      setState(() {});
      _exitSelecting();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已删除 $removed 段'),
          backgroundColor: SleepTheme.selected,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmDelete(AudioTrack t) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: SleepTheme.surface,
        title: const Text('删除这一段？',
            style: TextStyle(color: SleepTheme.text, fontSize: 15)),
        content: Text(
          '${t.modeName} · ${t.durationText}\n${t.summary}\n\n'
          '文件会一起删掉（${t.sizeText}），不能恢复。',
          style: const TextStyle(
              color: SleepTheme.dim, fontSize: 12, height: 1.7),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消',
                style: TextStyle(color: SleepTheme.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除',
                style: TextStyle(color: Color(0xFFE0A080))),
          ),
        ],
      ),
    );
    if (ok != true) return;

    // 删的是正在播的那一首就停下来
    if (_p.current?.id == t.id) {
      await _p.pause();
    }
    await AudioLibrary.instance.remove(t);

    // 删完后列表变短，原来的下标可能越界。setQueue 内部会 clamp。
    _p.setQueue(AudioLibrary.instance.tracks);
    if (mounted) setState(() {});
  }

  Future<void> _confirmClear() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: SleepTheme.surface,
        title: const Text('清空播放列表？',
            style: TextStyle(color: SleepTheme.text, fontSize: 15)),
        content: Text(
          '会删掉全部 ${_p.queue.length} 个音频文件，'
          '共 ${AudioLibrary.instance.totalSizeText}，不能恢复。',
          style: const TextStyle(
              color: SleepTheme.dim, fontSize: 12, height: 1.7),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消',
                style: TextStyle(color: SleepTheme.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('全部删除',
                style: TextStyle(color: Color(0xFFE0A080))),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _p.pause();
    await AudioLibrary.instance.clear();
    _p.setQueue(<AudioTrack>[]);
    if (mounted) {
      setState(() {});
      _exitSelecting();
    }
  }
}
