import 'package:flutter/material.dart';

/// One ink on one paper. The only colour in the app is the user's own pictures.
class Palette {
  const Palette(this.ink, this.paper, this.soft);

  static const light = Palette(Color(0xFF111111), Color(0xFFFFFFFF), Color(0xFF444444));
  static const dark = Palette(Color(0xFFF2F2F0), Color(0xFF121212), Color(0xFFC4C4C1));

  final Color ink;
  final Color paper;

  bool get isDark => paper.computeLuminance() < .2;

  /// Help text and details.
  final Color soft;

  static Palette lerp(Palette a, Palette b, double t) =>
      Palette(Color.lerp(a.ink, b.ink, t)!, Color.lerp(a.paper, b.paper, t)!, Color.lerp(a.soft, b.soft, t)!);
}

class PaletteTween extends Tween<Palette> {
  PaletteTween({super.begin, super.end});

  @override
  Palette lerp(double t) => Palette.lerp(begin!, end!, t);
}
