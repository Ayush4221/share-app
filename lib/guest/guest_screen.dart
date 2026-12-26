import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../controls.dart';
import '../drawing.dart';
import '../file_list.dart';
import '../files_view.dart';
import '../glass.dart';
import '../help_view.dart';
import '../logo.dart';
import '../nav_bar.dart';
import '../palette.dart';
import '../problems.dart';
import '../scene.dart';
import '../status.dart';
import 'nearby.dart';
import 'phone_link.dart';
import 'source.dart';

const _title = TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8);

/// Where the app runs that joins a phone.
enum Kind { mac, iphone, android }

/// Joins an Android phone that shows a new link: connect, choose files, and see what arrives.
/// This is the whole app on a Mac or iPhone. On an Android phone it opens from the home screen.
class GuestScreen extends StatefulWidget {
  const GuestScreen({super.key, this.kind = Kind.mac, this.opened, this.phone, this.link, this.nearby});

  final Kind kind;

  /// The address of a phone whose page or code opened the app. The home screen of an Android phone passes it on.
  final ValueNotifier<String?>? opened;

  /// This Android phone's own files and storage, for the Files page.
  final ValueListenable<Status>? phone;

  /// Given by tests. Otherwise the screen makes its own.
  final PhoneLink? link;
  final Nearby? nearby;

  @override
  State<GuestScreen> createState() => _GuestScreenState();
}

class _GuestScreenState extends State<GuestScreen> with TickerProviderStateMixin {
  /// On Android the plain name belongs to the home screen.
  late final _host = MethodChannel(_android ? 'hotspot_drop/guest' : 'hotspot_drop');
  static const _mostSheets = 12;

  final _scene = Scene();
  late final _address = TextEditingController();
  final _number = TextEditingController();
  late final Ticker _ticker = createTicker(_advance);
  late final _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  late final Animation<Palette> _colours = _light.drive(PaletteTween(begin: Palette.dark, end: Palette.light));
  Duration _last = Duration.zero;
  Timer? _timer;
  PhoneLink? _link;
  Phase _phase = Phase.away;
  bool _hover = false, _awake = false;

  /// The page that is open. Only an Android phone has the bar to change it, as on its main screen.
  Place _place = Place.home;
  int _way = 0;

  /// Photos are being copied out of the library.
  bool _preparing = false;
  bool _scanning = false;

  /// The app could not even find its folder.
  bool _failed = false;

  /// Something to say that is not about the connection.
  String? _hint;

  /// Copies made for sending that have been thrown away again.
  final _discarded = <String>{};

  /// Tests that bring their own link have no network to search.
  late final Nearby? _nearby = widget.nearby ?? (widget.link != null ? null : Nearby(sweep: _iphone ? _sweep : null));
  late final AppLifecycleListener _life;
  bool _shown = true;

  bool get _iphone => widget.kind == Kind.iphone;
  bool get _android => widget.kind == Kind.android;
  bool get _handheld => widget.kind != Kind.mac;
  Device get _device => switch (widget.kind) {
    Kind.mac => Device.laptop,
    Kind.iphone => Device.iphone,
    Kind.android => Device.android,
  };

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
    if (_handheld) _address.addListener(() => setState(() {}));
    widget.opened?.addListener(_opened);
    _nearby?.addListener(_search);
    _life = AppLifecycleListener(onHide: () => _look(false), onShow: () => _look(true));
    _begin();
    // Shows the speed and the progress. Everything else is told by the link itself.
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_link?.moving ?? false) _changed();
    });
  }

  Future<void> _begin() async {
    var link = widget.link;
    if (link == null) {
      try {
        link = PhoneLink(folder: Directory((await _host.invokeMethod<String>('folder'))!));
      } catch (e) {
        wordsFor(e, '');
        if (mounted) setState(() => _failed = true);
        return;
      }
    }
    if (!mounted) return link.dispose();
    link.addListener(_changed);
    setState(() => _link = link);
    _scene.show(_moment());
    _look(true);
    if (_android) unawaited(_host.invokeMethod<void>('prepare').then((_) {}, onError: (_) {}));
    if (_handheld) unawaited(_opened());
  }

  void _search() => setState(() {});

  Future<List<(String, List<int>)>> _sweep(Uint8List question) async => [
    for (final a in await _host.invokeListMethod<List<Object?>>('ask', question) ?? const <List<Object?>>[])
      (a[0]! as String, a[1]! as Uint8List),
  ];

  /// Connects to the phone whose page or code opened the app. Its number still has to be typed.
  Future<void> _opened() async {
    final address = widget.opened == null ? await _host.invokeMethod<String>('opened') : widget.opened!.value;
    if (!mounted || address == null || _link == null) return;
    widget.opened?.value = null;
    if (_link!.phase == Phase.connected) return setState(() => _hint = 'Disconnect first, then scan the new code again.');
    _hint = null;
    unawaited(_link!.ask(address));
  }

  /// Looks for phones only while someone could choose one.
  void _look(bool shown) {
    _shown = shown;
    final away = _link?.phase == Phase.away;
    _shown && away ? _nearby?.start() : _nearby?.stop();
  }

  void _go(Place place) {
    if (place == _place) {
      // Nothing is connected yet, so Home is the main screen.
      if (place == Place.home && _link?.phase == Phase.away && !_link!.busy) Navigator.maybePop(context);
      return;
    }
    setState(() {
      _way = (place.index - _place.index).sign;
      _place = place;
    });
  }

  /// Says [words] on the page that is open.
  void _say(String? words) {
    if (!mounted) return;
    setState(() => _hint = _place == Place.home ? words : null);
    if (words == null || _place == Place.home) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(words)));
  }

  Future<Object?> _fromHost(MethodCall call) async {
    if (!mounted) return null;
    if (call.method == 'hover') setState(() => _hover = call.arguments as bool);
    if (call.method == 'opened') unawaited(_opened());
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
      if (_phase != Phase.away) _go(Place.home);
      _number.clear();
      if (_phase == Phase.connected) _address.clear();
      _look(_shown);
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
    _life.dispose();
    widget.opened?.removeListener(_opened);
    _nearby?.removeListener(_search);
    if (widget.nearby == null) _nearby?.dispose();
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
      if (_android) {
        final chosen = await _host.invokeListMethod<Map<Object?, Object?>?>('pick') ?? const [];
        final files = chosen.nonNulls.map(PhoneFile.new).toList(), lost = chosen.length - files.length;
        unawaited(_link?.sendAll(files));
        if (lost > 0) _say(unreadable(lost));
      } else {
        final paths = await _host.invokeListMethod<String>('pick', from);
        if (paths != null) unawaited(_link?.send(paths));
      }
    } catch (e) {
      _say(wordsFor(e, "The files couldn't be opened. Try again."));
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _hint = null;
    });
    try {
      final code = await _host.invokeMethod<String>('scan');
      if (code == null || !mounted) return;
      if (PhoneLink.parse(code) == null) {
        setState(() => _hint = "That isn't a Hotspot Drop code. Scan the one on the Android phone.");
      } else {
        await _link!.ask(code);
      }
    } catch (e) {
      final words = wordsFor(e, "The scanner didn't start. Choose the phone in the list, or type its address.");
      if (mounted) setState(() => _hint = words);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _openFolder() =>
      _show('openFolder', _link!.folder.path, "The folder can't be opened here. The files are in Downloads, Hotspot Drop.");

  /// Opens something in another app. Android also says when no app can.
  Future<void> _show(String method, String? path, String otherwise) async {
    String? problem;
    try {
      if (await _host.invokeMethod<Object?>(method, path) == false) problem = otherwise;
    } catch (e) {
      problem = wordsFor(e, otherwise);
    }
    _say(problem);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _colours,
    builder: (context, _) {
      final palette = _colours.value, link = _link;
      final page = Scaffold(
        backgroundColor: palette.paper,
        body: DefaultTextStyle(
          style: TextStyle(fontFamily: 'Roboto', color: palette.ink, fontSize: 16, height: 1.4),
          child: _failed
              ? const SafeArea(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: _Words(title: "Hotspot Drop didn't start", children: [Text('Close the app fully and open it again.')]),
                  ),
                )
              : link == null
              ? const SizedBox.expand()
              : BackdropGroup(child: _body(link, palette)),
        ),
      );
      if (!_android) return page;
      return PopScope(
        canPop: link == null || link.phase == Phase.away && _place == Place.home,
        onPopInvokedWithResult: (left, _) {
          if (left || link == null) return;
          if (_place != Place.home) return _go(Place.home);
          link.moving ? setState(() => _hint = 'Files are still moving. Tap Disconnect to stop them.') : link.disconnect();
        },
        child: page,
      );
    },
  );

  Widget _body(PhoneLink link, Palette palette) => LayoutBuilder(
    builder: (context, box) {
      final edge = MediaQuery.paddingOf(context);
      final wide = min(box.maxWidth, 560.0);
      // With the bar there is less room for the drawing.
      final scale = min(wide / 390, box.maxHeight * (_android ? .34 : .42) / 350);
      final side = max(12.0, (box.maxWidth - wide) / 2 + 12);
      // The keyboard leaves little room, and nobody changes the page while typing.
      final places = MediaQuery.viewInsetsOf(this.context).bottom == 0;
      final buttons = _place == Place.help ? null : _buttons(link, palette);
      final below = _android ? Dock.heightOf(context, buttons: buttons != null, places: places) + 12 : 120 + edge.bottom;
      return Stack(
        children: [
          Positioned.fill(
            child: Arrive(
              key: ValueKey(_place),
              way: _way,
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide),
                  child: switch (_place) {
                    Place.home => _home(link, palette, scale, edge.top, below),
                    Place.files => _files(link, palette, EdgeInsets.fromLTRB(24, 76 + edge.top, 24, below)),
                    Place.help => SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(24, 76 + edge.top, 24, below),
                      child: HelpView(palette: palette),
                    ),
                  },
                ),
              ),
            ),
          ),
          if (_android) ...[
            EdgeFade(top: true, height: edge.top + 30, colours: _colours),
            EdgeFade(top: false, height: max(12, edge.bottom) + 34, colours: _colours),
          ],
          Positioned(top: 10 + edge.top, left: side, right: side, child: _bar(link, palette)),
          if (_android)
            Positioned(
              left: side - 12,
              right: side - 12,
              bottom: 0,
              child: Dock(
                place: _place,
                onGo: _go,
                palette: palette,
                buttons: buttons,
                places: places,
                progress: link.moving ? link.run!.progress : null,
              ),
            )
          else
            Positioned(
              bottom: max(12, edge.bottom),
              left: side,
              right: side,
              child: Glass(
                palette: palette,
                radius: Dock.radius,
                child: Padding(padding: const EdgeInsets.all(Dock.gap), child: buttons),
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

  /// Android has a page for all files, so Home shows the newest there. Elsewhere this list is the only one.
  static const _listed = 3;

  Widget _home(PhoneLink link, Palette palette, double scale, double top, double below) {
    // The files that wait come last, or they would hide what moves and what is here.
    int turn(Crossing f) => f.over ? 1 : (f.bytes > 0 ? 0 : 2);
    final files = [for (var t = 0; t < 3; t++) ...link.files.where((f) => turn(f) == t)];
    final shown = _android ? min(_listed, files.length) : files.length;
    const side = EdgeInsets.symmetric(horizontal: 24);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: 56 + top),
              ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(size: Size.fromHeight(350 * scale), painter: ScenePainter(_scene, scale, _colours)),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(24, 12, 24, 24), child: _words(link, palette)),
            ],
          ),
        ),
        SliverPadding(
          padding: side,
          sliver: SliverVariedExtentList.builder(
            itemCount: shown,
            itemExtentBuilder: (i, _) => i < shown ? FileRow.heightOf(context, _item(files[i])) : null,
            itemBuilder: (_, i) => KeyedSubtree(key: ValueKey(files[i].key), child: _fileRow(_item(files[i]), palette)),
          ),
        ),
        if (files.length > shown)
          SliverPadding(
            padding: side,
            sliver: SliverToBoxAdapter(
              child: Pressable(
                label: 'See all ${formatCount(files.length)} files',
                onTap: () => _go(Place.files),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: palette.ink, width: .9)),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('All ${formatCount(files.length)} files', style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      Text(formatSize(files.fold<int>(0, (n, f) => n + f.size))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        SliverPadding(padding: EdgeInsets.only(bottom: below)),
      ],
    );
  }

  Widget _files(PhoneLink link, Palette palette, EdgeInsets padding) => ListenableBuilder(
    listenable: Listenable.merge([widget.phone]),
    builder: (_, _) {
      final phone = widget.phone?.value ?? Status(const {});
      final here = {for (final f in link.files.where((f) => !f.outgoing)) f.path?.split('/').last ?? f.name};
      return FilesView(
        status: phone,
        files: [
          for (final f in link.files) _item(f),
          // What came in this time is listed above already.
          for (final f in phone.files)
            if (f.incoming && !here.contains(f.name)) f,
        ],
        palette: palette,
        row: (f) => _fileRow(f, palette),
        onOpen: _open,
        padding: padding,
      );
    },
  );

  void _open(FileItem file) => _show('open', file.uri, 'No app here can open ${file.name}.');

  Widget _bar(PhoneLink link, Palette palette) => Glass(
    palette: palette,
    radius: 26,
    child: SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            if (_android && link.phase == Phase.away && _place == Place.home)
              Pressable(
                label: 'Back',
                onTap: () => Navigator.maybePop(context),
                child: SizedBox(width: 40, height: 48, child: Icon(Icons.arrow_back, size: 24, color: palette.ink)),
              )
            else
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
    Phase.away || Phase.number when _place == Place.files => ButtonBar2(
      palette: palette,
      main: BarButton(text: 'Downloads', filled: false, onTap: _openFolder, mark: Mark.folder),
      other: null,
    ),
    Phase.away => ButtonBar2(
      palette: palette,
      main: link.busy
          ? BarButton(text: 'Connecting', filled: true, onTap: () {}, busy: true)
          : _handheld && _address.text.trim().isEmpty
          ? BarButton(
              text: _scanning ? 'Opening the scanner' : 'Scan the code',
              filled: true,
              onTap: _scan,
              mark: Mark.scan,
              busy: _scanning,
            )
          : BarButton(text: 'Connect', filled: true, onTap: _connect, mark: Mark.go),
      other: null,
    ),
    Phase.number => ButtonBar2(
      palette: palette,
      main: BarButton(text: 'Connect', filled: true, onTap: _enter, mark: Mark.go, busy: link.busy),
      other: BarButton(text: 'Cancel', filled: false, onTap: link.disconnect),
    ),
    Phase.connected => ButtonBar2(
      palette: palette,
      main: BarButton(
        text: _preparing && _handheld
            ? 'Preparing'
            : _iphone
            ? 'Choose photos'
            : 'Choose files',
        filled: !link.moving,
        onTap: () => _pick(_iphone ? 'photos' : null),
        mark: Mark.send,
        busy: _preparing && _handheld,
      ),
      other: _iphone
          ? BarButton(text: 'Files', filled: false, onTap: () => _pick('files'))
          : BarButton(text: 'Downloads', filled: false, onTap: _openFolder),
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
        title: switch (widget.kind) {
          Kind.mac => 'Connect to your phone',
          Kind.iphone => 'Connect to the Android phone',
          Kind.android => 'Receive from another phone',
        },
        notice: _hint ?? link.notice,
        children: [
          Text(
            'On the ${_android
                    ? 'other'
                    : _iphone
                    ? 'Android'
                    : ''} phone, open Hotspot Drop and tap New connection. It then appears here.'
                .replaceFirst('  ', ' '),
            style: soft,
          ),
          if (_nearby != null) ...[
            const SizedBox(height: 14),
            _phones(link, palette),
            const SizedBox(height: 14),
            Text(_handheld ? 'Not in the list? Scan its code, or type its address:' : 'Not in the list? Type its address:', style: soft),
          ],
          const SizedBox(height: 10),
          _Field(
            key: const ValueKey('address'),
            controller: _address,
            label: 'Address on the phone',
            hint: 'http://192.168.1.2:8080/\u2026',
            palette: palette,
            focus: !_handheld,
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
                : _android
                ? 'Choose files to send. Files that the other phone offers are saved in Downloads, Hotspot Drop.'
                : 'Drop files anywhere in this window, or choose them. Files that the phone offers are saved in Downloads, Hotspot Drop.',
            style: soft,
          ),
          if (_iphone) _received(),
        ],
      );
    }
    final what = run.files.length == 1 ? run.files.first.name : '${formatCount(run.files.length)} files';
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
          if (_hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(_hint!, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
        ],
      );
    }
    final failed = run.failed;
    final there = run.moved == 0 && run.size > 0;
    return _Words(
      title: failed != null
          ? (run.files.length == 1
                ? "$what didn't ${run.outgoing ? 'send' : 'arrive'}"
                : '${formatCount(run.arrived)} of $what ${run.outgoing ? 'sent' : 'received'}')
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

  /// The phones that wait for a connection.
  Widget _phones(PhoneLink link, Palette palette) {
    final found = _nearby!.found, line = BorderSide(color: palette.ink, width: .9);
    return Semantics(
      liveRegion: true,
      child: Container(
        decoration: BoxDecoration(border: Border(bottom: line)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (found.isEmpty)
              Container(
                constraints: const BoxConstraints(minHeight: 60),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(border: Border(top: line)),
                child: const Text('Looking for phones nearby'),
              ),
            for (final f in found)
              Pressable(
                key: ValueKey(f.link),
                label: 'Connect to ${f.name}',
                onTap: () {
                  _hint = null;
                  link.ask(f.address.toString());
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 60),
                  decoration: BoxDecoration(border: Border(top: line)),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          f.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text('Connect', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(width: 6),
                      Icon(Icons.arrow_forward, size: 20, color: palette.ink),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Opens the Files app at this app's folder.
  Widget _received() => Align(
    alignment: Alignment.centerLeft,
    child: TextLink('Received files', onTap: _openFolder),
  );

  static FileItem _item(Crossing f) => FileItem(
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
  );

  Widget _fileRow(FileItem file, Palette palette) =>
      FileRow(file: file, device: 'phone', palette: palette, onOpen: _open, onRemove: (_) {});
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
