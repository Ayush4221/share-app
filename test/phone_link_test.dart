// Runs the Mac app's side against the phone's real server, on this computer.
// Needs build/laptop/drop.jar: powershell -ExecutionPolicy Bypass -File tools/laptop/build.ps1
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hotspot_drop/guest/phone_link.dart';

const _java = 'C:/Program Files/Android/Android Studio/jbr/bin/java.exe';
const _jar = 'build/laptop/drop.jar';

class _Phone {
  late Process process;
  late int port;
  final lines = StreamController<String>.broadcast();
  final seen = <String>[];

  static Future<_Phone> start(Directory folder, [List<String> offers = const []]) async {
    final p = _Phone();
    p.process = await Process.start(_java, [
      '-cp',
      _jar,
      'dev.hotspotdrop.laptop.LaptopKt',
      'android/app/src/main/assets/index.html',
      folder.path,
      'tok',
      '0',
      ...offers,
    ]);
    p.process.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((l) {
      p.seen.add(l);
      p.lines.add(l);
    });
    p.port = int.parse((await p.line('PORT ')).substring(5));
    addTearDown(p.process.kill);
    return p;
  }

  Future<String> line(String start) async =>
      seen.where((l) => l.startsWith(start)).lastOrNull ??
      await lines.stream.firstWhere((l) => l.startsWith(start)).timeout(const Duration(seconds: 10));

  String get address => '127.0.0.1:$port/tok';
  Future<String> number() async => (await line('ASKING ')).substring(7, 11);
}

Future<void> _until(bool Function() done, [int seconds = 20]) async {
  for (var i = 0; i < seconds * 50 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

File _random(Directory at, String name, int size) {
  final r = Random(size), data = Uint8List(size);
  for (var i = 0; i < size; i++) {
    data[i] = r.nextInt(256);
  }
  return File('${at.path}/$name')..writeAsBytesSync(data);
}

void main() {
  final skip = File(_java).existsSync() && File(_jar).existsSync() ? null : 'needs Java and drop.jar';
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('drop-mac-'));
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    try {
      work.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can hold on to a file of a program that just ended.
    }
  });

  Future<PhoneLink> join(_Phone phone) async {
    final link = PhoneLink(folder: Directory('${work.path}/mac'));
    addTearDown(link.dispose);
    await link.ask(phone.address);
    expect(link.notice, isNull);
    expect(link.phase, Phase.number);
    await link.enter(await phone.number());
    expect(link.phase, Phase.connected);
    return link;
  }

  test('sends files whole, and says how it went', () async {
    final phone = await _Phone.start(Directory('${work.path}/phone'));
    final link = await join(phone);
    final big = _random(work, 'film ü.mov', 42000003), small = _random(work, 'note.txt', 12), empty = _random(work, 'empty', 0);
    await link.send([big.path, small.path, empty.path, work.path]);
    expect(link.run!.over, isTrue);
    expect(link.files.map((f) => f.done), everyElement(isTrue));
    expect(link.files.length, 3, reason: 'a folder is left out');
    for (final f in [big, small, empty]) {
      expect(File('${work.path}/phone/${f.uri.pathSegments.last}').readAsBytesSync(), equals(f.readAsBytesSync()));
    }
    expect(link.run!.moved, 42000015);
    // The same file again is already there.
    await link.send([big.path]);
    expect(link.run!.moved, 0);
  }, skip: skip);

  test('receives what the phone offers, under a free and safe name', () async {
    final offer = _random(work, 'photo.jpg', 9000001);
    Directory('${work.path}/mac').createSync();
    File('${work.path}/mac/photo.jpg').writeAsStringSync('mine');
    final phone = await _Phone.start(Directory('${work.path}/phone'), [offer.path]);
    final link = await join(phone);
    await _until(() => link.files.any((f) => f.over));
    final file = link.files.single;
    expect(file.problem, isNull);
    expect(File(file.path!).readAsBytesSync(), equals(offer.readAsBytesSync()));
    expect(file.path, endsWith('photo (1).jpg'));
    expect(File('${work.path}/mac/photo.jpg').readAsStringSync(), 'mine');
    expect(PhoneLink.safeName('../../.zshrc'), 'zshrc');
    expect(PhoneLink.safeName(r'..\..\evil:x.txt'), 'evil_x.txt');
    expect(PhoneLink.safeName('...'), 'file');
  }, skip: skip);

  test('a wrong number counts down, and the phone can end it', () async {
    final phone = await _Phone.start(Directory('${work.path}/phone'));
    final link = PhoneLink(folder: work);
    addTearDown(link.dispose);
    await link.ask('http://${phone.address}/');
    final number = await phone.number(), wrong = number == '0000' ? '0001' : '0000';
    await link.enter(wrong);
    expect((link.phase, link.triesLeft), (Phase.number, 2));
    await link.enter(number);
    expect(link.phase, Phase.connected);
    phone.process.stdin.writeln('disconnect');
    await _until(() => link.phase == Phase.away);
    expect(link.notice, 'The phone disconnected.');
    await link.ask(phone.address);
    expect(link.notice, contains('has ended'));
  }, skip: skip);

  test(
    'goes on after the connection is cut in the middle',
    () async {
      final phone = await _Phone.start(Directory('${work.path}/phone'));
      // Every connection breaks after 3 MB, six times.
      var cuts = 6;
      final proxy = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(proxy.close);
      proxy.listen((c) async {
        final up = await Socket.connect('127.0.0.1', phone.port);
        var passed = 0;
        void both(Object? _) {
          c.destroy();
          up.destroy();
        }

        c.listen(
          (d) {
            passed += d.length;
            if (passed > 3000000 && cuts > 0) {
              cuts--;
              return both(0);
            }
            up.add(d);
          },
          onDone: () => both(0),
          onError: both,
        );
        up.listen(c.add, onDone: () => both(0), onError: both);
        unawaited(c.done.then(both, onError: both));
        unawaited(up.done.then(both, onError: both));
      });
      final link = PhoneLink(folder: work);
      addTearDown(link.dispose);
      await link.ask('127.0.0.1:${proxy.port}/tok');
      await link.enter(await phone.number());
      final file = _random(work, 'cut.bin', 40000001);
      await link.send([file.path]);
      expect(cuts, 0);
      expect(link.files.single.done, isTrue);
      expect(link.files.single.bytes, file.lengthSync());
      expect(File('${work.path}/phone/cut.bin').readAsBytesSync(), equals(file.readAsBytesSync()));
    },
    skip: skip,
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('understands addresses the way people type them', () {
    for (final t in ['http://10.0.0.5:8080/abc/', '10.0.0.5:8080/abc', ' 10.0.0.5/abc/ ']) {
      expect(PhoneLink.parse(t).toString(), 'http://10.0.0.5:8080/abc/');
    }
    for (final t in ['', 'abc', '10.0.0.5:8080', 'https://10.0.0.5/abc', 'http://10.0.0.5/a/b']) {
      expect(PhoneLink.parse(t), isNull, reason: t);
    }
  });
}
