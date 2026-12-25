import 'package:flutter/material.dart';

import 'palette.dart';
import 'scene.dart';

/// The mark: an empty phone, a filled phone, and the sheet that crosses from one to the other.
/// Together they are an H. Drawn on a square of 100 units; the same shape is in res/drawable/ic_mark.xml
/// and in the web page.
void drawLogo(Canvas canvas, Color ink, Color paper, {double crossed = 1}) {
  final fill = Paint()..color = ink;
  final ring = Paint()
    ..color = ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = 7;
  canvas
    ..drawRRect(RRect.fromLTRBR(12.5, 14, 41.5, 86, const Radius.circular(9)), ring)
    ..drawRRect(RRect.fromLTRBR(55, 10.5, 91, 89.5, const Radius.circular(12)), fill);
  final right = 27 + 47 * crossed;
  if (crossed <= 0) return;
  canvas.drawRect(Rect.fromLTRB(27, 40, right.clamp(27, 55), 60), fill);
  if (right > 55) canvas.drawRect(Rect.fromLTRB(55, 40, right, 60), Paint()..color = paper);
}

/// The mark in the top line. When the app opens, the sheet crosses once.
class Logo extends StatelessWidget {
  const Logo({super.key, required this.palette, this.size = 26});

  final Palette palette;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: TweenAnimationBuilder(
      tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1.0 : 0.0, end: 1.0),
      duration: const Duration(milliseconds: 900),
      curve: const Interval(.3, 1, curve: travel),
      builder: (_, t, _) => CustomPaint(size: Size.square(size), painter: _LogoPainter(palette, t)),
    ),
  );
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.palette, this.crossed);

  final Palette palette;
  final double crossed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    drawLogo(canvas, palette.ink, palette.paper, crossed: crossed);
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.crossed != crossed || old.palette != palette;
}
