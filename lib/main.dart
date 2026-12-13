import 'dart:async';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/env.dart';
import 'debug/heartbeat.dart';
import 'debug/locator.dart';
import 'debug/log_bus.dart';
import 'debug/log_server.dart';

/// 入口。
///
/// 顺序很重要，别调换：
///   1. 建 zone（兜住所有异步异常）
///   2. 初始化 binding
///   3. 装日志捕获（之后所有输出都进总线）
///   4. 起日志服务（电脑才连得上）
///   5. 装长按定位（按住 5 秒出控件位置）
///   6. runApp
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      installGlobalCapture();

      L.i(
        'BOOT',
        '启动 ${Env.displayName} v${Env.version} 构建 ${Env.buildTag} '
        '分支 ${Env.branch} 模式 ${Env.modeName}',
      );
      L.i('BOOT', '设备 ${Env.deviceName} · 包名 ${Env.appId}');

      if (Env.channelEnabled) {
        await LogServer.instance.start();
        // 每秒一条心跳：界面计数器在跳、电脑端日志在滚，就说明链路活着
        Heartbeat.instance.start();
        WidgetLocator.instance.install();
      } else {
        L.w('BOOT', '日志通道未开启（release 包默认关闭，可用 --dart-define=LOG_IN_RELEASE=true 打开）');
      }

      runApp(const BaseApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}
