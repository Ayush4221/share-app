import 'package:flutter/material.dart';

import 'drawing.dart';
import 'file_list.dart';
import 'palette.dart';
import 'status.dart';

const _heading = TextStyle(fontSize: 22, height: 1.2, fontWeight: FontWeight.w600, letterSpacing: -.4);
const _title = TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8);

/// Every file offered, sent and received, and the room left on the phone.
/// Only what can be seen is made, so that it stays quick with thousands of files.
class FilesView extends StatefulWidget {
  const FilesView({
    super.key,
    required this.status,
    this.files,
    required this.palette,
    required this.row,
    required this.onOpen,
    this.padding = EdgeInsets.zero,
  });

  final Status status;

  /// The files to list, when they are not those of [status].
  final List<FileItem>? files;
  final Palette palette;
  final Widget Function(FileItem) row;
  final void Function(FileItem) onOpen;

  /// What the bars cover, and the margins.
  final EdgeInsets padding;

  /// From this many on, received photos are shown side by side instead of one to a line.
  static const _many = 9;

  /// Up to this many waiting files have a line each.
  static const _few = 5;

  @override
  State<FilesView> createState() => _FilesViewState();
}

class _FilesViewState extends State<FilesView> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _head(String title, List<FileItem> list) {
    final size = formatSize(list.fold<int>(0, (n, f) => n + f.size));
    final soft = TextStyle(color: widget.palette.soft);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 12,
          children: [
            Text(title, style: _heading),
            Text(list.length == 1 ? size : '${formatCount(list.length)} files, $size', style: soft),
          ],
        ),
      ),
    );
  }

  /// Has its turn later, and can't be taken back here.
  static bool _later(FileItem f) =>
      f.note == null && f.sharedId == null && (f.state == FileState.waiting || f.state == FileState.receiving && f.bytes == 0);

  List<Widget> _group(String title, List<FileItem> all) {
    // Hundreds of lines that all say Waiting would hide what is already here.
    var later = all.where(_later).toList();
    if (later.length <= FilesView._few) later = const [];
    final list = later.isEmpty ? all : all.where((f) => !_later(f)).toList();
    var rows = list, tiles = const <FileItem>[];
    final pictures = list.where(FileTile.fits).toList();
    if (pictures.length >= FilesView._many) {
      tiles = pictures;
      rows = list.where((f) => !FileTile.fits(f)).toList();
    }
    // What still moves is the news. The files that lie still come after the photos.
    final moving = rows.where((f) => f.state == FileState.receiving || f.note != null).toList();
    final still = tiles.isEmpty ? const <FileItem>[] : rows.where((f) => !moving.contains(f)).toList();
    return [
      _head(title, all),
      if (later.isNotEmpty)
        SliverToBoxAdapter(
          child: Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: widget.palette.ink, width: .9)),
            ),
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              '${formatCount(later.length)} more to come, ${formatSize(later.fold<int>(0, (n, f) => n + f.size))}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      _rows(tiles.isEmpty ? rows : moving),
      if (tiles.isNotEmpty) ...[
        if (moving.isNotEmpty) const SliverToBoxAdapter(child: SizedBox(height: 14)),
        SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 96, mainAxisSpacing: 6, crossAxisSpacing: 6),
          itemCount: tiles.length,
          itemBuilder: (_, i) => FileTile(key: ValueKey(tiles[i].key), file: tiles[i], palette: widget.palette, onOpen: widget.onOpen),
        ),
        if (still.isNotEmpty) const SliverToBoxAdapter(child: SizedBox(height: 20)),
        _rows(still),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 28)),
    ];
  }

  Widget _rows(List<FileItem> list) => SliverVariedExtentList.builder(
    itemCount: list.length,
    itemExtentBuilder: (i, _) => i < list.length ? FileRow.heightOf(context, list[i]) : null,
    itemBuilder: (_, i) => KeyedSubtree(key: ValueKey(list[i].key), child: widget.row(list[i])),
  );

  @override
  Widget build(BuildContext context) {
    final status = widget.status, palette = widget.palette, padding = widget.padding;
    final files = widget.files ?? status.files;
    final sent = files.where((f) => !f.incoming).toList(), received = files.where((f) => f.incoming).toList();
    return RawScrollbar(
      controller: _scroll,
      // Can be dragged, which is the quick way through a thousand photos.
      interactive: true,
      thickness: 5,
      radius: const Radius.circular(3),
      minThumbLength: 56,
      crossAxisMargin: 4,
      padding: EdgeInsets.only(top: padding.top, bottom: padding.bottom),
      thumbColor: palette.ink.withValues(alpha: .5),
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Files', style: _title),
                      const SizedBox(height: 22),
                      if (status.totalBytes > 0) ...[_Room(status: status, palette: palette), const SizedBox(height: 28)],
                      if (files.isEmpty) ...[
                        SizedBox(height: 150, child: CustomPaint(painter: _NoFiles(palette))),
                        const SizedBox(height: 12),
                        const Text('No files yet', textAlign: TextAlign.center, style: _heading),
                        const SizedBox(height: 6),
                        Text(
                          'What you send and receive is listed here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: palette.soft),
                        ),
                      ],
                    ],
                  ),
                ),
                if (sent.isNotEmpty) ..._group('From this phone', sent),
                if (received.isNotEmpty) ..._group('Received', received),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The phone's storage, filled with the same hatching as a phone that receives.
class _Room extends StatelessWidget {
  const _Room({required this.status, required this.palette});

  final Status status;
  final Palette palette;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(height: 26, child: CustomPaint(painter: _RoomPainter(1 - status.freeBytes / status.totalBytes, palette))),
      const SizedBox(height: 8),
      Text('${(status.freeBytes / 1e9).round()} GB free of ${(status.totalBytes / 1e9).round()} GB', style: TextStyle(color: palette.soft)),
    ],
  );
}

class _RoomPainter extends CustomPainter {
  _RoomPainter(this.used, this.palette);

  final double used;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Pen(canvas, palette.ink, palette.paper);
    final box = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.8), const Radius.circular(7)));
    final end = size.width * used.clamp(0.0, 1.0);
    canvas
      ..save()
      ..clipPath(box)
      ..clipRect(Rect.fromLTWH(0, 0, end, size.height));
    final lines = Path();
    for (var x = -size.height; x < end; x += 6) {
      lines
        ..moveTo(x, size.height)
        ..lineTo(x + size.height, 0);
    }
    pen.line(lines, w: .8);
    canvas.restore();
    pen
      ..line(trace([Offset(end, 1), Offset(end, size.height - 1)], close: false), w: 1.2)
      ..line(box, w: 1.6);
  }

  @override
  bool shouldRepaint(_RoomPainter old) => old.used != used || old.palette != palette;
}

/// A dashed sheet: there is nothing here.
class _NoFiles extends CustomPainter {
  _NoFiles(this.palette);

  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final m = Iso.lying(1.25, size.width / 2 - 10, 14);
    pen(canvas).line(trace([m.at(0, 0), m.at(74, 0), m.at(74, 96), m.at(0, 96)]), w: 1.35, dash: const [6, 5]);
  }

  Pen pen(Canvas canvas) => Pen(canvas, palette.ink, palette.paper);

  @override
  bool shouldRepaint(_NoFiles old) => old.palette != palette;
}
