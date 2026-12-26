import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'guest/guest_screen.dart';
import 'home_screen.dart';
import 'palette.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // The canvas runs to the bottom edge, below the dock.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // The Android phone receives and serves. A Mac or iPhone connects to it.
  runApp(switch (defaultTargetPlatform) {
    TargetPlatform.iOS => const HotspotDropApp(home: GuestScreen(kind: Kind.iphone)),
    TargetPlatform.macOS => const HotspotDropApp(home: GuestScreen()),
    _ => const HotspotDropApp(),
  });
}

class HotspotDropApp extends StatelessWidget {
  const HotspotDropApp({super.key, this.home = const HomeScreen()});

  final Widget home;

  static ThemeData _theme(Brightness brightness, Palette p) => ThemeData(
    brightness: brightness,
    fontFamily: 'Roboto',
    scaffoldBackgroundColor: p.paper,
    splashFactory: NoSplash.splashFactory,
    textSelectionTheme: TextSelectionThemeData(
      selectionColor: p.ink.withValues(alpha: .2),
      selectionHandleColor: p.ink,
      cursorColor: p.ink,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.ink,
      contentTextStyle: TextStyle(color: p.paper, fontSize: 16, fontFamily: 'Roboto'),
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Hotspot Drop',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light, Palette.light),
    darkTheme: _theme(Brightness.dark, Palette.dark),
    home: home,
  );
}
