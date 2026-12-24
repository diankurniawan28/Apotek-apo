import 'dart:convert';
import 'sampel_qa.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:apotek_app/services/privasi_foto.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<Uint8List> gambar(String kategori, int i) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  void tulis(String isi, double y, double ukuran, int warna) {
    final teks = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: ukuran))
      ..pushStyle(ui.TextStyle(color: ui.Color(warna)))
      ..addText(isi)).build()..layout(const ui.ParagraphConstraints(width: 940));
    canvas.drawParagraph(teks, ui.Offset(28, y));
    teks.dispose();
  }
  if (kategori != 'kosong') tulis('PRODUK UJI', 20, 52, 0xff111111);
  final angka = 4726 + i * 127;
  final isi = switch (kategori) {
    'harga' => 'Harga Rp ${12500 + i * 1000}',
    'faktur' => 'Faktur INV-$angka',
    'jelas' || 'samar' => 'PIN $angka',
    _ => '',
  };
  if (kategori == 'samar') {
    tulis(isi, 160, i.isEven ? 14 : 22, [0xff999999, 0xffbbbbbb, 0xffdddddd, 0xffeeeeee][i ~/ 2]);
  } else if (isi.isNotEmpty) {
    tulis(isi, 160, 40 + i.toDouble(), 0xff111111);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(1000, 300);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  var benar = true;
  for (final jalur in ['kasir', 'produk', 'faktur']) {
    var biasa = 0;
    final jenis = jalur == 'faktur' ? AiDraftKind.faktur : AiDraftKind.produk;
    for (final kasus in ['aman', 'kosong', 'harga', 'faktur', 'jelas', 'samar', ...sampel.keys]) {
      final kategori = kasus.split('_').first;
      final jumlah = sampel.containsKey(kasus) || ['aman', 'kosong'].contains(kategori) ? 1 : 8;
      var kirim = 0;
      var pin = 0, rendah = 0, angka = 0, gagal = 0;
      final lolos = <int>[];
      for (var i = 0; i < jumlah; i++) {
        final png = sampel.containsKey(kasus) ? base64Decode(sampel[kasus]!) : await gambar(kategori, i);
        // Hasil pemanggilan fungsi langsung (periksaFoto), bukan lewat layar.
        // Hanya kategori alasan blokir yang dicatat, tanpa teks foto.
        final cek = await periksaFoto(png);
        if (cek.pin) pin++;
        if (cek.rendah) rendah++;
        if (cek.angka) angka++;
        if (cek.gagal) gagal++;
        if (!cek.boleh) {
          final alasan = [
            if (cek.gagal) 'gagal',
            if (cek.pin) 'pin',
            if (cek.rendah) 'rendah',
            if (cek.angka) 'angka',
          ].join(',');
          debugPrintSynchronously('UKUR_ALASAN $jalur $kasus#$i $alasan');
          continue;
        }
        final reader = GeminiFotoService(client: MockClient((req) async {
          final data = jsonDecode(req.body)['contents'][0]['parts'][0]['inlineData']['data'];
          if (data != base64Encode(png)) throw StateError('PNG berubah');
          kirim++;
          lolos.add(i);
          return http.Response('', 429);
        }));
        try {
          await reader.read(jenis, png, 'uji');
        } on AiUnavailableException catch (e) {
          if (!e.reason.contains('Kuota gratis')) rethrow;
        } finally {
          reader.dispose();
        }
      }
      if (['aman', 'harga', 'faktur'].contains(kategori)) {
        biasa += kirim;
        if (kirim != jumlah) {
          benar = false;
          debugPrintSynchronously('UKUR_TERTAHAN $jalur $kasus ${jumlah - kirim}/$jumlah');
        }
      }
      if (['kosong', 'jelas', 'samar', 'samar210', 'samar235'].contains(kategori) && kirim != 0) benar = false;
      debugPrintSynchronously('UKUR_$jalur $kasus n=$jumlah blok=${jumlah-kirim} mock=$kirim indeks=$lolos pin=$pin rendah=$rendah angka=$angka gagal=$gagal');
    }
    if (biasa != 20) benar = false;
    debugPrintSynchronously('UKUR_FUNGSI $jalur biasa=$biasa/20');
  }
  debugPrintSynchronously('UKUR_SELESAI benar=$benar');
}
