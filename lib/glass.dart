import 'dart:ui';

import 'package:flutter/material.dart';

import 'palette.dart';

/// A pane of clear glass that floats over the canvas. What scrolls under it stays visible as soft
/// shapes and colours. The tint keeps words at 4.5 to 1 over pure black and pure white, and with the system's
/// high contrast setting the pane is solid.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.palette,
    required this.child,
    this.radius = 30,
    this.flat = false,
    this.reading = false,
    this.covered = false,
  });

  final Palette palette;
  final Widget child;
  final double radius;

  /// Without rounded corners, edge light or shadow, for the pane behind the top line.
  final bool flat;

  /// Blur alone. Strengthening the colours as well costs a second pass, which made scrolling
  /// stutter on a vivo V2030.
  static final _clear = ImageFilter.blur(sigmaX: 14, sigmaY: 14);

  /// A stronger tint, for panes with grey text and not only a few dark words.
  final bool reading;

  /// Below a question. It goes solid then, because blurring three panes at once halves the frame rate.
  final bool covered;

  @override
  Widget build(BuildContext context) {
    final solid = covered || MediaQuery.highContrastOf(context), dark = palette.isDark;
    final tint = dark ? const Color(0xFF232323) : palette.paper;
    final shape = BorderRadius.circular(flat ? 0 : radius);
    final pane = ClipRRect(
      borderRadius: shape,
      // Grouped, so that the panes on one screen share a single copy of what is behind them.
      child: BackdropFilter.grouped(
        enabled: !solid,
        filter: _clear,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 400),
          color: tint.withValues(alpha: solid ? 1 : (reading ? .82 : (dark ? .66 : .52))),
          child: child,
        ),
      ),
    );
    return flat ? pane : CustomPaint(painter: _Shadow(radius, dark), foregroundPainter: _Edge(radius, palette), child: pane);
  }
}

/// Painted only outside the pane, because a shadow under clear glass would make it look dirty.
class _Shadow extends CustomPainter {
  _Shadow(this.radius, this.dark);

  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final pane = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect((Offset.zero & size).inflate(60))
          ..addRRect(pane),
      )
      ..drawRRect(
        pane.shift(const Offset(0, 8)),
        Paint()
          ..color = Colors.black.withValues(alpha: dark ? .5 : .15)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_Shadow old) => old.dark != dark || old.radius != radius;
}

/// The edge catches light from above.
class _Edge extends CustomPainter {
  _Edge(this.radius, this.palette);

  final double radius;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size, dark = palette.isDark;
    canvas.drawRRect(
      RRect.fromRectAndRadius(box.deflate(.5), Radius.circular(radius - .5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            palette.ink.withValues(alpha: dark ? .42 : .13),
            palette.ink.withValues(alpha: dark ? .12 : .3),
          ],
        ).createShader(box),
    );
  }

  @override
  bool shouldRepaint(_Edge old) => old.palette != palette || old.radius != radius;
}
