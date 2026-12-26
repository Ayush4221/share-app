import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotspot_drop/controls.dart';
import 'package:hotspot_drop/file_list.dart';
import 'package:hotspot_drop/main.dart';
import 'package:hotspot_drop/nav_bar.dart';

const _channel = MethodChannel('hotspot_drop');
const _tilt = EventChannel('hotspot_drop/tilt');

/// Set SHOTS=1 with --update-goldens to save pictures of each state in build/shots.
final _shots = Platform.environment['SHOTS'] == '1';

Map<String, Object?> _file(
  String name,
  String state, {
  bool incoming = true,
  double progress = 0.62,
  int size = 1000000000,
  double to = 125.1,
  double paused = 0,
}) => {
  'id': name,
  'name': name,
  'size': size,
  'bytes': state == 'done' ? size : (size * progress).round(),
  'incoming': incoming,
  'state': state,
  'mbps': state == 'active' ? 41.26 : 0.0,
  'batch': 'b',
  'moved': state == 'done' ? size : (size * progress).round(),
  'from': 100.0,
  'to': to,
  'paused': paused,
  'uri': incoming && state == 'done' ? 'content://$name' : null,
};

Map<String, Object?> _ready([Map<String, Object?> more = const {}]) => {
  'hosts': ['http://172.20.10.2:8080', 'http://[2001:db8::2]:8080'],
  'freeBytes': 81000000000,
  'totalBytes': 128000000000,
  'frequency': 5745,
  'linkSpeed': 866,
  ...more,
};

Map<String, Object?> _batch({int files = 1, int bytes = 1000000000, bool ended = false}) => {
  'id': 'b',
  'files': files,
  'bytes': bytes,
  'ended': ended,
};

Map<String, Object?> _with(String device, {bool hidden = false}) => {
  'guest': {'device': device, 'hidden': hidden, 'silent': false},
};

final _connected = _ready(_with('iPhone'));
final _inviting = _ready({'link': 'k7mq2xw9hd4p'});

Map<String, Object?> _receiving(double progress) => {
  ..._connected,
  'batch': _batch(),
  'transfers': [_file('IMG_4821.MOV', 'active', progress: progress)],
};

Map<String, Object?> _status = {};
List<Map<String, Object?>> _recent = [];
final _calls = <MethodCall>[];

Future<void> _open(
  WidgetTester tester,
  Map<String, Object?> status, {
  Brightness brightness = Brightness.light,
  Size size = const Size(1080, 2340),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2.625;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockStreamHandler(_tilt, MockStreamHandler.inline(onListen: (_, _) {}));
  messenger.setMockMethodCallHandler(_channel, (call) async {
    if (call.method == 'status') return _status;
    if (call.method == 'thumbnail') {
      if (!_shots || !RegExp('HEIC|MOV|mp4').hasMatch(call.arguments as String)) return null;
      return File('build/pictures/${(call.arguments as String).hashCode % 6}.png').readAsBytesSync();
    }
    _calls.add(call);
    return call.method == 'recent' ? _recent : null;
  });
  _status = status;
  await tester.pumpWidget(const HotspotDropApp());
  await _wait(tester, 1);
}

Future<void> _wait(WidgetTester tester, double seconds) async {
  for (var i = 0; i < seconds * 60; i++) {
    await tester.pump(const Duration(microseconds: 16667));
  }
  expect(tester.takeException(), isNull);
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (!_shots) return;
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  await _wait(tester, .8);
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('../build/shots/$name.png'));
}

Future<void> _shotNow(WidgetTester tester, String name) async {
  if (_shots) await expectLater(find.byType(MaterialApp), matchesGoldenFile('../build/shots/$name.png'));
}

double _speed(WidgetTester tester) => tester.widget<SpeedNumber>(find.byType(SpeedNumber)).value;

void main() {
  setUpAll(() async {
    if (!_shots) return;
    final fonts = '${File(Platform.resolvedExecutable).parent.parent.parent.parent.path}/artifacts/material_fonts';
    Future<ByteData> read(String f) async => ByteData.sublistView(await File('$fonts/$f').readAsBytes());
    final roboto = FontLoader('Roboto');
    for (final w in ['Regular', 'Medium', 'Bold', 'Black']) {
      roboto.addFont(read('Roboto-$w.ttf'));
    }
    await roboto.load();
    await (FontLoader('MaterialIcons')..addFont(read('MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('asks to join the hotspot when there is no network', (tester) async {
    await _open(tester, {'hosts': <String>[], 'link': 'abc'});
    expect(find.text('Get both on one network'), findsOneWidget);
    await _shot(tester, '1-join');
    await tester.tap(find.text('Choose a network'));
    await _wait(tester, 2);
    await _shot(tester, '1b-choose-network');
    await tester.tap(find.text("Use this phone's hotspot"));
    await _wait(tester, 1);
    expect(_calls.last.method, 'hotspotSettings');
    expect(find.text("Use this phone's hotspot"), findsNothing);
  });

  testWidgets('code, connection, transfer and result, in one run', (tester) async {
    _recent = [
      {'uri': 'content://old', 'name': 'Tickets.pdf', 'size': 2100000},
    ];
    await _open(tester, _ready());
    await _wait(tester, 1);
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('81 GB free of 128 GB'), findsOneWidget);
    expect(find.text('Tickets.pdf'), findsOneWidget);
    expect(find.text('Disconnect'), findsNothing);
    await _shot(tester, '0-home');
    _recent = [];
    await tester.tap(find.text('New connection'));
    await tester.pump();
    expect(_calls.last.method, 'invite');

    _status = _inviting;
    await _wait(tester, 3);
    expect(find.text('5 GHz'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel("Network: iPhone's hotspot, 5 GHz"));
    await _wait(tester, 2);
    expect(find.text('866 Mb/s'), findsOneWidget);
    expect(find.textContaining('1 GB'), findsNothing);
    await _shot(tester, '0c-network-hotspot');
    await tester.tap(find.text('Close'));
    await _wait(tester, 1);
    expect(find.bySemanticsLabel(RegExp('QR code for http://172')), findsOneWidget);
    expect(find.text('http://172.20.10.2:8080/k7mq2xw9hd4p/'), findsOneWidget);
    await _shot(tester, '2-code');
    await Scrollable.ensureVisible(tester.element(find.textContaining('Try another address')), alignment: .4);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Try another address'));
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp(r'QR code for http://\[2001')), findsOneWidget);
    await _wait(tester, 2);

    _status = {
      ..._inviting,
      'asking': {'code': '7031', 'device': 'iPhone'},
    };
    await _wait(tester, 0.6);
    await _wait(tester, 2);
    expect(find.text('Allow'), findsNothing, reason: 'only the number lets a device in');
    expect(find.text('IPhone wants to connect'), findsNothing);
    expect(find.text('iPhone wants to connect'), findsOneWidget);
    expect(find.bySemanticsLabel('Number 7 0 3 1'), findsOneWidget);
    await _shot(tester, '2b-asking');
    await tester.tap(find.text('Decline'));
    await tester.pump();
    expect(_calls.map((c) => (c.method, c.arguments)), contains(('decline', '7031')));
    _status = {
      ..._inviting,
      'asking': {'code': '7031', 'device': 'iPhone', 'wrong': 1},
    };
    await _wait(tester, 1);
    expect(find.textContaining('2 tries left'), findsOneWidget);

    _status = _connected;
    await _wait(tester, 0.95);
    await _shot(tester, '3a-drawn');
    await _wait(tester, 3);
    expect(find.text('iPhone connected'), findsNWidgets(2));
    await _shot(tester, '3b-connected');

    for (var p = 0.02; p < 0.5; p += 0.02) {
      _status = _receiving(p);
      await _wait(tester, 0.5);
    }
    expect(find.text('Receiving IMG_4821.MOV'), findsOneWidget);
    expect(_speed(tester), 41.26);
    await _shot(tester, '4-receiving');

    _status = {
      ..._connected,
      'batch': _batch(),
      'transfers': [_file('IMG_4821.MOV', 'waiting', progress: 0.5)],
    };
    await _wait(tester, 1.5);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.textContaining('no data is arriving'), findsOneWidget);
    _status = {..._status, ..._with('iPhone', hidden: true)};
    await _wait(tester, 1.5);
    expect(find.textContaining('Unlock the iPhone'), findsOneWidget);
    await _shot(tester, '4b-paused');

    _status = {
      ..._connected,
      'batch': _batch(ended: true),
      'transfers': [_file('IMG_4821.MOV', 'done')],
    };
    await _wait(tester, 4);
    expect(find.text('Received IMG_4821.MOV'), findsOneWidget);
    expect(find.text('1.00 GB in 25 s, 39.8 MB/s'), findsOneWidget);
    expect(find.text('Saved in Downloads, Hotspot Drop'), findsOneWidget);
    await _shot(tester, '6-received');

    expect(find.text('Received, 1.00 GB'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Open IMG_4821.MOV'));
    await tester.pump();
    expect(_calls.last.method, 'openDownloads', reason: 'nothing here can open it');
    expect(_calls[_calls.length - 2].arguments, 'content://IMG_4821.MOV');

    _status = _receiving(.5);
    await _wait(tester, 1);
    await tester.tap(find.bySemanticsLabel('Files'));
    await _wait(tester, 1);
    expect(find.text('Downloads'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget, reason: 'the job stays in sight from the other places');
    await _shot(tester, '7-files');
    await tester.tap(find.bySemanticsLabel('Help'));
    await _wait(tester, 1);
    expect(find.text('Type the number'), findsOneWidget);
    expect(find.text('Good to know'), findsNothing);
    await _shot(tester, '7b-help');
    for (final n in [2, 3, 4]) {
      await _wait(tester, 4.2);
      await _shot(tester, '7b-help$n');
    }
    expect(find.textContaining('saved in Downloads.'), findsOneWidget, reason: 'it plays to the last step');
    await tester.tap(find.bySemanticsLabel(RegExp('^Step 2')));
    await _wait(tester, 6);
    expect(find.textContaining('Nothing to install'), findsOneWidget, reason: 'a chosen step stays');
    await tester.binding.handlePopRoute();
    await _wait(tester, 1);
    expect(find.text('MB/s'), findsOneWidget, reason: 'Back leads home');
  });

  testWidgets('a shared Wi-Fi says what would be faster', (tester) async {
    await _open(
      tester,
      _ready({
        'hosts': ['http://192.168.1.7:8080'],
        'linkSpeed': 433,
      }),
      brightness: Brightness.dark,
    );
    await tester.tap(find.bySemanticsLabel('Network: Shared Wi-Fi, 5 GHz'));
    await _wait(tester, 2);
    expect(find.textContaining('pass through the router'), findsOneWidget);
    await _shot(tester, '0d-network-shared');
    await tester.tap(find.text("Join the iPhone's hotspot"));
    await _wait(tester, 1);
    expect(_calls.map((c) => c.method), contains('wifiSettings'));
    expect(find.textContaining('pass through the router'), findsNothing);
  });

  testWidgets('the link follows when this phone becomes the hotspot', (tester) async {
    final shared = _ready({
      'hosts': ['http://192.168.1.7:8080'],
      'link': 'k7mq2xw9hd4p',
    });
    await _open(tester, shared);
    await _wait(tester, 1);
    await tester.ensureVisible(find.text('Go faster with a hotspot'));
    await _wait(tester, .5);
    await _shot(tester, '2c-code-shared');
    await tester.tap(find.text('Go faster with a hotspot'));
    await _wait(tester, 2);
    expect(find.text("Use this phone's hotspot"), findsOneWidget);

    // The hotspot is turned on while the sheet is open.
    _status = {
      ...shared,
      'hosts': ['http://10.20.30.40:8080'],
      'frequency': 0,
      'linkSpeed': 0,
    };
    await _wait(tester, 2);
    expect(find.text("This phone's hotspot"), findsOneWidget);
    expect(find.textContaining('mobile data'), findsOneWidget);
    await _shot(tester, '0e-network-own-hotspot');
    await tester.tap(find.text('Close'));
    await _wait(tester, 1);
    expect(find.text('http://10.20.30.40:8080/k7mq2xw9hd4p/'), findsOneWidget);
    expect(find.textContaining("First join this phone's hotspot"), findsOneWidget);
    expect(find.text('Go faster with a hotspot'), findsNothing);
    await _shot(tester, '2d-code-own-hotspot');
  });

  testWidgets('sending in dark mode, then disconnecting', (tester) async {
    Map<String, Object?> at(double p) => {
      ..._connected,
      'transfers': [_file('trip-video.mp4', 'active', incoming: false, progress: p)],
      'shared': [
        {'id': 's', 'name': 'trip-video.mp4', 'size': 1000000000},
      ],
    };
    await _open(tester, at(0.02), brightness: Brightness.dark);
    for (var p = 0.1; p < 0.5; p += 0.04) {
      _status = at(p);
      await _wait(tester, 0.5);
    }
    expect(find.text('Sending trip-video.mp4'), findsOneWidget);
    await _shot(tester, '5-sending-dark');
    _status = {
      ..._connected,
      'transfers': [_file('trip-video.mp4', 'done', incoming: false)],
    };
    await _wait(tester, 3);
    expect(find.text('Sent trip-video.mp4'), findsOneWidget);
    await _shot(tester, '5b-sent-dark');
    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(_calls.last.method, 'disconnect', reason: 'nothing is moving, so there is no question');

    _status = at(0.5);
    await _wait(tester, 1);
    await tester.tap(find.text('Disconnect'));
    await _wait(tester, 1);
    expect(find.text('A file is still moving'), findsOneWidget);
    await tester.tap(find.text('Keep going'));
    await _wait(tester, 1);
    expect(find.text('A file is still moving'), findsNothing);
  });

  testWidgets('files deleted in another app leave the list', (tester) async {
    _recent = [
      {'uri': 'content://old', 'name': 'Tickets.pdf', 'size': 2100000},
    ];
    addTearDown(() => _recent = []);
    final done = _file('a.pdf', 'done', size: 42000000);
    await _open(tester, {
      ..._ready(_with('Mac')),
      'transfers': [done],
    });
    await _wait(tester, 5);
    expect(find.text('Received a.pdf'), findsOneWidget);
    expect(find.text('Tickets.pdf'), findsOneWidget);
    _recent = [];
    _status = {
      ..._status,
      'changes': 1,
      'transfers': [
        {...done, 'gone': true},
      ],
    };
    await _wait(tester, 2);
    expect(find.text('Received a.pdf'), findsNothing);
    expect(find.text('a.pdf'), findsNothing);
    expect(find.text('Tickets.pdf'), findsNothing);
    expect(find.text('Mac connected'), findsWidgets);
  });

  testWidgets('a Mac is called a Mac, and files are listed once', (tester) async {
    _recent = [
      {'uri': 'content://old', 'name': 'Tickets.pdf', 'size': 2100000},
      {'uri': 'content://older', 'name': 'IMG_0007.HEIC', 'size': 3400000},
    ];
    addTearDown(() => _recent = []);
    final offer = {'id': 'notes.txt', 'name': 'notes.txt', 'size': 90000, 'uri': 'content://notes'};
    final trip = {'id': 'trip.mp4', 'name': 'trip.mp4', 'size': 500000000, 'uri': 'content://trip'};
    final mac = {
      ..._ready(_with('Mac')),
      'shared': [trip, offer],
    };
    await _open(tester, mac);
    expect(find.text('Mac connected'), findsNWidgets(2));
    expect(find.text('Waiting for the Mac'), findsNWidgets(2));
    expect(find.text('All 4 files'), findsOneWidget);
    await _shot(tester, '9-shelf');

    _status = {
      ...mac,
      'transfers': [_file('trip.mp4', 'done', incoming: false, size: 500000000)],
    };
    await _wait(tester, 5);
    expect(find.text('Sent trip.mp4'), findsOneWidget);
    expect(find.text('All 4 files'), findsOneWidget);
    await _shot(tester, '9b-sent-shelf');
    await tester.tap(find.bySemanticsLabel('Stop offering notes.txt'));
    await tester.pump();
    expect(_calls.last.method, 'unshare');
    expect(_calls.last.arguments, 'notes.txt');
  });

  testWidgets('a pause is explained, and does not spoil the speed', (tester) async {
    final mac = {..._ready(_with('Mac')), 'batch': _batch(bytes: 42000000)};
    await _open(tester, {
      ...mac,
      ..._with('Mac', hidden: true),
      'transfers': [_file('a.pdf', 'waiting', size: 42000000)],
    });
    expect(find.textContaining('is in the background'), findsOneWidget);
    _status = {
      ...mac,
      'transfers': [_file('a.pdf', 'done', size: 42000000, to: 428.0, paused: 326)],
    };
    await _wait(tester, 4);
    expect(find.text('42.0 MB in 5 min 28 s, 21.0 MB/s'), findsOneWidget);
    expect(find.text('Paused for 5 min 26 s of that time'), findsOneWidget);
    await _shot(tester, '9c-received-after-pause');
  });

  testWidgets('a request comes to the front from any place', (tester) async {
    await _open(tester, _inviting);
    final dock = tester.element(find.byType(Dock));
    await tester.tap(find.bySemanticsLabel('Files'));
    await _wait(tester, 1);
    expect(find.text('No files yet'), findsOneWidget);
    expect(tester.element(find.byType(Dock)), same(dock), reason: 'the dock stays and only its lens moves');
    await _shot(tester, '7c-no-files');
    _status = {
      ..._inviting,
      'asking': {'code': '7031', 'device': 'iPhone'},
    };
    await _wait(tester, 2);
    expect(find.text('Decline'), findsOneWidget);
  });

  testWidgets('many photos count as one job, even between files', (tester) async {
    await _open(tester, {
      ..._connected,
      'batch': _batch(files: 40, bytes: 120000000),
      'transfers': [for (var i = 0; i < 11; i++) _file('IMG_$i.HEIC', 'done', size: 3000000, to: 101.0)],
    });
    expect(find.text('Receiving 12 of 40 files'), findsOneWidget);
    expect(find.text('33.0 MB of 120.0 MB'), findsOneWidget);
    await _shot(tester, '4c-many');
  });

  testWidgets('warns on slow Wi-Fi and fits a small phone with large text', (tester) async {
    await _open(tester, {..._receiving(0.6), 'frequency': 2437}, size: const Size(840, 1500), textScale: 1.6);
    expect(find.textContaining('Slow 2.4 GHz'), findsOneWidget);
    await _shot(tester, '8-small-large-text');
  });

  testWidgets('twelve photos land and the newest are laid into the list', (tester) async {
    Map<String, Object?> at(int done, {bool ended = false}) => {
      ..._connected,
      'batch': _batch(files: 12, bytes: 212000000, ended: ended),
      'transfers': [
        for (var i = 0; i < done; i++) _file('IMG_48$i.HEIC', 'done', size: 17666667, to: 105.7),
        if (done < 12) _file('IMG_48$done.HEIC', 'active', size: 17666667, progress: .4),
      ],
    };
    await _open(tester, _connected);
    for (var i = 0; i < 12; i++) {
      _status = at(i);
      await _wait(tester, .5);
      if (i == 6) await _shot(tester, '4d-twelve');
    }
    _status = at(12, ended: true);
    await _wait(tester, 5);
    expect(find.text('Received 12 files'), findsOneWidget);
    expect(find.text('All 12 files'), findsOneWidget);
    expect(find.bySemanticsLabel('Open IMG_4811.HEIC'), findsOneWidget);
    await _shot(tester, '6b-twelve-received');
    await tester.tap(find.bySemanticsLabel('Files'));
    await _wait(tester, .1);
    await _shotNow(tester, '6c-arriving');
    await _wait(tester, 1);
    expect(find.byType(FileTile), findsNWidgets(12), reason: 'many photos lie side by side');
    await tester.drag(find.bySemanticsLabel('Open IMG_4811.HEIC'), const Offset(0, -220));
    await _wait(tester, 1);
    await _shot(tester, '6d-under-glass');
    await tester.tap(find.bySemanticsLabel('Home'));
    await _wait(tester, 1);
    _status = _ready({'transfers': (_status['transfers'])});
    await _wait(tester, 3);
    await _shot(tester, '0b-home-after');
  });

  testWidgets('a Mac asks to connect at night, with animations off', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    await _open(tester, _ready(), brightness: Brightness.dark);
    _status = {
      ..._inviting,
      'asking': {'code': '4589', 'device': 'Mac'},
    };
    await _wait(tester, 1);
    expect(find.bySemanticsLabel('Number 4 5 8 9'), findsOneWidget);
    await _shot(tester, '2c-asking-mac-dark');
    _status = _ready(_with('Mac'));
    await _wait(tester, 1);
    expect(find.text('Mac connected'), findsNWidgets(2));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing may keep moving');
    await _shot(tester, '3c-connected-mac-dark');
    _status = {'error': 'Port in use'};
    await _wait(tester, 1);
    expect(find.text("This phone can't receive"), findsOneWidget);
    await _shot(tester, '1b-problem');
  });
}
