import 'package:flutter/material.dart';

import 'drawing.dart';
import 'palette.dart';
import 'status.dart';

const _heading = TextStyle(fontSize: 22, height: 1.2, fontWeight: FontWeight.w600, letterSpacing: -.4);
const _title = TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -.8);

/// Every file offered, sent and received, and the room left on the phone.
class FilesView extends StatelessWidget {
  const FilesView({super.key, required this.status, required this.palette, required this.row});

  final Status status;
  final Palette palette;
  final Widget Function(FileItem) row;

  @override
  Widget build(BuildContext context) {
    final files = status.files;
    final groups = {'From this phone': files.where((f) => !f.incoming), 'Received': files.where((f) => f.incoming)};
    return Column(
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
        for (final MapEntry(key: title, value: list) in groups.entries)
          if (list.isNotEmpty) ...[
            Text(title, style: _heading),
            const SizedBox(height: 10),
            for (final f in list) KeyedSubtree(key: ValueKey(f.key), child: row(f)),
            const SizedBox(height: 26),
          ],
        const SizedBox(height: 12),
      ],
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
