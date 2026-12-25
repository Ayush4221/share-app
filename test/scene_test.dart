import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotspot_drop/scene.dart';
import 'package:qr/qr.dart';

double _run(Scene scene, {double limit = 8}) {
  var time = 0.0;
  while (scene.advance(1 / 60)) {
    time += 1 / 60;
    expect(time, lessThan(limit), reason: 'the drawing should come to rest');
  }
  return time;
}

Moment _job(List<double> gone, {bool incoming = true, bool moving = true}) => Moment(
  solid: true,
  linked: true,
  job: true,
  moving: moving,
  incoming: incoming,
  filled: gone.reduce((a, b) => a + b) / gone.length,
  sheets: [for (final (i, g) in gone.indexed) SheetInfo(key: '$i', name: '$i.jpg', to: incoming ? 1 - g : g, arrived: g == 1)],
);

void main() {
  testWidgets('the turned phone shows exactly the modules of a valid QR code', (tester) async {
    const url = 'http://172.20.10.2:8080/k7mq2xw9hd4p/';
    final scene = Scene()..show(const Moment(solid: false));
    _run(scene);
    scene.show(const Moment(code: url));
    _run(scene);
    final image = QrImage(QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M));
    final n = image.moduleCount;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
    scene.paint(canvas, Colors.black, Colors.white);
    final pixels = await tester.runAsync(() async {
      final picture = await recorder.endRecording().toImage(390, 844);
      return (await picture.toByteData())!;
    });
    bool dark(double x, double y) => pixels!.getUint8((y.round() * 390 + x.round()) * 4) < 128;
    const side = 68 * 4.137, left = -12 + 16 * 4.137, top = 50 * 4.137;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        expect(dark(left + (c + .5) * side / n - .5, top + (r + .5) * side / n - .5), image.isDark(r, c), reason: 'row $r column $c');
      }
    }
    for (var x = 5.0; x < 385; x++) {
      expect(dark(x, top - side / n * 4), isFalse, reason: 'cameras need an empty margin');
    }
  });

  test('sheets follow their files, and land one after another', () {
    final scene = Scene()..show(const Moment(solid: true, linked: true));
    scene.show(_job([0, 0, 0]));
    for (var i = 0; i < 60; i++) {
      scene.advance(1 / 60);
    }
    expect(scene.places.map((p) => p.$2), everyElement(1), reason: 'all wait on the sending device');
    scene.show(_job([.5, 0, 0]));
    for (var i = 0; i < 120; i++) {
      scene.advance(1 / 60);
    }
    expect(scene.places[0].$2, closeTo(.5, .02));
    expect(scene.places[1].$2, 1);
    scene.show(_job([1, 1, 1]));
    for (var i = 0; i < 8; i++) {
      scene.advance(1 / 60);
    }
    expect(scene.places[2].$2, 1, reason: 'the last sheet has not left yet');
    expect(scene.landed, isFalse);
    scene.show(_job([1, 1, 1], moving: false));
    expect(_run(scene), lessThan(4));
    expect(scene.landed, isTrue);
    expect(scene.places.map((p) => p.$2), everyElement(0));
  });

  test('a paused file hangs still, and disconnecting clears the sheets', () {
    final scene = Scene()..show(const Moment(solid: true, linked: true));
    scene.show(_job([.4, 0], incoming: false));
    for (var i = 0; i < 90; i++) {
      scene.advance(1 / 60);
    }
    scene.show(_job([.4, 0], incoming: false, moving: false));
    _run(scene);
    expect(scene.places.first.$2, closeTo(.4, .001));
    scene.show(const Moment());
    _run(scene);
    expect(scene.places, isEmpty);
  });

  test('changing its mind half way never makes the drawing jump', () {
    final scene = Scene()..show(const Moment());
    scene.show(const Moment(code: 'http://10.0.0.1/a/'));
    var last = scene.height;
    for (var i = 0; i < 200; i++) {
      if (i == 25) scene.show(const Moment());
      if (i == 40) scene.show(const Moment(code: 'http://10.0.0.1/b/'));
      scene.advance(1 / 60);
      expect((scene.height - last).abs(), lessThan(8));
      last = scene.height;
    }
  });

  test('with reduced motion every change is immediate', () {
    final scene = Scene()
      ..still = true
      ..show(const Moment());
    scene.show(_job([1, .5]));
    expect(scene.places.map((p) => p.$2), [0, .5]);
    expect(scene.advance(1 / 60), isFalse);
  });
}
