import 'package:flutter/services.dart';

/// Keyakinan baris ML Kit di emulator untuk teks cetak tajam terukur 78-89%
/// pada semua kategori, termasuk kontrol aman. Ambang 0.90 memblokir seluruh
/// foto. Ambang diturunkan ke batas atas skor PIN agar PIN tetap tertahan
/// lewat sinyal PIN dan 4 digit, bukan lewat skor; harga/faktur tetap lolos.
/// Naikkan hanya dengan pengukuran ulang yang menjaga 8/8 PIN tertahan.
const double ambangKeyakinan = 0.89;

const kanalPrivasi = MethodChannel('id.apotekpribadi.app/privasi');

Future<bool> bolehKirimFoto(Uint8List png) async =>
    (await periksaFoto(png)).boleh;

Future<({bool boleh, bool pin, bool rendah, bool angka, bool gagal})> periksaFoto(Uint8List png) async {
  const gagal = (boleh: false, pin: false, rendah: false, angka: false, gagal: true);
  try {
    final baris = await kanalPrivasi.invokeListMethod<Object?>('baca', png)
        .timeout(const Duration(seconds: 12));
    if (baris == null || baris.isEmpty) return gagal;
    var rendah = false;
    final teks = StringBuffer();
    for (final item in baris) {
      if (item is! Map) return gagal;
      final nilai = item['nilai'];
      final isi = item['teks'];
      if (nilai is! num || !nilai.isFinite || nilai > 1 ||
          isi is! String || isi.trim().isEmpty) {
        return gagal;
      }
      if (nilai < ambangKeyakinan) rendah = true;
      teks.writeln(isi);
    }
    final rapat = teks.toString().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    if (rapat.isEmpty) return gagal;
    final angka = RegExp('[0-9]{4}').hasMatch(rapat);
    final pin = RegExp('P[I1L]N').hasMatch(rapat);
    final rahasia = RegExp('P[I1L]N|OTP|PASSWORD|SANDI|APIKEY|KUNCIAPI|PASIEN|RESEP|ALAMAT|TELEPON|RAHASIA')
        .hasMatch(rapat);
    return (boleh: !rendah && !angka && !rahasia, pin: pin, rendah: rendah,
        angka: angka, gagal: false);
  } catch (_) {
    return gagal;
  }
}
