import 'dart:io';

import 'package:flutter/services.dart';

/// A file to send, wherever it is kept.
abstract class Source {
  /// Where it is: a path, or an address that Android understands.
  String get place;
  String get name;
  int get size;

  Future<SourceReader> open();
}

/// Reads parts of one file. Throws a [FileSystemException] when that fails.
abstract class SourceReader {
  Future<Uint8List> read(int from, int length);
  Future<void> close();
}

/// A file with a path, as on a Mac or iPhone.
class FileSource implements Source {
  FileSource(this.place, this.size);

  @override
  final String place;
  @override
  final int size;

  @override
  String get name => place.split(RegExp(r'[/\\]')).lastWhere((p) => p.isNotEmpty, orElse: () => 'file');

  @override
  Future<SourceReader> open() async => _FileReader(await File(place).open());
}

class _FileReader implements SourceReader {
  _FileReader(this._file);

  final RandomAccessFile _file;

  @override
  Future<Uint8List> read(int from, int length) async {
    await _file.setPosition(from);
    return _file.read(length);
  }

  @override
  Future<void> close() => _file.close();
}

/// A file chosen on an Android phone. Android lends the file itself and never a path.
class PhoneFile implements Source {
  PhoneFile(Map<Object?, Object?> m) : place = m['uri'] as String, name = m['name'] as String, size = m['size'] as int;

  static const _files = MethodChannel('hotspot_drop/files');

  @override
  final String place;
  @override
  final String name;
  @override
  final int size;

  static Future<T> _ask<T>(String method, Object? arguments) async {
    try {
      return await _files.invokeMethod<T>(method, arguments) as T;
    } on PlatformException catch (e) {
      throw FileSystemException(e.message ?? 'Unreadable');
    }
  }

  @override
  Future<SourceReader> open() async => _PhoneReader(await _ask<int>('open', place));
}

class _PhoneReader implements SourceReader {
  _PhoneReader(this._id);

  final int _id;

  @override
  Future<Uint8List> read(int from, int length) => PhoneFile._ask('read', [_id, from, length]);

  @override
  Future<void> close() => PhoneFile._ask<Object?>('close', _id);
}
