import 'dart:math';

import 'package:flutter/material.dart';

import 'controls.dart';
import 'drawing.dart';
import 'palette.dart';
import 'scene.dart';
import 'status.dart';

/// What the network means for the speed, and how to make it faster.
extension NetworkAdvice on Status {
  /// From 0, no network, to 3, as fast as it gets.
  int get networkLevel => hosts.isEmpty
      ? 0
      : slowBand
      ? 1
      : onHotspot && band != null
      ? 3
      : 2;

  String get networkAdvice {
    if (hosts.isEmpty) return 'A hotspot is fastest: files go straight from one device to the other. One shared Wi\u2011Fi works too.';
    if (onHotspot) {
      return slowBand
          ? 'To go faster, turn off Maximize Compatibility in Personal Hotspot on the iPhone. Then join again.'
          : 'This is the fastest way. Files go straight from one device to the other.';
    }
    if (isHotspot) return 'Join it on the other device. Files then go straight across, without a router in between.';
    return 'Files pass through the router, so everything is sent twice. With a hotspot they go straight across.';
  }
}

/// Three arcs, as many of them drawn strongly as the network is fast.
class NetworkMark extends StatelessWidget {
  const NetworkMark({super.key, required this.level, required this.palette});

  final int level;
  final Palette palette;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(end: level.toDouble()),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 500),
    curve: travel,
    builder: (_, value, _) => CustomPaint(size: const Size(24, 20), painter: _MarkPainter(value, palette)),
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.level, this.palette);

  final double level;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Pen(canvas, palette.ink, palette.paper);
    final c = Offset(size.width / 2, size.height - 3);
    for (var i = 0; i < 3; i++) {
      final arc = Path()..addArc(Rect.fromCircle(center: c, radius: 5.0 + i * 5), -pi * .76, pi * .52);
      pen
        ..alpha = .35
        ..line(arc, w: 1.2, dash: const [2, 2])
        ..alpha = 1
        ..line(arc, w: 2, to: (level - i).clamp(0.0, 1.0));
    }
    pen.fill(trace(circle(c.dx, c.dy, 1.8)), palette.ink);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.level != level || old.palette != palette;
}

/// The way the files take, how fast it can be, and what would be faster.
class NetworkSheet extends StatelessWidget {
  const NetworkSheet({super.key, required this.status, required this.palette, required this.onWifi, required this.onHotspot});

  final Status status;
  final Palette palette;
  final VoidCallback onWifi;
  final VoidCallback onHotspot;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final best = s.networkLevel == 3;
    final soft = TextStyle(color: palette.soft);
    void close() => Navigator.pop(context);
    void leave(VoidCallback to) {
      close();
      to();
    }

    return SheetBody(
      palette: palette,
      children: [
        Text(s.where, style: const TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8)),
        const SizedBox(height: 12),
        TweenAnimationBuilder(
          tween: Tween<double>(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
          duration: const Duration(milliseconds: 1100),
          builder: (_, t, _) => CustomPaint(size: const Size.fromHeight(116), painter: _WayPainter(s, palette, t)),
        ),
        const SizedBox(height: 14),
        for (final (name, value) in [
          if (s.band != null) ('Band', s.band!),
          if (s.frequency > 0 && s.linkSpeed > 0) ('Link speed', '${s.linkSpeed} Mb/s'),
        ])
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.ink, width: .9)),
            ),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(child: Text(name, style: soft)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(s.networkAdvice),
        const SizedBox(height: 8),
        if (s.isHotspot) ...[
          const Text('If it is slow, turn on 5 GHz in the hotspot settings, or turn off Extend compatibility.'),
          const SizedBox(height: 8),
          Text("The other device uses this phone's mobile data while it is joined.", style: soft),
          const SizedBox(height: 8),
        ] else if (!best) ...[
          const SizedBox(height: 10),
          _Choice(
            title: "Use this phone's hotspot",
            text: 'Best with a Mac or another computer. Turn it on, then join it there.',
            palette: palette,
            onTap: () => leave(onHotspot),
          ),
          _Choice(
            title: "Join the iPhone's hotspot",
            text: 'Best with an iPhone. Turn on Personal Hotspot there, then join it here.',
            palette: palette,
            onTap: () => leave(onWifi),
          ),
          Container(height: .9, color: palette.ink),
          const SizedBox(height: 14),
        ],
        Text(
          s.connected && !best
              ? 'Changing the network ends this connection.'
              : "Files aren't encrypted on the way, so use a network you trust.",
          style: soft,
        ),
        const SizedBox(height: 22),
        ButtonBar2(
          palette: palette,
          main: s.isHotspot
              ? BarButton(text: 'Hotspot settings', filled: true, onTap: () => leave(onHotspot))
              : BarButton(text: 'Close', filled: best, onTap: close),
          other: s.isHotspot ? BarButton(text: 'Close', filled: false, onTap: close) : null,
        ),
      ],
    );
  }
}

/// A way to go faster, with an arrow because it leads out of the app.
class _Choice extends StatelessWidget {
  const _Choice({required this.title, required this.text, required this.palette, required this.onTap});

  final String title;
  final String text;
  final Palette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.ink, width: .9)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(text, style: TextStyle(color: palette.soft)),
              ],
            ),
          ),
          const SizedBox(width: 14),
          CustomPaint(size: const Size(22, 12), painter: _ArrowPainter(palette)),
        ],
      ),
    ),
  );
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter(this.palette);

  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    Pen(canvas, palette.ink, palette.paper)
      ..line(trace([Offset(0, y), Offset(size.width - 6, y)], close: false), w: 1.4, butt: true)
      ..fill(trace([Offset(size.width, y), Offset(size.width - 9, y - 4), Offset(size.width - 9, y + 4)]), palette.ink);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.palette != palette;
}

/// Two devices and what lies between them: nothing, or a router.
class _WayPainter extends CustomPainter {
  _WayPainter(this.status, this.palette, this.t);

  final Status status;
  final Palette palette;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2 - 165, 0);
    final pen = Pen(canvas, palette.ink, palette.paper);
    final linked = status.hosts.isNotEmpty;
    drawDevice(pen, const Iso.lying(.46, 50, 24), Device.android);
    drawDevice(pen, const Iso.lying(.46, 294, 24), status.connected ? Device.of(status.device) : Device.iphone, solid: linked ? 1 : 0);
    if (!linked) return;
    double part(double from, double to) => penStroke.transform(seg(from, to, t));
    if (status.onHotspot || status.isHotspot) {
      _way(pen, const Offset(96, 64), const Offset(240, 64), part(.1, .8));
      return;
    }
    _router(pen, 165, 74);
    _way(pen, const Offset(94, 64), const Offset(129, 64), part(.1, .5));
    _way(pen, const Offset(201, 64), const Offset(240, 64), part(.5, .9));
  }

  void _way(Pen pen, Offset a, Offset b, double p) {
    if (p <= 0) return;
    final end = Offset.lerp(a, b, p)!;
    pen
      ..line(trace([a, end], close: false), w: 1.2, butt: true)
      ..fill(trace([end + const Offset(2, 0), end + const Offset(-8, -3.6), end + const Offset(-8, 3.6)]), pen.ink);
  }

  void _router(Pen pen, double x, double y) {
    final m = Iso.lying(.5, x - 13, y - 22);
    Path on(List<Offset> pts) => trace(pts.map((p) => m.at(p.dx, p.dy)));
    final body = on(rounded(0, 0, 92, 56, 8));
    for (final u in [16.0, 76.0]) {
      final foot = m.at(u, 4);
      pen.line(trace([foot, foot - const Offset(0, 32)], close: false), w: 2.2);
    }
    pen
      ..fill(body.shift(const Offset(0, 7)))
      ..line(body.shift(const Offset(0, 7)), w: 1.5);
    for (var d = 6.2; d > 0; d -= .8) {
      pen.fill(body.shift(Offset(0, d)));
    }
    pen
      ..fill(body)
      ..line(body, w: 1.6);
    for (final u in [18.0, 30.0, 42.0]) {
      pen.fill(on(circle(u, 42, 3)), pen.ink);
    }
  }

  @override
  bool shouldRepaint(_WayPainter old) => old.t != t || old.status != status || old.palette != palette;
}
