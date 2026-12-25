import 'package:flutter/services.dart';

/// Ambang skor keyakinan dibuang sebagai penahan (keputusan owner
/// v0.19.1): skor ML Kit tidak memisahkan PIN dari foto sah, dan foto
/// sah yang ditahan mengganggu pemakaian sehari-hari. Penahan foto kini
/// hanya sinyal konten pasti: label PIN eksplisit dan digitBerisiko.
/// Konstanta tetap ada untuk kompatibilitas layar/pengujian; selalu 0.
const double ambangKeyakinan = 0.0;

const kanalPrivasi = MethodChannel('id.apotekpribadi.app/privasi');

Future<bool> bolehKirimFoto(Uint8List png) async =>
    (await periksaFoto(png)).boleh;

/// Digit berisiko: 4 digit berurutan atau lebih yang tidak berpemisah.
/// Uang hanya nominalnya yang diizinkan (Rp12.500), tanpa menelan digit
/// sesudahnya; tanggal dan kode berformat diizinkan hanya dengan konteks
/// eksplisit (ED, tanggal utuh, awalan huruf). Digit lepas seperti PIN tanpa
/// label tetap ditahan; salah blokir lebih baik daripada PIN lolos.
/// OCR sering salah baca 1 sebagai I/l (PIN I457): sebelum membuang digit,
/// I/l di antara huruf diembalikan jadi 1 bila diapit digit, dan I/l setelah
/// label PIN dianggap 1 supaya deretan digit tetap terdeteksi.
bool digitBerisiko(String baris) {
  var s = baris.toUpperCase();
  // Kembalikan salah-baca OCR digit: I/l di antara digit, setelah label
  // PIN (P1N I457 -> P1N 1457), dan setelah kata pendek berlabel (PIN
  // I457 -> PIN 1457; label P[I1L]N dipertahankan oleh regex label).
  s = s.replaceAll(RegExp(r'(?<=\d)[IL](?=\d)'), '1');
  s = s.replaceAllMapped(RegExp(r'(?:P[I1L]N|\b[A-Z]{1,3})\s*[IL]\d'),
      (m) => m.group(0)!.replaceAll(RegExp('[IL]'), '1'));
  // Uang: "Rp 12.500", "Rp12.500", dan salah-baca OCR "Rpl2.500" (1 -> l/I).
  // Hanya nominalnya yang dihapus, tanpa \s lintas token.
  s = s.replaceAll(RegExp(r'\bRP\s*(?:[lI1]\s?)?[\d.,]*\d[\d.,]*'), '');
  s = s.replaceAll(RegExp(r'RP\s*(?:[lI1L]\s?)?[\d.,]*\d[\d.,]*'), '');
  // Kode berformat butuh konteks: awalan huruf lalu pemisah.
  s = s.replaceAll(RegExp(r'\b[A-Z]{2,}[-#.]'), '');
  // Tanggal hanya dengan pola utuh dua atau tiga komponen, dan "12.34"
  // (dua pasang pendek) tetap ditahan bila tanpa konteks.
  s = s.replaceAll(
      RegExp(r'\b\d{1,4}\s?[/]\s?\d{1,4}(?:\s?[/]\s?\d{2,4})?\b'), '');
  s = s.replaceAll(
      RegExp(r'\b\d{1,4}\s?[-]\s?\d{1,4}(?:\s?[-]\s?\d{2,4})?\b'), '');
  final sisa = s.replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (RegExp(r'\d{4,}').hasMatch(sisa)) return true;
  // OCR parah: PIN 4 digit salah baca jadi PNI4S7 (1->I, 5->S). Baris
  // pendek dengan N dan 2 digit tanpa konteks tetap dianggap berisiko;
  // baris sah yang panjang atau tanpa digit lepas dari aturan ini.
  return sisa.length <= 8 && RegExp(r'\d.*\d').hasMatch(sisa) && sisa.contains('N');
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
