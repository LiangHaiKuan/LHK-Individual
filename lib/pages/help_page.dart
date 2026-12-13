import 'package:flutter/material.dart';

import '../core/env.dart';
import '../debug/log_server.dart';

/// 说明页：手机上就能读的「怎么接电脑 / 怎么排查」。
///
/// 特意做进 App，因为排障现场经常是「手机在手上、电脑没开或者没网」。
class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final addr = LogServer.instance.address;

    return Scaffold(
      appBar: AppBar(title: const Text('说明')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          _section(
            theme,
            '这套日志怎么走',
            <String>[
              '手机 App 里所有日志先进「总线」（内存里留最近 3000 行）。',
              '总线同时喂两个出口：手机上的日志页 + TCP 服务（端口 ${Env.logPort}）。',
              '手机每 3 秒往局域网广播一次「我在 $addr」，电脑靠这个自动找到手机。',
              '手机是服务端、电脑是客户端 —— 所以手机不用知道电脑的 IP，换电脑也不用改配置。',
            ],
          ),
          _section(
            theme,
            '电脑端怎么接（不用数据线）',
            <String>[
              '① 手机和电脑连同一个 WiFi。',
              '② 电脑上双击仓库根目录的「看日志.bat」。',
              '③ 看到 #HELLO 和设备信息就通了；之后 App 里每一行日志都会实时显示。',
              '④ 找不到设备时，把手机上显示的 IP 直接敲进去：',
              '    python tools\\logview.py $addr',
            ],
          ),
          _section(
            theme,
            '连不上，按这个顺序查',
            <String>[
              '手机没连 WiFi / 连的是 5G 而电脑在另一个网段 → 看首页有没有 IP。',
              '路由器开了「AP 隔离」（访客网络常见）→ UDP 广播过不来，改用直连 IP。',
              '电脑有防火墙弹窗 → 允许 Python 访问「专用网络」。',
              '公司网络禁止内网互访 → 用一个手机热点，两台都连它，最省事。',
              '端口 ${Env.logPort} 被占用 → 首页会红字提示，换端口要同时改两端。',
            ],
          ),
          _section(
            theme,
            'adb 还要不要学',
            <String>[
              '要，但只在一种情况：看「App 崩溃、被系统杀掉、权限被拒」这类系统级问题。',
              '日常调试（打印、看流程、看时序）用局域网日志就够了，比 adb 快也不挑线。',
              '这台电脑目前没装 platform-tools，所以旧的「1-查看日志.bat」一直报错，不是你的问题。',
              '要装的话：下载 platform-tools 解压到 E:\\tools\\platform-tools\\，脚本会自动找到。',
              'Android 11 以上还能「无线调试」，连数据线都省了，详见 docs\\调试手册.md。',
            ],
          ),
          _section(
            theme,
            '以后写代码怎么打日志',
            <String>[
              "L.i('NET', '连上 192.168.1.9');   // 普通信息",
              "L.w('NET', '重连第 3 次');         // 可疑但不致命",
              "L.e('AUDIO', '解码失败', e, st);   // 错误，带异常和堆栈",
              'tag 用 3~6 个大写字母，电脑端一眼能看出是哪一层在说话。',
              '别用 print：print 只能进系统控制台，不插线看不到。',
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'v${Env.version} · 构建 ${Env.buildTag} · 分支 ${Env.branch} · ${Env.modeName}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
          ),
        ],
      ),
    );
  }

  Widget _section(ThemeData theme, String title, List<String> lines) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  line,
                  style: line.startsWith('L.') ||
                          line.startsWith('    ') ||
                          line.startsWith('①')
                      ? const TextStyle(fontFamily: 'monospace', fontSize: 12)
                      : const TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
