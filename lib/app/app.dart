import 'package:flutter/material.dart';

import '../core/env.dart';
import '../debug/crash_store.dart';
import '../pages/home_page.dart';

/// App 外壳：主题 + 首页。
///
/// 以后做新项目，只换 home，壳子不用动。
class BaseApp extends StatefulWidget {
  const BaseApp({super.key});

  @override
  State<BaseApp> createState() => _BaseAppState();
}

class _BaseAppState extends State<BaseApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退到后台就算"这次用完了"。下次启动不会误报"上次崩溃"。
    // 真崩溃时走不到这里，标记文件不会写，所以下次启动能识别出来。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      CrashStore.instance.markCleanExit();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: Env.displayName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1B6EF3)),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}
