import 'dart:convert';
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

void main() {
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
