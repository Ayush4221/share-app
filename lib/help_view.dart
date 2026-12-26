import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'controls.dart';
import 'palette.dart';
import 'scene.dart';

/// How it works, shown by the same drawing that Home uses. It plays through the steps once.
/// Tapping a step shows that one and stays there.
class HelpView extends StatefulWidget {
  const HelpView({super.key, required this.palette});

  final Palette palette;

  @override
  State<HelpView> createState() => _HelpViewState();
}

class _HelpViewState extends State<HelpView> with SingleTickerProviderStateMixin {
  static const _time = Duration(milliseconds: 4200);
  static const _steps = [
    ('Join the same network', "A hotspot on one of the two is fastest. A shared Wi\u2011Fi works too."),
    (
      'Scan the code',
      "Tap New connection, then point the other device's camera at it. The app opens there, or else a page. Nothing to install.",
    ),
    ('Type the number', 'This phone shows four digits. Type them on the other device to let it in.'),
    ('Send, both ways', 'Choose files on either device. What you receive is saved in Downloads.'),
  ];
  static final _moments = [
    const Moment(waves: true),
    const Moment(code: 'Hotspot Drop'),
    const Moment(solid: true, linked: true),
    Moment(
      solid: true,
      linked: true,
      job: true,
      filled: 1,
      sheets: [
        for (final (i, name) in const ['a.jpg', 'b.mp4', 'c.jpg'].indexed) SheetInfo(key: 'help$i', name: name, to: 0),
      ],
    ),
  ];

  final _scene = Scene();
  late final Ticker _ticker = createTicker(_advance);
  Duration _last = Duration.zero;
  Timer? _next;
  int _step = 0;
  bool _playing = true;

  @override
  void initState() {
    super.initState();
    _scene.onWake = () {
      if (_ticker.isActive || _scene.still) return;
      _last = Duration.zero;
      _ticker.start();
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scene.still = MediaQuery.disableAnimationsOf(context);
    if (_next != null) return;
    if (_scene.still) _playing = false;
    // The first state is shown at once, so an empty one lets the first step be drawn.
    _scene
      ..show(const Moment())
      ..show(_moments[0]);
    _next = Timer.periodic(_time, (timer) {
      if (!_playing) return timer.cancel();
      _show(_step + 1);
      if (_step == _steps.length - 1) _playing = false;
    });
  }

  @override
  void dispose() {
    _next?.cancel();
    _ticker.dispose();
    _scene.dispose();
    super.dispose();
  }

  void _advance(Duration now) {
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (!_scene.advance(dt)) _ticker.stop();
  }

  void _show(int step) {
    setState(() => _step = step);
    _scene.show(_moments[step]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('How it works', style: TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8)),
      const SizedBox(height: 10),
      ExcludeSemantics(child: _drawing(context)),
      const SizedBox(height: 14),
      for (final (i, (title, text)) in _steps.indexed) _row(context, i, title, text),
      const SizedBox(height: 12),
    ],
  );

  /// The part of the drawing where something happens, cut out like a window.
  Widget _drawing(BuildContext context) {
    const top = 186.0, height = 314.0;
    final size = MediaQuery.sizeOf(context);
    final scale = min((size.width - 48) / 390, size.height * .3 / height);
    return SizedBox(
      height: height * scale,
      child: ClipRect(
        child: Stack(
          children: [
            Positioned(
              top: (ScenePainter.above - top) * scale,
              left: 0,
              right: 0,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: ScenePainter(_scene, scale, AlwaysStoppedAnimation(widget.palette)),
                  size: Size.fromHeight(350 * scale),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int i, String title, String text) {
    final palette = widget.palette, open = i == _step, still = _scene.still;
    final words = Padding(
      padding: const EdgeInsets.only(top: 2),
      child: !open
          ? const SizedBox(width: double.infinity)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(color: palette.soft)),
                if (i == 2) ...[const SizedBox(height: 10), SizedBox(width: 132, child: PenNumber('7031', ink: palette.ink))],
              ],
            ),
    );
    return Semantics(
      selected: open,
      child: Pressable(
        label: 'Step ${i + 1}, $title. $text',
        onTap: () {
          _playing = false;
          _show(i);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Line(key: ValueKey((i, open, _playing)), palette: palette, time: open && _playing ? _time : null, full: open),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PenDigit(i + 1, ink: open ? palette.ink : palette.soft, height: 26),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 17,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: open ? palette.ink : palette.soft,
                          ),
                        ),
                        // A size animation without a duration breaks its own layout.
                        still
                            ? words
                            : AnimatedSize(
                                duration: const Duration(milliseconds: 320),
                                curve: travel,
                                alignment: Alignment.topLeft,
                                child: words,
                              ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line above a step. While the steps play, it is drawn as far as the step has come.
class _Line extends StatelessWidget {
  const _Line({super.key, required this.palette, required this.time, required this.full});

  final Palette palette;
  final Duration? time;
  final bool full;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 2,
    child: Stack(
      children: [
        Positioned(left: 0, right: 0, top: .5, height: 1, child: ColoredBox(color: palette.ink.withValues(alpha: .3))),
        if (full)
          RepaintBoundary(
            child: TweenAnimationBuilder(
              tween: Tween<double>(begin: time == null ? 1 : 0, end: 1),
              duration: time ?? Duration.zero,
              builder: (_, t, child) => FractionallySizedBox(widthFactor: t, child: child),
              child: ColoredBox(color: palette.ink, child: const SizedBox.expand()),
            ),
          ),
      ],
    ),
  );
}
