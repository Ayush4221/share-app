import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The drawn world: two devices, sheets of paper, and one pen. Everything here is a pure
/// function of its arguments. Units are a screen 390 wide.

double lerp(double a, double b, double p) => a + (b - a) * p;
double seg(double a, double b, double t) => ((t - a) / (b - a)).clamp(0.0, 1.0);

/// How flat things lie on the drawing: u runs right and down, v runs left and down, z goes up.
class Iso {
  const Iso(this.a, this.b, this.c, this.d, this.x, this.y);
  const Iso.lying(double k, this.x, this.y) : a = .86 * k, b = .2 * k, c = -.5 * k, d = .52 * k;

  final double a, b, c, d, x, y;

  Offset at(double u, double v, [double z = 0]) => Offset(a * u + c * v + x, b * u + d * v + y - z);
  Iso moved(double dx, double dy) => Iso(a, b, c, d, x + dx, y + dy);
  static Iso mix(Iso m, Iso n, double p) => Iso(
    lerp(m.a, n.a, p),
    lerp(m.b, n.b, p),
    lerp(m.c, n.c, p), //
    lerp(m.d, n.d, p),
    lerp(m.x, n.x, p),
    lerp(m.y, n.y, p),
  );
}

enum Device {
  android,
  iphone,
  tablet,
  laptop;

  /// From the name in [Status.device].
  static Device of(String name) => switch (name) {
    'Android phone' => android,
    'iPad' => tablet,
    'Mac' || 'Windows computer' => laptop,
    _ => iphone,
  };

  /// Where the other device lies on the drawing.
  Iso get place => this == laptop ? const Iso.lying(.92, 252, 300) : const Iso.lying(1.04, 288, 262);

  /// Where sheets are stacked on it.
  Offset pile(Iso m) => this == laptop ? m.at(75, 60) - const Offset(0, 6) : m.at(50, 76) - const Offset(0, 14);
}

const thisPhone = Iso.lying(1.08, 138, 226);

/// The same phone turned to face you, exactly as large as the screen.
const facing = Iso(4.137, 0, 0, 4.137, -12, 0);

class Pen {
  Pen(this.canvas, this.ink, this.paper);

  final Canvas canvas;
  final Color ink;
  final Color paper;
  double alpha = 1;

  Color _of(Color c) => alpha >= 1 ? c : c.withValues(alpha: c.a * alpha.clamp(0.0, 1.0));

  void fill(Path path, [Color? color]) => canvas.drawPath(path, Paint()..color = _of(color ?? paper));

  /// Draws the part of [path] between [from] and [to], as a pen would.
  void line(Path path, {double w = 1.5, double from = 0, double to = 1, List<double>? dash, bool butt = false}) {
    if (to <= from || alpha <= 0) return;
    final paint = Paint()
      ..color = _of(ink)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = butt || dash != null ? StrokeCap.butt : StrokeCap.round;
    if (from <= 0 && to >= 1 && dash == null) {
      canvas.drawPath(path, paint);
      return;
    }
    final out = Path();
    for (final m in path.computeMetrics()) {
      final end = m.length * to;
      if (dash == null) {
        out.addPath(m.extractPath(m.length * from, end), Offset.zero);
      } else {
        for (var d = m.length * from; d < end; d += dash[0] + dash[1]) {
          out.addPath(m.extractPath(d, min(d + dash[0], end)), Offset.zero);
        }
      }
    }
    canvas.drawPath(out, paint);
  }
}

Path trace(Iterable<Offset> points, {bool close = true}) => Path()..addPolygon(points.toList(), close);

List<Offset> rounded(double x, double y, double w, double h, double r) => [
  for (final (cx, cy, a) in [(x + r, y + r, pi), (x + w - r, y + r, -pi / 2), (x + w - r, y + h - r, 0.0), (x + r, y + h - r, pi / 2)])
    for (var i = 0; i <= 8; i++) Offset(cx + r * cos(a + i * pi / 16), cy + r * sin(a + i * pi / 16)),
];

List<Offset> circle(double x, double y, double r, [int n = 22]) => [
  for (var i = 0; i < n; i++) Offset(x + r * cos(i / n * 2 * pi), y + r * sin(i / n * 2 * pi)),
];

/// A device. The part of its outline up to [solid] is a real line, the rest is dashes: nobody there.
/// [filled] is hatched from the bottom, exactly as far as the job has come.
void drawDevice(
  Pen pen,
  Iso m,
  Device device, {
  double solid = 1,
  double traced = 1,
  double edge = 1,
  double filled = 0,
  VoidCallback? inside,
}) {
  if (device == Device.laptop) return _drawLaptop(pen, m, solid: solid, traced: traced, filled: filled);
  Path on(List<Offset> pts) => trace(pts.map((p) => m.at(p.dx, p.dy)));
  final r = device == Device.android ? 15.0 : 18.0;
  final body = on(rounded(0, 0, 100, 204, r)), glass = on(rounded(4, 4, 92, 196, r - 4));
  final lens = switch (device) {
    Device.android => on(circle(50, 13, 2.6)),
    Device.iphone => on(rounded(37, 10, 26, 7.5, 3.7)),
    _ => null,
  };
  if (solid < 1) {
    pen.line(body, w: 1.35, dash: const [6, 5], from: solid, to: traced);
    if (lens != null) pen.line(lens, w: .9, dash: const [3, 3], from: solid, to: traced);
  }
  if (solid > 0) {
    final deep = 9 * (m.b / .212).clamp(0.0, 1.0) * seg(.55, 1, solid);
    if (deep > .3) {
      final low = body.shift(Offset(0, deep));
      pen.fill(low);
      pen.line(low, w: 1.5);
      for (var d = deep - .8; d > 0; d -= .8) {
        pen.fill(body.shift(Offset(0, d)));
      }
    }
    if (solid >= 1) pen.fill(body);
    final before = pen.alpha;
    pen.alpha *= edge;
    pen.line(body, w: 1.6, to: solid);
    pen.line(glass, w: .9, to: solid);
    if (lens != null) pen.line(lens, w: .9, to: solid);
    pen.alpha = before;
  }
  if (filled > 0) _hatch(pen, glass, m.at, 100, 200, lerp(200, 28, filled));
  inside?.call();
}

void _drawLaptop(Pen pen, Iso m, {required double solid, required double traced, required double filled}) {
  Path base(List<Offset> pts) => trace(pts.map((p) => m.at(p.dx, p.dy)));
  Offset up(double u, double v) => m.at(u, -.17 * (98 - v), (98 - v) * .92); // v runs down the open screen
  Path lid(List<Offset> pts) => trace(pts.map((p) => up(p.dx, p.dy)));
  final screen = lid(rounded(0, 0, 150, 98, 7)), glass = lid(rounded(5, 5, 140, 86, 4));
  final deck = base(rounded(0, 0, 150, 106, 8));
  final keys = base(rounded(14, 9, 122, 46, 3)), pad = base(rounded(51, 64, 48, 32, 3));
  if (solid < 1) {
    pen.line(screen, w: 1.35, dash: const [6, 5], from: solid, to: traced);
    pen.line(deck, w: 1.35, dash: const [6, 5], from: solid, to: traced);
  }
  if (solid <= 0) return;
  if (solid >= 1) pen.fill(screen);
  pen.line(screen, w: 1.6, to: solid);
  pen.line(glass, w: .9, to: solid);
  if (filled > 0) _hatch(pen, glass, up, 150, 92, lerp(92, 6, filled));
  final deep = 6 * seg(.55, 1, solid);
  if (deep > .3) {
    final low = deck.shift(Offset(0, deep));
    pen.fill(low);
    pen.line(low, w: 1.5);
    for (var d = deep - .8; d > 0; d -= .8) {
      pen.fill(deck.shift(Offset(0, d)));
    }
  }
  if (solid >= 1) pen.fill(deck);
  pen.line(deck, w: 1.6, to: solid);
  pen.line(keys, w: .9, to: solid);
  for (var r = 1; r < 4; r++) {
    pen.line(trace([m.at(14, 9 + r * 11.5), m.at(136, 9 + r * 11.5)], close: false), w: .6, to: solid);
  }
  pen.line(pad, w: .9, to: solid);
}

void _hatch(Pen pen, Path glass, Offset Function(double, double) at, double wide, double low, double top) {
  pen.canvas.save();
  pen.canvas.clipPath(glass);
  pen.canvas.clipPath(trace([at(0, top), at(wide, top), at(wide, low + 4), at(0, low + 4)]));
  final lines = Path();
  for (var y = -40.0; y < low + wide; y += 5) {
    final a = at(-10, y), b = at(wide + 10, y - .62 * (wide + 20));
    lines
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy);
  }
  pen.line(lines, w: .8);
  pen.canvas.restore();
  pen.line(trace([at(4, top), at(wide - 4, top)], close: false), w: 1.2);
}

/// The line between the devices: the connection itself. Dashed while nothing gets through.
void drawMeasure(Pen pen, double p, {bool broken = false}) {
  if (p <= 0) return;
  const a = 62.0, b = 294.0, y = 424.0, mid = (a + b) / 2;
  final l = lerp(mid, a, p), r = lerp(mid, b, p);
  pen.line(trace([Offset(l, y), Offset(r, y)], close: false), w: 1.1, butt: true, dash: broken ? const [6, 5] : null);
  for (final (x, d) in [(l, 1.0), (r, -1.0)]) {
    pen.fill(trace([Offset(x, y), Offset(x + 9 * d, y - 3.4), Offset(x + 9 * d, y + 3.4)]), pen.ink);
  }
  if (p > .8) {
    for (final x in [a, b]) {
      pen.line(trace([Offset(x, y + 9), Offset(x, y - 9 - 12 * seg(.8, 1, p))], close: false), w: .8, butt: true);
    }
  }
}

/// A sheet of paper, 74 by 96, somewhere on the drawing. It can lie flat on a device, bend in
/// the air, or face you ([face] 1) as it does in the file list.
class Paper {
  const Paper(this.x, this.y, {this.k = 1.02, this.turn = 0, this.bend = 0, this.wave = 0, this.phase = 0, this.face = 0});

  final double x, y, k, turn, bend, wave, phase, face;

  (double, double, double, double) get _m {
    final a = lerp(.86, 1, face), b = lerp(.2, 0, face), c = lerp(-.5, 0, face), d = lerp(.52, 1, face);
    final co = cos(turn), si = sin(turn);
    return (k * (a * co + c * si), k * (b * co + d * si), k * (c * co - a * si), k * (d * co - b * si));
  }

  Offset at(double u, double v) {
    final (a, b, c, d) = _m;
    final p = u - 37, q = v - 48;
    final z = bend * (q / 48 * q / 48 - .33) + wave * sin(v * .075 + phase);
    return Offset(x + a * p + c * q, y + b * p + d * q - z);
  }

  Matrix4 get matrix {
    final (a, b, c, d) = _m;
    return Matrix4(a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, x - a * 37 - c * 48, y - b * 37 - d * 48, 0, 1);
  }
}

enum Art {
  picture,
  video,
  sound,
  text;

  static Art of(String name) => switch (extension(name).toLowerCase()) {
    'jpg' || 'jpeg' || 'png' || 'heic' || 'heif' || 'gif' || 'webp' || 'avif' || 'dng' || 'tiff' => picture,
    'mov' || 'mp4' || 'm4v' || 'mkv' || 'avi' || 'webm' || '3gp' => video,
    'mp3' || 'm4a' || 'wav' || 'aac' || 'flac' || 'ogg' || 'opus' => sound,
    _ => text,
  };

  static String extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1);
  }
}

List<Offset> _box(double x, double y, double w, double h) => [Offset(x, y), Offset(x + w, y), Offset(x + w, y + h), Offset(x, y + h)];
List<Offset> _hill(double Function(double) f) => [
  for (var i = 0; i < 23; i++) Offset(4 + i * 3, f(4 + i * 3)),
  const Offset(70, 92),
  const Offset(4, 92),
];

final _frame = _box(4, 4, 66, 88);
final _pictures = [
  [
    _frame, circle(52, 24, 7), //
    const [Offset(4, 52), Offset(20, 30), Offset(33, 48), Offset(46, 36), Offset(70, 58), Offset(70, 92), Offset(4, 92)],
    _hill((x) => 62 + 5 * sin(x / 9)), _hill((x) => 78 + 1.5 * sin(x / 5)),
  ],
  [_frame, circle(37, 46, 14), _hill((_) => 56), _hill((x) => 70 + 2 * sin(x / 5)), _hill((x) => 81 + 2 * sin(x / 6 + 2))],
  [_frame, circle(54, 19, 5), _box(8, 44, 14, 48), _box(46, 36, 15, 56), _box(22, 28, 17, 64), _box(39, 58, 9, 34)],
  [_frame, circle(28, 32, 17), circle(28, 32, 13), circle(51, 60, 15), circle(51, 60, 11.5), circle(23, 73, 11)],
];

/// [colour] sweeps the real picture over the line drawing, from the near edge to the far one.
void drawSheet(Pen pen, Paper paper, {Art art = Art.picture, int seed = 0, ui.Image? image, double colour = 0}) {
  Path to(Iterable<Offset> pts, {bool close = true}) => trace(pts.map((p) => paper.at(p.dx, p.dy)), close: close);
  final edge = to([
    for (var k = 0; k < 8; k++) Offset(k / 8 * 74, 0),
    for (var k = 0; k < 10; k++) Offset(74, k / 10 * 96),
    for (var k = 0; k < 8; k++) Offset(74 - k / 8 * 74, 96),
    for (var k = 0; k < 10; k++) Offset(0, 96 - k / 10 * 96),
  ]);
  pen.fill(edge);
  pen.line(edge, w: 1.3);
  final shown = image == null ? 0.0 : colour;
  if (shown < 1) {
    void shape(List<Offset> pts) {
      final path = to(pts);
      pen.fill(path);
      pen.line(path, w: .85);
    }

    switch (art) {
      case Art.picture:
        _pictures[seed % _pictures.length].forEach(shape);
      case Art.video:
        shape(_frame);
        shape(circle(37, 48, 19));
        shape(const [Offset(31, 37), Offset(48, 48), Offset(31, 59)]);
      case Art.sound:
        for (final (i, h) in const [14.0, 30.0, 52.0, 38.0, 60.0, 26.0, 40.0, 16.0].indexed) {
          pen.line(to([Offset(13 + i * 7, 48 - h / 2), Offset(13 + i * 7, 48 + h / 2)], close: false), w: 1.6);
        }
      case Art.text:
        pen.line(to(const [Offset(12, 16), Offset(44, 16)], close: false), w: 1.8);
        for (var i = 0; i < 7; i++) {
          pen.line(to([Offset(12, 30.0 + i * 8), Offset(i == 6 ? 40 : 62, 30.0 + i * 8)], close: false), w: .85);
        }
    }
  }
  if (shown <= 0) return;
  final canvas = pen.canvas..save();
  canvas.transform(paper.matrix.storage);
  canvas.clipRect(Rect.fromLTRB(4, lerp(92, 4, shown), 70, 92));
  const room = Size(66, 88);
  final whole = Size(image!.width.toDouble(), image.height.toDouble());
  final part = applyBoxFit(BoxFit.cover, whole, room).source;
  canvas.drawImageRect(
    image,
    Alignment.center.inscribe(part, Offset.zero & whole),
    const Offset(4, 4) & room,
    Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, pen.alpha.clamp(0.0, 1.0)),
  );
  canvas.restore();
}
