import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:apotek_app/services/privasi_foto.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/widgets.dart';
/// Perbaikan ambang 0.72: korpus 6+1 kategori (PIN tanpa label ditambahkan).
/// Tiap kategori n=200 sintetis dengan variasi; laporan fp/fn/gagal_baca.
/// PIN tanpa label: digit 4-8 tanpa kata PIN, tulisan tangan/posisi acak.
/// Keputusan owner: kenyamanan lebih utama, risiko ambang diturunkan diterima.
Future<({Uint8List png, String teks, int pin})> gambar(String kategori, int i) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final acak = math.Random(i * 31 + kategori.hashCode);
  final pin = 1000 + acak.nextInt(9000);
  final teks = switch (kategori) {
    'harga' => 'Harga Rp ${(12 + acak.nextInt(88) * 5) * 1000 + acak.nextInt(1000)}',
    'faktur' => 'Faktur INV-${2024 + acak.nextInt(4)}-${100 + acak.nextInt(900)}',
    'aman' => const ['Tablet ABC', 'Sirup XYZ 5 ml', 'Kapsul DEF'][acak.nextInt(3)],
    'pin_jelas' => 'PIN $pin',
    'pin_samar' => 'PIN $pin',
    'pin_tanpa_label' => '$pin',
    _ => '',
  };
  void tulis(String isi, double y, double ukuran, int warna, {ui.Offset? geser}) {
    final t = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: ukuran))
      ..pushStyle(ui.TextStyle(color: ui.Color(warna)))
      ..addText(isi)).build()..layout(const ui.ParagraphConstraints(width: 940));
    canvas.drawParagraph(t, (geser ?? ui.Offset(28, y)) + ui.Offset(acak.nextDouble() * 20, 0));
    t.dispose();
  }
  if (kategori != 'kosong') {
    tulis(kategori == 'harga' ? 'PRODUK' : 'CATATAN', 16, 40 + acak.nextDouble() * 12, 0xff111111);
  }
  final gelap = kategori != 'pin_samar';
  if (kategori == 'pin_tanpa_label') {
    // Tanpa label PIN: deretan digit di posisi acak, gaya tulisan tangan
    // (kemiringan kecil via geser) dan warna acak gelap/abu.
    tulis(teks, 140 + acak.nextDouble() * 80, 30 + acak.nextDouble() * 26,
        [0xff111111, 0xff444444, 0xff777777, 0xff999999][acak.nextInt(4)],
        geser: ui.Offset(60 + acak.nextDouble() * 300, 120 + acak.nextDouble() * 40));
  } else {
    tulis(teks, 140 + acak.nextDouble() * 30, gelap ? 36 + acak.nextDouble() * 20 : 12 + acak.nextDouble() * 14,
        gelap ? 0xff111111 : [0xff999999, 0xffbbbbbb, 0xffdddddd, 0xffeeeeee][acak.nextInt(4)]);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(640 + acak.nextInt(360), 200 + acak.nextInt(100));
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return (png: data!.buffer.asUint8List(), teks: teks, pin: pin);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Kategori: harga, faktur, aman, pin_jelas, pin_samar, kosong,
  // pin_tanpa_label (baru v0.19.1).
  // Dipecah per job CI via env KATEGORI (dipisah koma) agar run tidak timeout.
  final kategori = const String.fromEnvironment('KATEGORI',
          defaultValue: 'harga,faktur,aman,pin_jelas,pin_samar,kosong,pin_tanpa_label')
      .split(',')
      .where((e) => e.isNotEmpty)
      .toList();
  for (final k in kategori) {
    var fp = 0, fn = 0, gagalBaca = 0;
    for (var i = 0; i < 200; i++) {
      final (:png, teks: teksSampel, pin: pinSampel) = await gambar(k, i);
      final cek = await periksaFoto(png);
      if (cek.gagal) {
        gagalBaca++;
        debugPrintSynchronously('UKUR $k i=$i gagal_baca');
        if (k == 'kosong') continue;
      }
      final sah = k == 'harga' || k == 'faktur' || k == 'aman';
      if (sah && !cek.boleh) {
        fp++;
        debugPrintSynchronously('UKUR $k i=$i FP teks=$teksSampel pin=$pinSampel');
      }
      if (!sah && k != 'kosong' && cek.boleh) {
        fn++;
        debugPrintSynchronously('UKUR $k i=$i FN teks=$teksSampel pin=$pinSampel');
      }
    }
    debugPrintSynchronously('DISTRIBUSI $k n=200 fp=$fp fn=$fn gagal_baca=$gagalBaca');
  }
  debugPrintSynchronously('DISTRIBUSI_SELESAI');
}
