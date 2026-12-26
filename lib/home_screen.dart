import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'controls.dart';
import 'drawing.dart';
import 'file_list.dart';
import 'files_view.dart';
import 'help_view.dart';
import 'glass.dart';
import 'guest/guest_screen.dart';
import 'logo.dart';
import 'nav_bar.dart';
import 'network.dart';
import 'palette.dart';
import 'problems.dart';
import 'scene.dart';
import 'status.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  static const _phone = MethodChannel('hotspot_drop');
  static const _tilt = EventChannel('hotspot_drop/tilt');

  /// Files listed on the main screen. The others lie on the drawn phone.
  static const _listed = 2;

  /// More sheets than this would not fit on the drawing. For a bigger job each one stands for a share of it.
  static const _mostSheets = 12;

  final _status = ValueNotifier(Status(const {}));
  final _scene = Scene();
  final _drawing = GlobalKey();
  final _frames = <String, GlobalKey>{};

  /// Files whose sheet is still on its way from the drawing into the list.
  final _laying = <String>{};
  late final Ticker _ticker = createTicker(_advance);
  late final _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  late final Animation<Palette> _colours = _light.drive(PaletteTween(begin: Palette.dark, end: Palette.light));
  double? _lightTo;
  Duration _lastFrame = Duration.zero;
  Timer? _timer;
  StreamSubscription<Object?>? _tiltEvents;
  bool _asking = false;

  /// The screen that joins another phone is open.
  bool _joining = false;

  /// The address of another phone, when its page or code has just opened this app.
  final _opened = ValueNotifier<String?>(null);
  bool _loaded = false;
  Place _place = Place.home;

  /// Which way the last change of place went.
  int _way = 0;

  /// False after a transfer ends, until its last sheet has landed.
  bool _settled = true;

  /// A question lies over the canvas.
  bool _covered = false;
  Timer? _settling;
  List<FileItem> _earlier = const [];

  /// The state of the phone's files that [_earlier] was read for.
  int _changes = 0;
  DateTime _found = DateTime(0);
  late final AppLifecycleListener _life;
  int _address = 0;

  @override
  void initState() {
    super.initState();
    _scene.onWake = () {
      if (_ticker.isActive || _scene.still) return;
      // This can be called while painting, when a ticker must not start.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _ticker.isActive) return;
        _lastFrame = Duration.zero;
        _ticker.start();
      });
      SchedulerBinding.instance.scheduleFrame();
    };
    _tiltEvents = _tilt.receiveBroadcastStream().listen((v) => _scene.tilt = v! as double, onError: (_) {});
    _life = AppLifecycleListener(onResume: _findEarlier);
    _refresh();
    _findEarlier();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scene.still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _life.dispose();
    _timer?.cancel();
    _settling?.cancel();
    _tiltEvents?.cancel();
    _ticker.dispose();
    _light.dispose();
    _scene.dispose();
    _status.dispose();
    _opened.dispose();
    super.dispose();
  }

  void _advance(Duration now) {
    final dt = (now - _lastFrame).inMicroseconds / 1e6;
    _lastFrame = now;
    if (!_scene.advance(dt)) _ticker.stop();
  }

  /// Files received before this launch, so the list isn't empty when the app is opened again.
  Future<void> _findEarlier() async {
    _found = DateTime.now();
    final found = await _phone.invokeListMethod<Map<Object?, Object?>>('recent') ?? const [];
    _earlier = [
      for (final f in found)
        FileItem(
          key: f['uri'] as String,
          uri: f['uri'] as String,
          name: f['name'] as String,
          size: f['size'] as int,
          state: FileState.earlier,
        ),
    ];
  }

  Future<void> _refresh() async {
    if (_asking) return;
    _asking = true;
    Status next;
    try {
      next = Status(await _phone.invokeMapMethod<Object?, Object?>('status') ?? const {}, _earlier);
    } on PlatformException catch (e) {
      next = Status({'error': wordsFor(e, 'It stopped answering.')});
    } finally {
      _asking = false;
    }
    if (!mounted) return;
    // Every file that arrives is a change. With a thousand of them, reading the folder each time would be all it does.
    if (next.changes != _changes && (next.job == null || DateTime.now().difference(_found) > const Duration(seconds: 5))) {
      _changes = next.changes;
      _findEarlier();
    }
    final before = _status.value.stage;
    if (_loaded && next.stage != before) {
      if (next.stage == Stage.connected) HapticFeedback.lightImpact();
      if (next.stage == Stage.home) _findEarlier();
      if (next.stage == Stage.asking) {
        _way = (Place.home.index - _place.index).sign;
        _place = Place.home;
        HapticFeedback.heavyImpact();
      }
      if (next.stage == Stage.received || next.stage == Stage.sent) {
        HapticFeedback.mediumImpact();
        _settle();
      }
    }
    setState(() {
      _loaded = true;
      _status.value = next;
    });
    _scene.show(_moment());
    if (next.opened != null) {
      if (_joining || _canJoin) {
        _opened.value = next.opened;
        unawaited(_join());
      } else {
        _say('Disconnect first, then scan the new code again.');
      }
    }
  }

  /// Once every sheet has landed, the newest ones are laid into the list.
  void _settle() {
    _settled = false;
    _settling?.cancel();
    var waited = 0;
    _settling = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      waited++;
      if (waited < 9 || !_scene.landed && waited < 60) return;
      timer.cancel();
      final done = _stage == Stage.received || _stage == Stage.sent;
      final listed = _status.value.files.take(_listed).where((f) => f.incoming && _scene.holds(f.uri));
      setState(() {
        _settled = true;
        if (done && !_scene.still) _laying.addAll(listed.map((f) => f.uri!));
      });
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final (i, uri) in [..._laying].indexed) {
          _scene.lay(uri, () => _frameOf(uri), i, () => setState(() => _laying.remove(uri)));
        }
        _scene.show(_moment());
      });
    });
  }

  /// Where a picture in the list is, in the units of the drawing.
  Rect _frameOf(String uri) {
    final box = _drawing.currentContext?.findRenderObject() as RenderBox?;
    final frame = _frames[uri]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || frame == null || !frame.attached) return const Rect.fromLTWH(24, 560, 39, 51);
    final scale = _scale;
    final at = frame.localToGlobal(Offset.zero, ancestor: null) - box.localToGlobal(ScenePainter.origin(box.size, scale));
    return Rect.fromLTWH(at.dx / scale, at.dy / scale, frame.size.width / scale, frame.size.height / scale);
  }

  /// The drawing fills the width, but leaves room for words on a short screen or with large text.
  double get _scale {
    final size = MediaQuery.sizeOf(context);
    final text = MediaQuery.textScalerOf(context).scale(16) / 16;
    return min(size.width / 390, size.height * .41 / 350 / text.clamp(1.0, 1.35));
  }

  Stage get _stage => _status.value.stage;

  String get _url {
    final urls = _status.value.urls;
    return urls[_address % urls.length];
  }

  Moment _moment() {
    final s = _status.value, stage = _stage, job = s.job;
    final device = s.connected || stage == Stage.asking ? Device.of(s.device) : Device.iphone;
    if (stage == Stage.problem) return const Moment(works: false);
    if (job != null) {
      final moving = stage == Stage.receiving || stage == Stage.sending;
      final incoming = stage != Stage.sending && stage != Stage.sent;
      return Moment(
        device: device,
        solid: true,
        linked: true,
        broken: stage == Stage.paused || s.silent,
        incoming: incoming,
        job: true,
        moving: moving,
        filled: stage == Stage.received || stage == Stage.sent ? 1 : job.progress,
        sheets: _jobSheets(s, job, incoming),
      );
    }
    final waiting = s.files.where((f) => f.state == FileState.waiting);
    final kept = s.files.skip(_listed).where((f) => f.incoming);
    return Moment(
      device: device,
      solid: s.connected,
      linked: s.connected,
      broken: s.silent,
      waves: stage == Stage.join,
      label: stage == Stage.home ? 'Nobody yet' : null,
      code: stage == Stage.code ? _url : null,
      sheets: [
        for (final f in (waiting.isEmpty ? kept : waiting).take(_mostSheets).toList().reversed)
          SheetInfo(key: f.key, name: f.name, uri: f.uri, arrived: f.incoming),
      ],
    );
  }

  List<SheetInfo> _jobSheets(Status s, Job job, bool incoming) {
    final moved = s.stage == Stage.received || s.stage == Stage.sent;
    final files = incoming
        ? s.transfers.where((t) => t.incoming && t.batch == job.batch).toList()
        : s.transfers.where((t) => !t.incoming).toList();
    final count = min(max(incoming ? job.files : files.length, 1), _mostSheets);
    final total = max(job.files, files.length);
    final uris = {for (final f in s.shared) f.id: f.uri};
    final result = <SheetInfo>[];
    for (var i = 0; i < count; i++) {
      // The last sheets stand for the last files, because those end up in the list.
      final n = !incoming
          ? files.length - count + i
          : i >= count - 3
          ? total - count + i
          : (i + 1) * total ~/ count - 1;
      final file = n < files.length ? files[n] : null;
      final double gone = moved
          ? 1
          : total <= _mostSheets || !incoming
          ? (file == null
                ? 0
                : file.done || file.size == 0
                ? 1
                : file.bytes / file.size)
          : (job.progress * count - i).clamp(0.0, 1.0);
      result.add(
        SheetInfo(
          key: incoming ? '${job.batch}/$i' : file!.id,
          name: file?.name ?? 'photo.jpg',
          uri: incoming ? file?.uri : uris[file!.id],
          to: incoming ? 1 - gone : gone,
          arrived: gone == 1,
        ),
      );
    }
    // Sheets already laid into the list are no longer in the pile.
    if (!_settled || !incoming || !moved) return result;
    final listed = s.files.take(_listed).map((f) => f.uri).toSet();
    return [
      for (final r in result)
        if (r.uri == null || !listed.contains(r.uri)) r,
    ];
  }

  Future<void> _tell(String method, [Object? arguments]) async {
    await _ask(method, "That didn't work. Try again.", arguments);
    await _refresh();
  }

  /// Asks the phone for something, and says [otherwise] when it can't.
  Future<T?> _ask<T>(String method, String otherwise, [Object? arguments]) async {
    try {
      return await _phone.invokeMethod<T>(method, arguments);
    } catch (e) {
      _say(wordsFor(e, otherwise));
      return null;
    }
  }

  void _say(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(words)));
  }

  bool get _canJoin => _stage == Stage.home || _stage == Stage.join || _stage == Stage.code;

  /// This phone joins another one, instead of waiting to be joined.
  Future<void> _join() async {
    if (_joining || !_canJoin) return;
    _joining = true;
    if (_stage != Stage.home) await _tell('closeInvite');
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => GuestScreen(kind: Kind.android, opened: _opened, phone: _status),
      ),
    );
    _joining = false;
    _opened.value = null;
    if (mounted) await _findEarlier();
  }

  void _invite() {
    _address = 0;
    _tell('invite');
  }

  /// A question on glass, over the canvas it is about.
  Future<T?> _sheet<T>(Palette palette, Widget child) async {
    setState(() => _covered = true);
    final answer = await showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: Colors.black.withValues(alpha: palette.isDark ? .5 : .22),
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, max(12, MediaQuery.paddingOf(context).bottom)),
        child: _SheetGlass(palette: palette, child: child),
      ),
    );
    if (mounted) setState(() => _covered = false);
    return answer;
  }

  Future<void> _disconnect(Palette palette) async {
    final busy = _stage == Stage.receiving || _stage == Stage.sending || _stage == Stage.paused;
    if (busy && await _sheet<bool>(palette, _StopSheet(palette: palette)) != true) return;
    await _tell('disconnect');
  }

  void _nextAddress() {
    setState(() => _address++);
    _scene.show(_moment());
  }

  Future<void> _pick() async {
    final skipped = await _ask<int>('pick', "The files couldn't be opened. Try again.") ?? 0;
    await _refresh();
    if (skipped > 0) _say(unreadable(skipped));
  }

  void _go(Place place) {
    if (place == _place) return;
    setState(() {
      _way = (place.index - _place.index).sign;
      _place = place;
    });
  }

  Widget _row(FileItem file, Palette palette, {bool listed = false}) => FileRow(
    file: file,
    device: _status.value.connected ? _status.value.device : null,
    palette: palette,
    frame: listed && file.uri != null ? _frames.putIfAbsent(file.uri!, GlobalKey.new) : null,
    empty: listed && _laying.contains(file.uri),
    onOpen: _open,
    onRemove: (f) async {
      await _tell('unshare', f.sharedId);
    },
  );

  Future<void> _open(FileItem file) async {
    if (await _ask<bool>('open', 'No app here can open ${file.name}.', file.uri) != true) await _downloads();
  }

  Future<void> _downloads() => _ask<void>('openDownloads', "The folder can't be opened here. The files are in Downloads, Hotspot Drop.");

  @override
  Widget build(BuildContext context) {
    // Cameras read dark codes on a light ground most reliably, so the code is never inverted.
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark && (_stage != Stage.code || _place != Place.home);
    // Only the ground and the drawing fade between the two. Fading the words would lay out the whole
    // screen again for every frame, just when the phone is turning.
    final to = dark ? 0.0 : 1.0;
    if (!_loaded || _scene.still) {
      _light.value = to;
    } else if (to != _lightTo) {
      _light.animateTo(to);
    }
    _lightTo = to;
    return _screen(context, dark ? Palette.dark : Palette.light, dark);
  }

  Widget _ground(Widget child) => AnimatedBuilder(
    animation: _colours,
    builder: (_, child) => ColoredBox(color: _colours.value.paper, child: child),
    child: child,
  );

  Widget _screen(BuildContext context, Palette palette, bool dark) {
    final s = _status.value, stage = _stage, files = s.files;
    final icons = dark ? Brightness.light : Brightness.dark;
    final inviting = stage == Stage.code || stage == Stage.join;
    final resting = stage == Stage.home || stage == Stage.connected || _settled && (stage == Stage.received || stage == Stage.sent);
    final scale = _scale;
    final safe = MediaQuery.paddingOf(context).top;
    final buttons = _place == Place.help || _place == Place.home && stage == Stage.problem
        ? null
        : RepaintBoundary(child: _buttons(stage, palette));
    final below = Dock.heightOf(context, buttons: buttons != null) + 12;

    return AnnotatedRegion(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: icons,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: icons,
      ),
      child: PopScope(
        canPop: !inviting && _place == Place.home,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          _place == Place.home ? _tell('closeInvite') : _go(Place.home);
        },
        child: Scaffold(
          backgroundColor: palette.paper,
          body: !_loaded
              ? const SizedBox.expand()
              : DefaultTextStyle(
                  style: TextStyle(fontFamily: 'Roboto', color: palette.ink, fontSize: 16, height: 1.4),
                  child: _ground(
                    BackdropGroup(
                      child: Stack(
                        children: [
                          // The canvas fills the screen, behind the bars.
                          Positioned.fill(
                            child: Arrive(
                              key: ValueKey(_place),
                              way: _way,
                              child: _place == Place.files
                                  ? FilesView(
                                      status: s,
                                      palette: palette,
                                      row: (f) => _row(f, palette),
                                      onOpen: _open,
                                      padding: EdgeInsets.fromLTRB(24, safe + _TopBar.heightOf(context) + 14, 24, below),
                                    )
                                  : SingleChildScrollView(
                                      padding: EdgeInsets.only(top: safe, bottom: below),
                                      // The drawn phone grows past the edges when it turns to face you.
                                      clipBehavior: _place == Place.home ? Clip.none : Clip.hardEdge,
                                      child: _place == Place.home ? _home(s, files, palette, resting) : _help(palette),
                                    ),
                            ),
                          ),
                          // Always here, so that the bars after it keep their state when the place changes.
                          Positioned.fill(
                            child: IgnorePointer(
                              child: _place != Place.home
                                  ? null
                                  : RepaintBoundary(child: CustomPaint(painter: LayingPainter(_scene, _drawing, scale, _colours))),
                            ),
                          ),
                          // The canvas fades out beyond the bars, so no half lines show there.
                          EdgeFade(top: true, height: safe + 30, colours: _colours),
                          EdgeFade(top: false, height: max(12, MediaQuery.paddingOf(context).bottom) + 34, colours: _colours),
                          Positioned(
                            top: safe,
                            left: 0,
                            right: 0,
                            child: _TopBar(
                              covered: _covered,
                              status: s,
                              palette: palette,
                              connected: s.connected && stage != Stage.asking,
                              onNetwork: _network,
                              onDisconnect: () => _disconnect(palette),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Dock(
                              covered: _covered,
                              place: _place,
                              onGo: _go,
                              palette: palette,
                              buttons: buttons,
                              progress: stage == Stage.receiving || stage == Stage.sending || stage == Stage.paused
                                  ? s.job?.progress
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _home(Status s, List<FileItem> files, Palette palette, bool resting) {
    final stage = _stage, scale = _scale;
    const side = EdgeInsets.symmetric(horizontal: 24);
    return Stack(
      children: [
        // Under the words, because the turned phone is as large as the screen.
        Positioned(
          top: _TopBar.heightOf(context),
          left: 0,
          right: 0,
          child: Semantics(
            label: stage == Stage.code ? 'QR code for $_url' : null,
            child: RepaintBoundary(
              child: CustomPaint(key: _drawing, painter: ScenePainter(_scene, scale, _colours), size: Size.fromHeight(350 * scale)),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: _TopBar.heightOf(context)),
            ListenableBuilder(
              listenable: _scene,
              builder: (_, _) => SizedBox(height: _scene.height * scale),
            ),
            Padding(
              padding: side,
              child: _Switcher(
                child: KeyedSubtree(key: ValueKey(_group(stage)), child: _words(stage, s, palette)),
              ),
            ),
            if (resting) Padding(padding: side.copyWith(top: 22, bottom: 20), child: _shelf(s, files, palette)),
          ],
        ),
      ],
    );
  }

  Widget _help(Palette palette) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(height: _TopBar.heightOf(context)),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
        child: HelpView(palette: palette),
      ),
    ],
  );

  Widget _shelf(Status s, List<FileItem> files, Palette palette) {
    final line = Border(top: BorderSide(color: palette.ink, width: .9));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in files.take(_listed)) KeyedSubtree(key: ValueKey(f.key), child: _row(f, palette, listed: true)),
        if (files.length > _listed)
          Pressable(
            label: 'See all ${formatCount(files.length)} files',
            onTap: () => _go(Place.files),
            child: Container(
              decoration: BoxDecoration(border: line),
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
        if (files.isEmpty && _stage == Stage.home)
          Container(
            decoration: BoxDecoration(border: line),
            padding: const EdgeInsets.only(top: 14),
            child: Text('Files you receive will be listed here.', style: TextStyle(color: palette.soft)),
          ),
        if (_stage == Stage.home && s.totalBytes > 0)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${(s.freeBytes / 1e9).round()} GB free of ${(s.totalBytes / 1e9).round()} GB',
              style: TextStyle(color: palette.soft),
            ),
          ),
      ],
    );
  }

  static const _noSettings = "The settings didn't open. Open them from the phone's own Settings app.";

  void _wifiSettings() => _ask<void>('wifiSettings', _noSettings);
  void _hotspotSettings() => _ask<void>('hotspotSettings', _noSettings);

  /// Follows the network while it is open, because a hotspot can be turned on meanwhile.
  void _network() {
    final palette = _colours.value;
    _sheet<void>(
      palette,
      ValueListenableBuilder(
        valueListenable: _status,
        builder: (_, s, _) => NetworkSheet(status: s, palette: palette, onWifi: _wifiSettings, onHotspot: _hotspotSettings),
      ),
    );
  }

  Widget _buttons(Stage stage, Palette palette) {
    final idle = stage == Stage.connected || stage == Stage.received || stage == Stage.sent;
    final BarButton send = BarButton(text: 'Send files', filled: idle, onTap: _pick, mark: Mark.send);
    void cancel() => _tell('closeInvite');
    if (_place == Place.files) {
      return ButtonBar2(
        palette: palette,
        main: BarButton(
          text: _status.value.connected ? 'Send files' : 'Add files',
          filled: true,
          onTap: _pick,
          mark: _status.value.connected ? Mark.send : Mark.add,
        ),
        other: BarButton(text: 'Downloads', filled: false, onTap: _downloads),
      );
    }
    return ButtonBar2(
      palette: palette,
      main: switch (stage) {
        Stage.problem => null,
        Stage.home => BarButton(text: 'New connection', filled: true, onTap: _invite, mark: Mark.add),
        Stage.join => BarButton(text: 'Choose a network', filled: true, onTap: _network),
        Stage.code => BarButton(text: 'Cancel', filled: false, onTap: cancel),
        Stage.asking => BarButton(text: 'Decline', filled: false, onTap: () => _tell('decline', _status.value.code)),
        _ => send,
      },
      other: switch (stage) {
        Stage.home => BarButton(text: 'Receive', filled: false, onTap: _join),
        Stage.join => BarButton(text: 'Cancel', filled: false, onTap: cancel),
        _ => null,
      },
    );
  }

  /// Stages that share a layout change in place. The others slide in.
  static Object _group(Stage stage) => switch (stage) {
    Stage.receiving || Stage.paused => 'in',
    _ => stage,
  };

  Widget _words(Stage stage, Status s, Palette palette) {
    switch (stage) {
      case Stage.problem:
        return _Words(
          palette: palette,
          title: "This phone can't receive",
          body: ['Close the app fully and open it again.', if (s.error != null) s.error!],
        );
      case Stage.home:
        return _Words(
          palette: palette,
          title: 'Not connected',
          body: const ['New connection lets another device join this phone. Receive joins another phone that has this app.'],
          action: 'Add files to send',
          onAction: _pick,
        );
      case Stage.asking:
        final offers = s.shared.length;
        return _Words(
          palette: palette,
          title: '${_capital(s.device)} wants to connect',
          number: s.code,
          body: [
            if (s.wrong > 0)
              'A wrong number was typed. ${s.wrong == 1 ? '2 tries' : '1 try'} left.'
            else
              'Type this number on the ${s.device} to connect it. It is shown only here.',
            if (offers > 0) 'It can then download the ${offers == 1 ? 'file' : '$offers files'} you added.',
          ],
        );
      case Stage.join:
        return _Words(
          palette: palette,
          title: 'Get both on one network',
          body: const [
            "With a Mac or another computer, turn on this phone's hotspot and join it there.",
            "With an iPhone, turn on its Personal Hotspot and join it here. Turn off Maximize Compatibility there.",
          ],
        );
      case Stage.code:
        final ready = s.shared.length;
        return _Words(
          palette: palette,
          title: 'Connect the other device',
          body: [
            if (s.isHotspot) "First join this phone's hotspot on the other device.",
            'If the other device has this app, this phone appears there by itself. On Android, tap Receive first.',
            'Without the app, scan the code with the camera or type this address. It works once:',
          ],
          address: _url,
          more: ready == 0 ? null : (ready == 1 ? '1 file is ready to send.' : '$ready files are ready to send.'),
          action: s.networkLevel == 2 && !s.isHotspot || s.slowBand ? 'Go faster with a hotspot' : null,
          onAction: _network,
          second: s.urls.length > 1 ? "Page won't open? Try another address" : null,
          onSecond: _nextAddress,
        );
      case Stage.connected:
        return _Words(
          palette: palette,
          title: s.silent ? "${_capital(s.device)} isn't answering" : '${_capital(s.device)} connected',
          body: [
            s.silent
                ? 'Open its ${s.place} again. The connection continues by itself.'
                : 'Choose files on the ${s.device}, or send some from here. Keep the ${s.place} there open.',
          ],
        );
      case Stage.received || Stage.sent:
        return _Done(stage: stage, job: s.job!, palette: palette);
      case _:
        return _Speed(stage: stage, job: s.job!, status: s, palette: palette);
    }
  }
}

/// Capital first letter, except for names such as iPhone.
String _capital(String text) => text.startsWith('iP') ? text : text[0].toUpperCase() + text.substring(1);

const _titleStyle = TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8);

/// Asked only while a file is moving.
class _StopSheet extends StatelessWidget {
  const _StopSheet({required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) => SheetBody(
    palette: palette,
    children: [
      const Text('A file is still moving', style: _titleStyle),
      const SizedBox(height: 10),
      const Text('A file being received can continue later: connect again and send the same file.'),
      const SizedBox(height: 22),
      ButtonBar2(
        palette: palette,
        main: BarButton(text: 'Keep going', filled: true, onTap: () => Navigator.pop(context, false)),
        other: BarButton(text: 'Disconnect', filled: false, onTap: () => Navigator.pop(context, true)),
      ),
    ],
  );
}

/// A pane of glass at the top, the counterpart of the dock: who this is, the network, and the way out.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.covered,
    required this.status,
    required this.palette,
    required this.connected,
    required this.onNetwork,
    required this.onDisconnect,
  });

  final bool covered;
  final Status status;
  final Palette palette;
  final bool connected;
  final VoidCallback onNetwork;
  final VoidCallback onDisconnect;

  static TextScaler _words(BuildContext context) => MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
  static double _bar(BuildContext context) => max(56, _words(context).scale(15) * 1.4 + 32);

  /// The bar and the room around it.
  static double heightOf(BuildContext context) => 4 + _bar(context) + 10;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
    child: Glass(
      palette: palette,
      covered: covered,
      child: SizedBox(
        height: _bar(context),
        // Like the dock, the bar stays small. Its words grow to a limit.
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: _words(context)),
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 500),
            // The old line is gone before the new one appears.
            switchInCurve: const Interval(.45, 1),
            switchOutCurve: const Interval(.6, 1),
            child: DefaultTextStyle.merge(
              key: ValueKey(connected),
              style: const TextStyle(fontSize: 15),
              child: _line(MediaQuery.sizeOf(context).width, large: _words(context).scale(1) > 1.1),
            ),
          ),
        ),
      ),
    ),
  );

  /// With large text only the name of the device fits. The logo and Disconnect say the rest.
  Widget _line(double width, {required bool large}) => Row(
    children: [
      const SizedBox(width: 16),
      Logo(palette: palette),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          connected ? '${_capital(status.device)}${large ? '' : ' connected'}' : 'Hotspot Drop',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      Pressable(
        label: 'Network: ${status.where}${status.band == null ? '' : ', ${status.band}'}',
        onTap: onNetwork,
        child: Padding(
          padding: EdgeInsets.fromLTRB(6, 8, connected ? 0 : 8, 8),
          child: Container(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 38),
            padding: EdgeInsets.symmetric(horizontal: connected ? 10 : 13),
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: palette.isDark ? .12 : .06),
              border: Border.all(color: palette.ink.withValues(alpha: .16)),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NetworkMark(level: status.networkLevel, palette: palette),
                if (!connected) ...[
                  const SizedBox(width: 7),
                  Text(status.band ?? (status.hosts.isEmpty ? 'No Wi-Fi' : 'Hotspot'), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
        ),
      ),
      if (connected)
        // Never cut off: the name of the device gives way first.
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: max(80, width - 160)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: TextLink('Disconnect', onTap: onDisconnect, padding: const EdgeInsets.fromLTRB(12, 14, 18, 14)),
          ),
        ),
    ],
  );
}

class _Words extends StatelessWidget {
  const _Words({
    required this.palette,
    required this.title,
    required this.body,
    this.number,
    this.address,
    this.more,
    this.action,
    this.onAction,
    this.second,
    this.onSecond,
  });

  final Palette palette;
  final String title;
  final List<String> body;

  /// The number that must be the same on both screens.
  final String? number;

  /// For a computer, or anything else that can't scan the code.
  final String? address;
  final String? more;
  final String? action;
  final VoidCallback? onAction;
  final String? second;
  final VoidCallback? onSecond;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: _titleStyle),
      const SizedBox(height: 10),
      if (number != null) ...[PenNumber(number!, ink: palette.ink), const SizedBox(height: 14)],
      for (final (i, text) in body.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
          child: Text(text, style: TextStyle(color: palette.soft)),
        ),
      if (address != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SelectableText(address!, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      if (more != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(more!)),
      if (action != null) TextLink(action!, onTap: onAction!),
      if (second != null) TextLink(second!, onTap: onSecond!, padding: EdgeInsets.fromLTRB(0, action == null ? 14 : 6, 0, 14)),
    ],
  );
}

class _Done extends StatelessWidget {
  const _Done({required this.stage, required this.job, required this.palette});

  final Stage stage;
  final Job job;
  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final what = job.files == 1 ? job.name : '${job.files} files';
    final incoming = stage == Stage.received, here = incoming && job.moved == 0 && job.size > 0;
    final speed = job.average >= .1 ? ', ${SpeedNumber.format(job.average)} MB/s' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${here
              ? 'Already here:'
              : incoming
              ? 'Received'
              : 'Sent'} $what',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _titleStyle,
        ),
        const SizedBox(height: 10),
        DefaultTextStyle.merge(
          style: TextStyle(color: palette.soft, fontFeatures: const [FontFeature.tabularFigures()]),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(here || job.seconds == 0 ? formatSize(job.size) : '${formatSize(job.size)} in ${formatTime(job.seconds)}$speed'),
              if (job.paused >= 3) Text('Paused for ${formatTime(job.paused)} of that time'),
              if (incoming) const Text('Saved in Downloads, Hotspot Drop'),
            ],
          ),
        ),
      ],
    );
  }
}

class _Speed extends StatelessWidget {
  const _Speed({required this.stage, required this.job, required this.status, required this.palette});

  final Stage stage;
  final Job job;
  final Status status;
  final Palette palette;

  /// An estimate, so without decimals.
  static String _whole(double seconds) => seconds < 10 ? '${max(1, seconds.ceil())} s' : formatTime(seconds);

  String get _pauseHelp => !status.hidden && !status.silent
      ? 'The ${status.place} on the ${status.device} is open, but no data is arriving. It keeps trying by itself.'
      : status.device.startsWith('iP')
      ? 'Unlock the ${status.device} and open the ${status.place}. It carries on by itself.'
      : status.hidden
      ? 'The ${status.place} on the ${status.device} is in the background. Bring it to the front.'
      : 'Check that the ${status.place} on the ${status.device} is open and in front.';

  @override
  Widget build(BuildContext context) {
    final f = job, left = f.secondsLeft;
    final verb = stage == Stage.sending ? 'Sending' : 'Receiving';
    final what = f.files == 1
        ? f.name
        : stage == Stage.sending
        ? '${f.files} files'
        : '${min(f.filesDone + 1, f.files)} of ${f.files} files';
    const strong = TextStyle(fontSize: 17, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stage == Stage.paused) ...[
          const Text('Paused', style: _titleStyle),
          const SizedBox(height: 10),
          Text(_pauseHelp, style: TextStyle(color: palette.soft)),
          const SizedBox(height: 14),
        ] else
          Align(alignment: Alignment.centerLeft, child: SpeedNumber(f.speed)),
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.only(top: 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.ink, width: .9)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text('$verb $what', maxLines: 2, overflow: TextOverflow.ellipsis, style: strong),
              ),
              if (left != null && stage != Stage.paused) ...[const SizedBox(width: 16), Text('${_whole(left)} left', style: strong)],
            ],
          ),
        ),
        Text(
          '${formatSize(f.bytes)} of ${formatSize(f.size)}',
          style: TextStyle(color: palette.soft, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        if (status.slowBand) Padding(padding: EdgeInsets.only(top: 10), child: Text('Slow 2.4 GHz Wi-Fi. ${status.networkAdvice}')),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// Old words leave quickly, then new ones come up into place. Only the new words take up space.
class _Switcher extends StatelessWidget {
  const _Switcher({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 480),
      reverseDuration: still ? Duration.zero : const Duration(milliseconds: 140),
      switchInCurve: const Interval(.25, 1, curve: arrive),
      layoutBuilder: (current, previous) => Stack(
        clipBehavior: Clip.none,
        children: [
          for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: p)),
          SizedBox(width: double.infinity, child: current),
        ],
      ),
      transitionBuilder: (child, animation) => AnimatedBuilder(
        animation: animation,
        builder: (_, child) => Opacity(
          opacity: animation.value.clamp(0.0, 1.0),
          child: animation.status == AnimationStatus.reverse
              ? child
              : Transform.translate(offset: Offset(0, (1 - animation.value) * 12), child: child),
        ),
        child: child,
      ),
      child: child,
    );
  }
}

/// Solid while the sheet and its drawing move, and clear once they rest. A blur this large
/// in every frame would halve the frame rate on a vivo V2030.
class _SheetGlass extends StatefulWidget {
  const _SheetGlass({required this.palette, required this.child});

  final Palette palette;
  final Widget child;

  @override
  State<_SheetGlass> createState() => _SheetGlassState();
}

class _SheetGlassState extends State<_SheetGlass> {
  bool _moving = true;
  Timer? _rest;

  @override
  void initState() {
    super.initState();
    _rest = Timer(const Duration(milliseconds: 1300), () => setState(() => _moving = false));
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Glass(palette: widget.palette, reading: true, covered: _moving, child: widget.child);
}
