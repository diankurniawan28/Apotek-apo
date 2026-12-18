import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

Directory windowsProfileDirectory() {
  final localAppData = Platform.environment['LOCALAPPDATA'];
  if (localAppData == null || !p.isAbsolute(localAppData)) {
    throw StateError('Folder profil Windows (LOCALAPPDATA) tidak tersedia.');
  }
  return Directory(p.join(localAppData, 'ApotekPribadi'));
}

class WindowsExports {
  WindowsExports({Directory? directory})
    : _directory =
          directory ??
          Directory(p.join(windowsProfileDirectory().path, 'Ekspor'));

  final Directory _directory;

  Future<String> save(String name, String extension, List<int> bytes) async {
    final suffix = '.$extension';
    final label = name.trim();
    final base = label.toLowerCase().endsWith(suffix.toLowerCase())
        ? label.substring(0, label.length - suffix.length)
        : label;
    final cleaned = base.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
    final stem = String.fromCharCodes(cleaned.runes.take(80));
    final reserved = RegExp(
      r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])[ ]*\.',
      caseSensitive: false,
    ).hasMatch(stem);
    final file = File(
      p.join(
        _directory.path,
        '${reserved ? '_' : ''}$stem-${const Uuid().v4()}$suffix',
      ),
    );
    await _directory.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}
