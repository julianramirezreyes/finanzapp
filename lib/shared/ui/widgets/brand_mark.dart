import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// Isotipo de marca: círculo con el mismo gráfico del ícono (barras y flecha),
/// sombra de profundidad y un halo radial pulsante controlado por [glow].
///
/// El glifo va sobre el gradiente OSCURO de marca, por lo que
/// [AppColors.textOnPrimary] es el color de contraste correcto.
///
/// [glow] es la opacidad del halo (0..1) y se anima desde el padre (p. ej. un
/// `AnimationController` de pulso) para que el isotipo "respire".
class BrandMark extends StatelessWidget {
  /// Lado del rombo en píxeles lógicos. El widget ocupa `size * 1.6` para dejar
  /// espacio al halo.
  final double size;

  /// Opacidad del halo radial (0..1). Animable desde fuera.
  final double glow;

  const BrandMark({super.key, this.size = 88, this.glow = 0.6});

  @override
  Widget build(BuildContext context) {
    final double clampedGlow = glow.clamp(0.0, 1.0);

    return SizedBox(
      width: size * 1.6,
      height: size * 1.6,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Halo / glow pulsante detrás del isotipo.
          Container(
            width: size * 1.6,
            height: size * 1.6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppColors.primary.withValues(alpha: 0.28 * clampedGlow),
                  AppColors.primary.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 1.0],
              ),
            ),
          ),
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppColors.primaryGradient,
              boxShadow: [
                BoxShadow(
                  color: AppColors.primaryDark.withValues(alpha: 0.4),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: CustomPaint(
              painter: _GrowthMarkPainter(color: AppColors.textOnPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _GrowthMarkPainter extends CustomPainter {
  _GrowthMarkPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final w = size.width * 0.11;
    final gap = size.width * 0.05;
    final left = size.width * 0.24;
    final base = size.height * 0.72;
    final heights = [0.22, 0.36, 0.5];
    for (var i = 0; i < 3; i++) {
      final h = size.height * heights[i];
      final x = left + i * (w + gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, base - h, w, h),
          Radius.circular(w * 0.35),
        ),
        paint,
      );
    }
    final arrow = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.72
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final start = Offset(size.width * 0.28, size.height * 0.58);
    final end = Offset(size.width * 0.74, size.height * 0.28);
    canvas.drawLine(start, end, arrow);
    final head = Path()
      ..moveTo(end.dx - size.width * 0.14, end.dy)
      ..lineTo(end.dx, end.dy)
      ..lineTo(end.dx, end.dy + size.height * 0.12);
    canvas.drawPath(head, arrow);
  }

  @override
  bool shouldRepaint(covariant _GrowthMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}
