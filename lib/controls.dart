import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'drawing.dart';
import 'palette.dart';
import 'pen_digits.dart';
import 'scene.dart';

/// Something to tap that gives a little under the finger.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.onTap, required this.child, this.label});

  final VoidCallback onTap;
  final Widget child;

  /// Spoken instead of the child's own text.
  final String? label;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
  late final _depth = AnimationController.unbounded(vsync: this, value: 0);
  bool _focused = false;

  void _to(double target, double stiffness, double damping) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _depth.value = target;
    } else {
      final spring = SpringDescription(mass: 1, stiffness: stiffness, damping: damping);
      _depth.animateWith(SpringSimulation(spring, _depth.value, target, _depth.velocity));
    }
  }

  @override
  void dispose() {
    _depth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    excludeSemantics: widget.label != null,
    onTap: widget.label != null ? widget.onTap : null,
    child: FocusableActionDetector(
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
      child: Listener(
        onPointerDown: (_) {
          HapticFeedback.selectionClick();
          _to(1, 1200, 60);
        },
        onPointerUp: (_) => _to(0, 420, 30),
        onPointerCancel: (_) => _to(0, 420, 30),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedBuilder(
            animation: _depth,
            builder: (_, child) => Transform.scale(scale: 1 - .035 * _depth.value, child: child),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: _focused
                  ? BoxDecoration(
                      border: Border.all(color: DefaultTextStyle.of(context).style.color!, width: 2),
                      borderRadius: BorderRadius.circular(8),
                    )
                  : const BoxDecoration(),
              child: widget.child,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Underlined words to tap.
class TextLink extends StatelessWidget {
  const TextLink(this.text, {super.key, required this.onTap, this.padding = const EdgeInsets.symmetric(vertical: 14)});

  final String text;
  final VoidCallback onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: Padding(
      padding: padding,
      child: Text(
        text,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
          decorationColor: DefaultTextStyle.of(context).style.color,
        ),
      ),
    ),
  );
}

/// What the main button does, drawn beside its word.
enum Mark { add, send, receive, scan, go, folder }

class BarButton {
  const BarButton({required this.text, required this.filled, required this.onTap, this.mark, this.busy = false});

  final String text;
  final bool filled;
  final VoidCallback onTap;

  /// Only for the main button. The other one stays plain, so the next step stands out.
  final Mark? mark;

  /// Something is on its way and takes a moment.
  final bool busy;
}

/// One or two buttons that change in place: the same outline takes a new width, fill and word.
class ButtonBar2 extends StatelessWidget {
  const ButtonBar2({super.key, required this.main, required this.other, required this.palette});

  final BarButton? main;
  final BarButton? other;
  final Palette palette;

  static double heightOf(BuildContext context) => max(56, MediaQuery.textScalerOf(context).scale(17) * 1.2 + 28);

  @override
  Widget build(BuildContext context) {
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 380);
    if (main == null) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final split = other != null;
        final second = split ? (box.maxWidth * .37).roundToDouble() : 0.0;
        return SizedBox(
          height: heightOf(context),
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: time,
                curve: travel,
                top: 0,
                bottom: 0,
                right: 0,
                width: second,
                child: IgnorePointer(
                  ignoring: !split,
                  child: _Pill(button: other, palette: palette, time: time),
                ),
              ),
              AnimatedPositioned(
                duration: time,
                curve: travel,
                top: 0,
                bottom: 0,
                left: 0,
                width: box.maxWidth - (split ? second + 10 : 0),
                child: _Pill(button: main, palette: palette, time: time),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.button, required this.palette, required this.time});

  final BarButton? button;
  final Palette palette;
  final Duration time;

  @override
  Widget build(BuildContext context) {
    final b = button;
    if (b == null) return const SizedBox.shrink();
    return Pressable(
      // A new button must not take over a press that began on the old one.
      key: ValueKey(b.text),
      onTap: b.onTap,
      child: Semantics(
        enabled: !b.busy,
        child: _Face(button: b, palette: palette, time: time),
      ),
    );
  }
}

class _Face extends StatelessWidget {
  const _Face({required this.button, required this.palette, required this.time});

  final BarButton button;
  final Palette palette;
  final Duration time;

  Color get _word => button.filled ? palette.paper : palette.ink;

  @override
  Widget build(BuildContext context) => Container(
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      // Solid in both cases: what scrolls under the glass must not run through a word.
      color: button.filled ? palette.ink : palette.paper,
      border: Border.all(color: button.filled ? palette.ink : palette.ink.withValues(alpha: .55), width: 1.2),
      borderRadius: BorderRadius.circular(60),
    ),
    child: TweenAnimationBuilder(
      tween: Tween(begin: time == Duration.zero ? 1.0 : 0.0, end: 1.0),
      duration: time,
      curve: const Interval(.3, 1),
      builder: (_, t, child) => Opacity(opacity: t, child: child),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (button.busy) ...[
              _Busy(_word),
              const SizedBox(width: 9),
            ] else if (button.mark case final mark?) ...[
              CustomPaint(size: const Size.square(20), painter: _MarkPainter(mark, _word)),
              const SizedBox(width: 9),
            ],
            Text(
              button.text,
              style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w600, color: _word),
            ),
          ],
        ),
      ),
    ),
  );
}

Paint _stroke(Color colour) => Paint()
  ..color = colour
  ..style = PaintingStyle.stroke
  ..strokeWidth = 2
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// Drawn with the same line as the places in the dock, on a square of 24.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.mark, this.colour);

  final Mark mark;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final path = Path();
    void line(List<double> p) {
      path.moveTo(p[0], p[1]);
      for (var i = 2; i < p.length; i += 2) {
        path.lineTo(p[i], p[i + 1]);
      }
    }

    switch (mark) {
      case Mark.add:
        line(const [12, 4.5, 12, 19.5]);
        line(const [4.5, 12, 19.5, 12]);
      case Mark.send:
        line(const [12, 15.5, 12, 3.5]);
        line(const [7, 8.5, 12, 3.5, 17, 8.5]);
        line(const [4, 14.5, 4, 20.5, 20, 20.5, 20, 14.5]);
      case Mark.receive:
        line(const [12, 3.5, 12, 15.5]);
        line(const [7, 10.5, 12, 15.5, 17, 10.5]);
        line(const [4, 14.5, 4, 20.5, 20, 20.5, 20, 14.5]);
      case Mark.scan:
        line(const [3.5, 8.5, 3.5, 3.5, 8.5, 3.5]);
        line(const [15.5, 3.5, 20.5, 3.5, 20.5, 8.5]);
        line(const [20.5, 15.5, 20.5, 20.5, 15.5, 20.5]);
        line(const [8.5, 20.5, 3.5, 20.5, 3.5, 15.5]);
        line(const [7.5, 12, 16.5, 12]);
      case Mark.go:
        line(const [4.5, 12, 19.5, 12]);
        line(const [13, 5.5, 19.5, 12, 13, 18.5]);
      case Mark.folder:
        line(const [3.5, 19.5, 3.5, 4.5, 9.5, 4.5, 12, 7.5, 20.5, 7.5, 20.5, 19.5, 3.5, 19.5]);
    }
    canvas.drawPath(path, _stroke(colour));
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark || old.colour != colour;
}

/// An open ring that goes round while something is on its way.
class _Busy extends StatefulWidget {
  const _Busy(this.colour);

  final Color colour;

  @override
  State<_Busy> createState() => _BusyState();
}

class _BusyState extends State<_Busy> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _turn.stop() : _turn.repeat();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _turn,
    child: CustomPaint(size: const Size.square(20), painter: _RingPainter(widget.colour)),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawArc((Offset.zero & size).deflate(2), -pi / 2, pi * 1.45, false, _stroke(colour));

  @override
  bool shouldRepaint(_RingPainter old) => old.colour != colour;
}

/// The live speed. Only the digits that changed roll, the last one first.
class SpeedNumber extends StatelessWidget {
  const SpeedNumber(this.value, {super.key});

  final double value;

  static String format(double v) => v >= 99.95 ? v.round().toString() : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final text = format(value);
    return Semantics(
      label: '$text megabytes per second',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            for (final (i, char) in text.split('').indexed) _Rolling(char, key: ValueKey(text.length - i), late: text.length - 1 - i),
            const SizedBox(width: 8),
            const Text('MB/s', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _Rolling extends StatelessWidget {
  const _Rolling(this.char, {super.key, required this.late});

  final String char;
  final int late;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontSize: 80,
      height: 1,
      fontWeight: FontWeight.w600,
      letterSpacing: -3,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return ClipRect(
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: 260 + late * 30),
        transitionBuilder: (child, animation) => AnimatedBuilder(
          animation: animation,
          builder: (_, child) {
            final t = travel.transform(((animation.value * (260 + late * 30) - late * 30) / 260).clamp(0.0, 1.0));
            // New digits come from below, old ones leave upwards.
            final from = child!.key == ValueKey(char) ? 1.0 : -1.0;
            return FractionalTranslation(translation: Offset(0, (1 - t) * from), child: child);
          },
          child: child,
        ),
        child: Text(char, key: ValueKey(char), style: style),
      ),
    );
  }
}

/// The number both screens show, written by a pen.
class PenNumber extends StatefulWidget {
  const PenNumber(this.number, {super.key, required this.ink});

  final String number;
  final Color ink;

  @override
  State<PenNumber> createState() => _PenNumberState();
}

class _PenNumberState extends State<PenNumber> with SingleTickerProviderStateMixin {
  late final _hand = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hand.value > 0) return;
    MediaQuery.disableAnimationsOf(context) ? _hand.value = 1 : _hand.forward();
  }

  @override
  void dispose() {
    _hand.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Number ${widget.number.split('').join(' ')}',
    child: AspectRatio(
      aspectRatio: 342 / 100,
      child: CustomPaint(painter: _PenPainter(_hand, widget.number, widget.ink)),
    ),
  );
}

class _PenPainter extends CustomPainter {
  _PenPainter(this.hand, this.number, this.ink, {this.wide = 342}) : super(repaint: hand);

  /// The width in the units the digits are drawn in.
  final double wide;

  final Animation<double> hand;
  final String number;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / wide);
    final pen = Pen(canvas, ink, ink);
    for (final (i, d) in number.split('').indexed) {
      final p = penDigits[int.parse(d)];
      final x = 6.0 + i * 86;
      final path = trace([for (var k = 0; k < p.length; k += 2) Offset(x + p[k], 6 + p[k + 1])], close: false);
      final start = (350 + i * 170) / 1500;
      pen.line(path, w: 6, to: penStroke.transform(seg(start, start + 640 / 1500, hand.value)));
    }
  }

  @override
  bool shouldRepaint(_PenPainter old) => old.number != number || old.ink != ink;
}

/// One digit in the same hand, for the steps of an explanation.
class PenDigit extends StatelessWidget {
  const PenDigit(this.digit, {super.key, required this.ink, required this.height});

  final int digit;
  final Color ink;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step $digit',
    child: CustomPaint(
      size: Size(height * 69 / 97, height),
      painter: _PenPainter(const AlwaysStoppedAnimation(1), '$digit', ink, wide: 69),
    ),
  );
}

/// The words and buttons of a question on glass.
class SheetBody extends StatelessWidget {
  const SheetBody({super.key, required this.palette, required this.children});

  final Palette palette;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DefaultTextStyle(
    style: TextStyle(fontFamily: 'Roboto', color: palette.ink, fontSize: 16, height: 1.4),
    child: MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 14),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    ),
  );
}
