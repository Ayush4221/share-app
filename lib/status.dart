/// What the screen is about right now. Each stage has its own words and drawing.
enum Stage { problem, home, join, code, asking, connected, receiving, paused, sending, received, sent }

/// One file being sent or received, as reported by the Kotlin server.
class Transfer {
  Transfer(Map<Object?, Object?> m)
    : id = m['id'] as String,
      uri = m['uri'] as String?,
      name = m['name'] as String,
      size = m['size'] as int,
      bytes = m['bytes'] as int,
      incoming = m['incoming'] as bool,
      state = m['state'] as String,
      speed = m['mbps'] as double,
      batch = m['batch'] as String,
      moved = m['moved'] as int,
      from = m['from'] as double,
      to = m['to'] as double,
      paused = m['paused'] as double? ?? 0,
      gone = m['gone'] as bool? ?? false;

  final String id;

  /// Where a received file was saved, once it is complete.
  final String? uri;
  final String name;
  final int size;
  final int bytes;
  final bool incoming;
  final String state;
  final double speed;
  final String batch;

  /// Bytes that crossed the air this session. Less than [bytes] if part arrived earlier.
  final int moved;

  /// When the first and last bytes moved, in seconds on the phone's own clock.
  final double from;
  final double to;

  /// Seconds between [from] and [to] in which nothing arrived.
  final double paused;

  /// Deleted or moved away on this phone after it arrived.
  final bool gone;

  bool get done => state == 'done';
  bool get active => state == 'active';
}

enum FileState { waiting, sending, sent, receiving, received, earlier }

/// One line in the file list.
class FileItem {
  const FileItem({
    required this.key,
    required this.name,
    required this.size,
    required this.state,
    this.bytes = 0,
    this.uri,
    this.sharedId,
    this.note,
  });

  final String key;
  final String name;
  final int size;
  final int bytes;
  final FileState state;

  /// Where the file is on this phone. Missing until a received file is complete.
  final String? uri;

  /// Set while the other device can download this file.
  final String? sharedId;

  /// Said instead of the state, such as why a file did not arrive.
  final String? note;

  bool get incoming => switch (state) {
    FileState.receiving || FileState.received || FileState.earlier => true,
    _ => false,
  };
}

class SharedFile {
  SharedFile(Map<Object?, Object?> m)
    : id = m['id'] as String,
      uri = m['uri'] as String?,
      name = m['name'] as String,
      size = m['size'] as int;

  final String id;
  final String? uri;
  final String name;
  final int size;
}

/// The files the main display follows, added together.
class Job {
  const Job({
    required this.batch,
    required this.name,
    required this.files,
    required this.filesDone,
    required this.size,
    required this.bytes,
    required this.speed,
    required this.moved,
    required this.seconds,
    required this.paused,
  });

  factory Job.of(List<Transfer> list, {int files = 0, int size = 0}) {
    final timed = list.where((t) => t.moved > 0 && t.to > t.from);
    final from = timed.fold(double.infinity, (v, t) => t.from < v ? t.from : v);
    final to = timed.fold(0.0, (v, t) => t.to > v ? t.to : v);
    final known = list.fold(0, (n, t) => n + t.size);
    return Job(
      batch: list.last.batch,
      name: (list.where((t) => t.active).lastOrNull ?? list.last).name,
      files: files > list.length ? files : list.length,
      filesDone: list.where((t) => t.done).length,
      size: size > known ? size : known,
      bytes: list.fold(0, (n, t) => n + t.bytes),
      speed: list.fold(0, (n, t) => n + t.speed),
      moved: list.fold(0, (n, t) => n + t.moved),
      seconds: to > from ? to - from : 0,
      paused: list.fold(0, (n, t) => n + t.paused),
    );
  }

  final String batch;
  final String name;
  final int files;
  final int filesDone;
  final int size;
  final int bytes;
  final double speed;
  final int moved;
  final double seconds;

  /// How much of [seconds] was spent waiting for the other device.
  final double paused;

  double get progress => size == 0 ? 1 : (bytes / size).clamp(0.0, 1.0);

  /// Speed while data was moving. Pauses are shown separately, because they say nothing about the Wi-Fi.
  double get average => seconds > paused ? moved / 1e6 / (seconds - paused) : 0;
  double? get secondsLeft => speed > 0.1 ? (size - bytes) / 1e6 / speed : null;
}

class Status {
  Status(Map<Object?, Object?> m, [List<FileItem> earlier = const []])
    : error = m['error'] as String?,
      opened = m['opened'] as String?,
      hosts = (m['hosts'] as List<Object?>? ?? const []).cast<String>(),
      link = m['link'] as String?,
      code = (m['asking'] as Map<Object?, Object?>?)?['code'] as String?,
      wrong = (m['asking'] as Map<Object?, Object?>?)?['wrong'] as int? ?? 0,
      freeBytes = m['freeBytes'] as int? ?? 0,
      totalBytes = m['totalBytes'] as int? ?? 0,
      frequency = m['frequency'] as int? ?? 0,
      linkSpeed = m['linkSpeed'] as int? ?? 0,
      changes = m['changes'] as int? ?? 0,
      connected = m['guest'] != null,
      device = switch (((m['asking'] ?? m['guest']) as Map<Object?, Object?>?)?['device']) {
        null => 'other device',
        'Android' => 'Android phone',
        'Windows' => 'Windows computer',
        final Object d => '$d',
      },
      hidden = (m['guest'] as Map<Object?, Object?>?)?['hidden'] as bool? ?? false,
      silent = (m['guest'] as Map<Object?, Object?>?)?['silent'] as bool? ?? false,
      place = (m['guest'] as Map<Object?, Object?>?)?['app'] == true ? 'app' : 'page',
      transfers = _maps(m['transfers']).map(Transfer.new).toList(),
      shared = _maps(m['shared']).map(SharedFile.new).toList() {
    files = _list(transfers, shared, earlier);
    final batch = m['batch'] as Map<Object?, Object?>?;
    final incoming = transfers.where((t) => t.incoming && t.batch == batch?['id']).toList();
    final outgoing = transfers.where((t) => !t.incoming && t.active).toList();
    final last = transfers.where((t) => t.done && !t.gone).fold<Transfer?>(null, (a, b) => a == null || b.to >= a.to ? b : a);
    Job batchJob() => Job.of(incoming, files: batch!['files'] as int, size: batch['bytes'] as int);

    if (error != null) {
      stage = Stage.problem;
    } else if (code != null) {
      stage = Stage.asking;
    } else if (!connected) {
      stage = link == null ? Stage.home : (hosts.isEmpty ? Stage.join : Stage.code);
    } else if (incoming.isNotEmpty && batch!['ended'] != true && !batchJob().finished) {
      job = batchJob();
      stage = incoming.any((t) => t.active) || job!.filesDone > 0 && _recent(incoming) ? Stage.receiving : Stage.paused;
    } else if (outgoing.isNotEmpty) {
      job = Job.of(outgoing);
      stage = Stage.sending;
    } else if (last != null && last.incoming) {
      job = last.batch == batch?['id'] ? batchJob() : Job.of([last]);
      stage = Stage.received;
    } else if (last != null) {
      job = Job.of([last]);
      stage = Stage.sent;
    } else {
      stage = Stage.connected;
    }
  }

  final String? error;

  /// Addresses of this phone, without the secret part.
  final List<String> hosts;

  /// The address of another phone, when a link has just opened this app.
  final String? opened;

  /// The secret part of the link on show. Null when no new device can ask to connect.
  final String? link;

  /// The number to type on the other device, while one asks to connect.
  final String? code;

  /// Wrong numbers typed there. The third ends the request.
  final int wrong;
  final int freeBytes;
  final int totalBytes;

  List<String> get urls => [
    if (link != null)
      for (final h in hosts) '$h/$link/',
  ];
  final int frequency;
  final int linkSpeed;

  /// Goes up when files on this phone change, so the list has to be read again.
  final int changes;

  /// A device was allowed in and has not left.
  final bool connected;

  /// The connected device has not been heard from for a few seconds.
  final bool silent;

  /// Where the other device is connected: in the app, or on a web page.
  final String place;
  final List<Transfer> transfers;
  final List<SharedFile> shared;

  /// What the other person is using, for the words on screen.
  final String device;

  /// The page on the other device says it is in the background.
  final bool hidden;

  /// Files still on offer first, then the newest. A file that was offered and sent is one line.
  late final List<FileItem> files;
  late final Stage stage;
  Job? job;

  static List<FileItem> _list(List<Transfer> transfers, List<SharedFile> shared, List<FileItem> earlier) {
    final moved = {for (final t in transfers) t.id};
    final offers = {for (final f in shared) f.id: f};
    final saved = {for (final t in transfers) t.uri};
    return [
      for (final f in shared.reversed)
        if (!moved.contains(f.id)) FileItem(key: f.id, name: f.name, size: f.size, state: FileState.waiting, uri: f.uri, sharedId: f.id),
      for (final t in transfers.reversed)
        if (!t.gone)
          FileItem(
            key: t.id,
            name: t.name,
            size: t.size,
            bytes: t.bytes,
            state: t.incoming ? (t.done ? FileState.received : FileState.receiving) : (t.done ? FileState.sent : FileState.sending),
            uri: t.incoming ? t.uri : offers[t.id]?.uri,
            sharedId: offers[t.id]?.id,
          ),
      for (final f in earlier)
        if (!saved.contains(f.uri)) f,
    ];
  }

  static Iterable<Map<Object?, Object?>> _maps(Object? list) => (list as List<Object?>? ?? const []).cast<Map<Object?, Object?>>();

  /// Between two small files nothing is active for a moment. That is not a pause.
  static bool _recent(List<Transfer> list) => list.last.done;

  bool get slowBand => frequency > 0 && frequency < 3000;

  /// Joined to the hotspot of an iPhone, which always hands out these addresses.
  bool get onHotspot => hosts.isNotEmpty && Uri.parse(hosts.first).host.startsWith('172.20.10.');

  /// This phone is the hotspot. Then it isn't joined to any Wi-Fi itself.
  bool get isHotspot => hosts.isNotEmpty && !onHotspot && frequency <= 0;

  String get where => hosts.isEmpty
      ? 'No Wi-Fi'
      : onHotspot
      ? "iPhone's hotspot"
      : frequency > 0
      ? 'Shared Wi-Fi'
      : "This phone's hotspot";

  String? get band => hosts.isEmpty || frequency <= 0
      ? null
      : frequency < 3000
      ? '2.4 GHz'
      : frequency < 5925
      ? '5 GHz'
      : '6 GHz';
}

extension on Job {
  bool get finished => filesDone >= files;
}

String formatSize(num bytes) {
  if (bytes >= 1e9) return '${(bytes / 1e9).toStringAsFixed(2)} GB';
  if (bytes >= 1e6) return '${(bytes / 1e6).toStringAsFixed(1)} MB';
  return '${(bytes / 1e3).ceil()} KB';
}

/// 1,000 is easier to read than 1000.
String formatCount(int n) => '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

String formatTime(double seconds) {
  if (seconds < 10) return '${seconds.toStringAsFixed(1)} s';
  final whole = seconds.round();
  return whole < 60 ? '$whole s' : '${whole ~/ 60} min ${whole % 60} s';
}
