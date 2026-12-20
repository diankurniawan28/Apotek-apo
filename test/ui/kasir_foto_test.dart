import 'dart:async';
import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/kasir_foto.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/kasir_screen.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'galeri_sintetis.dart';

void main() {
  for (final harga in [false, true]) {
    testWidgets(harga ? 'Foto Kasir: reproduksi harga lama sampai struk' :
        'Foto Kasir: K2-Bone tanpa barcode, konflik, izin dan batas penjualan', (tester) async {
    final original = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = GaleriSintetis();
    addTearDown(() => FileSelectorPlatform.instance = original);
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final now = DateTime(2026, 12, 16, 10);
    final obat = ObatRepository(db, clock: () => now);
    final stok = StokRepository(db, clock: () => now);
    final pengguna = PenggunaRepository(db, clock: () => now);
    final shift = ShiftRepository(db, clock: () => now);
    final pengaturan = PengaturanRepository(db, clock: () => now);
    final kasir = await pengguna.buatPengguna(
      nama: 'Kasir Uji', peran: PeranPengguna.kasir,
      pin: '123456', pinIterationsOverride: PinHasher.minIterations,
    );
    await shift.bukaShift(penggunaId: kasir.id, modalAwal: 0);
    for (final id in ['A', 'B', 'ED', 'RX', 'STOP']) {
      final unit = SatuanObat(id: 'u$id', obatId: id, namaSatuan: 'Tablet',
          faktorKeDasar: 1, isSatuanDasar: true, isSatuanJualDefault: true,
          hargaJual: 5250);
      await obat.saveObat(obat: Obat(
        id: id, kodeSku: 'UJI-$id', namaObat: ['A', 'B'].contains(id) ? 'K2 Bone' : id,
        kekuatan: id == 'B' ? '20 mg' : '10 mg', bentukSediaan: 'Tablet',
        nieBpom: 'UJI$id', statusDijual: id != 'STOP',
        golonganObat: id == 'RX' ? GolonganObat.keras : GolonganObat.bebas,
        jenisSp: JenisSp.reguler, wajibResep: id == 'RX', lemariKhususNpp: false,
        satuanDasar: 'Tablet', hargaJualDasar: 5250,
        createdAt: now.toIso8601String(), updatedAt: now.toIso8601String(),
      ), satuanList: [unit]);
      await stok.catatStokMasuk(obatId: id, jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-$id', tanggalEdInput: id == 'ED' ? '10/2026' : '10/2028',
          satuan: unit, qtyInput: 1, hargaBeliSatuanInput: 2000);
    }
    final printer = FakeThermalPrinterService();
    if (harga) {
      await pengaturan.savePengaturan((await pengaturan.getPengaturan()).copyWith(
        printerMacAddress: printer.pairedDevices.single.address,
      ));
      await stok.catatStokMasuk(obatId: 'A', jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'AWAL', tanggalEdInput: '10/2027',
          satuan: (await obat.getObatWithSatuan('A'))!.satuanList.single,
          qtyInput: 2, hargaBeliSatuanInput: 2000);
    }
    final items = (await obat.listObatSummaries()).items;
    const nama = {'namaObat': 'K2-Bone'};
    const cocok = {...nama, 'nieBpom': 'UJIA', 'kekuatan': '10mg',
        'bentukSediaan': 'Tablet', 'kemasan': 'Tablet'};
    expect(cocokkanFoto(cocok, items).single.satuan.barcode, isNull);
    expect(cocokkanFoto(nama, items), hasLength(2));
    expect(cocokkanFoto({'nieBpom': 'UJIA'}, items).single.produk.obat.id, 'A');
    for (final field in cocok.keys) {
      expect(cocokkanFoto({...cocok, field: 'konflik'}, items), isEmpty, reason: field);
    }
    expect(cocokkanFoto({'kemasan': 'Tablet'}, items), isEmpty);
    expect(cocokkanFoto({'namaObat': 'STOP'}, items), isEmpty);

    Future<List<Object>> snapshot() async => [
      for (final table in ['obat', 'satuan_obat', 'batch_obat', 'mutasi_stok'])
        await db.db.query(table, orderBy: 'id'),
    ];
    final before = await snapshot();
    await tester.pumpWidget(MaterialApp(home: KasirScreen(
      obatRepository: obat, stokRepository: stok, penggunaRepository: pengguna,
      shiftRepository: shift, pengaturanRepository: pengaturan,
      transaksiRepository: TransaksiRepository(db, clock: () => now, pengaturanRepository: pengaturan),
      thermalPrinterService: printer, clock: () => now,
    )));
    await tester.pumpAndSettle();
    final add = find.widgetWithText(FilledButton, 'Tambah');
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    http.Response response(Map<String, Object> fields) => http.Response(jsonEncode({
      'candidates': [{'finishReason': 'STOP', 'content': {'parts': [{'text': jsonEncode(fields)}]}}],
    }), 200);

    Future<void> foto(Map<String, Object> fields, {String? error, Completer<http.Response>? delayed}) async {
      FlutterSecureStorage.setMockInitialValues(error == 'key' ? {} : {'gemini.free.v1': 'uji'});
      var calls = 0;
      await http.runWithClient(() async {
        await tester.tap(find.text('Foto'));
        await tester.pumpAndSettle();
      }, () => MockClient((request) async {
        calls++;
        if (error == 'offline') throw http.ClientException('offline');
        if (error == 'quota') return http.Response('', 429);
        if (delayed != null) return delayed.future;
        return response(fields);
      }));
      await tester.tap(find.text('Pilih gambar'));
      final check = find.byType(CheckboxListTile);
      for (var i = 0; i < 100 && check.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final send = find.widgetWithText(FilledButton, 'Kirim ke Gemini');
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tap(check);
      expect(calls, 0);
      await tester.tap(send);
      if (delayed == null) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump();
      }
      expect(calls, error == 'key' ? 0 : 1);
    }

    await foto({...cocok, 'hargaJual': 1, 'stok': 999});
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    expect(find.textContaining('Rp 5.250'), findsOneWidget);
    await tap(find.byKey(const ValueKey('kemasan-uA')));
    await tester.tap(add);
    await tester.tap(add, warnIfMissed: false);
    await tester.pumpAndSettle();
    final one = find.text('Subtotal · 1 item');
    expect(one, findsOneWidget);

    if (harga) {
      final a = items.singleWhere((item) => item.obat.id == 'A');
      await obat.saveObat(obat: a.obat.copyWith(hargaJualDasar: 6000),
          satuanList: [a.satuanList.single.copyWith(hargaJual: 6000)]);
      await foto(cocok);
      expect(find.textContaining('Rp 6.000'), findsOneWidget);
      await tap(find.byKey(const ValueKey('kemasan-uA')));
      await tap(add);
      expect(find.text('Subtotal · 2 item'), findsOneWidget);
      expect(find.text('Rp 10.500'), findsWidgets);
      await tap(find.byKey(const ValueKey('kasir_bayar')));
      expect(find.text('Rp 10.500'), findsWidgets);
      await tester.enterText(find.widgetWithText(TextField, 'Nominal Diterima *'), '15000');
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('bayar_simpan')));
      expect(find.text('Transaksi Selesai'), findsOneWidget);
      await tap(find.text('Cetak Struk Bluetooth'));
      expect((await db.db.query('transaksi')).single['total_bayar'], 12000);
      expect((await db.db.query('transaksi_item')).single['harga_satuan'], 6000);
      expect(latin1.decode(printer.printedJobs.single.bytes), contains('12.000'));
      return;
    }
    await foto(nama);
    expect(find.byType(ListTile), findsNWidgets(2));
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    await tap(find.text('Batal'));
    expect(one, findsOneWidget);
    for (final id in ['RX', 'ED', 'A']) {
      await foto({'nieBpom': 'UJI$id', 'wajibResep': false, 'stok': 999});
      await tap(find.byKey(ValueKey('kemasan-u$id')));
      await tap(add);
      expect(find.textContaining(id == 'RX' ? 'tidak berwenang' : 'tidak cukup'), findsOneWidget);
      expect(one, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
    await foto({'namaObat': 'Tidak Ada'});
    expect(find.textContaining('Kemasan tidak cocok'), findsOneWidget);
    for (final (error, pesan) in [
      ('key', 'Isi kunci'),
      ('offline', 'Koneksi gagal'),
      ('quota', 'Kuota gratis habis'),
      ('kosong', 'Foto tidak terbaca'),
    ]) {
      await foto({}, error: error);
      expect(find.textContaining(pesan), findsOneWidget);
      await tap(find.text('Kembali ke input manual'));
      expect(one, findsOneWidget);
    }
    final delayed = Completer<http.Response>();
    await foto(cocok, delayed: delayed);
    await tester.tap(find.text('Kembali ke input manual'));
    delayed.complete(response(cocok));
    await tester.pumpAndSettle();
    expect(one, findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Cari obat'), 'UJI-B');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('+ Tambah'), findsOneWidget);
    expect(await snapshot(), before);

    await foto({'nieBpom': 'UJIB'});
    await tap(find.byKey(const ValueKey('kemasan-uB')));
    final b = items.singleWhere((item) => item.obat.id == 'B');
    await obat.saveObat(
      obat: b.obat.copyWith(statusDijual: false),
      satuanList: b.satuanList,
    );
    await tap(add);
    expect(find.textContaining('Katalog berubah'), findsOneWidget);
    expect(one, findsOneWidget);
  }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
