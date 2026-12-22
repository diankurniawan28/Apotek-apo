import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late PengaturanRepository pengaturanRepo;
  final fixedToday = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => fixedToday);
    supplierRepo = SupplierRepository(appDb, clock: () => fixedToday);
    pembelianRepo = PembelianRepository(appDb, clock: () => fixedToday);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => fixedToday);
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> seedObat({
    required String id,
    required String sku,
    String? nie,
    required String nama,
    required GolonganObat golongan,
    required JenisSp jenisSp,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      nieBpom: nie,
      namaObat: nama,
      bentukSediaan: 'Tablet',
      kekuatan: '500 mg',
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: golongan.defaultWajibResep,
      lemariKhususNpp: golongan.isNpp,
      satuanDasar: 'Tablet',
      hargaJualDasar: 2000,
      hargaBeliReferensi: 1000,
      createdAt: fixedToday.toIso8601String(),
      updatedAt: fixedToday.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-tab',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: 2000,
      isSatuanJualDefault: true,
      isSatuanBeliDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  testWidgets('Foto faktur via layar menolak ED lewat, menahan stok sampai fisik dan ED dekat dikonfirmasi', (tester) async {
    tester.view.physicalSize = const Size(1100, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const nie = 'ABC1234567890A1';
    await supplierRepo.saveSupplier(const Supplier(id: 'sup', kodeSupplier: 'SUP-01',
      namaSupplier: 'PBF Sintetis', jenisPemasok: JenisPemasok.pbfResmi,
      noIzinPbf: 'PBF-UJI', createdAt: '2026-12-06T00:00:00Z', updatedAt: '2026-12-06T00:00:00Z'));
    await seedObat(id: 'uji', sku: 'OBT-0067', nama: 'Produk Uji', nie: nie,
      golongan: GolonganObat.bebas, jenisSp: JenisSp.reguler);
    final apj = await obatRepo.reviewers.buatPengguna(nama: 'APJ Uji', peran: PeranPengguna.apj,
      nomorSipa: 'SIPA-UJI', pin: '123456', pinIterationsOverride: PinHasher.minIterations);
    final draft = AiDraft.parse(AiDraftKind.faktur, {
      'supplierNama': 'PBF Sintetis', 'nomorFaktur': 'FV-1', 'tanggalFaktur': '2026-12-06',
      'jumlahBaris': '2', 'totalFaktur': '3999',
      'items': [for (final batch in ['A1', 'B2']) {
        'nieBpom': nie, 'kekuatan': '500 mg', 'bentukSediaan': 'Tablet', 'kemasan': 'Tablet',
        'nomorBatch': batch, 'qtyBeli': '2', 'qtyBonus': '1', 'hargaSatuan': '1000',
      }],
    }, captureId: 'sesi-A');
    await tester.pumpWidget(MaterialApp(home: PembelianFormScreen(
      pembelianRepository: pembelianRepo, supplierRepository: supplierRepo,
      obatRepository: obatRepo, pengaturanRepository: pengaturanRepo,
      clock: () => fixedToday, readInvoice: () async => draft)));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tap(find.text('Isi dari foto faktur'));
    expect(find.text('Draf AI, belum diverifikasi'), findsOneWidget);
    await tap(find.text('Simpan Draft'));
    expect(find.textContaining('Jumlah baris atau total berbeda'), findsOneWidget);
    expect(await appDb.db.query('pembelian'), isEmpty);
    await tester.enterText(find.widgetWithText(TextField, 'Total tercetak (Rp)'), '4000');
    for (final n in [1, 2]) {
      await tap(find.textContaining('Pilih ED $n ·'));
      // Hari ini 6 Desember. Ketukan pada tanggal 5 tidak boleh
      // mengganti tanggal awal 7 Desember yang masih berlaku.
      final picker = find.byType(DatePickerDialog);
      expect(tester.widget<DatePickerDialog>(picker).firstDate, DateTime(2026, 12, 7));
      await tester.tap(find.descendant(of: picker, matching: find.text('5')));
      await tester.pumpAndSettle();
      await tap(find.text('OK'));
      expect(find.textContaining('Pilih ED $n · Produk Uji · 2026-12-07'), findsOneWidget);
    }
    var periksaSemua = true;
    Future<void> confirm(String action, String pin) async {
      await tap(find.text(action));
      expect(find.text('Batch 1: A1'), findsOneWidget);
      expect(find.text('Batch 2: B2'), findsOneWidget);
      final checks = find.descendant(of: find.byType(AlertDialog), matching: find.byType(CheckboxListTile));
      final count = checks.evaluate().length;
      expect(tester.widgetList<CheckboxListTile>(checks).every((tile) => tile.value == false), isTrue);
      expect(count, greaterThan(20));
      for (var i = 0; i < count - 1; i++) {
        await tap(checks.at(i));
      }
      await tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(DropdownButtonFormField<String>)));
      await tap(find.text('APJ Uji').last);
      await tester.enterText(find.widgetWithText(TextField, 'PIN apoteker'), pin);
      await tester.pumpAndSettle();
      final verify = find.widgetWithText(FilledButton, 'Verifikasi PIN');
      expect(tester.widget<FilledButton>(verify).onPressed, isNull);
      await tap(checks.last);
      if (periksaSemua) {
        periksaSemua = false;
        Future<List<Object>> perubahan() async => [
          for (final tabel in ['obat', 'satuan_obat', 'pembelian', 'pembelian_item',
              'mutasi_stok', 'batch_obat', 'jurnal', 'audit_apotek', 'sync_outbox'])
            await appDb.db.query(tabel, orderBy: 'id'),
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
      }
      await tap(verify);
    }

    // Semua tindakan faktur melalui layar. SQLite hanya dibaca sebagai bukti.
    Future<void> expectHeld(String reason) async {
      await confirm('Posting ke Stok', '123456');
      expect(find.textContaining(reason), findsOneWidget);
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
      expect(await appDb.db.query('audit_apotek', where: "aksi = 'posting_faktur_pbf'"), isEmpty);
    }

    await expectHeld('Checklist verifikasi fisik');
    final id = (await appDb.db.query('pembelian')).single['id'] as String;
    final audit = (await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'")).single;
    expect(audit['entitas_id'], id);
    await tap(find.textContaining('Fisik kemasan utuh'));
    await expectHeld('memiliki ED dekat');

    for (final batch in ['A1', 'B2']) {
      await tap(find.textContaining('Batch $batch | ED'));
      final near = find.widgetWithText(CheckboxListTile, 'ED dekat (1 hari <= 180 hari): tetap terima *');
      expect(tester.widget<CheckboxListTile>(near).value, isFalse);
      await tap(near);
      expect(tester.widget<CheckboxListTile>(near).value, isTrue);
      await tap(find.text('Perbarui'));
      if (batch == 'A1') await expectHeld('batch B2 memiliki ED dekat');
    }

    await confirm('Posting ke Stok', '654321');
    expect(find.textContaining('PIN salah untuk APJ Uji'), findsOneWidget);
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    expect((await pembelianRepo.getPembelianDetail(id))!.pembelian.statusFaktur, StatusFaktur.draft);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await confirm('Posting ke Stok', '123456');
    expect((await appDb.db.query('pembelian')).single['id'], id);
    final posted = (await pembelianRepo.getPembelianDetail(id))!;
    expect(posted.pembelian.statusFaktur, StatusFaktur.diposting);
    expect(posted.pembelian.totalFaktur, 4000);
    expect(posted.items.map((row) => row.nomorBatch), unorderedEquals(['A1', 'B2']));
    expect(posted.items.every((row) => row.konfirmasiEdDekat && row.tanggalEd == '2026-12-07'), isTrue);
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), [audit]);
    final posting = (await appDb.db.query('audit_apotek', where: "aksi = 'posting_faktur_pbf'")).single;
    expect(posting['aktor_id'], apj.id);
    expect(await appDb.db.query('mutasi_stok'), hasLength(2));
  });
}
