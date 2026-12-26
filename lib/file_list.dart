import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'controls.dart';
import 'drawing.dart';
import 'palette.dart';
import 'scene.dart';
import 'status.dart';

/// One file: its picture on a sheet of paper, its name, and what is happening to it.
/// Received files open when tapped. Files still on offer can be taken back.
class FileRow extends StatelessWidget {
  const FileRow({
    super.key,
    required this.file,
    this.device,
    required this.palette,
    required this.onOpen,
    required this.onRemove,
    this.frame,
    this.empty = false,
  });

  final FileItem file;

  /// What is connected, if anything.
  final String? device;
  final Palette palette;
  final void Function(FileItem) onOpen;
  final void Function(FileItem) onRemove;

  /// Marks the picture, so a sheet can be laid exactly there.
  final Key? frame;

  /// The sheet is still on its way here.
  final bool empty;

  /// Known without laying the row out, so that a list of a thousand can be jumped through.
  static double heightOf(BuildContext context, FileItem file) {
    final text = MediaQuery.textScalerOf(context);
    final lines = (text.scale(16) * 1.3).ceilToDouble() + (text.scale(14) * 1.35).ceilToDouble() * (file.note == null ? 1 : 2);
    return max(66, lines + 14.9 + 1).ceilToDouble();
  }

  String get _detail => switch (file.state) {
    FileState.waiting => device == null ? 'Ready to send, ${formatSize(file.size)}' : 'Waiting for the $device',
    FileState.sending => 'Sending, ${formatSize(file.bytes)} of ${formatSize(file.size)}',
    FileState.sent => 'Sent, ${formatSize(file.size)}',
    FileState.receiving when file.bytes == 0 => 'Waiting, ${formatSize(file.size)}',
    FileState.receiving => 'Receiving, ${formatSize(file.bytes)} of ${formatSize(file.size)}',
    FileState.received => 'Received, ${formatSize(file.size)}',
    FileState.earlier => 'Received earlier, ${formatSize(file.size)}',
  };

  @override
  Widget build(BuildContext context) {
    final canOpen = file.incoming && file.uri != null;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 66),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.ink, width: .9)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          SizedBox(
            key: frame,
            width: 39,
            height: 51,
            child: empty ? null : _Picture(file: file, palette: palette),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w600),
                ),
                Text(
                  file.note ?? _detail,
                  maxLines: file.note == null ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, height: 1.35, color: palette.soft, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
          ),
          if (canOpen) ...[const SizedBox(width: 12), const Text('Open', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))],
          if (file.sharedId != null)
            Pressable(
              label: 'Stop offering ${file.name}',
              onTap: () => onRemove(file),
              child: SizedBox.square(dimension: 48, child: Icon(Icons.close, size: 22, color: palette.ink)),
            ),
        ],
      ),
    );
    return canOpen ? Pressable(label: 'Open ${file.name}', onTap: () => onOpen(file), child: row) : row;
  }
}

/// The file as a sheet of paper, with its picture on it once that is known.
class _Picture extends StatelessWidget {
  const _Picture({required this.file, required this.palette});

  final FileItem file;
  final Palette palette;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: _WithThumb(
      uri: file.uri,
      builder: (image) => CustomPaint(size: Size.infinite, painter: _PicturePainter(file, image, palette)),
    ),
  );
}

/// Gets the picture of a file, and keeps it for as long as it is on the screen.
class _WithThumb extends StatefulWidget {
  const _WithThumb({required this.uri, required this.builder});

  final String? uri;
  final Widget Function(ui.Image?) builder;

  @override
  State<_WithThumb> createState() => _WithThumbState();
}

class _WithThumbState extends State<_WithThumb> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_WithThumb old) {
    super.didUpdateWidget(old);
    if (old.uri == widget.uri) return;
    _image = null;
    _load();
  }

  Future<void> _load() async {
    final uri = widget.uri;
    if (uri == null || (_image = Thumbs.now(uri)) != null) return;
    while (true) {
      final image = await Thumbs.load(uri);
      if (!mounted || widget.uri != uri) return;
      if (image != null) setState(() => _image = image);
      if (image != null || Thumbs.knows(uri)) return;
      // Others came first. Asked again, but only while it can still be seen.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted || widget.uri != uri) return;
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(_image);
}

class _PicturePainter extends CustomPainter {
  _PicturePainter(this.file, this.image, this.palette);

  final FileItem file;
  final ui.Image? image;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) => drawSheet(
    Pen(canvas, palette.ink, palette.paper),
    Paper(size.width / 2, size.height / 2, k: size.width / 74, face: 1),
    art: Art.of(file.name),
    seed: file.name.length,
    image: image,
    colour: 1,
  );

  @override
  bool shouldRepaint(_PicturePainter old) => old.image != image || old.file.uri != file.uri || old.palette != palette;
}

/// A received photo or film among many others. Without a picture it stays the drawn sheet.
class FileTile extends StatelessWidget {
  const FileTile({super.key, required this.file, required this.palette, required this.onOpen});

  final FileItem file;
  final Palette palette;
  final void Function(FileItem) onOpen;

  /// Whether this file can be told by its picture alone.
  static bool fits(FileItem f) =>
      f.uri != null &&
      f.note == null &&
      (f.state == FileState.received || f.state == FileState.earlier) &&
      const {Art.picture, Art.video}.contains(Art.of(f.name));

  @override
  Widget build(BuildContext context) => Pressable(
    label: 'Open ${file.name}',
    onTap: () => onOpen(file),
    child: ExcludeSemantics(
      child: _WithThumb(
        uri: file.uri,
        builder: (image) => image == null
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: CustomPaint(size: Size.infinite, painter: _PicturePainter(file, null, palette)),
              )
            : CustomPaint(size: Size.infinite, painter: _TilePainter(image, Art.of(file.name) == Art.video, palette)),
      ),
    ),
  );
}

class _TilePainter extends CustomPainter {
  _TilePainter(this.image, this.film, this.palette);

  final ui.Image image;
  final bool film;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size, whole = Size(image.width.toDouble(), image.height.toDouble());
    final part = applyBoxFit(BoxFit.cover, whole, size).source;
    canvas.drawImageRect(image, Alignment.center.inscribe(part, Offset.zero & whole), box, Paint()..filterQuality = FilterQuality.medium);
    canvas.drawRect(
      box.deflate(.45),
      Paint()
        ..color = palette.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = .9,
    );
    if (!film) return;
    // On its own ground, because the picture can be light or dark.
    final at = Offset(size.width - 13, size.height - 13);
    canvas
      ..drawCircle(at, 9, Paint()..color = palette.paper)
      ..drawPath(trace([at + const Offset(-2.6, -4), at + const Offset(4.4, 0), at + const Offset(-2.6, 4)]), Paint()..color = palette.ink);
  }

  @override
  bool shouldRepaint(_TilePainter old) => old.image != image || old.film != film || old.palette != palette;
}
