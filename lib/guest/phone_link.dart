import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'source.dart';

/// Where a connection has got to.
enum Phase { away, number, connected }

/// One file crossing between this computer and the phone.
class Crossing {
  Crossing({required this.key, required this.name, required this.size, required this.outgoing, this.source}) : path = source?.place;

  final String key;
  final String name;
  final int size;
  final bool outgoing;

  /// What is sent. Missing for a file that comes in.
  final Source? source;

  /// Where it is on this device. Missing until a received file is complete.
  String? path;
  int bytes = 0;
  bool done = false;
  String? problem;

  bool get over => done || problem != null;
}

/// Files that were chosen together, and how fast they went.
class Run {
  Run({required this.outgoing});

  final bool outgoing;
  final id = Random().nextInt(1 << 32).toRadixString(36);
  final files = <Crossing>[];
  final _watch = Stopwatch();
  final _samples = <(int, int)>[];
  int moved = 0;
  bool over = false;

  int get size => files.fold(0, (n, f) => n + f.size);
  int get bytes => files.fold(0, (n, f) => n + f.bytes);
  double get progress => size == 0 ? 1 : (bytes / size).clamp(0.0, 1.0);
  double get seconds => _watch.elapsedMilliseconds / 1000;
  double get average => seconds > 0 ? moved / 1e6 / seconds : 0;
  Crossing? get failed => files.where((f) => f.problem != null).firstOrNull;
  int get arrived => files.where((f) => f.done).length;

  /// The speed over the last two seconds.
  double get speed {
    final now = _watch.elapsedMilliseconds;
    _samples.add((now, moved));
    while (_samples.length > 2 && now - _samples.first.$1 > 2000) {
      _samples.removeAt(0);
    }
    final (at, had) = _samples.first;
    return now > at ? max(0, moved - had) / 1000 / (now - at) : 0;
  }

  void add(int count) {
    _watch.start();
    moved += count;
  }

  void end() {
    _watch.stop();
    over = true;
  }
}

/// Something the person has to be told, in words for the screen.
class LinkProblem implements Exception {
  const LinkProblem(this.words);

  final String words;

  @override
  String toString() => words;
}

class _Ended implements Exception {}

/// The connection to the Android app. It speaks the same language as the page that a browser opens:
/// see DropServer.kt. Received files go to [folder].
class PhoneLink extends ChangeNotifier {
  PhoneLink({required this.folder});

  static const _parallel = 4;
  static const _piece = 8 * 1024 * 1024;
  static const _patience = Duration(seconds: 10);

  final Directory folder;
  final _files = <Crossing>[];
  final _queue = <(Run, Crossing)>[];
  final _known = <String>{};
  HttpClient? _client;
  Uri? _base;
  String? _cookie;
  Timer? _poll;
  bool _sending = false;
  int _misses = 0;

  Phase phase = Phase.away;
  String phone = 'Phone';

  /// Why the last attempt or connection ended.
  String? notice;
  int? triesLeft;
  bool busy = false;

  /// The files that move now, or moved last.
  Run? run;

  bool get silent => _misses > 2;
  bool get moving => run != null && !run!.over;
  List<Crossing> get files => List.unmodifiable(_files.reversed);

  /// Accepts what people type or paste: with or without http, and with or without the last slash.
  static Uri? parse(String text) {
    var t = text.trim();
    if (t.isEmpty) return null;
    if (!t.contains('://')) t = 'http://$t';
    final uri = Uri.tryParse(t);
    // A phone is known by its number on the network and never by a name, so codes for web pages don't pass.
    if (uri == null || uri.scheme != 'http' || InternetAddress.tryParse(uri.host) == null) return null;
    final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
    if (parts.length != 1 || !RegExp(r'^[A-Za-z0-9]{1,40}$').hasMatch(parts.first)) return null;
    return Uri(scheme: 'http', host: uri.host, port: uri.hasPort ? uri.port : 8080, path: '/${parts.first}/');
  }

  Future<void> ask(String address) => _attempt(() async {
    final base = parse(address);
    if (base == null) throw const LinkProblem("That isn't a Hotspot Drop address. Type the whole address, as the phone shows it.");
    _forget();
    _base = base;
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 20)
      ..autoUncompress = false
      // Straight to the phone, also when this computer uses a proxy.
      ..findProxy = (_) => 'DIRECT';
    final (status, body, headers) = await _call('POST', 'ask').timeout(_patience);
    if (status == 409) throw const LinkProblem('Another device is connecting. Try again in a minute.');
    if (status != 200) throw const LinkProblem(_linkEnded);
    final cookie = headers.value(HttpHeaders.setCookieHeader)?.split(';').first;
    final Object? device;
    try {
      device = (jsonDecode(body) as Map)['device'];
    } catch (_) {
      throw const LinkProblem("That address doesn't belong to Hotspot Drop.");
    }
    _cookie = cookie;
    if (device is String) phone = device;
    triesLeft = null;
    phase = Phase.number;
  });

  Future<void> enter(String number) => _attempt(() async {
    final (status, body, _) = await _call('POST', 'enter', form: {'code': number}).timeout(_patience);
    if (status == 422) {
      triesLeft = (jsonDecode(body) as Map)['left'] as int;
      throw LinkProblem('Wrong number. ${triesLeft == 1 ? '1 try' : '$triesLeft tries'} left.');
    }
    if (status != 200) {
      _forget();
      throw const LinkProblem('The phone ended this request. Tap New connection there to start again.');
    }
    phase = Phase.connected;
    _known.clear();
    _look();
  });

  /// Runs one step, and turns what goes wrong into words.
  Future<void> _attempt(Future<void> Function() step) async {
    if (busy) return;
    busy = true;
    notice = null;
    notifyListeners();
    try {
      await step();
    } on LinkProblem catch (e) {
      notice = e.words;
    } catch (e) {
      debugPrint('Hotspot Drop: $e');
      notice = _why(e);
      _forget();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  static const _linkEnded = 'This link has ended. Tap New connection on the other phone to get a new one.';

  /// The phone was found but nothing listens there any more, as Android and Linux, Apple and Windows say it.
  static const _refused = {111, 61, 1225, 10061};

  static String _why(Object e) {
    if (e is SocketException && _refused.contains(e.osError?.errorCode)) return _linkEnded;
    if (e is SocketException || e is TimeoutException) {
      return "Can't reach the phone. Check that both are on the same Wi\u2011Fi or hotspot"
          "${Platform.isIOS || Platform.isMacOS ? ', and that Hotspot Drop may use the local network in Settings' : ''}.";
    }
    return 'The connection failed. Tap New connection on the other phone, and try again.';
  }

  Future<void> disconnect() async {
    try {
      if (phase == Phase.connected) await _call('POST', 'leave').timeout(const Duration(seconds: 2));
    } on Exception {
      // The phone ends a connection that nobody uses by itself.
    }
    _forget();
    notifyListeners();
  }

  void _ended() {
    if (phase == Phase.away) return;
    _forget();
    notice = 'The phone disconnected.';
    notifyListeners();
  }

  void _forget() {
    _poll?.cancel();
    _client?.close(force: true);
    _client = null;
    _cookie = null;
    _misses = 0;
    _queue.clear();
    _offers.clear();
    for (final f in _files.where((f) => !f.over)) {
      f.problem = 'Stopped';
    }
    if (moving) run!.end();
    _incoming?.end();
    phase = Phase.away;
  }

  /// Asks what the phone offers. This also tells the phone that somebody is here.
  Future<void> _look() async {
    try {
      final (status, body, _) = await _call('GET', 'files').timeout(_patience);
      if (status == 401 || status == 403) return _ended();
      _misses = 0;
      final offered = ((jsonDecode(body) as Map)['files'] as List).cast<Map<String, dynamic>>();
      final fresh = offered.where((f) => _known.add(f['id'] as String)).toList();
      if (fresh.isNotEmpty) _receive(fresh);
    } catch (_) {
      // Also an answer that makes no sense, or the questions would end for good.
      _misses++;
    }
    if (phase != Phase.connected) return;
    notifyListeners();
    _poll = Timer(const Duration(seconds: 2), _look);
  }

  // ---------- Sending ----------

  Future<void> send(Iterable<String> paths) async {
    final files = <Source>[];
    for (final path in paths) {
      final stat = await File(path).stat();
      // Folders can't be sent.
      if (stat.type == FileSystemEntityType.file) files.add(FileSource(path, stat.size));
    }
    await sendAll(files);
  }

  Future<void> sendAll(Iterable<Source> files) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final chosen = [for (final f in files) Crossing(key: 'out${f.place}$now', name: f.name, size: f.size, outgoing: true, source: f)];
    if (chosen.isEmpty || phase != Phase.connected) return;
    final mine = moving && run!.outgoing ? run! : Run(outgoing: true);
    run = mine;
    mine.files.addAll(chosen);
    _files.addAll(chosen);
    _queue.addAll(chosen.map((f) => (mine, f)));
    notifyListeners();
    if (_sending) return;
    _sending = true;
    try {
      while (_queue.isNotEmpty) {
        final (of, file) = _queue.removeAt(0);
        try {
          await _sendOne(of, file);
        } on _Ended {
          _ended();
        } on LinkProblem catch (e) {
          file.problem = e.words;
        } on FileSystemException {
          file.problem = "This file can't be read";
        } catch (e) {
          // The files after this one still have their turn.
          debugPrint('Hotspot Drop: $e');
          file.problem = "This file couldn't be sent";
        }
        if (!_queue.any((q) => q.$1 == of)) {
          of.end();
          if (phase == Phase.connected) await _call('POST', 'end', form: {'batch': of.id}).then((_) {}, onError: (_) {});
        }
        notifyListeners();
      }
    } finally {
      _sending = false;
    }
  }

  Future<void> _sendOne(Run of, Crossing file) async {
    final key = await fingerprint(file.source!);
    var before = -1, tries = 0;
    while (phase == Phase.connected) {
      final (id, unit, left) = await _begin(of, file, key);
      int bytes(int at, int n) => min(file.size, (at + n) * unit) - at * unit;
      final saved = file.size - left.fold<int>(0, (n, m) => n + bytes(m.$1, m.$2));
      file.bytes = saved;
      notifyListeners();
      if (left.isEmpty) {
        file.done = true;
        return;
      }
      if (saved <= before) await Future<void>.delayed(Duration(milliseconds: min(3000, 400 * ++tries)));
      if (saved > before) tries = 0;
      before = saved;

      final most = _piece ~/ unit;
      final pieces = [
        for (final (at, count) in left)
          for (var i = 0; i < count; i += most) (at + i, min(most, count - i)),
      ];
      var broken = false;
      Future<void> worker() async {
        while (pieces.isNotEmpty && !broken && phase == Phase.connected) {
          final (at, n) = pieces.removeAt(0);
          if (!await _put(of, file, id, at, at * unit, bytes(at, n))) broken = true;
        }
      }

      await Future.wait([for (var i = 0; i < _parallel; i++) worker()]);
      // Asks once more in any case: only the phone knows that it has everything.
    }
    throw _Ended();
  }

  Future<(String, int, List<(int, int)>)> _begin(Run of, Crossing file, String key) async {
    for (var wait = 500; phase == Phase.connected; wait = min(3000, wait * 3 ~/ 2)) {
      try {
        final (status, body, _) = await _call(
          'POST',
          'start',
          form: {
            'key': key,
            'name': file.name,
            'size': '${file.size}',
            'type': '',
            'batch': of.id,
            'batchFiles': '${of.files.length}',
            'batchBytes': '${of.size}',
          },
        ).timeout(_patience);
        if (status == 401 || status == 403) throw _Ended();
        final answer = jsonDecode(body) as Map;
        if (status != 200) throw LinkProblem(answer['error'] as String? ?? 'The phone refused this file.');
        final left = (answer['missing'] as List).cast<List<dynamic>>().map((m) => (m[0] as int, m[1] as int)).toList();
        return (answer['id'] as String, answer['unit'] as int, left);
      } on _Ended {
        rethrow;
      } on LinkProblem {
        rethrow;
      } on Exception {
        await Future<void>.delayed(Duration(milliseconds: wait));
      }
    }
    throw _Ended();
  }

  /// Sends one piece. False when it was cut off; the phone keeps what arrived of it.
  Future<bool> _put(Run of, Crossing file, String id, int index, int from, int length) async {
    final source = await file.source!.open();
    HttpClientRequest? request;
    var counted = 0;
    Timer? stuck;
    void moved() {
      stuck?.cancel();
      stuck = Timer(_patience, () => request?.abort());
    }

    Stream<List<int>> read() async* {
      for (var left = length; left > 0;) {
        final part = await source.read(from + length - left, min(256 * 1024, left));
        if (part.isEmpty) throw const FileSystemException('The file got shorter');
        left -= part.length;
        yield part; // Goes on once the connection has room for more.
        counted += part.length;
        file.bytes += part.length;
        of.add(part.length);
        moved();
      }
    }

    try {
      request = await _open('PUT', 'chunk/$id/$index');
      request
        ..contentLength = length
        ..bufferOutput = false;
      moved();
      await request.addStream(read());
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode == 200) return true;
    } on FileSystemException {
      rethrow;
    } on Exception {
      // Cut off. Asked again below.
    } finally {
      stuck?.cancel();
      await source.close();
    }
    file.bytes = max(0, file.bytes - counted);
    return false;
  }

  // ---------- Receiving ----------

  /// No space left, or none left for this person: Android and Apple, then Windows.
  static const _full = {28, 69, 122, 112};

  /// Small files come a few at a time, because opening and naming each one takes longer than its bytes.
  /// More than this together, and they only take the connection from each other.
  static const _together = 64 * 1024 * 1024;

  final _offers = <(Run, Crossing)>[];
  Run? _incoming;
  int _arriving = 0, _arrivingBytes = 0;

  void _receive(List<Map<String, dynamic>> offered) {
    final fresh = [
      for (final f in offered)
        Crossing(key: f['id'] as String, name: safeName(f['name'] as String), size: f['size'] as int, outgoing: false),
    ];
    // All of them count from the start, or the time left would only be that of the next one.
    var mine = _incoming;
    if (mine == null || mine.over) mine = _incoming = Run(outgoing: false);
    mine.files.addAll(fresh);
    _files.addAll(fresh);
    for (final f in fresh) {
      _offers.add((mine, f));
    }
    _next();
  }

  void _next() {
    while (_offers.isNotEmpty && phase == Phase.connected) {
      final (of, file) = _offers.first;
      if (_arriving > 0 && (_arriving >= _parallel || _arrivingBytes + file.size > _together)) return;
      _offers.removeAt(0);
      // While this computer sends, the main display stays with that.
      if (!moving) run = of;
      _arriving++;
      _arrivingBytes += file.size;
      notifyListeners();
      unawaited(
        _take(of, file).whenComplete(() {
          _arriving--;
          _arrivingBytes -= file.size;
          if (of.files.every((f) => f.over)) of.end();
          notifyListeners();
          _next();
        }),
      );
    }
  }

  Future<void> _take(Run of, Crossing file) async {
    try {
      await _receiveOne(of, file);
    } on LinkProblem catch (e) {
      file.problem = e.words;
    } on FileSystemException catch (e) {
      debugPrint('Hotspot Drop: $e');
      file.problem = _full.contains(e.osError?.errorCode) ? 'Not enough free space here' : "This file can't be saved here";
    } catch (e) {
      debugPrint('Hotspot Drop: $e');
      file.problem = "This file couldn't be received";
    }
  }

  Future<void> _receiveOne(Run of, Crossing file) async {
    await folder.create(recursive: true);
    final target = await _free(file.name);
    try {
      await _write(of, file, target);
    } finally {
      _names.remove(target.path.toLowerCase());
    }
  }

  Future<void> _write(Run of, Crossing file, File target) async {
    final part = File('${target.path}.part');
    final sink = await part.open(mode: FileMode.write);
    String? tag;
    var at = 0, tries = 0;
    try {
      while (at < file.size || file.size == 0) {
        if (phase != Phase.connected) throw const LinkProblem('Stopped');
        try {
          final request = await _open('GET', 'file/${file.key}');
          if (at > 0) {
            request.headers
              ..set(HttpHeaders.rangeHeader, 'bytes=$at-')
              ..set(HttpHeaders.ifRangeHeader, tag ?? '');
          }
          final response = await request.close();
          if (response.statusCode == 404 || response.statusCode == 410) throw const LinkProblem('No longer offered');
          if (response.isRedirect) throw const LinkProblem('The phone refused this file');
          if (response.statusCode != 200 && response.statusCode != 206) throw const HttpException('Refused');
          tag = response.headers.value(HttpHeaders.etagHeader);
          if (response.statusCode == 200 && at > 0) {
            // The phone starts from the beginning.
            at = 0;
            file.bytes = 0;
            await sink.setPosition(0);
          }
          await for (final bytes in response.timeout(_patience)) {
            // Or it could fill this device.
            if (at + bytes.length > file.size) throw const LinkProblem('The phone sent more than it promised');
            await sink.writeFrom(bytes);
            at += bytes.length;
            file.bytes = at;
            of.add(bytes.length);
            tries = 0;
          }
          if (file.size == 0) break;
        } on LinkProblem {
          rethrow;
        } on FileSystemException {
          rethrow;
        } on Exception {
          if (++tries > 20) throw const LinkProblem('The connection was lost');
          await Future<void>.delayed(Duration(milliseconds: min(3000, 300 * tries)));
        }
      }
      if (at != file.size) throw const LinkProblem('The file changed on the phone while it was sent');
      await sink.close();
      await part.rename(target.path);
      file
        ..path = target.path
        ..done = true;
    } finally {
      if (!file.done) {
        await sink.close().then((_) {}, onError: (_) {});
        await part.delete().then((_) {}, onError: (_) {});
      }
    }
  }

  /// Names given to files that are on their way. Two of the same name can come at once.
  final _names = <String>{};

  /// A name that nothing in the folder has yet.
  Future<File> _free(String name) async {
    final dot = name.lastIndexOf('.');
    final (base, end) = dot > 0 ? (name.substring(0, dot), name.substring(dot)) : (name, '');
    for (var n = 0; ; n++) {
      final file = File('${folder.path}${Platform.pathSeparator}${n == 0 ? name : '$base ($n)$end'}');
      if (!_names.add(file.path.toLowerCase())) continue;
      if (!await file.exists() && !await File('${file.path}.part').exists()) return file;
      _names.remove(file.path.toLowerCase());
    }
  }

  /// The phone chooses the name, so it must not be able to choose the folder too.
  static String safeName(String raw) {
    var name = raw.split(RegExp(r'[/\\]')).last.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*\x7f]'), '_').trim();
    name = name.replaceFirst(RegExp(r'^\.+'), '');
    if (name.isEmpty) return 'file';
    if (name.length <= 120) return name;
    final dot = name.lastIndexOf('.');
    return name.substring(0, 100) + (dot > 0 ? name.substring(dot, min(name.length, dot + 11)) : '');
  }

  /// The same as the web page makes, so a file begun in a browser continues here.
  static Future<String> fingerprint(Source file) async {
    const part = 65536;
    var a = 0xdeadbeef, b = 0x41c6ce57;
    final size = file.size, source = await file.open();
    try {
      for (final at in [0, size ~/ 2, max(0, size - part)]) {
        for (final byte in await source.read(at, part)) {
          a = ((a ^ byte) * 2654435761) & 0xffffffff;
          b = ((b ^ byte) * 1597334677) & 0xffffffff;
        }
      }
    } finally {
      await source.close();
    }
    return a.toRadixString(16) + b.toRadixString(16);
  }

  // ---------- Requests ----------

  Future<HttpClientRequest> _open(String method, String path) async {
    final client = _client, base = _base;
    if (client == null || base == null) throw const SocketException('Not connected');
    final request = await client.openUrl(method, base.resolve(path));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'HotspotDrop (${Platform.isAndroid
          ? 'Android'
          : Platform.isIOS
          ? 'iPhone'
          : Platform.isWindows
          ? 'Windows'
          : 'Mac'})',
    );
    // Never led to another device.
    request.followRedirects = false;
    if (_cookie != null) request.headers.set(HttpHeaders.cookieHeader, _cookie!);
    return request;
  }

  Future<(int, String, HttpHeaders)> _call(String method, String path, {Map<String, String>? form}) async {
    final request = await _open(method, path);
    if (form != null) {
      final body = utf8.encode(Uri(queryParameters: form).query);
      request
        ..headers.set(HttpHeaders.contentTypeHeader, 'application/x-www-form-urlencoded')
        ..contentLength = body.length
        ..add(body);
    } else if (method == 'POST') {
      request.contentLength = 0;
    }
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response), response.headers);
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }
}
