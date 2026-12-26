// The Mac window at the size it opens with, and the iPhone app. SHOTS=1 also saves pictures in build/shots.
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotspot_drop/controls.dart';
import 'package:hotspot_drop/file_list.dart';
import 'package:hotspot_drop/guest/guest_screen.dart';
import 'package:hotspot_drop/guest/nearby.dart';
import 'package:hotspot_drop/guest/phone_link.dart';
import 'package:hotspot_drop/guest/source.dart';
import 'package:hotspot_drop/main.dart';
import 'package:hotspot_drop/nav_bar.dart';
import 'package:hotspot_drop/status.dart';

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

  @override
  Future<void> sendAll(Iterable<Source> files) async => sent.addAll(files.map((f) => f.place));

  void tell(void Function() change) {
    change();
    notifyListeners();
  }
}

/// Finds what the test says.
class _Nearby extends Nearby {
  final phones = <Found>[];
  bool looking = false;

  @override
  List<Found> get found => phones;

  @override
  void start() => looking = true;

  @override
  void stop() => looking = false;

  void see(Found f) {
    phones.add(f);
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

Future<_Link> _open(
  WidgetTester tester, {
  Size size = const Size(460, 800),
  bool dark = false,
  Kind kind = Kind.mac,
  Nearby? nearby,
  Object? Function(MethodCall)? host,
  Status? phone,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  for (final name in ['hotspot_drop', 'hotspot_drop/guest']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async => host?.call(call));
  }
  final link = _Link();
  await tester.pumpWidget(
    HotspotDropApp(
      home: GuestScreen(link: link, nearby: nearby, kind: kind, phone: phone == null ? null : ValueNotifier(phone)),
    ),
  );
  await _wait(tester, 1.5);
  return link;
}

Future<void> _fromHost(WidgetTester tester, String method, Object argument) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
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
    await _fromHost(tester, 'hover', true);
    await _wait(tester, .3);
    expect(find.text('Drop to send'), findsOneWidget);
    await _shot(tester, 'mac-4');
    await _fromHost(tester, 'dropped', ['/a/film.mov', '/a/notes.pdf']);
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

  testWidgets('on an iPhone it scans, sends photos and throws the copies away', (tester) async {
    final asked = <String>[];
    String? code = 'https://example.com/';
    final link = await _open(
      tester,
      size: const Size(390, 844),
      kind: Kind.iphone,
      host: (call) {
        asked.add(call.method == 'pick' || call.method == 'discard' ? '${call.method} ${call.arguments}' : call.method);
        return switch (call.method) {
          'scan' => code,
          'pick' => ['/tmp/outbox/1/IMG_1.HEIC'],
          _ => null,
        };
      },
    );
    tester.view
      ..padding = const FakeViewPadding(top: 59, bottom: 34)
      ..viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    await _wait(tester, .5);
    await _shot(tester, 'ios-1');
    await tester.tap(find.text('Scan the code'));
    await _wait(tester, .3);
    expect(link.asked, isNull);
    expect(find.textContaining("isn't a Hotspot Drop code"), findsOneWidget);
    code = 'http://10.0.0.5:8080/abc/';
    await tester.tap(find.text('Scan the code'));
    await _wait(tester, .3);
    expect(link.asked, code);

    // With the keyboard up, the field and the button stay in view.
    tester.view
      ..viewInsets = const FakeViewPadding(bottom: 336)
      ..padding = const FakeViewPadding(top: 59);
    await tester.showKeyboard(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '10.0.0.5:8080/abd');
    await _wait(tester, .6);
    expect(tester.getRect(find.byType(TextField)).bottom, lessThan(tester.getRect(find.text('Connect')).top));
    await _shot(tester, 'ios-2');
    await tester.tap(find.text('Connect'));
    expect(link.asked, '10.0.0.5:8080/abd');
    tester.view
      ..viewInsets = FakeViewPadding.zero
      ..padding = const FakeViewPadding(top: 59, bottom: 34);

    link.tell(() {
      link.phase = Phase.connected;
      link.phone = 'V2030';
    });
    await _wait(tester, 2);
    await _shot(tester, 'ios-3');
    await tester.tap(find.text('Choose photos'));
    await _wait(tester, .3);
    expect(link.sent, ['/tmp/outbox/1/IMG_1.HEIC']);
    await tester.tap(find.text('Files'));
    await _wait(tester, .3);
    expect(asked, containsAll(['pick photos', 'pick files']));

    final photo = Crossing(
      key: 'a',
      name: 'IMG_1.HEIC',
      size: 3000000,
      outgoing: true,
      source: FileSource('/tmp/outbox/1/IMG_1.HEIC', 3000000),
    );
    final run = Run(outgoing: true)..files.add(photo);
    link.tell(() => link.run = run);
    await _wait(tester, .5);
    expect(asked.where((a) => a.startsWith('discard')), isEmpty);
    link.tell(() {
      photo
        ..bytes = photo.size
        ..done = true;
      run
        ..add(3000000)
        ..end();
    });
    await _wait(tester, 2);
    expect(asked.where((a) => a.startsWith('discard')), ['discard /tmp/outbox/1/IMG_1.HEIC']);
    await _shot(tester, 'ios-4');
  });

  testWidgets('on an Android phone it lists phones that wait, and sends to them', (tester) async {
    final nearby = _Nearby();
    final link = await _open(
      tester,
      size: const Size(360, 780),
      kind: Kind.android,
      nearby: nearby,
      host: (call) => call.method == 'pick'
          ? [
              {'uri': 'content://x/1', 'name': 'film.mp4', 'size': 5},
            ]
          : null,
    );
    expect(nearby.looking, isTrue);
    expect(find.text('Looking for phones nearby'), findsOneWidget);
    await _shot(tester, 'join-1');
    nearby.see(Found('V2030', Uri.parse('http://10.0.0.5:8080/abc/'), 'abc'));
    await _wait(tester, .3);
    expect(find.text('Looking for phones nearby'), findsNothing);
    await _shot(tester, 'join-2');
    await tester.tap(find.text('V2030'));
    expect(link.asked, 'http://10.0.0.5:8080/abc/');
    link.tell(() => link.phase = Phase.number);
    await _wait(tester, .5);
    expect(nearby.looking, isFalse);
    link.tell(() => link.phase = Phase.connected);
    await _wait(tester, 2);
    await _shot(tester, 'join-3');
    await tester.tap(find.text('Choose files'));
    await _wait(tester, .3);
    expect(link.sent, ['content://x/1']);
  });

  testWidgets('says what went wrong in its own words', (tester) async {
    const raw = "Attempt to invoke virtual method 'getClass()' on a null object reference";
    Object? Function() answer = () => throw PlatformException(code: 'error', message: raw);
    final link = await _open(
      tester,
      size: const Size(360, 780),
      kind: Kind.android,
      nearby: _Nearby(),
      host: (call) => const {'scan', 'pick', 'openFolder'}.contains(call.method) ? answer() : null,
    );
    Future<void> tap(String button) async {
      await tester.tap(find.text(button));
      await _wait(tester, .3);
      expect(find.textContaining('getClass'), findsNothing);
    }

    await tap('Scan the code');
    expect(find.textContaining("The scanner didn't start"), findsOneWidget);
    await _shot(tester, 'join-problem');
    answer = () => throw PlatformException(code: 'camera', message: "The scanner isn't ready yet.");
    await tap('Scan the code');
    expect(find.text("The scanner isn't ready yet."), findsOneWidget);
    answer = () => 'https://example.com/menu';
    await tap('Scan the code');
    expect(find.textContaining("isn't a Hotspot Drop code"), findsOneWidget);
    expect(link.asked, isNull);
    answer = () => null;
    await tap('Scan the code');
    expect(find.textContaining("isn't a Hotspot Drop code"), findsNothing, reason: 'closing the scanner is no problem');
    answer = () => 'http://10.0.0.5:8080/abc/';
    await tap('Scan the code');
    expect(link.asked, 'http://10.0.0.5:8080/abc/');

    link.tell(() => link.phase = Phase.connected);
    await _wait(tester, 1);
    answer = () => throw PlatformException(code: 'error', message: raw);
    await tap('Choose files');
    expect(find.textContaining("The files couldn't be opened"), findsOneWidget);
    await tap('Downloads');
    expect(find.textContaining("The folder can't be opened here"), findsOneWidget);
    answer = () => [
      null,
      {'uri': 'content://x/1', 'name': 'film.mp4', 'size': 5},
    ];
    await tap('Choose files');
    expect(link.sent, ['content://x/1']);
    expect(find.textContaining("1 file couldn't be read"), findsOneWidget);
  });

  testWidgets('an Android phone keeps its bar, also while it is joined', (tester) async {
    final asked = <String>[];
    FileItem earlier(String name) => FileItem(key: 'e$name', name: name, size: 7000000, state: FileState.earlier, uri: 'content://$name');
    final link = await _open(
      tester,
      size: const Size(360, 780),
      kind: Kind.android,
      nearby: _Nearby()..phones.add(Found('V2030', Uri.parse('http://10.0.0.5:8080/abc/'), 'abc')),
      phone: Status({'freeBytes': 81000000000, 'totalBytes': 128000000000}, [earlier('old.pdf'), earlier('film.mp4')]),
      host: (call) {
        asked.add('${call.method} ${call.arguments}');
        return call.method == 'open' ? false : null;
      },
    );
    Future<void> go(String place) async {
      await tester.tap(find.bySemanticsLabel(RegExp('^$place')));
      await _wait(tester, .6);
    }

    expect(find.byType(Dock), findsOneWidget);
    await _shot(tester, 'bar-1');
    // The phone in the list is above the bar, where it can be tapped.
    expect(tester.getBottomLeft(find.text('V2030')).dy, lessThan(tester.getTopLeft(find.text('Scan the code')).dy));
    await go('Help');
    expect(find.text('Scan the code'), findsOneWidget, reason: 'a step of the help, and no button');
    link.tell(() => link.phase = Phase.number);
    await _wait(tester, .6);
    expect(find.text('Type the number'), findsOneWidget, reason: 'the number brings Home back');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await _wait(tester, .6);
    expect(find.text('Help'), findsNothing, reason: 'the bar makes room for the keyboard');
    expect(find.text('Connect').hitTestable(), findsOneWidget);
    await _shot(tester, 'bar-2');
    tester.view.resetViewInsets();

    final run = Run(outgoing: false)
      ..files.addAll([
        Crossing(key: 'a', name: 'film.mp4', size: 1000, outgoing: false)
          ..bytes = 1000
          ..done = true
          ..path = '/sdcard/Download/Hotspot Drop/film.mp4',
        Crossing(key: 'b', name: 'big.zip', size: 1000, outgoing: false)..bytes = 240,
      ]);
    link.tell(() {
      link
        ..phase = Phase.connected
        ..phone = 'V2030'
        ..run = run;
    });
    await _wait(tester, 1);
    await _shot(tester, 'bar-3');
    await go('Files');
    expect(find.text('62%'), findsOneWidget, reason: 'the transfer goes on, and Home says how far it is');
    expect(find.text('film.mp4'), findsOneWidget, reason: 'listed once, although the phone has it too');
    expect(find.text('old.pdf'), findsOneWidget);
    expect(find.text('Disconnect'), findsOneWidget);
    await _shot(tester, 'bar-4');
    await tester.tap(find.text('old.pdf'));
    await _wait(tester, .5);
    expect(asked, contains('open content://old.pdf'));
    expect(find.text('No app here can open old.pdf.'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _wait(tester, .6);
    expect(link.phase, Phase.connected, reason: 'Back returns to Home first');
    expect(find.byType(SpeedNumber), findsOneWidget);
  });

  testWidgets('stays quick with a thousand photos', (tester) async {
    var asked = 0, reading = 0, most = 0;
    final picture = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..drawRect(const Rect.fromLTWH(0, 0, 48, 36), Paint()..color = const Color(0xFF6E8CA0))
        ..drawCircle(const Offset(30, 14), 8, Paint()..color = const Color(0xFFE8C872));
      final image = await recorder.endRecording().toImage(48, 36);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }))!;
    final link = await _open(tester, size: const Size(360, 780), kind: Kind.android, nearby: _Nearby());
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('hotspot_drop'), (call) async {
      asked++;
      most = max(most, ++reading);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      reading--;
      return picture;
    });
    Crossing photo(int i, {bool done = true}) =>
        Crossing(key: 'p$i', name: 'IMG_$i.${i % 9 == 4 ? 'mp4' : 'jpg'}', size: 3000000, outgoing: false)
          ..bytes = done ? 3000000 : 0
          ..done = done
          ..path = done ? '/d/IMG_$i.jpg' : null;
    final run = Run(outgoing: false)
      ..files.addAll([
        for (var i = 0; i < 1000; i++) photo(i, done: i < 640),
        Crossing(key: 'doc', name: 'list.pdf', size: 40000, outgoing: false)
          ..bytes = 40000
          ..done = true
          ..path = '/d/list.pdf',
      ]);
    run.files[640].bytes = 1200000;
    link.tell(() {
      link
        ..phase = Phase.connected
        ..phone = 'V2030'
        ..run = run;
    });
    await _wait(tester, 1);
    expect(find.byType(FileRow), findsNWidgets(3), reason: 'Home shows a few');
    expect(find.text('All 1,001 files'), findsOneWidget);
    await _shot(tester, 'many-1');
    await tester.tap(
      find.text('All 1,001 files').hitTestable().evaluate().isEmpty
          ? find.bySemanticsLabel(RegExp('^Files'))
          : find.text('All 1,001 files'),
    );
    await _wait(tester, .6);
    expect(find.text('359 more to come, 1.08 GB'), findsOneWidget);
    expect(find.textContaining('1,001 files'), findsOneWidget);
    expect(tester.widgetList(find.byType(FileTile)).length, inInclusiveRange(9, 90), reason: 'only what can be seen is made');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await _wait(tester, .5);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await _wait(tester, .5);
    await _shot(tester, 'many-2');

    for (var i = 0; i < 12; i++) {
      await tester.fling(find.byType(CustomScrollView), const Offset(0, -500), 6000);
      await _wait(tester, .3);
      expect(tester.widgetList(find.byType(FileTile)).length, lessThan(100));
    }
    await _wait(tester, 2);
    expect(find.text('list.pdf'), findsOneWidget, reason: 'the end can be reached');
    expect(most, lessThanOrEqualTo(4), reason: 'pictures are read a few at a time');
    expect(asked, lessThan(640), reason: 'what was scrolled past is not read');
    // Pictures are decoded outside of the test's own time.
    for (var i = 0, before = -1; i < 40 && before != asked; i++) {
      before = asked;
      for (var k = 0; k < 6; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await _wait(tester, .05);
      }
    }
    await _shot(tester, 'many-3');
  });

  testWidgets('connects by itself when a code opened the app', (tester) async {
    String? waiting = 'http://10.0.0.5:8080/abc/';
    final link = await _open(
      tester,
      size: const Size(390, 844),
      kind: Kind.iphone,
      nearby: _Nearby(),
      host: (call) {
        if (call.method != 'opened') return null;
        final now = waiting;
        waiting = null;
        return now;
      },
    );
    await _wait(tester, .3);
    expect(link.asked, 'http://10.0.0.5:8080/abc/');
    await _shot(tester, 'join-iphone');
  });

  testWidgets('fits the smallest iPhone', (tester) async {
    final link = await _open(tester, size: const Size(320, 568), kind: Kind.iphone, dark: true);
    await _shot(tester, 'ios-320');
    link.tell(() => link.phase = Phase.number);
    await _wait(tester, 1);
    link.tell(() => link.phase = Phase.connected);
    await _wait(tester, 1.5);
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
