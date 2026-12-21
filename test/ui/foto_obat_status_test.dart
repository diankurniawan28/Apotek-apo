import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/ui/screens/obat_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('Produk manual luring tetap tersimpan setelah kembali dari foto', (tester) async {
    tester.view.physicalSize = const Size(1000, 4600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final repo = ObatRepository(db);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(
        builder: (_) => ObatFormScreen(obatRepository: repo),
      )), child: const Text('Mulai')),
    ))));
    await tester.tap(find.text('Mulai'));
    await tester.pumpAndSettle();
    final antrean = await db.db.query('sync_outbox', orderBy: 'id');
    await tester.tap(find.text('Isi dari foto kemasan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kembali ke input manual'));
    await tester.pumpAndSettle();
    expect(await db.db.query('sync_outbox', orderBy: 'id'), antrean);
    await tester.enterText(find.widgetWithText(TextFormField, 'Nama Obat *'), 'Tablet Sintetis');
    await tester.enterText(find.widgetWithText(TextField, 'Harga Jual'), '1500');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    final produk = (await db.db.query('obat')).single;
    expect(produk['nama_obat'], 'Tablet Sintetis');
    expect(produk['harga_jual_dasar'], 1500);
    expect(await db.db.query('mutasi_stok'), isEmpty);
    expect(await db.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), isEmpty);
  });

  for (final status in ['Dijual', 'Tidak Dijual']) {
    testWidgets('Obat dari baris foto menunggu centang $status dan stok minimal', (tester) async {
      tester.view.physicalSize = const Size(1000, 4600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
      addTearDown(db.close);
      final repo = ObatRepository(db);
      await repo.reviewers.buatPengguna(
        nama: 'APJ Uji', peran: PeranPengguna.apj, nomorSipa: 'SIPA-UJI',
        sipaKadaluarsa: '2099-12-31', pin: '123456', pinIterationsOverride: PinHasher.minIterations,
      );
      // Indikator simpan tetap berputar di belakang dialog PIN.
      Future<void> advance() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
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
      await tap(find.text(status));
      await tester.enterText(find.widgetWithText(TextField, 'Harga Jual'), '1500');
      await tester.enterText(find.widgetWithText(TextField, 'Stok Minimal'), '7');
      await advance();
      await tap(find.text('Simpan'));
      final dialog = find.byType(AlertDialog);
      await tap(find.descendant(of: dialog, matching: find.byType(DropdownButtonFormField<String>)));
      await tap(find.text('APJ Uji').last);
      await tester.enterText(find.widgetWithText(TextField, 'PIN apoteker'), '123456');
      await advance();
      final verify = find.widgetWithText(FilledButton, 'Verifikasi PIN');
      final checks = find.descendant(of: dialog, matching: find.byType(CheckboxListTile));
      final sale = find.widgetWithText(CheckboxListTile, 'Status Penjualan: $status');
      final minimum = find.widgetWithText(CheckboxListTile, 'Stok Minimal: 7');
      expect(tester.widget<CheckboxListTile>(sale).value, isFalse);
      expect(tester.widget<CheckboxListTile>(minimum).value, isFalse);
      for (var i = 0; i < checks.evaluate().length; i++) {
        final title = tester.widget<CheckboxListTile>(checks.at(i)).title as Text;
        if (title.data == 'Status Penjualan: $status' || title.data == 'Stok Minimal: 7') continue;
        await tap(checks.at(i));
      }
      await tap(minimum);
      expect(tester.widget<FilledButton>(verify).onPressed, isNull);
      await tap(minimum);
      await tap(sale);
      expect(tester.widget<FilledButton>(verify).onPressed, isNull);
      expect(await db.db.query('obat'), isEmpty);
      await tap(minimum);
      expect(tester.widget<FilledButton>(verify).onPressed, isNotNull);
      Future<List<Object>> perubahan() async => [
        for (final tabel in ['obat', 'satuan_obat', 'pembelian', 'pembelian_item',
            'mutasi_stok', 'batch_obat', 'jurnal', 'audit_apotek', 'sync_outbox'])
          await db.db.query(tabel, orderBy: 'id'),
      ];
      final semula = await perubahan();
      for (var i = 0; i < checks.evaluate().length; i++) {
        await tap(checks.at(i));
        expect(tester.widgetList<CheckboxListTile>(checks).where((c) => c.value == false),
            hasLength(1));
        expect(tester.widget<FilledButton>(verify).onPressed, isNull, reason: 'kolom $i');
        expect(await perubahan(), semula);
        await tap(checks.at(i));
        expect(tester.widget<FilledButton>(verify).onPressed, isNotNull);
      }
      await tap(find.text('Koreksi'));
      await tester.enterText(find.widgetWithText(TextField, 'Stok Minimal'), '8');
      await advance();
      await tap(find.text('Simpan'));
      expect(find.widgetWithText(CheckboxListTile, 'Stok Minimal: 8'), findsOneWidget);
      expect(tester.widgetList<CheckboxListTile>(checks).every((c) => c.value == false), isTrue);
      expect(tester.widget<FilledButton>(verify).onPressed, isNull);
      expect(await perubahan(), semula);
      for (var i = 0; i < checks.evaluate().length; i++) {
        await tap(checks.at(i));
      }
      await tap(find.descendant(of: dialog, matching: find.byType(DropdownButtonFormField<String>)));
      await tap(find.text('APJ Uji').last);
      await tester.enterText(find.widgetWithText(TextField, 'PIN apoteker'), '123456');
      await advance();
      await tap(verify);
      final drug = (await db.db.query('obat')).single;
      expect(drug['status_dijual'], status == 'Dijual' ? 1 : 0);
      expect(drug['stok_minimal'], 8);
      final log = (await db.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'")).single;
      final checked = jsonDecode(log['detail_json'] as String)['konfirmasi'];
      expect(checked['Status Penjualan'], status);
      expect(checked['Stok Minimal'], '8');
      expect(await db.db.query('mutasi_stok'), isEmpty);
    });
  }
}
