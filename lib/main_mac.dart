import 'package:flutter/material.dart';

import 'mac/mac_screen.dart';
import 'main.dart' show HotspotDropApp;

/// The app for the Mac: flutter build macos -t lib/main_mac.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HotspotDropApp(home: MacScreen()));
}
