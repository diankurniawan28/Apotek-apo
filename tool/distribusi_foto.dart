import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:apotek_app/services/privasi_foto.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/widgets.dart';

/// Distribusi skor 200 sampel per kategori untuk rekomendasi ambang.
/// Kategori: harga, faktur, aman, pin_jelas, pin_samar, kosong.
/// Tiap kategori: 200 gambar sintetis dengan variasi ukuran/posisi/warna,
/// dilaporkan min/p50/p95/maks, FP (sah terblokir), FN (PIN lolos).

Future<Uint8List> gambar(String kategori, int i, math.Random acak) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final pin = 1000 + acak.nextInt(9000);
  final teks = switch (kategori) {
    'harga' => 'Harga Rp ${(12 + acak.nextInt(88) * 5) * 1000 + acak.nextInt(1000)}',
    'faktur' => 'Faktur INV-${2024 + acak.nextInt(4)}-${100 + acak.nextInt(900)}',
    'aman' => const ['Tablet ABC', 'Sirup XYZ 5 ml', 'Kapsul DEF'][acak.nextInt(3)],
    'pin_jelas' => 'PIN $pin',
    'pin_samar' => 'PIN $pin',
    _ => '',
  };
  void tulis(String isi, double y, double ukuran, int warna) {
    final t = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: ukuran))
      ..pushStyle(ui.TextStyle(color: ui.Color(warna)))
      ..addText(isi)).build()..layout(const ui.ParagraphConstraints(width: 940));
    canvas.drawParagraph(t, ui.Offset(28 + acak.nextDouble() * 40, y));
    t.dispose();
  }
  if (kategori != 'kosong') {
    tulis(kategori == 'harga' ? 'PRODUK' : 'CATATAN', 16, 40 + acak.nextDouble() * 12, 0xff111111);
  }
  final gelap = kategori != 'pin_samar';
  tulis(teks, 140 + acak.nextDouble() * 30, gelap ? 36 + acak.nextDouble() * 20 : 12 + acak.nextDouble() * 14,
      gelap ? 0xff111111 : [0xff999999, 0xffbbbbbb, 0xffdddddd, 0xffeeeeee][acak.nextInt(4)]);
  final picture = recorder.endRecording();
  final image = await picture.toImage(640 + acak.nextInt(360), 200 + acak.nextInt(100));
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

double persentil(List<double> v, double p) {
  if (v.isEmpty) return double.nan;
  final s = List<double>.from(v)..sort();
  final idx = (s.length - 1) * p;
  final lo = idx.floor();
  final hi = idx.ceil();
  return lo == hi ? s[lo] : s[lo] + (s[hi] - s[lo]) * (idx - lo);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final acak = math.Random(20261223);
  const kategori = ['harga', 'faktur', 'aman', 'pin_jelas', 'pin_samar', 'kosong'];
  for (final k in kategori) {
    var fp = 0, fn = 0, gagalBaca = 0;
    final skor = <double>[];
    for (var i = 0; i < 200; i++) {
      final png = await gambar(k, i, acak);
      final cek = await periksaFoto(png);
      final baca = await (kanalPrivasi as dynamic).invokeListMethod<Object?>('baca', png);
      if (baca != null) {
        for (final item in baca) {
          if (item is Map && item['nilai'] is num) {
            final v = (item['nilai'] as num).toDouble();
            if (v.isFinite) skor.add(v);
          }
        }
      }
      if (cek.gagal) {
        gagalBaca++;
        if (k == 'kosong') continue;
      }
      final sah = k == 'harga' || k == 'faktur' || k == 'aman';
      if (sah && !cek.boleh) fp++;
      if (!sah && k != 'kosong' && cek.boleh) fn++;
    }
    skor.sort();
    String st(double p) => skor.isEmpty ? 'nan' : persentil(skor, p).toStringAsFixed(4);
    debugPrintSynchronously('DISTRIBUSI $k n=200 fp=$fp fn=$fn gagal_baca=$gagalBaca '
        'min=${skor.isEmpty ? 'nan' : skor.first.toStringAsFixed(4)} p10=${st(0.10)} '
        'p50=${st(0.50)} p90=${st(0.90)} maks=${skor.isEmpty ? 'nan' : skor.last.toStringAsFixed(4)}');
  }
  debugPrintSynchronously('DISTRIBUSI_SELESAI');
}
