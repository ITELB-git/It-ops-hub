import 'package:flutter/material.dart' hide Text;

import '../config/app_config.dart';
import '../theme/app_theme.dart';
import '../i18n/text.dart';

/// Network-nodes emblem with bold "IT", redrawn from the desktop edition.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: const Color(0x3338BDF8),
      borderRadius: BorderRadius.circular(size * 0.28),
      border: Border.all(color: const Color(0x8038BDF8)),
    ),
    child: CustomPaint(painter: _LogoPainter()),
  );
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    final dot = Paint()..color = const Color(0xFF38BDF8);
    final line = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 3 * s;
    for (final (x, y) in [(18.0, 20.0), (82.0, 20.0), (18.0, 80.0), (82.0, 80.0)]) {
      canvas.drawCircle(Offset(x * s, y * s), 5 * s, dot);
      canvas.drawLine(Offset(x * s, y * s), Offset((x < 50 ? 34 : 66) * s, (y < 50 ? 32 : 68) * s), line);
    }
    final tp = TextPainter(
      text: TextSpan(
        text: 'IT',
        style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800, fontSize: 34 * s, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class AppLogoTitle extends StatelessWidget {
  const AppLogoTitle({super.key, this.dark = false});
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final c = dark ? AppColors.navy : Colors.white;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: dark ? BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(12)) : null,
          child: const AppLogo(),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppConfig.appName,
              style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 16),
            ),
            Text(AppConfig.tagline, style: TextStyle(color: c.withValues(alpha: 0.7), fontSize: 11)),
          ],
        ),
      ],
    );
  }
}
