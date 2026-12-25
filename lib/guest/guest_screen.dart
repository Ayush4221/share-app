import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../controls.dart';
import '../drawing.dart';
import '../file_list.dart';
import '../glass.dart';
import '../logo.dart';
import '../palette.dart';
import '../scene.dart';
import '../status.dart';
import 'phone_link.dart';

const _title = TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8);

/// The app on a Mac or iPhone: connect to the Android phone, choose files, and see what arrives.
class GuestScreen extends StatefulWidget {
  const GuestScreen({super.key, this.link, this.iphone = false});

  /// Given by tests. Otherwise the screen makes its own.
  final PhoneLink? link;

  /// On an iPhone. Otherwise this is a window on a Mac.
  final bool iphone;

  @override
  State<GuestScreen> createState() => _GuestScreenState();
}

class _GuestScreenState extends State<GuestScreen> with TickerProviderStateMixin {
  static const _host = MethodChannel('hotspot_drop');
  static const _mostSheets = 12;

  final _scene = Scene();
  final _address = TextEditingController();
  final _number = TextEditingController();
  late final Ticker _ticker = createTicker(_advance);
  late final _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  late final Animation<Palette> _colours = _light.drive(PaletteTween(begin: Palette.dark, end: Palette.light));
  Duration _last = Duration.zero;
  Timer? _timer;
  PhoneLink? _link;
  Phase _phase = Phase.away;
  bool _hover = false, _awake = false;

  /// Photos are being copied out of the library.
  bool _preparing = false;

  /// Something to say that is not about the connection.
  String? _hint;

  /// Copies made for sending that have been thrown away again.
  final _discarded = <String>{};

  bool get _iphone => widget.iphone;
  Device get _device => _iphone ? Device.iphone : Device.laptop;

  @override
  void initState() {
    super.initState();
    _scene.onWake = () {
      if (_ticker.isActive || _scene.still) return;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _ticker.isActive) return;
        _last = Duration.zero;
        _ticker.start();
      });
      SchedulerBinding.instance.scheduleFrame();
    };
    _host.setMethodCallHandler(_fromHost);
    // With an address the button connects, without one it scans.
    if (_iphone) _address.addListener(() => setState(() {}));
    _begin();
    // Shows the speed and the progress. Everything else is told by the link itself.
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_link?.moving ?? false) _changed();
    });
  }

  Future<void> _begin() async {
    var link = widget.link;
    if (link == null) {
      final folder = await _host.invokeMethod<String>('folder');
      link = PhoneLink(folder: Directory(folder!));
    }
    if (!mounted) return link.dispose();
    link.addListener(_changed);
    setState(() => _link = link);
    _scene.show(_moment());
  }

  Future<Object?> _fromHost(MethodCall call) async {
    if (!mounted) return null;
    if (call.method == 'hover') setState(() => _hover = call.arguments as bool);
    if (call.method == 'dropped') {
      setState(() => _hover = false);
      unawaited(_link?.send((call.arguments as List).cast<String>()));
    }
    return null;
  }

  void _changed() {
    if (!mounted) return;
    final link = _link!;
    if (link.phase != _phase) {
      _phase = link.phase;
      _hint = null;
      _number.clear();
      if (_phase == Phase.connected) _address.clear();
    }
    if (link.moving != _awake) {
      _awake = link.moving;
      unawaited(_host.invokeMethod<void>('awake', _awake).then((_) {}, onError: (_) {}));
    }
    if (_iphone) _discard(link);
    setState(() {});
    _scene.show(_moment());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scene.still = MediaQuery.disableAnimationsOf(context);
    final light = MediaQuery.platformBrightnessOf(context) == Brightness.light;
    if (_ticker.isActive || _link != null) {
      _light.animateTo(light ? 1 : 0);
    } else {
      _light.value = light ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _link?.removeListener(_changed);
    if (widget.link == null) _link?.dispose();
    _ticker.dispose();
    _light.dispose();
    _scene.dispose();
    _address.dispose();
    _number.dispose();
    super.dispose();
  }

  void _advance(Duration now) {
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (!_scene.advance(dt)) _ticker.stop();
  }

  /// The drawing keeps the phone on the left, as on the phone's own screen.
  Moment _moment() {
    final link = _link;
    if (link == null || link.phase != Phase.connected) return Moment(device: _device, solid: true);
    final run = link.run;
    if (run == null) return Moment(device: _device, solid: true, linked: true, broken: link.silent);
    final files = run.files.skip(max(0, run.files.length - _mostSheets));
    return Moment(
      device: _device,
      solid: true,
      linked: true,
      broken: link.silent,
      incoming: run.outgoing,
      job: true,
      moving: !run.over && !link.silent,
      filled: run.over ? (run.arrived > 0 ? 1 : 0) : run.progress,
      sheets: [
        for (final f in files)
          SheetInfo(key: f.key, name: f.name, uri: f.path, to: (f.outgoing ? 1 - _part(f) : _part(f)).toDouble(), arrived: f.done),
      ],
    );
  }

  static double _part(Crossing f) => f.done
      ? 1
      : f.size == 0
      ? 0
      : min(.999, f.bytes / f.size);

  /// The iPhone hands out copies of what was chosen. They go once they have been sent.
  void _discard(PhoneLink link) {
    for (final f in link.files) {
      final path = f.path;
      if (!f.outgoing || !f.over || path == null || !_discarded.add(path)) continue;
      // The list keeps its small picture.
      Thumbs.load(path).then((_) => _host.invokeMethod<void>('discard', path)).then((_) {}, onError: (_) {});
    }
  }

  Future<void> _pick([String? from]) async {
    if (_preparing) return;
    setState(() {
      _preparing = true;
      _hint = null;
    });
    try {
      final paths = await _host.invokeListMethod<String>('pick', from);
      if (paths != null) unawaited(_link?.send(paths));
    } on PlatformException catch (e) {
      _hint = e.message;
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _scan() async {
    setState(() => _hint = null);
    try {
      final code = await _host.invokeMethod<String>('scan');
      if (code == null || !mounted) return;
      if (PhoneLink.parse(code) == null) {
        setState(() => _hint = "That isn't a Hotspot Drop code. Scan the one on the Android phone.");
      } else {
        await _link!.ask(code);
      }
    } on PlatformException catch (e) {
      if (mounted) setState(() => _hint = e.message);
    }
  }

  void _openFolder() => _host.invokeMethod<void>('openFolder', _link!.folder.path);

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _colours,
    builder: (context, _) {
      final palette = _colours.value, link = _link;
      return Scaffold(
        backgroundColor: palette.paper,
        body: DefaultTextStyle(
          style: TextStyle(fontFamily: 'Roboto', color: palette.ink, fontSize: 16, height: 1.4),
          child: link == null ? const SizedBox.expand() : BackdropGroup(child: _body(link, palette)),
        ),
      );
    },
  );

  Widget _body(PhoneLink link, Palette palette) => LayoutBuilder(
    builder: (context, box) {
      final edge = MediaQuery.paddingOf(context);
      final wide = min(box.maxWidth, 560.0);
      final scale = min(wide / 390, box.maxHeight * .42 / 350);
      final side = max(12.0, (box.maxWidth - wide) / 2 + 12);
      return Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 56 + edge.top),
                      ExcludeSemantics(
                        child: RepaintBoundary(
                          child: CustomPaint(size: Size(wide, 350 * scale), painter: ScenePainter(_scene, scale, _colours)),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(24, 12, 24, 120 + edge.bottom),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _words(link, palette),
                            const SizedBox(height: 24),
                            for (final f in link.files) KeyedSubtree(key: ValueKey(f.key), child: _row(link, f, palette)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(top: 10 + edge.top, left: side, right: side, child: _bar(link, palette)),
          Positioned(
            bottom: max(12, edge.bottom),
            left: side,
            right: side,
            child: Glass(
              palette: palette,
              child: Padding(padding: const EdgeInsets.all(10), child: _buttons(link, palette)),
            ),
          ),
          if (_hover)
            Positioned.fill(
              child: IgnorePointer(
                child: _DropHere(palette: palette, ready: link.phase == Phase.connected),
              ),
            ),
        ],
      );
    },
  );

  Widget _bar(PhoneLink link, Palette palette) => Glass(
    palette: palette,
    radius: 26,
    child: SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Logo(palette: palette, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                link.phase == Phase.connected ? '${link.phone} connected' : 'Hotspot Drop',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            if (link.phase == Phase.connected)
              TextLink('Disconnect', onTap: link.disconnect, padding: const EdgeInsets.symmetric(vertical: 10)),
          ],
        ),
      ),
    ),
  );

  Widget _buttons(PhoneLink link, Palette palette) => switch (link.phase) {
    Phase.away => ButtonBar2(
      palette: palette,
      main: link.busy
          ? (text: 'Connecting', filled: true, onTap: () {})
          : _iphone && _address.text.trim().isEmpty
          ? (text: 'Scan the code', filled: true, onTap: _scan)
          : (text: 'Connect', filled: true, onTap: _connect),
      other: null,
    ),
    Phase.number => ButtonBar2(
      palette: palette,
      main: (text: 'Connect', filled: true, onTap: _enter),
      other: (text: 'Cancel', filled: false, onTap: link.disconnect),
    ),
    Phase.connected => ButtonBar2(
      palette: palette,
      main: (
        text: _preparing && _iphone
            ? 'Preparing'
            : _iphone
            ? 'Choose photos'
            : 'Choose files',
        filled: !link.moving,
        onTap: () => _pick(_iphone ? 'photos' : null),
      ),
      other: _iphone ? (text: 'Files', filled: false, onTap: () => _pick('files')) : (text: 'Downloads', filled: false, onTap: _openFolder),
    ),
  };

  void _connect() => _link!.ask(_address.text);

  void _enter() {
    if (_number.text.length != 4) return;
    _link!.enter(_number.text).then((_) {
      if (mounted) _number.clear();
    });
  }

  Widget _words(PhoneLink link, Palette palette) {
    final soft = TextStyle(color: palette.soft);
    return switch (link.phase) {
      Phase.away => _Words(
        title: _iphone ? 'Connect to the Android phone' : 'Connect to your phone',
        notice: _hint ?? link.notice,
        children: [
          Text(
            _iphone
                ? 'Open Hotspot Drop there and tap New connection. Scan its code, or type the address:'
                : 'On the phone, open Hotspot Drop and tap New connection. Type the address it shows:',
            style: soft,
          ),
          const SizedBox(height: 10),
          _Field(
            key: const ValueKey('address'),
            controller: _address,
            label: 'Address on the phone',
            hint: 'http://192.168.1.2:8080/\u2026',
            palette: palette,
            focus: !_iphone,
            onDone: _connect,
          ),
          if (_iphone) _received(),
        ],
      ),
      Phase.number => _Words(
        title: 'Type the number',
        notice: link.notice,
        children: [
          Text('${link.phone} shows four digits.', style: soft),
          const SizedBox(height: 10),
          _Field(
            key: const ValueKey('number'),
            controller: _number,
            label: 'Number on the phone',
            digits: true,
            palette: palette,
            onDone: _enter,
          ),
        ],
      ),
      Phase.connected => _connected(link, palette, soft),
    };
  }

  Widget _connected(PhoneLink link, Palette palette, TextStyle soft) {
    final run = link.run;
    if (link.silent) {
      return _Words(
        title: "${link.phone} isn't answering",
        children: [
          Text('Open Hotspot Drop on the phone, and check that both are on the same network. It continues by itself.', style: soft),
        ],
      );
    }
    if (run == null) {
      return _Words(
        title: '${link.phone} connected',
        notice: _hint,
        children: [
          Text(
            _iphone
                ? 'Choose photos or files to send. Keep this app open while they move.'
                : 'Drop files anywhere in this window, or choose them. Files that the phone offers are saved in Downloads, Hotspot Drop.',
            style: soft,
          ),
          if (_iphone) _received(),
        ],
      );
    }
    final what = run.files.length == 1 ? run.files.first.name : '${run.files.length} files';
    if (!run.over) {
      final speed = run.speed, left = speed > .1 ? (run.size - run.bytes) / 1e6 / speed : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: 74, child: SpeedNumber(speed)),
          const SizedBox(height: 8),
          Container(height: .9, color: palette.ink),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${run.outgoing ? 'Sending' : 'Receiving'} $what',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (left != null)
                Text('${formatTime(max(1, left.ceilToDouble()))} left', style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          Text('${formatSize(run.bytes)} of ${formatSize(run.size)}', style: soft),
        ],
      );
    }
    final failed = run.failed;
    final there = run.moved == 0 && run.size > 0;
    return _Words(
      title: failed != null
          ? (run.files.length == 1
                ? "$what didn't ${run.outgoing ? 'send' : 'arrive'}"
                : '${run.arrived} of $what ${run.outgoing ? 'sent' : 'received'}')
          : there
          ? 'Already on the phone: $what'
          : '${run.outgoing ? 'Sent' : 'Received'} $what',
      notice: _hint ?? failed?.problem,
      children: [
        if (failed == null)
          Text(
            there || run.seconds < .05
                ? formatSize(run.size)
                : '${formatSize(run.size)} in ${formatTime(run.seconds)}, ${SpeedNumber.format(run.average)} MB/s',
            style: soft,
          ),
        if (!run.outgoing && run.arrived > 0) _iphone ? _received() : Text('Saved in Downloads, Hotspot Drop', style: soft),
      ],
    );
  }

  /// Opens the Files app at this app's folder.
  Widget _received() => Align(
    alignment: Alignment.centerLeft,
    child: TextLink('Received files', onTap: _openFolder),
  );

  Widget _row(PhoneLink link, Crossing f, Palette palette) => FileRow(
    file: FileItem(
      key: f.key,
      name: f.name,
      size: f.size,
      bytes: f.bytes,
      uri: f.done || f.outgoing ? f.path : null,
      note: f.problem,
      state: f.outgoing
          ? (f.done
                ? FileState.sent
                : f.bytes == 0
                ? FileState.waiting
                : FileState.sending)
          : (f.done ? FileState.received : FileState.receiving),
    ),
    device: 'phone',
    palette: palette,
    onOpen: (file) => _host.invokeMethod<void>('open', file.uri),
    onRemove: (_) {},
  );
}

class _Words extends StatelessWidget {
  const _Words({required this.title, required this.children, this.notice});

  final String title;
  final List<Widget> children;

  /// What went wrong last.
  final String? notice;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _title),
      const SizedBox(height: 10),
      if (notice != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            liveRegion: true,
            child: Text(notice!, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ...children,
    ],
  );
}

/// One line to type on, ruled like the rest of the drawing.
class _Field extends StatelessWidget {
  const _Field({
    super.key,
    required this.controller,
    required this.label,
    required this.palette,
    required this.onDone,
    this.hint,
    this.digits = false,
    this.focus = true,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool digits;

  /// Ready to type in at once.
  final bool focus;
  final Palette palette;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    UnderlineInputBorder line(double w) => UnderlineInputBorder(
      borderSide: BorderSide(color: palette.ink, width: w),
    );
    return Semantics(
      label: label,
      child: TextField(
        controller: controller,
        autofocus: focus,
        textInputAction: TextInputAction.go,
        // Clear of the bars that float over the page.
        scrollPadding: const EdgeInsets.fromLTRB(20, 80, 20, 130),
        autocorrect: false,
        enableSuggestions: false,
        cursorColor: palette.ink,
        keyboardType: digits ? TextInputType.number : TextInputType.url,
        inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)] : null,
        style: digits
            ? const TextStyle(
                fontSize: 44,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: 18,
                fontFeatures: [FontFeature.tabularFigures()],
              )
            : const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: palette.soft, fontWeight: FontWeight.w400),
          enabledBorder: line(1.2),
          focusedBorder: line(2),
        ),
        // The last digit connects by itself.
        onChanged: digits ? (t) => t.length == 4 ? onDone() : null : null,
        onSubmitted: (_) => onDone(),
      ),
    );
  }
}

/// While files are held over the window.
class _DropHere extends StatelessWidget {
  const _DropHere({required this.palette, required this.ready});

  final Palette palette;
  final bool ready;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: palette.paper.withValues(alpha: .97),
    child: CustomPaint(
      painter: _DashedFrame(palette),
      child: Center(child: Text(ready ? 'Drop to send' : 'Connect to the phone first', style: _title)),
    ),
  );
}

class _DashedFrame extends CustomPainter {
  _DashedFrame(this.palette);

  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) => Pen(
    canvas,
    palette.ink,
    palette.paper,
  ).line(Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(18), const Radius.circular(26))), w: 2, dash: const [8, 7]);

  @override
  bool shouldRepaint(_DashedFrame old) => old.palette != palette;
}
