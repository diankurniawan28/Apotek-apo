import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AiSettingsStore {
  static const _vault = FlutterSecureStorage();
  static const _key = 'gemini.free.v1';
  Future<String?> load() => _vault.read(key: _key);
  Future<void> save(String value) => _vault.write(key: _key, value: value);
  Future<void> clear() => _vault.delete(key: _key);
}

const _fotoChannel = MethodChannel('id.apotekpribadi.app/foto');

Future<void> tutupPratinjau() async {
  if (Platform.isAndroid) await _fotoChannel.invokeMethod<void>('tutupPratinjau');
}

Future<Uint8List?> pilihFoto(bool kamera) async {
  Uint8List? bytes;
  if (Platform.isAndroid) {
    bytes = await _fotoChannel
        .invokeMethod<Uint8List>(kamera ? 'kamera' : 'galeri');
  } else {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Foto', extensions: ['jpg', 'jpeg', 'png']),
    ]);
    if (file == null) return null;
    if (await file.length() > 10000000) throw const FormatException();
    bytes = await file.readAsBytes();
  }
  if (bytes == null) return null;
  // Kirim piksel pratinjau, bukan metadata lokasi dan identitas kamera.
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width;
    final h = descriptor.height;
    if (w * h > 50000000) throw const FormatException();
    codec = await descriptor.instantiateCodec(
      targetWidth: w >= h && w > 2100 ? 2100 : null,
      targetHeight: h > w && h > 2100 ? 2100 : null,
    );
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null || png.lengthInBytes > 13000000) throw const FormatException();
    return png.buffer.asUint8List();
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
