// The Mac window at the size it opens with. SHOTS=1 also saves pictures in build/shots.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotspot_drop/controls.dart';
import 'package:hotspot_drop/mac/mac_screen.dart';
import 'package:hotspot_drop/mac/phone_link.dart';
import 'package:hotspot_drop/main.dart';

final _shots = Platform.environment['SHOTS'] == '1';

/// A connection that does only what the test says.
class _Link extends PhoneLink {
  _Link() : super(folder: Directory('nowhere'));

  final sent = <String>[];
  String? asked, entered;

  @override
  List<Crossing> get files => run?.files.reversed.toList() ?? const [];

  @override
  Future<void> ask(String address) async => asked = address;

  @override
  Future<void> enter(String number) async => entered = number;

  @override
  Future<void> send(Iterable<String> paths) async => sent.addAll(paths);

  void tell(void Function() change) {
    change();
    notifyListeners();
  }
}

Future<void> _wait(WidgetTester tester, double seconds) async {
  for (var i = 0; i < seconds * 60; i++) {
    await tester.pump(const Duration(microseconds: 16667));
  }
  expect(tester.takeException(), isNull);
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (_shots) await expectLater(find.byType(MaterialApp), matchesGoldenFile('../build/shots/$name.png'));
}

Future<_Link> _open(WidgetTester tester, {Size size = const Size(460, 800), bool dark = false}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('hotspot_drop'), (call) async => null);
  final link = _Link();
  await tester.pumpWidget(HotspotDropApp(home: MacScreen(link: link)));
  await _wait(tester, 1.5);
  return link;
}

Future<void> _fromMac(WidgetTester tester, String method, Object argument) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
  'hotspot_drop',
  const StandardMethodCodec().encodeMethodCall(MethodCall(method, argument)),
  (_) {},
);

void main() {
  setUpAll(() async {
    if (!_shots) return;
    final fonts = '${File(Platform.resolvedExecutable).parent.parent.parent.parent.path}/artifacts/material_fonts';
    Future<ByteData> read(String f) async => ByteData.sublistView(await File('$fonts/$f').readAsBytes());
    final roboto = FontLoader('Roboto');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      roboto.addFont(read('Roboto-$weight.ttf'));
    }
    await roboto.load();
  });

  testWidgets('connects with the address and the number', (tester) async {
    final link = await _open(tester);
    expect(find.text('Connect to your phone'), findsOneWidget);
    await _shot(tester, 'mac-1');
    await tester.enterText(find.byType(TextField), '10.0.0.5:8080/abc');
    await tester.tap(find.text('Connect'));
    expect(link.asked, '10.0.0.5:8080/abc');
    link.tell(() {
      link.phase = Phase.number;
      link.phone = 'V2030';
    });
    await _wait(tester, 1);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    await tester.enterText(find.byType(TextField), '0427');
    expect(link.entered, '0427', reason: 'the last digit connects by itself');
    link.tell(() => link.notice = 'Wrong number. 2 tries left.');
    await _wait(tester, .5);
    expect(find.text('Wrong number. 2 tries left.'), findsOneWidget);
    await _shot(tester, 'mac-2');
  });

  testWidgets('shows dropped files on their way, and the result', (tester) async {
    final link = await _open(tester, dark: true);
    link.tell(() {
      link.phase = Phase.connected;
      link.phone = 'V2030';
    });
    await _wait(tester, 2);
    expect(find.text('V2030 connected'), findsNWidgets(2));
    await _shot(tester, 'mac-3');
    await _fromMac(tester, 'hover', true);
    await _wait(tester, .3);
    expect(find.text('Drop to send'), findsOneWidget);
    await _shot(tester, 'mac-4');
    await _fromMac(tester, 'dropped', ['/a/film.mov', '/a/notes.pdf']);
    await _wait(tester, .2);
    expect(find.text('Drop to send'), findsNothing);
    expect(link.sent, ['/a/film.mov', '/a/notes.pdf']);

    final film = Crossing(key: 'a', name: 'film.mov', size: 800000000, outgoing: true);
    final notes = Crossing(key: 'b', name: 'notes.pdf', size: 2000000, outgoing: true);
    final run = Run(outgoing: true)..files.addAll([film, notes]);
    link.tell(() {
      link.run = run;
      film.bytes = 300000000;
      run.add(300000000);
    });
    await _wait(tester, 2);
    expect(find.byType(SpeedNumber), findsOneWidget);
    expect(find.text('Sending 2 files'), findsOneWidget);
    await _shot(tester, 'mac-5');

    link.tell(() {
      film
        ..bytes = film.size
        ..done = true;
      notes.problem = "This file can't be read";
      run.end();
    });
    await _wait(tester, 2);
    expect(find.text('1 of 2 files sent'), findsOneWidget);
    expect(find.text("This file can't be read"), findsNWidgets(2));
    await _shot(tester, 'mac-6');
  });

  testWidgets('fits the smallest window and a wide one', (tester) async {
    for (final size in const [Size(400, 620), Size(1280, 800)]) {
      final link = await _open(tester, size: size);
      link.tell(() => link.phase = Phase.number);
      await _wait(tester, 1);
      link.tell(() => link.phase = Phase.connected);
      await _wait(tester, 1.5);
      await _shot(tester, 'mac-${size.width.round()}');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
