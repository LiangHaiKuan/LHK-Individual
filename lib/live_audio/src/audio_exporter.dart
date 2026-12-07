import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 文件导出：
///
/// Android 的沙盒限制让"直接写 /sdcard/xxx"很麻烦（Android 10+ 要 MediaStore
/// 或 SAF）。为了不引额外依赖、也不让用户去点一堆授权，
/// 这里用**系统分享面板**导出一个临时副本：
///
/// ```
/// 长按录音 → 导出 → 系统弹出"分享/保存到" → 用户选微信/QQ/文件管理器/网盘
/// ```
///
/// 用户点"保存到文件"就是导出到他自己想去的地方，微信发给自己也是。
class AudioExporter {
  /// 通过平台通道调用 Android 的 ACTION_SEND。
  static const _ch = MethodChannel('rx/exporter');

  /// 导出（分享）若干文件。
  static Future<void> share(
    BuildContext context,
    List<File> files, {
    String? title,
  }) async {
    if (files.isEmpty) return;
    final exist = <String>[];
    for (final f in files) {
      if (await f.exists()) exist.add(f.path);
    }
    if (exist.isEmpty) {
      _toast(context, '没有可导出的文件');
      return;
    }
    try {
      await _ch.invokeMethod('shareFiles', {
        'paths': exist,
        'title': title ?? '导出录音',
      });
    } on MissingPluginException {
      // 平台通道没实现（例如跑在桌面）→ 退化成提示路径
      _toast(context,
          '当前环境不支持分享。文件在：\n${exist.map((p) => p.split('/').last).join('\n')}');
    } catch (e) {
      _toast(context, '导出失败：$e');
    }
  }

  static void _toast(BuildContext context, String s) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(s)));
  }
}
