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

  String get _detail => switch (file.state) {
    FileState.waiting => device == null ? 'Ready to send, ${formatSize(file.size)}' : 'Waiting for the $device',
    FileState.sending => 'Sending, ${formatSize(file.bytes)} of ${formatSize(file.size)}',
    FileState.sent => 'Sent, ${formatSize(file.size)}',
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
                  maxLines: 2,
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

class _Picture extends StatefulWidget {
  const _Picture({required this.file, required this.palette});

  final FileItem file;
  final Palette palette;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (old.file.uri != widget.file.uri) _load();
  }

  void _load() {
    final uri = widget.file.uri;
    if (uri == null || Thumbs.now(uri) != null) return;
    Thumbs.load(uri).then((image) {
      if (mounted && image != null) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: CustomPaint(painter: _PicturePainter(widget.file, widget.palette)));
}

class _PicturePainter extends CustomPainter {
  _PicturePainter(this.file, this.palette) : image = Thumbs.now(file.uri);

  final FileItem file;
  final Palette palette;
  final Object? image;

  @override
  void paint(Canvas canvas, Size size) => drawSheet(
    Pen(canvas, palette.ink, palette.paper),
    Paper(size.width / 2, size.height / 2, k: size.width / 74, face: 1),
    art: Art.of(file.name),
    seed: file.name.length,
    image: Thumbs.now(file.uri),
    colour: 1,
  );

  @override
  bool shouldRepaint(_PicturePainter old) => old.image != image || old.file.uri != file.uri || old.palette != palette;
}
