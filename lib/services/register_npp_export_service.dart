import 'package:flutter/services.dart';

/// Abstraksi penyimpanan CSV Register NPP agar mudah diganti saat pengujian.
abstract class RegisterNppExporter {
  /// Menyimpan CSV dan mengembalikan lokasi/URI hasil, atau `null` bila
  /// pengguna membatalkan dialog simpan.
  Future<String?> saveCsv({required String fileName, required String csv});
}

/// Implementasi platform Android memakai dialog "Simpan sebagai" sehingga
/// pengguna memilih lokasi berkas tanpa izin penyimpanan tambahan.
class MethodChannelRegisterNppExporter implements RegisterNppExporter {
  MethodChannelRegisterNppExporter({MethodChannel? channel})
      : _channel = channel ??
            const MethodChannel('id.apotekpribadi.app/export_register_npp');

  final MethodChannel _channel;

  @override
  Future<String?> saveCsv({
    required String fileName,
    required String csv,
  }) {
    return _channel.invokeMethod<String>('saveCsv', <String, Object?>{
      'fileName': fileName,
      'content': csv,
    });
  }
}
