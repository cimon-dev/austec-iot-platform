import 'package:flutter/material.dart';

/// Official 4-color Google "G" brand mark rendered with exact vector geometry.
class GoogleBrandLogo extends StatelessWidget {
  final double size;

  const GoogleBrandLogo({super.key, this.size = 20});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size.square(size),
        painter: _GoogleGLogoPainter(),
      ),
    );
  }
}

class _GoogleGLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Exact official Google "G" 24x24 viewBox paths scaled cleanly to `size`.
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    // Blue right segment + horizontal bar (#4285F4)
    final bluePath = Path()
      ..moveTo(22.56, 12.25)
      ..cubicTo(22.56, 11.47, 22.49, 10.72, 22.36, 10.0)
      ..lineTo(12.0, 10.0)
      ..lineTo(12.0, 14.26)
      ..lineTo(17.92, 14.26)
      ..cubicTo(17.66, 15.63, 16.88, 16.79, 15.71, 17.57)
      ..lineTo(15.71, 20.34)
      ..lineTo(19.28, 20.34)
      ..cubicTo(21.36, 18.42, 22.56, 15.6, 22.56, 12.25)
      ..close();
    canvas.drawPath(bluePath, Paint()..color = const Color(0xFF4285F4));

    // Green bottom segment (#34A853)
    final greenPath = Path()
      ..moveTo(12.0, 23.0)
      ..cubicTo(14.97, 23.0, 17.46, 22.02, 19.28, 20.34)
      ..lineTo(15.71, 17.57)
      ..cubicTo(14.73, 18.23, 13.48, 18.63, 12.0, 18.63)
      ..cubicTo(9.14, 18.63, 6.71, 16.7, 5.84, 14.1)
      ..lineTo(2.18, 14.1)
      ..lineTo(2.18, 16.94)
      ..cubicTo(3.99, 20.53, 7.7, 23.0, 12.0, 23.0)
      ..close();
    canvas.drawPath(greenPath, Paint()..color = const Color(0xFF34A853));

    // Yellow left segment (#FBBC05)
    final yellowPath = Path()
      ..moveTo(5.84, 14.09)
      ..cubicTo(5.62, 13.43, 5.49, 12.73, 5.49, 12.0)
      ..cubicTo(5.49, 11.27, 5.62, 10.57, 5.84, 9.91)
      ..lineTo(5.84, 7.07)
      ..lineTo(2.18, 7.07)
      ..cubicTo(1.43, 8.55, 1.0, 10.22, 1.0, 12.0)
      ..cubicTo(1.0, 13.78, 1.43, 15.45, 2.18, 16.93)
      ..lineTo(5.84, 14.09)
      ..close();
    canvas.drawPath(yellowPath, Paint()..color = const Color(0xFFFBBC05));

    // Red top segment (#EA4335)
    final redPath = Path()
      ..moveTo(12.0, 5.38)
      ..cubicTo(13.62, 5.38, 15.06, 5.94, 16.21, 7.02)
      ..lineTo(19.36, 3.87)
      ..cubicTo(17.45, 2.09, 14.97, 1.0, 12.0, 1.0)
      ..cubicTo(7.7, 1.0, 3.99, 3.47, 2.18, 7.07)
      ..lineTo(5.84, 9.91)
      ..cubicTo(6.71, 7.31, 9.14, 5.38, 12.0, 5.38)
      ..close();
    canvas.drawPath(redPath, Paint()..color = const Color(0xFFEA4335));

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Official Apple brand mark silhouette rendered as a sharp vector path.
class AppleBrandLogo extends StatelessWidget {
  final double size;
  final Color color;

  const AppleBrandLogo({
    super.key,
    this.size = 20,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size.square(size),
        painter: _AppleLogoPainter(color: color),
      ),
    );
  }
}

class _AppleLogoPainter extends CustomPainter {
  final Color color;
  _AppleLogoPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Apple body path (standard 24x24 viewBox)
    final body = Path()
      ..moveTo(17.05, 20.28)
      ..cubicTo(16.07, 21.23, 15.0, 21.08, 13.97, 20.63)
      ..cubicTo(12.88, 20.17, 11.88, 20.15, 10.73, 20.63)
      ..cubicTo(9.29, 21.25, 8.53, 21.07, 7.67, 20.28)
      ..cubicTo(2.79, 15.25, 3.51, 7.59, 9.05, 7.31)
      ..cubicTo(10.4, 7.38, 11.34, 8.05, 12.13, 8.11)
      ..cubicTo(13.31, 7.87, 14.44, 7.18, 15.7, 7.27)
      ..cubicTo(17.21, 7.39, 18.35, 7.99, 19.1, 9.07)
      ..cubicTo(15.98, 10.94, 16.72, 15.05, 19.58, 16.2)
      ..cubicTo(19.01, 17.7, 18.27, 19.19, 17.05, 20.28)
      ..close();

    // Apple leaf path
    final leaf = Path()
      ..moveTo(12.03, 7.25)
      ..cubicTo(11.88, 5.02, 13.69, 3.18, 15.77, 3.0)
      ..cubicTo(16.06, 5.58, 13.43, 7.5, 12.03, 7.25)
      ..close();

    canvas.drawPath(body, paint);
    canvas.drawPath(leaf, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppleLogoPainter oldDelegate) =>
      oldDelegate.color != color;
}

