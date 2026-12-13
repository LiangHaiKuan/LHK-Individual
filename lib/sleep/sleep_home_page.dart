import 'package:flutter/material.dart';

import 'audio_library.dart';
import 'body_page.dart';
import 'breath_page.dart';
import 'count_page.dart';
import 'player_page.dart';
import 'random_page.dart';
import 'sleep_player.dart';
import 'sleep_widgets.dart';

/// 首页：三个模块入口 + 播放列表入口。
///
/// 用户的原话："进来界面之后就这几个模块，数数模块、身体感受模块、
/// 随机数字模块。点进去就是配置表。"
///
/// 设计上刻意做得极少：三张模块卡 + 一张播放列表卡。
/// 半夜躺下时不该有任何需要辨认的东西。
class SleepHomePage extends StatefulWidget {
  const SleepHomePage({super.key});

  @override
  State<SleepHomePage> createState() => _SleepHomePageState();
}

class _SleepHomePageState extends State<SleepHomePage> {
  final AudioLibrary _lib = AudioLibrary.instance;

  @override
  void initState() {
    super.initState();
    _lib.load().then((_) {
      if (mounted) setState(() {});
    });
    // 播放器状态变了也要刷新（比如正在播第几首）
    SleepPlayer.instance.addListener(_onPlayerChanged);
  }

  @override
  void dispose() {
    SleepPlayer.instance.removeListener(_onPlayerChanged);
    super.dispose();
  }

  void _onPlayerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final int count = _lib.tracks.length;
    final AudioTrack? nowPlaying = SleepPlayer.instance.current;

    return Scaffold(
      backgroundColor: SleepTheme.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SizedBox(height: 44),
              const Text(
                '睡眠引导',
                style: TextStyle(
                  color: SleepTheme.text,
                  fontSize: 26,
                  fontWeight: FontWeight.w300,
                  letterSpacing: 6,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '戴耳机 · 左右声道交替',
                style: TextStyle(
                  color: SleepTheme.dim,
                  fontSize: 12,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 36),
              _ModeCard(
                title: '数数',
                desc: '1 数到 100，再倒回来。往复不停',
                icon: Icons.filter_list_rounded,
                onTap: () => _go(context, const CountPage()),
              ),
              const SizedBox(height: 12),
              _ModeCard(
                title: '身体感受',
                desc: '左脚、右脚… 左侧走左耳',
                icon: Icons.self_improvement_rounded,
                onTap: () => _go(context, const BodyPage()),
              ),
              const SizedBox(height: 12),
              _ModeCard(
                title: '随机数字',
                desc: '0~10 之间走，猜下一个是几',
                icon: Icons.casino_outlined,
                onTap: () => _go(context, const RandomNumberPage()),
              ),
              const SizedBox(height: 12),
              _ModeCard(
                title: '呼吸训练',
                desc: '吸气、呼气，跟着节奏慢慢沉下去',
                icon: Icons.air_rounded,
                onTap: () => _go(context, const BreathPage()),
              ),
              const SizedBox(height: 24),
              // 播放列表入口。
              // 没有生成过就不显示，避免空界面里多一个点不动的卡片。
              if (count > 0)
                _PlayerEntry(
                  count: count,
                  sizeText: _lib.totalSizeText,
                  nowPlaying: nowPlaying == null
                      ? null
                      : '${nowPlaying.modeName} · '
                          '${nowPlaying.durationText}',
                  playing: SleepPlayer.instance.playing,
                  onTap: () => _go(context, const PlayerPage()),
                ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  count > 0
                      ? '已保存 $count 段音频 · ${_lib.totalSizeText}'
                      : '生成的音频会自动存进播放列表',
                  style: const TextStyle(
                    color: SleepTheme.textDim,
                    fontSize: 11,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _go(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }
}

/// 播放列表入口卡片。
class _PlayerEntry extends StatelessWidget {
  const _PlayerEntry({
    required this.count,
    required this.sizeText,
    required this.nowPlaying,
    required this.playing,
    required this.onTap,
  });

  final int count;
  final String sizeText;
  final String? nowPlaying;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: SleepTheme.selected,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        splashColor: SleepTheme.accent.withOpacity(0.12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: SleepTheme.accent, width: 1.1),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                playing
                    ? Icons.graphic_eq_rounded
                    : Icons.queue_music_rounded,
                color: SleepTheme.accentBright,
                size: 24,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '播放列表 · $count 段',
                      style: const TextStyle(
                        color: SleepTheme.accentBright,
                        fontSize: 15,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      nowPlaying == null
                          ? '点开选择要听的那一段'
                          : '正在播 $nowPlaying',
                      style: const TextStyle(
                        color: SleepTheme.dim,
                        fontSize: 11.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: SleepTheme.dim,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.title,
    required this.desc,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String desc;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: SleepTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        splashColor: SleepTheme.accent.withOpacity(0.12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: SleepTheme.cardBorder,
              width: 1.0,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: SleepTheme.selected,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: SleepTheme.accentBright, size: 22),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: const TextStyle(
                        color: SleepTheme.text,
                        fontSize: 16,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      desc,
                      style: const TextStyle(
                        color: SleepTheme.dim,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: SleepTheme.dim,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
