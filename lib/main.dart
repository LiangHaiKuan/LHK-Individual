import 'dart:async';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/env.dart';
import 'debug/debug_base.dart';

/// 入口。
///
/// 调试模块（`lib/debug/`）现在是**独立模块**，不认识本项目的 `Env`：
/// 名字、版本、分支、端口这些都由下面这一次 `DebugBase.start(...)` 传进去。
/// 换项目时把这个文件夹整个拷走，改这一段参数就够了，模块里的代码一行都不用动。
///
/// 顺序很重要，别调换：
///   1. 建 zone（兜住所有异步异常）
///   2. 初始化 binding
///   3. DebugBase.start —— 装日志捕获 → 捞上次崩溃现场 → 起日志通道
///   4. 打启动信息、runApp
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      await DebugBase.start(
        appId: Env.appId,
        appName: Env.displayName,
        appVersion: Env.version,
        buildTag: Env.buildTag,
        branch: Env.branch,
        modeName: Env.modeName,
        deviceName: Env.deviceName,
        logPortBase: Env.logPortBase,
        logPortCount: Env.logPortCount,
        beaconPort: Env.beaconPort,
        beaconHosts: Env.beaconHosts,
        // 通道总开关：debug 包默认开，release 包要开得显式传
        enabled: Env.channelEnabled,
        // 点击追踪：钩子装上，但 ClickTracer.enabled 默认 false（不打日志），
        // 要去「调试」页把开关打开才会每点一下冒一行
        installClickTracer: true,
        // 长按定位：3 秒复制文字，5 秒输出定位
        installLocator: true,
        // 心跳每秒一条太吵，默认关；要就改成 true
        // startHeartbeat: true,
      );

      L.i(
        'BOOT',
        '启动 ${Env.displayName} v${Env.version} 构建 ${Env.buildTag} '
        '分支 ${Env.branch} 模式 ${Env.modeName}',
      );
      L.i('BOOT', '设备 ${Env.deviceName} · 包名 ${Env.appId}');
      if (DebugBase.running) {
        L.i('NET', '日志通道就绪：${DebugBase.address}（电脑跑 tools/logview.py 就能看到）');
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
