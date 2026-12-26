import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/ui/screens/obat_form_screen.dart';
import 'package:apotek_app/ui/widgets/farmasi_badges.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.19.3: simpan produk dari foto tanpa interaksi verifikasi apa pun
/// (tanpa dialog, checkbox, dropdown apoteker, atau PIN) harus sukses.
void main() {
  for (final status in ['Dijual', 'Tidak Dijual']) {
    testWidgets('Produk dari foto tersimpan langsung, status $status terikat',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
      addTearDown(db.close);
      final repo = ObatRepository(db);

      Future<void> advance() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await advance();
        await tester.tap(finder);
        await advance();
      }

      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => ObatFormScreen(obatRepository: repo, invoiceRow: const {
              'namaObat': 'Contoh', 'kekuatan': '5 mg', 'bentukSediaan': 'Tablet',
              'nieBpom': 'ABC1234567890A1', 'kemasan': 'Tablet',
            }),
          )),
          child: const Text('Mulai'),
        ),
      ))));
      await tap(find.text('Mulai'));

      // Tidak ada dialog verifikasi di jalur produk baru.
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('PIN apoteker'), findsNothing);

      // Catatan kuning non-blocking tetap tampil, tanpa gerbang.
      expect(find.byType(InfoBannerBox), findsWidgets);

      await tap(find.text(status));
      await tester.enterText(find.widgetWithText(TextField, 'Harga Jual'), '1500');
      await tester.enterText(find.widgetWithText(TextField, 'Stok Minimal'), '7');
      await advance();
      await tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      // Simpan sukses: form tertutup kembali, data tercatat.
      expect(find.byType(ObatFormScreen), findsNothing);
      final drug = (await db.db.query('obat')).single;
      expect(drug['nama_obat'], 'Contoh');
      expect(drug['status_dijual'], status == 'Dijual' ? 1 : 0);
      expect(drug['stok_minimal'], 7);
      // Jalur produk tidak membuat audit verifikasi_foto lagi.
      expect(await db.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), isEmpty);
      expect(await db.db.query('mutasi_stok'), isEmpty);
      expect(await db.db.query('batch_obat'), isEmpty);
    });
  }
}
