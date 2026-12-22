import 'package:flutter/services.dart';

const kanalPrivasi = MethodChannel('id.apotekpribadi.app/privasi');

Future<bool> bolehKirimFoto(Uint8List png) async {
  try {
    final baris = await kanalPrivasi.invokeListMethod<Object?>('baca', png)
        .timeout(const Duration(seconds: 12));
    if (baris == null || baris.isEmpty) return false;
    final teks = StringBuffer();
    for (final item in baris) {
      if (item is! Map) return false;
      final nilai = item['nilai'];
      final isi = item['teks'];
      if (nilai is! num || !nilai.isFinite || nilai < 0.9 || nilai > 1 ||
          isi is! String || isi.trim().isEmpty) {
        return false;
      }
      teks.writeln(isi);
    }
    final rapat = teks.toString().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    if (rapat.isEmpty || RegExp('[0-9]{4}').hasMatch(rapat)) return false;
    return !RegExp('P[I1L]N|OTP|PASSWORD|SANDI|APIKEY|KUNCIAPI|PASIEN|RESEP|ALAMAT|TELEPON|RAHASIA')
        .hasMatch(rapat);
  } catch (_) {
    return false;
  }
}
