import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';

/// A QR code drawn on screen (no image files).
class QrView extends StatelessWidget {
  const QrView(this.data, {super.key, this.size = 160, this.color = Colors.black});
  final String data;
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _QrPainter(data, color)),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data, this.color);
  final String data;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final paint = Paint()..color = color;
    for (final e in Barcode.qrCode().make(data, width: size.width, height: size.height, drawText: false)) {
      if (e is BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data || old.color != color;
}
