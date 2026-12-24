import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/painting.dart' as painting;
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

void main() {
  for (final kind in AiDraftKind.values) {
    testWidgets('Privasi ${kind.name}: hanya pratinjau terakhir yang disetujui dikirim',
        (tester) async {
      final asli = FileSelectorPlatform.instance;
      final galeri = GaleriSintetis();
      FileSelectorPlatform.instance = galeri;
      addTearDown(() => FileSelectorPlatform.instance = asli);
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tiruPembaca(tester);
      FlutterSecureStorage.setMockInitialValues({'gemini.free.v1': 'uji'});
      final kiriman = <String>[];
      final log = <String>[];
      final awal = foundation.debugPrint;
      final asal = Zone.current;
      final berkas = <String>[];
      final gambarA = XFile.fromData(
        (await tester.runAsync(() => gambarUji('PIN SINTETIS')))!,
        name: 'sintetis.png',
      );
      final gambarB = XFile.fromData(
        (await tester.runAsync(() => gambarUji('UJI ${kind.name}')))!,
        name: 'sintetis.png',
      );
      foundation.debugPrint = (String? pesan, {int? wrapWidth}) {
        log.add(pesan ?? '');
        awal(pesan, wrapWidth: wrapWidth);
      };
      try {
        await IOOverrides.runZoned(() async {
          await http.runWithClient(() => tester.pumpWidget(MaterialApp(home: FotoPage(kind))),
              () => MockClient((request) async {
            kiriman.add(request.body);
            return http.Response('', 429);
          }));
          final check = find.byType(CheckboxListTile);
          final send = find.widgetWithText(FilledButton, 'Kirim ke Gemini');
          Future<Uint8List> pilih(XFile gambar) async {
            galeri.gambar = gambar;
            await tester.tap(find.text('Pilih gambar'));
            await tester.pump();
            for (var i = 0; i < 100; i++) {
              await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
              await tester.pump();
              if (check.evaluate().isNotEmpty &&
                  tester.widget<CheckboxListTile>(check).onChanged != null) {
                break;
              }
            }
            await tester.pumpAndSettle();
            expect(find.textContaining('Jika PIN'), findsOneWidget);
            expect(tester.widget<CheckboxListTile>(check).value, isFalse);
            expect(tester.widget<FilledButton>(send).onPressed, isNull);
            expect(find.text('Kembali ke input manual'), findsOneWidget);
            expect(kiriman, isEmpty);
            final preview = tester.widget<Image>(find.descendant(
                of: find.byType(InteractiveViewer), matching: find.byType(Image)));
            return (preview.image as MemoryImage).bytes;
          }

          final lama = await pilih(gambarA);
          final cache = painting.PaintingBinding.instance.imageCache;
          expect(cache.containsKey(MemoryImage(lama)), isTrue);
          await tester.tap(check);
          await tester.pumpAndSettle();
          expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
          final diperiksa = <Uint8List>[];
          for (final hasil in [
            [{'teks': 'PIN SINTETIS', 'nilai': 0.99}],
            [{'teks': 'P 1 N', 'nilai': 0.99}],
            [{'teks': '12 34', 'nilai': 0.99}],
            [{'teks': 'UJI', 'nilai': 0.41}],
            [],
            null,
          ]) {
            tiruPembaca(tester, baca: (png) {
              diperiksa.add(png);
              return hasil;
            });
            await tester.tap(send);
            await tester.pumpAndSettle();
            expect(diperiksa.last, orderedEquals(lama));
            if (hasil != null && hasil.isNotEmpty && hasil.first is Map && (hasil.first as Map)['teks'] != 'UJI') {
              expect(find.textContaining('Foto ditahan'), findsWidgets,
                  reason: 'penahan tetap menyala untuk kasus $hasil');
            }
            expect(tester.widget<CheckboxListTile>(check).value, isFalse);
            expect(find.text('Kembali ke input manual'), findsOneWidget);
            // Jalan keluar terakhir: tombol 'Tetap pakai foto ini' mengirim
            // foto yang sama tanpa input manual (keputusan owner v0.19.1).
            // Hanya ada bila foto ditahan (penahan bukan kosong/gagal).
            final sebelum = kiriman.length;
            final penahanAda = find.byKey(const ValueKey('tetap-pakai-foto')).evaluate().isNotEmpty;
            if (penahanAda) {
              await tester.tap(find.byKey(const ValueKey('tetap-pakai-foto')));
              await tester.pumpAndSettle();
              expect(kiriman.length, sebelum + 1);
              expect(base64Decode(jsonDecode(kiriman.last)['contents'][0]['parts'][0]['inlineData']['data'] as String),
                  orderedEquals(lama));
              expect(find.textContaining('Foto ditahan'), findsNothing);
              // Foto 'Tetap pakai' sudah terkirim; bersihkan untuk kelanjutan
              // skenario pratinjau terakhir yang dijamin uji ini.
              kiriman.clear();
            }
            await tester.tap(check);
            await tester.pumpAndSettle();
          }
          expect(diperiksa, hasLength(6));
          tiruPembaca(tester, baca: (png) {
            diperiksa.add(png);
            return [{'teks': 'UJI ${kind.name}', 'nilai': 0.98}];
          });
          final baru = await pilih(gambarB);
          expect(baru, isNot(orderedEquals(lama)));
          expect(cache.statusForKey(MemoryImage(lama)).untracked, isTrue);
          expect(cache.containsKey(MemoryImage(baru)), isTrue);
          await tester.tap(check);
          await tester.pumpAndSettle();
          await tester.tap(send);
          await tester.pumpAndSettle();
          expect(diperiksa, hasLength(7));
          expect(diperiksa.last, orderedEquals(baru));
          final data = jsonDecode(kiriman.single)['contents'][0]['parts'][0]['inlineData'];
          expect(data['mimeType'], 'image/png');
          expect(base64Decode(data['data'] as String), orderedEquals(baru));
          expect(kiriman.single, isNot(contains(base64Encode(lama))));
          expect(find.text('Kembali ke input manual'), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          for (final png in [lama, baru]) {
            expect(cache.statusForKey(MemoryImage(png)).untracked, isTrue);
            expect(log.join(), isNot(contains(base64Encode(png))));
            expect(log.join(), isNot(contains(png.toString())));
          }
          expect(log.join(), isNot(contains('PIN SINTETIS')));
          expect(log.join(), isNot(contains('UJI ${kind.name}')));
          expect(await const FlutterSecureStorage().readAll(), {'gemini.free.v1': 'uji'});
          expect(berkas, isEmpty);
        }, createFile: (path) {
          berkas.add(path);
          return asal.run(() => File(path));
        });
      } finally {
        foundation.debugPrint = awal;
      }
    });
  }

  for (final akhir in ['batal', 'gagal', 'selesai']) {
    testWidgets('Foto sintetis $akhir: log dan cache setelah keluar', (tester) async {
      final asli = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = GaleriSintetis();
      addTearDown(() => FileSelectorPlatform.instance = asli);
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tanda = 'SINTETIS-61-$akhir-73915';
      tiruPembaca(tester);
      FlutterSecureStorage.setMockInitialValues({'gemini.free.v1': tanda});
      final log = <String>[];
      final awal = foundation.debugPrint;
      foundation.debugPrint = (String? pesan, {int? wrapWidth}) {
        log.add(pesan ?? '');
        awal(pesan, wrapWidth: wrapWidth);
      };
      try {
        AiDraft? hasil;
        var kirim = 0;
        await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
          body: TextButton(onPressed: () async {
            hasil = await Navigator.push<AiDraft>(context, MaterialPageRoute(
              builder: (_) => const FotoPage(AiDraftKind.produk)));
          }, child: const Text('Mulai')),
        ))));
        await http.runWithClient(() async {
          await tester.tap(find.text('Mulai'));
          await tester.pumpAndSettle();
        }, () => MockClient((request) async {
          kirim++;
          if (akhir == 'gagal') return http.Response(tanda, 429);
          return http.Response(jsonEncode({'candidates': [
            {'finishReason': 'STOP', 'content': {'parts': [
              {'text': jsonEncode({'namaObat': tanda})}
            ]}}
          ]}), 200);
        }));
        await tester.tap(find.text('Pilih gambar'));
        final check = find.byType(CheckboxListTile);
        for (var i = 0; i < 100 && check.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        final foto = tester.widget<Image>(find.descendant(
            of: find.byType(InteractiveViewer), matching: find.byType(Image))).image as MemoryImage;
        final cache = painting.PaintingBinding.instance.imageCache;
        expect(cache.containsKey(foto), isTrue);
        if (akhir != 'batal') {
          await tester.tap(check);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Kirim ke Gemini'));
          await tester.pumpAndSettle();
        }
        if (akhir == 'gagal') expect(find.textContaining('Kuota gratis habis'), findsOneWidget);
        if (akhir != 'selesai') {
          await tester.tap(find.text('Kembali ke input manual'));
          await tester.pumpAndSettle();
        }
        expect(kirim, akhir == 'batal' ? 0 : 1);
        expect(hasil?.fields['namaObat'], akhir == 'selesai' ? tanda : null);
        expect(find.byType(FotoPage), findsNothing);
        expect(cache.statusForKey(foto).untracked, isTrue);
        expect(log.join(), isNot(contains(tanda)));
        expect(log.join(), isNot(contains(base64Encode(foto.bytes))));
      } finally {
        foundation.debugPrint = awal;
      }
    });
  }

  for (final kind in AiDraftKind.values) {
    testWidgets('FotoPage ${kind.name}: Home mempertahankan centang dan foto tanpa kirim otomatis',
        (tester) async {
      final original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = GaleriSintetis();
      addTearDown(() => FileSelectorPlatform.instance = original);
      tiruPembaca(tester);
      FlutterSecureStorage.setMockInitialValues({'gemini.free.v1': 'uji'});
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var requests = 0;
      await http.runWithClient(
        () => tester.pumpWidget(MaterialApp(home: FotoPage(kind))),
        () => MockClient((request) async {
          requests++;
          return http.Response('', 429);
        }),
      );
      await tester.tap(find.text('Pilih gambar'));
      final check = find.byType(CheckboxListTile);
      // Dekode PNG memakai mesin Flutter di luar jam virtual tes.
      for (var i = 0; i < 100 && check.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final preview = find.descendant(
        of: find.byType(InteractiveViewer), matching: find.byType(Image),
      );
      final photo = tester.widget<Image>(preview).image as MemoryImage;
      final send = find.widgetWithText(FilledButton, 'Kirim ke Gemini');
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(check).value, isTrue);
      expect(requests, 0);

      for (final event in [
        AppLifecycleState.inactive, AppLifecycleState.hidden,
        AppLifecycleState.paused, AppLifecycleState.hidden,
        AppLifecycleState.inactive, AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(event);
        await tester.pump(const Duration(seconds: 1));
        expect(requests, 0);
      }
      await tester.pumpAndSettle();
      expect(tester.widget<Image>(preview).image, photo);
      expect(tester.widget<CheckboxListTile>(check).value, isTrue);
      expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
      expect(requests, 0);

      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(tester.widget<CheckboxListTile>(check).value, isFalse);
    });
  }
}
