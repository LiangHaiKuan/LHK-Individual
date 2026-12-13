import 'package:flutter/material.dart';

import '../core/env.dart';
import '../sleep/sleep_page.dart';
import 'changelog_page.dart';
import 'debug_page.dart';

/// 首页：**刻意留白**。
///
/// 基座本身不做业务，界面越空越好 —— 以后每个项目只往这里放自己的内容，
/// 调试相关的入口一律收进右上角「⋮」里，不占地方也不干扰业务界面。
///
/// 现在这个分支（睡眠APP）的首页直接进睡眠 Demo，不再留白：
/// 你要的是躺下就能用的东西，多点一下都嫌烦。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(Env.displayName),
        actions: <Widget>[
          PopupMenuButton<String>(
            tooltip: '更多',
            icon: const Icon(Icons.more_vert),
            onSelected: (String value) {
              if (value == 'debug') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const DebugPage()),
                );
              } else if (value == 'changelog') {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const ChangelogPage()),
                );
              }
            },
            itemBuilder: (BuildContext context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'debug',
                child: _MenuRow(icon: Icons.bug_report_outlined, text: '调试'),
              ),
              PopupMenuItem<String>(
                value: 'changelog',
                child: _MenuRow(icon: Icons.history, text: '更新记录'),
              ),
            ],
          ),
        ],
      ),
      // 这个分支（睡眠APP）的业务界面就是睡眠页。
      // 调试入口留在右上角「⋮」里，业务界面保持干净。
      body: const SleepPage(),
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
