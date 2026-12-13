import 'dart:io';

import 'package:flutter/foundation.dart';

/// 编译期/运行期常量。
///
/// 这些值可以在云端编译时从外面塞进来（不用改代码）：
///   flutter build apk --debug \
///     --dart-define=BRANCH=main \
///     --dart-define=BUILD_TAG=12 \
///     --dart-define=LOG_IN_RELEASE=true
///
/// 好处：手机上点「关于」就能看到**这个包到底是哪次编译出来的**，
/// 排查「装了新包但行为没变」这类问题时非常有用。
class Env {
  const Env._();

  /// 包名，必须和 pubspec 的 name 一致。
  static const String appName = 'lhk_base';

  /// 手机桌面上显示的名字。
  static const String displayName = '调试基座';

  static const String version = '1.0.0';

  /// 编译时注入：分支名。
  static const String branch =
      String.fromEnvironment('BRANCH', defaultValue: 'local');

  /// 编译时注入：构建号（GitHub Actions 的运行序号）。
  static const String buildTag =
      String.fromEnvironment('BUILD_TAG', defaultValue: '0');

  /// 是否在 release 包里也开日志通道。
  /// 默认关 —— 给客户/产线用的包不该往外广播日志。
  static const bool logInRelease =
      bool.fromEnvironment('LOG_IN_RELEASE', defaultValue: false);

  /// 日志 TCP 服务端口（手机当服务端）。
  static const int logPort = int.fromEnvironment('LOG_PORT', defaultValue: 47820);

  /// UDP 广播端口（只用来告诉电脑「我在这儿」，不传日志）。
  static const int beaconPort =
      int.fromEnvironment('BEACON_PORT', defaultValue: 47821);

  /// 日志通道总开关。
  static bool get channelEnabled => kDebugMode || logInRelease;

  static bool get isDebug => kDebugMode;

  static String get modeName => kDebugMode ? 'debug' : 'release';

  /// 设备名（给电脑端区分是哪台手机）。
  static String get deviceName {
    try {
      final h = Platform.localHostname;
      if (h.isNotEmpty && h != 'localhost') return h;
    } catch (_) {
      // Android 上可能不支持，忽略
    }
    return Platform.operatingSystem;
  }
}
