import 'dart:async';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/env.dart';
import 'debug/click_tracer.dart';
import 'debug/crash_store.dart';
import 'debug/locator.dart';
import 'debug/log_bus.dart';
import 'debug/log_server.dart';

/// 入口。
///
/// 顺序很重要，别调换：
///   1. 建 zone（兜住所有异步异常）
///   2. 初始化 binding
///   3. 装日志捕获（之后所有输出都进总线）
///   4. 把上次崩溃前留下的现场捞出来（这一步要在打印 BOOT 之前）
///   5. 起日志服务（电脑才连得上）
///   6. 装点击追踪 + 长按定位
///   7. runApp
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      installGlobalCapture();

      // 崩溃落盘：先把上次的现场捞出来，这样第一条日志就是"上次崩在哪"
      await CrashStore.instance.install();

      L.i(
        'BOOT',
        '启动 ${Env.displayName} v${Env.version} 构建 ${Env.buildTag} '
        '分支 ${Env.branch} 模式 ${Env.modeName}',
      );
      L.i('BOOT', '设备 ${Env.deviceName} · 包名 ${Env.appId}');

      if (Env.channelEnabled) {
        await LogServer.instance.start();

        // 心跳日志默认关闭：每秒一条太吵，需要时到「调试」页把开关打开。
        // （日志通道照常工作，心跳只是「证明链路活着」的可选探针）
        // Heartbeat.instance.start();

        // 点击追踪：钩子装上，但 ClickTracer.enabled 默认 false，
        // 要打点击日志得去「调试」页打开开关
        ClickTracer.instance.install();

        // 长按定位：3 秒复制文字，5 秒输出定位
        await WidgetLocator.instance.loadPrefs();
        WidgetLocator.instance.install();
      } else {
        L.w('BOOT', '日志通道未开启（用 --dart-define=LOG_IN_RELEASE=true 打开）');
      }

      runApp(const BaseApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}
