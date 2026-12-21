import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/painting.dart' as painting;
import 'package:apotek_app/services/ai_settings_store.dart';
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

// Bentuk piksel tulisan PIN 0000 tidak bergantung pada font mesin CI.
Future<Uint8List> gambarUji() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final tinta = ui.Paint()..color = const ui.Color(0xff000000);
  const nol = [7, 5, 5, 5, 7];
  const huruf = [
    [7, 5, 7, 4, 4], [7, 2, 2, 2, 7], [9, 13, 11, 9, 9],
    [0, 0, 0, 0, 0], nol, nol, nol, nol,
  ];
  for (var i = 0; i < huruf.length; i++) {
    for (var y = 0; y < 5; y++) {
      for (var x = 0; x < 4; x++) {
        if ((huruf[i][y] & (8 >> x)) != 0) {
          canvas.drawRect(ui.Rect.fromLTWH((1 + i * 5 + x) * 4.0, (1 + y) * 4.0, 4, 4), tinta);
        }
      }
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(164, 28);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List();
}

Future<Uint8List> piksel(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  final rgba = await image.toByteData();
  image.dispose();
  codec.dispose();
  return rgba!.buffer.asUint8List();
}

void main() {
  for (final akhir in ['batal', 'diblokir']) {
    testWidgets('Foto sintetis $akhir: log dan cache setelah keluar', (tester) async {
      final asli = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = GaleriSintetis();
      addTearDown(() => FileSelectorPlatform.instance = asli);
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tanda = 'SINTETIS-61-$akhir-73915';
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
          return http.Response('', 429);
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
        await tester.tap(find.text('Kembali ke input manual'));
        await tester.pumpAndSettle();
        expect(kirim, 0);
        expect(hasil, isNull);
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
    testWidgets('Foto ${kind.name}: batal, tanpa izin dan penanda sintetis', (tester) async {
      final original = FileSelectorPlatform.instance;
      final gambar = (await tester.runAsync(gambarUji))!;
      FileSelectorPlatform.instance = GaleriSintetis(gambar: gambar);
      addTearDown(() => FileSelectorPlatform.instance = original);
      FlutterSecureStorage.setMockInitialValues({'gemini.free.v1': 'uji'});
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final permintaan = <String>[];
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
        body: TextButton(onPressed: () => Navigator.push<AiDraft>(context,
            MaterialPageRoute(builder: (_) => FotoPage(kind))), child: const Text('Mulai')),
      ))));
      final centang = find.byType(CheckboxListTile);
      final kirim = find.widgetWithText(FilledButton, 'Kirim ke Gemini');
      Future<void> pilih() async {
        await tester.tap(find.text('Pilih gambar'));
        await tester.pump();
        for (var i = 0; i < 100 && centang.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(centang).value, isFalse);
        expect(tester.widget<FilledButton>(kirim).onPressed, isNull);
        await tester.tap(kirim);
        await tester.pumpAndSettle();
        expect(permintaan, isEmpty);
      }
      for (final batal in [true, false]) {
        await http.runWithClient(() async {
          await tester.tap(find.text('Mulai'));
          await tester.pumpAndSettle();
        }, () => MockClient((req) async {
          permintaan.add(req.body);
          return http.Response('', 429);
        }));
        await pilih();
        await tester.tap(centang);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(centang).value, isTrue);
        expect(tester.widget<FilledButton>(kirim).onPressed, isNull);
        expect(find.text(GeminiFotoService.blokir), findsOneWidget);
        if (batal) {
          await tester.tap(find.text('Kembali ke input manual'));
          await tester.pumpAndSettle();
          expect(find.byType(FotoPage), findsNothing);
          expect(permintaan, isEmpty);
        } else {
          await tester.tap(kirim);
          await tester.pumpAndSettle();
        }
      }
      expect(permintaan, isEmpty);
      final asli = (await tester.runAsync(() => piksel(gambar)))!;
      expect(asli, contains(0));
      expect(await AiSettingsStore().load(), 'uji');
    });

    testWidgets('FotoPage ${kind.name}: Home mempertahankan centang dan foto tanpa kirim otomatis',
        (tester) async {
      final original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = GaleriSintetis();
      addTearDown(() => FileSelectorPlatform.instance = original);
      FlutterSecureStorage.setMockInitialValues({'gemini.free.v1': 'uji'});
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var requests = 0;
      var online = false;
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(home: FotoPage(kind)));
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
          if (event == AppLifecycleState.resumed) online = true;
          tester.binding.handleAppLifecycleStateChanged(event);
          await tester.pump(const Duration(seconds: 1));
          expect(requests, 0);
        }
        await tester.pumpAndSettle();
        expect(tester.widget<Image>(preview).image, photo);
        expect(tester.widget<CheckboxListTile>(check).value, isTrue);
        expect(tester.widget<FilledButton>(send).onPressed, isNull);
        expect(requests, 0);

        await tester.tap(send);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(minutes: 5));
        expect(requests, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(MaterialApp(home: FotoPage(kind)));
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsNothing);
        expect(find.text(GeminiFotoService.blokir), findsOneWidget);
        await tester.pump(const Duration(minutes: 5));
      }, () => MockClient((request) async {
        requests++;
        if (!online) throw http.ClientException('offline');
        return http.Response('', 200);
      }));
      expect(online, isTrue);
      expect(requests, 0);
      expect(await AiSettingsStore().load(), 'uji');
    });
  }
}
