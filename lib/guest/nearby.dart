import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A phone that shows a new link right now.
class Found {
  Found(this.name, this.address, this.link);

  final String name;
  final Uri address;
  final String link;
  DateTime at = DateTime.now();
}

/// Asks each device on the network with [question], and returns what came back, with the address of each.
typedef Sweep = Future<List<(String, List<int>)>> Function(Uint8List question);

/// Finds phones on this network that wait for a connection, by asking everyone on it. See Beacon.kt.
/// Some networks don't pass such questions on. The code and the address work there too.
class Nearby extends ChangeNotifier {
  Nearby({this.to, this.sweep});

  static const port = 45892;
  static final _question = ascii.encode('HOTSPOT-DROP? 1');
  static const _forgetAfter = Duration(seconds: 7);

  /// Whom to ask, given by tests. Otherwise everyone.
  final List<InternetAddress>? to;

  /// Asks in another way, where the system doesn't let an app speak to everyone at once.
  final Sweep? sweep;
  final _sockets = <String, RawDatagramSocket>{};
  final _found = <String, Found>{};
  Timer? _timer;
  bool _asking = false;

  List<Found> get found => _found.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(Duration(milliseconds: sweep == null ? 1500 : 2500), (_) => _ask());
    _ask();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    for (final s in _sockets.values) {
      s.close();
    }
    _sockets.clear();
    if (_found.isEmpty) return;
    _found.clear();
    notifyListeners();
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    try {
      final before = _found.length;
      _found.removeWhere((_, f) => DateTime.now().difference(f.at) > _forgetAfter);
      if (_found.length != before) notifyListeners();

      if (sweep != null) {
        for (final (host, answer) in await sweep!(_question)) {
          _answer(host, answer);
        }
        return;
      }

      final mine = <String>{
        for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
          // Not over mobile data or a VPN.
          if (!RegExp(r'^(tun|rmnet|ccmni|utun|ppp)').hasMatch(i.name))
            for (final a in i.addresses) a.address,
        if (to != null) InternetAddress.loopbackIPv4.address,
      };
      for (final gone in _sockets.keys.where((a) => !mine.contains(a)).toList()) {
        _sockets.remove(gone)!.close();
      }
      for (final address in mine) {
        if (_timer == null) return;
        try {
          final socket = _sockets[address] ??= await _open(address);
          final all = to ?? [InternetAddress('255.255.255.255'), InternetAddress('${address.substring(0, address.lastIndexOf('.'))}.255')];
          for (final a in all) {
            socket.send(_question, a, port);
          }
        } on SocketException {
          // This network can't be asked. Another one may.
          _sockets.remove(address)?.close();
        }
      }
    } on SocketException {
      // No network at the moment.
    } on PlatformException {
      // The same, told by the system.
    } finally {
      _asking = false;
      if (_timer == null) stop();
    }
  }

  Future<RawDatagramSocket> _open(String address) async {
    final socket = await RawDatagramSocket.bind(address, 0);
    socket
      ..broadcastEnabled = true
      ..listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final packet = socket.receive();
          if (packet != null) _answer(packet.address.address, packet.data);
          // A question that can't be sent closes the socket. The next question then opens another.
        },
        onError: (_) {},
        onDone: () => _sockets.removeWhere((_, s) => identical(s, socket)),
      );
    return socket;
  }

  void _answer(String host, List<int> answer) {
    if (_timer == null) return;
    try {
      final m = jsonDecode(utf8.decode(answer)) as Map;
      final link = m['link'] as String, at = m['port'] as int, name = (m['name'] as String).trim();
      if (m['app'] != 'hotspot-drop' || !RegExp(r'^[a-z0-9]{1,40}$').hasMatch(link) || at < 1 || at > 65535) return;
      final known = _found[link];
      if (known != null) {
        known.at = DateTime.now();
        return;
      }
      // One phone has one link, also when it is reached in two ways.
      _found[link] = Found(
        name.isEmpty ? 'Android phone' : String.fromCharCodes(name.runes.take(40)),
        Uri(scheme: 'http', host: host, port: at, path: '/$link/'),
        link,
      );
      notifyListeners();
    } catch (_) {
      // Not an answer to this question.
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
