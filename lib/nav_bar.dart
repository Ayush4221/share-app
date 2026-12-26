import 'dart:math';

import 'package:flutter/material.dart';

import 'controls.dart';
import 'drawing.dart';
import 'glass.dart';
import 'palette.dart';
import 'scene.dart';

enum Place { home, files, help }

/// One pane of glass at the bottom that holds the next step and the three places.
/// It grows and shrinks with its buttons. The canvas scrolls underneath.
class Dock extends StatelessWidget {
  const Dock({
    super.key,
    required this.place,
    required this.onGo,
    required this.palette,
    this.buttons,
    this.progress,
    this.covered = false,
    this.places = true,
  });

  final Place place;
  final ValueChanged<Place> onGo;
  final Palette palette;
  final Widget? buttons;
  final bool covered;

  /// Whether the three places show. They make room while somebody types.
  final bool places;

  /// How far a moving job is, shown on Home while another place is open.
  final double? progress;

  static const gap = 12.0;

  /// Between the buttons and the places, so that a thumb doesn't meet the wrong one.
  static const _apart = 14.0;

  /// A button is a pill of 56. The pane follows its curve at the same distance all the way round.
  static const _inner = 28.0, radius = _inner + gap;

  static double _bottom(BuildContext context) => max(12, MediaQuery.paddingOf(context).bottom);
  static TextScaler _words(BuildContext context) => MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
  static double _barHeight(BuildContext context) => 24 + 3 + _words(context).scale(12.5) * 1.25 + 15;

  /// How much of the canvas the dock covers, so that its last line can scroll clear of it.
  static double heightOf(BuildContext context, {required bool buttons, bool places = true}) =>
      _bottom(context) +
      gap * 2 +
      (places ? (buttons ? _apart : 0) + _barHeight(context) : 0) +
      (buttons ? ButtonBar2.heightOf(context) : 0);

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final next = buttons == null
        ? const SizedBox(width: double.infinity)
        : Padding(padding: const EdgeInsets.fromLTRB(gap, gap, gap, 0), child: buttons);
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, _bottom(context)),
      child: Glass(
        palette: palette,
        radius: radius,
        covered: covered,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // A size animation without a duration breaks its own layout.
            still
                ? next
                : AnimatedSize(duration: const Duration(milliseconds: 320), curve: travel, alignment: Alignment.bottomCenter, child: next),
            places
                ? Padding(padding: EdgeInsets.fromLTRB(gap, buttons == null ? gap : _apart, gap, gap), child: _bar(context))
                : const SizedBox(height: gap),
          ],
        ),
      ),
    );
  }

  Widget _bar(BuildContext context) {
    final moving = progress != null && place != Place.home;
    final percent = moving ? '${(progress! * 100).floor()}%' : null;
    return SizedBox(
      height: _barHeight(context),
      child: Stack(
        children: [
          Positioned.fill(
            child: _Lens(at: place.index, palette: palette),
          ),
          Row(
            children: [
              for (final p in Place.values)
                Expanded(
                  child: Semantics(
                    selected: p == place,
                    child: Pressable(
                      label: switch (p) {
                        Place.home => moving ? 'Home, $percent done' : 'Home',
                        Place.files => 'Files',
                        Place.help => 'Help',
                      },
                      onTap: () => onGo(p),
                      child: SizedBox.expand(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CustomPaint(size: const Size.square(24), painter: _IconPainter(p, p == place, palette)),
                            const SizedBox(height: 3),
                            Text(
                              p == Place.home && moving ? percent! : const ['Home', 'Files', 'Help'][p.index],
                              maxLines: 1,
                              // The dock stays small. Its words are spoken in full and grow to a limit.
                              textScaler: _words(context),
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.25,
                                color: palette.ink,
                                fontWeight: p == place ? FontWeight.w600 : FontWeight.w400,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The chosen place slides in from its side of the dock. The old one leaves at once.
class Arrive extends StatelessWidget {
  const Arrive({super.key, required this.way, required this.child});

  final int way;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(begin: way == 0 || MediaQuery.disableAnimationsOf(context) ? 1.0 : 0.0, end: 1.0),
    duration: const Duration(milliseconds: 320),
    curve: arrive,
    builder: (_, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset((1 - t) * 48 * way, 0), child: child),
    ),
    child: RepaintBoundary(child: child),
  );
}

/// The canvas fades out beyond a bar, so no half lines show there.
class EdgeFade extends StatelessWidget {
  const EdgeFade({super.key, required this.top, required this.height, required this.colours});

  final bool top;
  final double height;
  final Animation<Palette> colours;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    height: height,
    child: IgnorePointer(
      child: AnimatedBuilder(
        animation: colours,
        builder: (_, _) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.bottomCenter : Alignment.topCenter,
              end: top ? Alignment.topCenter : Alignment.bottomCenter,
              colors: [colours.value.paper.withValues(alpha: 0), colours.value.paper],
              stops: const [0, .7],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A thicker piece of glass over the chosen place. Its front edge leaves first and the rest follows,
/// so it stretches on the way and comes together on arrival.
class _Lens extends StatefulWidget {
  const _Lens({required this.at, required this.palette});

  final int at;
  final Palette palette;

  @override
  State<_Lens> createState() => _LensState();
}

class _LensState extends State<_Lens> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 460), value: 1);
  late double _from = widget.at.toDouble();

  static const _front = Cubic(.2, .9, .2, 1), _back = Cubic(.6, 0, .15, 1);

  @override
  void didUpdateWidget(_Lens old) {
    super.didUpdateWidget(old);
    if (old.at == widget.at) return;
    _from = old.at.toDouble();
    MediaQuery.disableAnimationsOf(context) ? _move.value = 1 : _move.forward(from: 0);
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(painter: _LensPainter(_move, _from, widget.at.toDouble(), widget.palette)));
}

class _LensPainter extends CustomPainter {
  _LensPainter(this.move, this.from, this.to, this.palette) : super(repaint: move);

  final Animation<double> move;
  final double from;
  final double to;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final wide = size.width / Place.values.length;
    final front = from + (to - from) * _LensState._front.transform(move.value);
    final back = from + (to - from) * _LensState._back.transform(move.value);
    final box = Rect.fromLTRB(min(front, back) * wide, 0, (max(front, back) + 1) * wide, size.height).deflate(.5);
    final shape = RRect.fromRectAndRadius(box, const Radius.circular(Dock._inner));
    canvas
      ..drawRRect(shape, Paint()..color = palette.ink.withValues(alpha: palette.isDark ? .13 : .07))
      ..drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = palette.ink.withValues(alpha: palette.isDark ? .22 : .12),
      );
  }

  @override
  bool shouldRepaint(_LensPainter old) => old.from != from || old.to != to || old.palette != palette;
}

/// The same line drawing as the rest of the app, on a square of 24.
class _IconPainter extends CustomPainter {
  _IconPainter(this.place, this.chosen, this.palette);

  final Place place;
  final bool chosen;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = palette.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = chosen ? palette.ink : palette.ink.withValues(alpha: 0);
    void shape(Path path) => canvas
      ..drawPath(path, fill)
      ..drawPath(path, line);
    switch (place) {
      // Two devices, side by side.
      case Place.home:
        shape(Path()..addRRect(RRect.fromLTRBR(3, 3, 10.4, 21, const Radius.circular(2.6))));
        shape(Path()..addRRect(RRect.fromLTRBR(13.6, 3, 21, 21, const Radius.circular(2.6))));
      // Sheets on a pile, as they lie on the drawn phones.
      case Place.files:
        for (final y in const [15.6, 11.8, 8.0]) {
          final sheet = trace([Offset(8.2, y - 4.6), Offset(21.4, y - 1.6), Offset(15.8, y + 4.6), Offset(2.6, y + 1.6)]);
          canvas
            ..drawPath(sheet, Paint()..color = y == 8 && chosen ? palette.ink : palette.paper)
            ..drawPath(sheet, line);
        }
      case Place.help:
        shape(Path()..addOval(const Rect.fromLTRB(3, 3, 21, 21)));
        final mark = Paint()
          ..color = chosen ? palette.paper : palette.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7
          ..strokeCap = StrokeCap.round;
        canvas
          ..drawPath(
            Path()
              ..moveTo(9.6, 9.7)
              ..cubicTo(9.6, 6.4, 14.6, 6.6, 14.4, 9.8)
              ..cubicTo(14.3, 11.6, 12, 11.7, 12, 13.7),
            mark,
          )
          ..drawCircle(const Offset(12, 16.9), 1.1, Paint()..color = mark.color);
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.chosen != chosen || old.palette != palette;
}
