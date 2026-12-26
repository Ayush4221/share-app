import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The problems that this app's own Android and Apple code puts into words for the screen.
const _told = {'camera', 'files', 'photos'};

/// Files kept only in the cloud, for example.
String unreadable(int count) =>
    count == 1 ? "1 file couldn't be read. Save it to this phone first." : "$count files couldn't be read. Save them to this phone first.";

/// What to show for [error]. The system's own text helps nobody, so it only goes to the log,
/// and the screen says [otherwise].
String wordsFor(Object error, String otherwise) {
  debugPrint('Hotspot Drop: $error');
  return error is PlatformException && _told.contains(error.code) ? error.message ?? otherwise : otherwise;
}
