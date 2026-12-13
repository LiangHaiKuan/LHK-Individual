import 'package:flutter/material.dart';

import 'body_page.dart';
import 'count_page.dart';
import 'random_page.dart';
import 'sleep_widgets.dart';

/// 首页：三个模块入口。
///
/// 用户的原话："进来界面之后就这几个模块，数数模块、身体感受模块、
/// 随机数字模块。点进去就是配置表。"
///
/// 设计上刻意做得极少：三张大卡片 + 一句说明。
/// 半夜躺下时不该有任何需要辨认的东西。
class SleepHomePage extends StatelessWidget {
  const SleepHomePage({super.key});

  @override
  Widget build(BuildContext context) {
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
              Text(
                '戴耳机 · 左右声道交替',
                style: TextStyle(
                  color: SleepTheme.dim.withOpacity(0.9),
                  fontSize: 12,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 40),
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
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  '每句之间停顿 4 秒（可调）· 到期自动结束',
                  style: TextStyle(
                    color: SleepTheme.dim.withOpacity(0.55),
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
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
          decoration: BoxDecoration(
            color: SleepTheme.surface.withOpacity(0.7),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withOpacity(0.06),
              width: 0.5,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: SleepTheme.selected.withOpacity(0.8),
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
                      style: TextStyle(
                        color: SleepTheme.dim.withOpacity(0.85),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: SleepTheme.dim.withOpacity(0.5),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
