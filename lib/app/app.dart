import 'package:flutter/material.dart';

import '../core/env.dart';
import '../pages/home_page.dart';

/// App 外壳：主题 + 首页。
///
/// 以后做新项目，只换 home，壳子不用动。
class BaseApp extends StatelessWidget {
  const BaseApp({super.key});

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
