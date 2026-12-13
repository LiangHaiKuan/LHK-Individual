import 'package:flutter/material.dart';

import '../sleep/sleep_home_page.dart';
import '../sleep/sleep_widgets.dart';
import 'changelog_page.dart';
import 'debug_page.dart';

/// 首页 = 睡眠 App 的模块入口。
///
/// 基座原本留白，但睡眠 APP 的界面必须"进来就能点"，不留任何多余层级。
/// 调试入口（日志/更新记录）收在右上角一个小点里，不干扰业务界面。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SleepTheme.bg,
      body: Stack(
        children: <Widget>[
          const SleepHomePage(),
          // 调试入口：右上角，几乎看不见的一个小点。
          Positioned(
            top: 8,
            right: 4,
            child: SafeArea(
              child: PopupMenuButton<String>(
                tooltip: '更多',
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.more_vert,
                  size: 18,
                  color: SleepTheme.dim.withOpacity(0.45),
                ),
                onSelected: (String value) {
                  if (value == 'debug') {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => const DebugPage()),
                    );
                  } else if (value == 'changelog') {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => const ChangelogPage()),
                    );
                  }
                },
                itemBuilder: (BuildContext context) =>
                    const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'debug',
                    child: _MenuRow(
                        icon: Icons.bug_report_outlined, text: '调试'),
                  ),
                  PopupMenuItem<String>(
                    value: 'changelog',
                    child: _MenuRow(icon: Icons.history, text: '更新记录'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Text(text),
      ],
    );
  }
}
