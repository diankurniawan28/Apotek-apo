import 'dart:convert';

import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:apotek_app/ui/screens/ai/foto.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _Galeri extends FileSelectorPlatform {
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    return XFile.fromData(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgrfgK'
      'AAH4AXPJer0OAAAAAElFTkSuQmCC',
    ), name: 'sintetis.png');
  }
}

void main() {
  for (final kind in AiDraftKind.values) {
    testWidgets('FotoPage ${kind.name}: Home mempertahankan centang dan foto tanpa kirim otomatis',
        (tester) async {
      final original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _Galeri();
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
