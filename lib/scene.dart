import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import 'drawing.dart';
import 'palette.dart';

/// Small pictures of files on this phone, shared by the drawing and the list.
class Thumbs {
  static const _phone = MethodChannel('hotspot_drop');

  /// About 35 MB of pictures. Whatever shows one keeps it, so only those out of sight are let go.
  static const _most = 240;

  /// Read at once, and waiting to be read. Longer than a few screens means that somebody scrolled past.
  static const _together = 4, _longest = 120;

  /// The picture used last is at the end.
  static final _known = <String, ui.Image?>{};
  static final _wanted = <String, Completer<ui.Image?>>{};
  static final _reading = <String, Completer<ui.Image?>>{};

  static bool knows(String uri) => _known.containsKey(uri);

  static ui.Image? now(String? uri) {
    if (!_known.containsKey(uri)) return null;
    return _known[uri!] = _known.remove(uri);
  }

  /// The last one asked for comes first, because that is what is on the screen now.
  /// Gives null without knowing the picture when it was passed over.
  static Future<ui.Image?> load(String uri) {
    if (_known.containsKey(uri)) return Future.value(now(uri));
    if (_reading[uri] case final busy?) return busy.future;
    final asked = _wanted[uri] = _wanted.remove(uri) ?? Completer();
    if (_wanted.length > _longest) _wanted.remove(_wanted.keys.first)!.complete(null);
    _next();
    return asked.future;
  }

  static void _next() {
    while (_reading.length < _together && _wanted.isNotEmpty) {
      final uri = _wanted.keys.last;
      _read(uri, _reading[uri] = _wanted.remove(uri)!);
    }
  }

  static Future<void> _read(String uri, Completer<ui.Image?> asked) async {
    ui.Image? image;
    try {
      final bytes = await _phone.invokeMethod<Uint8List>('thumbnail', uri);
      if (bytes != null) image = await decodeImageFromList(bytes);
    } catch (_) {
      // A file without a picture stays a line drawing.
    }
    _known[uri] = image;
    if (_known.length > _most) _known.remove(_known.keys.first);
    _reading.remove(uri);
    asked.complete(image);
    _next();
  }
}

/// One sheet on the drawing. [to] is where its file has got to: 0 on this phone, 1 on the other device.
class SheetInfo {
  const SheetInfo({required this.key, required this.name, this.uri, this.to = 0, this.arrived = false});

  final String key;
  final String name;
  final String? uri;
  final double to;

  /// Only a file that has arrived is shown in colour.
  final bool arrived;
}

/// Everything the drawing has to show at one moment.
class Moment {
  const Moment({
    this.device = Device.iphone,
    this.works = true,
    this.solid = false,
    this.linked = false,
    this.broken = false,
    this.waves = false,
    this.label,
    this.code,
    this.sheets = const [],
    this.incoming = true,
    this.filled = 0,
    this.job = false,
    this.moving = false,
  });

  final Device device;

  /// False when this phone itself can't receive.
  final bool works;
  final bool solid;
  final bool linked;

  /// Connected, but nothing gets through.
  final bool broken;

  /// The other device offers its hotspot.
  final bool waves;
  final String? label;

  /// An address to show as a QR code on the phone.
  final String? code;
  final List<SheetInfo> sheets;
  final bool incoming;

  /// How full the receiving device is, from 0 to 1.
  final double filled;

  /// The sheets are being sent, or have just been sent. New ones start on the sending device.
  final bool job;
  final bool moving;
}

const travel = Cubic(.45, 0, .1, 1);
const arrive = Cubic(.16, 1, .3, 1);
const penStroke = Cubic(.5, .05, .3, 1);

/// A value on its way to another. It can be sent somewhere else at any moment.
class _Glide {
  _Glide(this.value) : _from = value, to = value;

  double value, _from, to;
  double _time = 0, _length = 0;
  Curve _curve = Curves.linear;

  void go(double target, double seconds, Curve curve, [double delay = 0]) {
    if (target == to) return;
    _from = value;
    to = target;
    _time = -delay;
    _length = seconds;
    _curve = curve;
  }

  void jump() => value = _from = to;

  bool advance(double dt) {
    if (value == to) return false;
    _time += dt;
    final p = (_time / _length).clamp(0.0, 1.0);
    value = p >= 1 ? to : lerp(_from, to, _curve.transform(p));
    return true;
  }
}

class _Spring {
  _Spring(this.stiffness, this.damping);

  final double stiffness, damping;
  double value = 0, speed = 0, to = 0;

  bool advance(double dt) {
    speed += ((to - value) * stiffness - speed * damping) * dt;
    value += speed * dt;
    if ((to - value).abs() + speed.abs() * .05 > .02) return true;
    value = to;
    speed = 0;
    return false;
  }
}

class _Sheet {
  _Sheet(this.info, this.seed);

  SheetInfo info;
  final int seed;
  double place = 0, speed = 0;

  /// How high it lies in the pile on each device, in sheets.
  final level = [0.0, 0.0], levelTo = [0.0, 0.0];

  int get side => place < .5 ? 0 : 1;
  bool flying = false;
  double sinceLanding = 9;
  final enter = _Glide(1), exit = _Glide(0), colour = _Glide(0);

  /// On its way to this picture frame in the file list.
  Rect Function()? frame;
  final toFrame = _Glide(0);
  VoidCallback? onFramed;
}

/// Moves the drawing from one state to the next. Sheets follow the real progress of their files.
class Scene extends ChangeNotifier {
  Moment view = const Moment();
  bool _first = true;

  /// Reduced motion: every change is immediate.
  bool still = false;

  /// Called when something may need animating.
  VoidCallback? onWake;

  final _turn = _Glide(0), _code = _Glide(0), _solid = _Glide(0), _works = _Glide(1), _link = _Glide(0);
  final _label = _Glide(0), _waves = _Glide(0), _traced = _Glide(1), _filled = _Glide(0), _wind = _Glide(0);
  final _dip = [_Spring(270, 14), _Spring(270, 14)];
  final _lean = _Spring(130, 10);
  final _sheets = <_Sheet>[];
  String? _labelText;
  QrImage? _qr;
  String? _qrText;
  bool _filledHere = true;
  double _clock = 0, _nextLaunch = 0;

  /// Height of the drawing, in units.
  double get height => 350 + 84 * _turn.value;

  /// Every sheet is where its file is.
  bool get landed => _sheets.every((s) => s.place == s.info.to);

  @visibleForTesting
  List<(String, double)> get places => [for (final s in _sheets) (s.info.key, s.place)];

  void _wake() {
    if (still) {
      settle();
      notifyListeners();
    }
    onWake?.call();
  }

  set tilt(double value) {
    final to = (value * 1.6).clamp(-1.6, 1.6);
    // Sensor noise must not keep the screen redrawing.
    if ((to - _lean.to).abs() < .12 || _sheets.length < 2) return;
    _lean.to = to;
    _wake();
  }

  void show(Moment next) {
    final from = view;
    view = next;
    _turn.go(next.code != null ? 1 : 0, 1, travel);
    _code.go(next.code != null ? 1 : 0, next.code != null ? 1.05 : .3, Curves.linear, next.code != null ? .3 : 0);
    if (next.code != null && next.code != _qrText) {
      _qrText = next.code;
      _qr = QrImage(QrCode.fromData(data: next.code!, errorCorrectLevel: QrErrorCorrectLevel.M));
    }
    if (next.device != from.device && !_first) {
      _traced
        ..value = 0
        ..to = 0
        ..go(1, .7, penStroke);
    }
    _solid.go(next.solid ? 1 : 0, next.solid ? .95 : .7, next.solid ? penStroke : travel);
    _works.go(next.works ? 1 : 0, .7, penStroke);
    _link.go(next.linked ? 1 : 0, next.linked ? .5 : .2, next.linked ? penStroke : Curves.easeIn, next.linked ? .7 : 0);
    _waves.go(next.waves ? 1 : 0, next.waves ? .9 : .2, penStroke, next.waves ? .3 : 0);
    _wind.go(next.moving ? 1 : 0, .5, Curves.easeOut);
    if (next.label != null) _labelText = next.label;
    _label.go(next.label == null ? 0 : 1, next.label == null ? .2 : .6, Curves.linear, next.label == null ? 0 : .6);
    if (next.filled > 0) _filledHere = next.incoming;
    _filled.go(next.filled, next.filled < _filled.to ? .5 : .55, next.filled < _filled.to ? travel : Curves.linear);
    _place(next);
    if (_first) settle();
    _first = false;
    _wake();
    notifyListeners();
  }

  void _place(Moment next) {
    final free = _sheets.where((s) => s.frame == null && s.exit.to == 0).toList();
    final count = next.sheets.length;
    for (final (i, info) in next.sheets.indexed) {
      final old =
          free.where((s) => s.info.key == info.key).firstOrNull ??
          free.where((s) => info.uri != null && s.info.uri == info.uri).firstOrNull;
      final sheet = old ?? _Sheet(info, i);
      // The first sheet to leave lies on top of its pile, and at the bottom of the new one.
      final low = i.toDouble(), high = (count - 1 - i).toDouble();
      sheet.levelTo
        ..[0] = next.incoming ? low : high
        ..[1] = next.incoming ? high : low;
      if (old == null) {
        sheet
          ..place = next.job && !_first ? (next.incoming ? 1 : 0) : info.to
          ..level.setAll(0, sheet.levelTo)
          ..enter.value = 0
          ..enter.to = 0
          ..enter.go(1, .5, arrive, .05 * min(i, 12));
        _sheets.add(sheet);
      } else {
        free.remove(old);
      }
      sheet.info = info;
      final uri = info.uri;
      if (uri != null && Thumbs.now(uri) == null) {
        Thumbs.load(uri).then((image) {
          if (image != null) _wake();
        });
      }
    }
    for (final s in free) {
      s.exit.go(1, .22, Curves.easeIn);
    }
  }

  bool holds(String? uri) => uri != null && _sheets.any((s) => s.info.uri == uri && s.frame == null && s.exit.to == 0);

  /// Sends a sheet from its pile into the file list, where [frame] is its picture on this drawing.
  void lay(String uri, Rect Function() frame, int order, VoidCallback done) {
    final sheet = _sheets.lastWhere((s) => s.info.uri == uri && s.frame == null);
    sheet
      ..frame = frame
      ..onFramed = done
      ..toFrame.go(1, .72, travel, order * .12);
    onWake?.call();
  }

  void settle() {
    for (final g in [_turn, _code, _solid, _works, _link, _label, _waves, _traced, _filled, _wind]) {
      g.jump();
    }
    for (final d in [..._dip, _lean]) {
      d
        ..value = d.to
        ..speed = 0;
    }
    for (final s in [..._sheets]) {
      s
        ..place = s.info.to
        ..speed = 0
        ..flying = false
        ..level.setAll(0, s.levelTo)
        ..sinceLanding = 9;
      if (_colourable(s)) s.colour.to = 1;
      for (final g in [s.enter, s.exit, s.colour, s.toFrame]) {
        g.jump();
      }
      if (s.exit.value == 1 || s.frame != null) {
        _sheets.remove(s);
        s.onFramed?.call();
      }
    }
  }

  bool _colourable(_Sheet s) => s.info.arrived && Thumbs.now(s.info.uri) != null;

  /// Returns false when everything has come to rest.
  bool advance(double elapsed) {
    if (elapsed <= 0) return true; // The first frame only starts the clock.
    var busy = false;
    for (var left = min(elapsed, .05); left > 0; left -= 1 / 120) {
      busy = _step(min(left, 1 / 120));
    }
    notifyListeners();
    return busy;
  }

  bool _step(double dt) {
    var busy = false;
    _clock += dt;
    for (final g in [_turn, _code, _solid, _works, _link, _label, _waves, _traced, _filled, _wind]) {
      if (g.advance(dt)) busy = true;
    }
    for (final s in [..._dip, _lean]) {
      if (s.advance(dt)) busy = true;
    }
    for (final s in [..._sheets]) {
      for (final g in [s.enter, s.exit, s.colour, s.toFrame]) {
        if (g.advance(dt)) busy = true;
      }
      if (s.exit.value == 1) _sheets.remove(s);
      if (s.frame != null && s.toFrame.value == 1) {
        _sheets.remove(s);
        s.onFramed?.call();
      }
      for (var i = 0; i < 2; i++) {
        final off = s.levelTo[i] - s.level[i];
        if (off == 0) continue;
        s.level[i] = off.abs() < .01 ? s.levelTo[i] : s.level[i] + off * (1 - exp(-11 * dt));
        busy = true;
      }
      if (s.sinceLanding < 1.2) {
        s.sinceLanding += dt;
        busy = true;
      }
      final to = s.info.to;
      if (s.place == to) {
        if (_colourable(s) && s.colour.to == 0) {
          s.colour.go(1, .5, travel, s.sinceLanding < 1 ? .22 : 0);
          busy = true;
        }
        continue;
      }
      busy = true;
      if (!s.flying) {
        // Sheets leave one after another, however many files finished at once.
        if (s.enter.value < 1 || _clock < _nextLaunch) continue;
        _nextLaunch = _clock + .15;
        s.flying = true;
      }
      s.speed += ((to - s.place) * 34 - s.speed * 11.7) * dt;
      var move = s.speed * dt;
      final ends = to == 0 || to == 1;
      if (ends && (to - s.place).abs() < .14) move = (to - s.place).sign * max(move.abs(), .55 * dt);
      final before = to - s.place;
      s.place += move;
      final after = to - s.place;
      if (ends && (before * after <= 0 || after.abs() < .002)) {
        s
          ..place = to
          ..speed = 0
          ..flying = false
          ..sinceLanding = 0;
        _dip[to.round()].speed += 46;
      } else if (after.abs() < .0005 && s.speed.abs() < .002) {
        // Held in the air: its file is on the way, and nothing is moving now.
        s
          ..place = to
          ..speed = 0;
      }
    }
    if (_wind.value > 0 && _sheets.any((s) => s.flying)) busy = true;
    return busy;
  }

  // ------------------------------------------------------------------ painting

  double get _pileAlpha => 1 - (_turn.value * 5).clamp(0.0, 1.0);

  Paper _paper(_Sheet s) {
    final p = s.place.clamp(0.0, 1.0), air = sin(pi * p);
    final here = Device.android.pile(thisPhone), there = view.device.pile(view.device.place);
    Offset top(Offset pile, int side) {
      final level = s.level[side];
      return pile + Offset(_lean.value * level, _dip[side].value * (.4 + .05 * level) - level * 6.2);
    }

    final a = top(here, 0), b = top(there, 1);
    final drop = (1 - s.enter.value) * -26 + s.exit.value * 7;
    final settle = -11 * exp(-7 * s.sinceLanding) * cos(17 * s.sinceLanding);
    return Paper(
      lerp(a.dx, b.dx, p),
      lerp(a.dy, b.dy, p) - 208 * p * (1 - p) + drop,
      k: 1.02 + .1 * air,
      turn: -.3 * air,
      bend: 15 * sin(2 * pi * p) + (s.sinceLanding < 1 ? settle : 0),
      wave: 1.9 * air * _wind.value,
      phase: _clock * 13,
    );
  }

  void _drawSheet(Pen pen, _Sheet s, Paper paper) =>
      drawSheet(pen, paper, art: Art.of(s.info.name), seed: s.seed, image: Thumbs.now(s.info.uri), colour: s.colour.value);

  void paint(Canvas canvas, Color ink, Color paper) {
    final pen = Pen(canvas, ink, paper);
    final q = _turn.value;
    final me = Iso.mix(thisPhone, facing, q).moved(0, _dip[0].value * (1 - q));
    drawDevice(
      pen,
      me,
      Device.android,
      solid: _works.value,
      edge: 1 - seg(.86, .99, q),
      filled: _filledHere ? _filled.value : 0,
      inside: () => _drawCode(pen, me),
    );
    if (q < 1) {
      final other = view.device.place.moved(330 * q, 120 * q + _dip[1].value);
      drawDevice(pen, other, view.device, solid: _solid.value, traced: _traced.value, filled: _filledHere ? 0 : _filled.value);
      if (_waves.value > 0) _drawWaves(pen, other);
    }
    drawMeasure(pen, _link.value * (1 - q), broken: view.broken);
    _drawLabel(pen);
    final alpha = _pileAlpha;
    if (alpha <= 0) return;
    // What is higher in a pile covers what is lower, and anything in the air covers both piles.
    final resting = [
      for (final s in _sheets)
        if (s.frame == null && !s.flying) s,
    ]..sort((a, b) => a.level[a.side].compareTo(b.level[b.side]));
    for (final s in resting.followedBy(_sheets.where((s) => s.frame == null && s.flying))) {
      pen.alpha = alpha * (1 - s.exit.value) * (s.enter.value * 2).clamp(0.0, 1.0);
      _drawSheet(pen, s, _paper(s));
    }
  }

  /// Sheets on their way into the list. Painted above the words they pass.
  void paintLaying(Canvas canvas, Color ink, Color paper) {
    final pen = Pen(canvas, ink, paper);
    for (final s in _sheets) {
      if (s.frame == null) continue;
      final from = _paper(s), to = s.frame!(), p = s.toFrame.value, air = sin(pi * p);
      _drawSheet(
        pen,
        s,
        Paper(
          lerp(from.x, to.center.dx, p),
          lerp(from.y, to.center.dy, p) - 60 * air,
          k: lerp(from.k, to.width / 74, p),
          bend: s.colour.value > 0 ? 0 : 10 * air,
          face: p,
        ),
      );
    }
  }

  void _drawCode(Pen pen, Iso m) {
    final image = _qr;
    if (image == null || _code.value <= 0) return;
    final n = image.moduleCount, u = 68 / n;
    final modules = Path();
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (!image.isDark(y, x)) continue;
        final far = Offset(x - n / 2, y - n / 2).distance / (n * .72);
        final size = arrive.transform((_code.value * 1.9 - far * .9).clamp(0.0, 1.0));
        if (size <= 0) continue;
        final cx = 16 + (x + .5) * u, cy = 50 + (y + .5) * u, h = u * .515 * size;
        modules.addPolygon([m.at(cx - h, cy - h), m.at(cx + h, cy - h), m.at(cx + h, cy + h), m.at(cx - h, cy + h)], true);
      }
    }
    pen.fill(modules, pen.ink);
  }

  void _drawWaves(Pen pen, Iso m) {
    final c = m.at(50, 40) - const Offset(0, 34);
    for (final (i, r) in const [16.0, 30.0, 44.0].indexed) {
      final arc = Path()..addArc(Rect.fromCircle(center: c, radius: r), -pi * .78, pi * .56);
      pen.line(arc, w: 1.6, to: seg(i * .2, i * .2 + .6, _waves.value));
    }
    pen.fill(trace(circle(c.dx, c.dy, 3)), pen.ink.withValues(alpha: seg(0, .2, _waves.value)));
  }

  void _drawLabel(Pen pen) {
    final p = _label.value;
    if (p <= 0 || _labelText == null) return;
    pen.line(
      trace(const [Offset(258, 334), Offset(282, 402), Offset(292, 402)], close: false),
      w: .9,
      to: penStroke.transform((p * 1.6).clamp(0.0, 1.0)),
      butt: true,
    );
    final text = TextPainter(
      text: TextSpan(
        text: _labelText,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 14,
          color: pen.ink.withValues(alpha: seg(.5, 1, p)),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    text
      ..paint(pen.canvas, Offset(297, 402 - text.height / 2))
      ..dispose();
  }
}

/// Paints the scene across its full width. Things may leave its box: the phone grows to the size of the screen.
class ScenePainter extends CustomPainter {
  ScenePainter(this.scene, this.scale, this.colours) : super(repaint: Listenable.merge([scene, colours]));

  /// The drawing starts this many units below the top of the 390 by 844 screen it was composed for.
  static const above = 96.0;

  final Scene scene;
  final double scale;
  final Animation<Palette> colours;

  static Offset origin(Size size, double scale) => Offset((size.width - 390 * scale) / 2, -above * scale);

  @override
  void paint(Canvas canvas, Size size) {
    final o = origin(size, scale);
    canvas
      ..save()
      ..translate(o.dx, o.dy)
      ..scale(scale);
    scene.paint(canvas, colours.value.ink, colours.value.paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(ScenePainter old) => old.scale != scale;
}

/// The sheets that are being laid into the list, above everything else. [box] is the drawing they come from.
class LayingPainter extends CustomPainter {
  LayingPainter(this.scene, this.box, this.scale, this.colours) : super(repaint: scene);

  final Scene scene;
  final GlobalKey box;
  final double scale;
  final Animation<Palette> colours;

  @override
  void paint(Canvas canvas, Size size) {
    final drawing = box.currentContext?.findRenderObject();
    if (drawing is! RenderBox || !drawing.attached) return;
    final o = drawing.localToGlobal(ScenePainter.origin(drawing.size, scale));
    canvas
      ..save()
      ..translate(o.dx, o.dy)
      ..scale(scale);
    scene.paintLaying(canvas, colours.value.ink, colours.value.paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(LayingPainter old) => old.scale != scale;
}
