import 'package:flutter/services.dart';

/// Keyakinan baris ML Kit di emulator untuk teks cetak tajam terukur 78-89%
/// pada semua kategori, termasuk kontrol aman, sehingga ambang 0.90 memblokir
/// seluruh 120 foto. Ambang 0.77 mengikuti batas bawah terukur (0.7778);
/// PIN tetap tertahan lewat sinyal konten (label PIN dan digit lepas), bukan
/// lewat skor. Naikkan hanya dengan pengukuran ulang yang tetap menjaga
/// PIN jelas dan PIN samar tertahan di ketiga jalur.
const double ambangKeyakinan = 0.77;

const kanalPrivasi = MethodChannel('id.apotekpribadi.app/privasi');

Future<bool> bolehKirimFoto(Uint8List png) async =>
    (await periksaFoto(png)).boleh;

/// Digit berisiko: 4 digit berurutan atau lebih yang tidak berpemisah.
/// Uang (Rp12.500), kode berformat (INV-2026-001, NO.1234) dan tanggal
/// (10/2027) diizinkan; digit lepas seperti PIN tanpa label tetap ditahan.
bool digitBerisiko(String baris) {
  var s = baris.toUpperCase();
  // Uang: "Rp 12.500", "Rp12.500", dan salah-baca OCR "Rpl2.500" (1 -> l/I).
  s = s.replaceAll(RegExp(r'\bRP\s*(?:[lI1]\s?)?[\d.,\s]*\d[\d.,]*'), '');
  s = s.replaceAll(RegExp(r'RP\s*(?:[lI1L]\s?)?[\d.,\s]*\d[\d.,]*'), '');
  s = s.replaceAll(RegExp(r'\b[A-Z]{2,}\s*[-#.]\s*\d[\d.,/\s-]*'), '');
  s = s.replaceAll(
      RegExp(r'\b\d{1,4}\s?[/.\-]\s?\d{1,4}(?:\s?[/.\-]\s?\d{2,4})?'), '');
  return RegExp(r'\d{4,}').hasMatch(s.replaceAll(RegExp(r'[^A-Z0-9]'), ''));
}

Future<({bool boleh, bool pin, bool rendah, bool angka, bool gagal})> periksaFoto(Uint8List png) async {
  const gagal = (boleh: false, pin: false, rendah: false, angka: false, gagal: true);
  try {
    final baris = await kanalPrivasi.invokeListMethod<Object?>('baca', png)
        .timeout(const Duration(seconds: 12));
    if (baris == null || baris.isEmpty) return gagal;
    var rendah = false;
    var angka = false;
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
      if (digitBerisiko(isi)) angka = true;
      teks.writeln(isi);
    }
    final rapat = teks.toString().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    if (rapat.isEmpty) return gagal;
    final pin = RegExp('P[I1L]N').hasMatch(rapat);
    final rahasia = RegExp('P[I1L]N|OTP|PASSWORD|SANDI|APIKEY|KUNCIAPI|PASIEN|RESEP|ALAMAT|TELEPON|RAHASIA')
        .hasMatch(rapat);
    return (boleh: !rendah && !angka && !rahasia, pin: pin, rendah: rendah,
        angka: angka, gagal: false);
  } catch (_) {
    return gagal;
  }
}
