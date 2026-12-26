import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:apotek_app/ui/screens/ai/foto.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'galeri_sintetis.dart';
import 'pembaca_tiruan.dart';

Future<Uint8List> gambarUji(String label) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final teks = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 20))
        ..pushStyle(ui.TextStyle(color: const ui.Color(0xff000000)))
        ..addText(label))
      .build()..layout(const ui.ParagraphConstraints(width: 480));
  canvas.drawParagraph(teks, const ui.Offset(8, 8));
  final picture = recorder.endRecording();
  final image = await picture.toImage(500, 60);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  teks.dispose();
  return png!.buffer.asUint8List();
}

/// Keputusan owner v0.19.2: foto kemasan untuk tambah produk baru
/// (FotoJalur.produkBaru) tidak boleh ditahan sama sekali (kemasan wajar
/// memuat "Wajib Resep", alamat, telepon, NIE, yang dulu memicu penahan
/// rahasia/digitBerisiko). Consent juga tidak wajib di jalur ini. Kasir
/// dan faktur tetap memakai penahan penuh.
void main() {
  for (final teks in [
    'WAJIB RESEP',
    'Alamat: Jl. Raya No. 27 Tulangan',
    'Telepon pabrikan 0311234567',
    'NIE 12345678',
    'PIN 4567',
    'RAHASIA',
  ]) {
    testWidgets('Produk bebas penahan: "$teks" langsung kirim byte yang sama',
        (tester) async {
      final asli = FileSelectorPlatform.instance;
      final galeri = GaleriSintetis();
      FileSelectorPlatform.instance = galeri;
      addTearDown(() => FileSelectorPlatform.instance = asli);
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final diperiksa = <Uint8List>[];
      tiruPembaca(tester, baca: (png) {
        diperiksa.add(png);
        return [{'teks': teks, 'nilai': 0.99}];
      });
      FlutterSecureStorage.setMockInitialValues({'gemini.free.v1': 'uji'});
      final kiriman = <Uint8List>[];
      final gambar = XFile.fromData(
        (await tester.runAsync(() => gambarUji(teks)))!,
        name: 'sintetis.png',
      );
      galeri.gambar = gambar;
      // runWithClient membungkus SELURUH alur tes supaya request Gemini
      // benar-benar sampai ke MockClient, bukan ke klien sungguhan.
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: FotoPage(
          AiDraftKind.produk, jalur: FotoJalur.produkBaru,
        )));
        await tester.tap(find.text('Pilih gambar'));
        await tester.pump();
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
          if (find.textContaining('tidak ditahan').evaluate().isNotEmpty) break;
        }
        await tester.pumpAndSettle();
        // Catatan non-blocking, tanpa consent dan tanpa tombol lewati.
        expect(find.textContaining('tidak ditahan'), findsOneWidget);
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(find.textContaining('Foto ditahan'), findsNothing);
        expect(find.byKey(const ValueKey('tetap-pakai-foto')), findsNothing);
        final send = find.widgetWithText(FilledButton, 'Kirim ke Gemini');
        expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
        expect(kiriman, isEmpty);
        await tester.tap(send);
        await tester.pumpAndSettle();
      }, () => MockClient((request) async {
        kiriman.add(base64Decode(
            jsonDecode(request.body)['contents'][0]['parts'][0]['inlineData']['data'] as String));
        return http.Response('', 429);
      }));
      // OCR tetap dipanggil untuk log, tapi hasilnya tidak menahan.
      expect(diperiksa, hasLength(1));
      // Byte yang tampil di pratinjau persis sama dengan yang terkirim.
      expect(kiriman, hasLength(1));
      expect(kiriman.single, orderedEquals(diperiksa.single));
    });
  }
}
