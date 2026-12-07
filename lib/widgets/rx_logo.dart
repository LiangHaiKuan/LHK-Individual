import 'package:flutter/material.dart';

/// 应用图标：纯代码绘制的 RX 徽标。
///
/// 不依赖任何图片资源，任意尺寸都清晰（矢量），
/// 也省掉 android/ 目录里放 mipmap 的麻烦。
class RxLogo extends StatelessWidget {
  /// 尺寸（正方形）。
  final double size;

  /// 圆角比例（0~0.5）。
  final double radiusRatio;

  /// 是否显示外圈。
  final bool ring;

  const RxLogo({
    super.key,
    this.size = 96,
    this.radiusRatio = 0.22,
    this.ring = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RxPainter(radiusRatio: radiusRatio, ring: ring),
      ),
    );
  }
}

class _RxPainter extends CustomPainter {
  final double radiusRatio;
  final bool ring;

  _RxPainter({required this.radiusRatio, required this.ring});

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.width * radiusRatio);
    final rect = Offset.zero & size;

    // 底色：深紫→靛蓝渐变（和 App 主色一致）
    final bg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF5B4BE0), Color(0xFF1E1B4B)],
      ).createShader(rect);

    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, r));
    canvas.drawRect(rect, bg);
    canvas.restore();

    // 外圈：细描边，增加"徽标"感
    if (ring) {
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.022
        ..color = Colors.white.withOpacity(0.22);
      canvas.drawCircle(
        size.center(Offset.zero),
        size.width * 0.40,
        ringPaint,
      );
    }

    // RX 文字
    final tp = TextPainter(
      text: TextSpan(
        text: 'RX',
        style: TextStyle(
          fontSize: size.width * 0.42,
          fontWeight: FontWeight.w800,
          color: Colors.white,
          letterSpacing: -size.width * 0.005,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    tp.layout();
    tp.paint(
      canvas,
      Offset(
        (size.width - tp.width) / 2,
        (size.height - tp.height) / 2,
      ),
    );

    // 下方一条声波短线，点出"音频"属性
    final wavePaint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.028
      ..color = Colors.white.withOpacity(0.75);

    final cy = size.height * 0.815;
    final cx = size.width / 2;
    final unit = size.width * 0.055;
    // 三根高低不同的竖线，模拟声波
    final heights = [0.42, 1.0, 0.62];
    for (var i = 0; i < heights.length; i++) {
      final x = cx + (i - 1) * unit * 1.5;
      final h = unit * heights[i];
      canvas.drawLine(Offset(x, cy - h), Offset(x, cy + h), wavePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RxPainter old) =>
      old.radiusRatio != radiusRatio || old.ring != ring;
}
