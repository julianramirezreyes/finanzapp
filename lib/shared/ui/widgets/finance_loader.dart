import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// Carga inicial: un gráfico de barras en perspectiva se arma y se cierra
/// hasta volverse el círculo que sigue girando.
///
/// La entrada se reproduce una sola vez. El giro del círculo queda en loop,
/// así que en tests hay que usar `pump(Duration)` y no `pumpAndSettle`.
class FinanceLoader extends StatefulWidget {
  final double size;

  const FinanceLoader({super.key, this.size = 140});

  @override
  State<FinanceLoader> createState() => _FinanceLoaderState();
}

class _FinanceLoaderState extends State<FinanceLoader>
    with TickerProviderStateMixin {
  late final AnimationController _intro;
  late final AnimationController _spin;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..forward();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _intro.dispose();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = context.onSurface.withValues(alpha: 0.14);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: Listenable.merge([_intro, _spin]),
        builder: (context, _) {
          return CustomPaint(
            painter: _FinanceLoaderPainter(
              intro: _intro.value,
              spin: _spin.value,
              color: AppColors.primary,
              track: track,
            ),
          );
        },
      ),
    );
  }
}

class _FinanceLoaderPainter extends CustomPainter {
  _FinanceLoaderPainter({
    required this.intro,
    required this.spin,
    required this.color,
    required this.track,
  });

  final double intro;
  final double spin;
  final Color color;
  final Color track;

  static const _heights = [0.46, 0.72, 1.0];
  static const _xs = [-0.58, 0.0, 0.58];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.32;
    final morph = Curves.easeInOutCubic.transform(
      ((intro - 0.4) / 0.48).clamp(0.0, 1.0),
    );

    final glow = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: 0.22),
          color.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius * 1.55));
    canvas.drawCircle(center, radius * 1.55, glow);

    canvas.save();
    canvas.translate(center.dx, center.dy + size.height * 0.08);
    canvas.transform(
      (Matrix4.identity()
            ..setEntry(3, 2, 0.0024)
            ..rotateX(0.92 * (1 - morph)))
          .storage,
    );

    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(0, 10),
        width: radius * 2.3,
        height: 18,
      ),
      Paint()..color = color.withValues(alpha: 0.14 * (1 - morph)),
    );

    for (var i = 0; i < 3; i++) {
      final grow = Curves.easeOutBack.transform(
        ((intro - 0.02 - i * 0.09) / 0.34).clamp(0.0, 1.0),
      );
      final full = radius * 1.25 * _heights[i] * grow;
      final home = Offset(_xs[i] * radius * 0.95, 0);
      final angle = -math.pi / 2 + i * (2 * math.pi / 3);
      final orbit = Offset(
        math.cos(angle) * radius * 0.2,
        math.sin(angle) * radius * 0.12,
      );
      _bar(
        canvas,
        base: Offset(
          _lerp(home.dx, orbit.dx, morph),
          _lerp(home.dy, orbit.dy, morph),
        ),
        width: _lerp(radius * 0.3, radius * 0.14, morph),
        height: _lerp(full, radius * 0.16, morph),
        alpha: (1 - morph).clamp(0.0, 1.0),
      );
    }

    final coinWide = morph > 0.88
        ? 1.0
        : 0.18 + 0.82 * math.cos(spin * math.pi * 2).abs();
    final coinRadius = _lerp(radius * 0.36, radius * 0.2, morph);
    _coin(
      canvas,
      center: Offset(0, _lerp(-radius * 0.72, 0, morph)),
      width: coinRadius * coinWide,
      height: coinRadius,
      alpha: 0.95,
    );
    canvas.restore();

    final ring = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(
      ring,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = track.withValues(alpha: track.a * morph),
    );
    canvas.drawArc(
      ring,
      spin * math.pi * 2,
      2.15,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: morph),
    );
  }

  void _bar(
    Canvas canvas, {
    required Offset base,
    required double width,
    required double height,
    required double alpha,
  }) {
    if (alpha <= 0.01 || height <= 1 || width <= 1) return;
    final depth = width * 0.34;
    final left = base.dx - width / 2;
    final top = base.dy - height;
    final face = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, width, height),
      Radius.circular(width * 0.28),
    );
    final side = Path()
      ..moveTo(base.dx + width / 2, base.dy)
      ..lineTo(base.dx + width / 2 + depth, base.dy - depth * 0.65)
      ..lineTo(base.dx + width / 2 + depth, top - depth * 0.65)
      ..lineTo(base.dx + width / 2, top)
      ..close();
    final cap = Path()
      ..moveTo(left, top)
      ..lineTo(left + depth, top - depth * 0.6)
      ..lineTo(base.dx + width / 2 + depth, top - depth * 0.6)
      ..lineTo(base.dx + width / 2, top)
      ..close();
    canvas.drawPath(
      side,
      Paint()..color = AppColors.primaryDark.withValues(alpha: alpha),
    );
    canvas.drawRRect(face, Paint()..color = color.withValues(alpha: alpha));
    canvas.drawPath(
      cap,
      Paint()..color = AppColors.primaryLight.withValues(alpha: alpha),
    );
  }

  void _coin(
    Canvas canvas, {
    required Offset center,
    required double width,
    required double height,
    required double alpha,
  }) {
    if (width < 1 || height < 1) return;
    final disc = Rect.fromCenter(
      center: center,
      width: width * 2,
      height: height * 2,
    );
    canvas.drawOval(
      disc.shift(const Offset(0, 3)),
      Paint()..color = AppColors.primaryDark.withValues(alpha: 0.25 * alpha),
    );
    canvas.drawOval(
      disc,
      Paint()..color = AppColors.textOnPrimary.withValues(alpha: alpha),
    );
    canvas.drawOval(
      disc.deflate(math.max(2, height * 0.16)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, height * 0.08)
        ..color = color.withValues(alpha: alpha),
    );
  }

  double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  bool shouldRepaint(covariant _FinanceLoaderPainter oldDelegate) {
    return oldDelegate.intro != intro ||
        oldDelegate.spin != spin ||
        oldDelegate.color != color ||
        oldDelegate.track != track;
  }
}
