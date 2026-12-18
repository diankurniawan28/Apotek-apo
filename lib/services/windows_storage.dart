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
            directory ?? Directory(p.join(windowsProfileDirectory().path, 'Ekspor'));

  final Directory _directory;

  Future<String> save(String name, String extension, List<int> bytes) async {
    final cleaned = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
    final stem = cleaned.length <= 80 ? cleaned : cleaned.substring(0, 80);
    // A unique suffix avoids overwriting earlier exports, including reserved Windows names.
    final file =
        File(p.join(_directory.path, '$stem-${const Uuid().v4()}.$extension'));
    await _directory.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

}
