import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/data/seed/dummy_data_seeder.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/alert_evaluator.dart';
import 'package:apotek_app/ui/screens/beranda_screen.dart';
import 'package:apotek_app/ui/screens/obat_detail_screen.dart';
import 'package:apotek_app/ui/screens/obat_form_screen.dart';
import 'package:apotek_app/ui/screens/stok_keluar_fefo_screen.dart';
import 'package:apotek_app/ui/screens/stok_masuk_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  final today = DateTime(2026, 12, 6, 9, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> seedObat({
    String id = 'bug-obat-1',
    String sku = 'OBT-0001',
    bool statusDijual = true,
    StatusReturPbf statusRetur = StatusReturPbf.bebas,
    int? batasReturHari,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: 'Obat Regresi $sku',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: 1000,
      hargaBeliReferensi: 600,
      statusReturPbf: statusRetur,
      batasReturEdHari: batasReturHari,
      kategoriTerapi: 'Analgesik Uji',
      indikasi: 'Demam uji regresi',
      catatan: 'Catatan khusus uji',
      statusDijual: statusDijual,
      createdAt: today.toIso8601String(),
      updatedAt: today.toIso8601String(),
    );
    final satuanList = <SatuanObat>[
      SatuanObat(
        id: '$id-s1',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
        isSatuanJualDefault: true,
      ),
      SatuanObat(
        id: '$id-s10',
        obatId: id,
        namaSatuan: 'Strip',
        faktorKeDasar: 10,
        hargaJual: 9500,
        isSatuanBeliDefault: true,
      ),
    ];
    await obatRepo.saveObat(obat: obat, satuanList: satuanList);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Regresi 7 Perbaikan Bug v0.1.0', () {
    testWidgets('Bug 1: status_dijual=0 ditolak di catatKeluarFefo, nonaktif di StokKeluarFefoScreen, dan tampil badge Tidak Dijual', (tester) async {
      final detail = await seedObat(id: 'b1', sku: 'OBT-0001', statusDijual: false);
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-NS-1',
        tanggalEdInput: '12/2027',
        satuan: detail.satuanList.first,
        qtyInput: 10,
        hargaBeliSatuanInput: 600,
      );

      await expectLater(
        stokRepo.catatKeluarFefo(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.penjualanDispensing,
          satuan: detail.satuanList.first,
          qtyInput: 1,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BerandaScreen(obatRepository: obatRepo, stokRepository: stokRepo, clock: () => today),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tidak Dijual'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: StokKeluarFefoScreen(
            obatWithSatuan: detail,
            stokRepository: stokRepo,
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('status Tidak Dijual'), findsOneWidget);
      expect(find.text('Pemakaian Racikan'), findsOneWidget);
    });

    testWidgets('Bug 2: ganti satuan di StokMasukScreen otomatis update Harga Beli', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final detail = await seedObat(id: 'b2', sku: 'OBT-0002');
      await tester.pumpWidget(
        MaterialApp(
          home: StokMasukScreen(
            obatWithSatuan: detail,
            stokRepository: stokRepo,
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default beli adalah Strip (faktor 10 * 600 = 6000).
      final harga6000 = find.text('6000');
      await tester.scrollUntilVisible(
        harga6000,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(harga6000, findsOneWidget);

      final stripDropdown = find.textContaining('Strip (10 Tablet)');
      await tester.scrollUntilVisible(
        stripDropdown,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(stripDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tablet (1 Tablet)').last);
      await tester.pumpAndSettle();

      final harga600 = find.text('600');
      await tester.scrollUntilVisible(
        harga600,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(harga600, findsOneWidget);
    });

    test('Bug 3: returPbf/recall dari karantina & returPelangganKarantina tidak blokir restock', () async {
      final detail = await seedObat(id: 'b3', sku: 'OBT-0003');
      final tablet = detail.satuanList.first;
      final batch = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-KAR-RET',
        tanggalEdInput: '12/2027',
        satuan: tablet,
        qtyInput: 5,
        hargaBeliSatuanInput: 600,
      );

      // Jual habis 5 unit aktif lewat Kasir (TransaksiRepository), lalu retur pelanggan via nota.
      final pengaturanRepo = PengaturanRepository(appDb, clock: () => today);
      final trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => today,
      );
      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: detail.obat,
            satuan: tablet,
            qtyInput: 5,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 5000,
      );

      // Retur pelanggan ke karantina saat saldo aktif 0 TIDAK boleh mengubah status_batch ke karantina.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx.items.single.item.id,
            batchId: batch.batch.id,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur pasien',
      );
      final afterReturCust =
          (await stokRepo.listBatchSummaries(detail.obat.id)).single;
      expect(afterReturCust.batch.statusBatch, StatusBatch.aktif);
      expect(afterReturCust.saldoKarantina, 2);

      // Restock batch+ED sama wajib diterima.
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-KAR-RET',
        tanggalEdInput: '12/2027',
        satuan: tablet,
        qtyInput: 4,
        hargaBeliSatuanInput: 600,
      );

      // Retur PBF dari stok karantina memotong saldoKarantina.
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.returPbf,
        satuan: tablet,
        qtyInput: 2,
        dariKarantina: true,
        noDokumenRef: 'RET-KAR-01',
      );
      final finalBatch =
          (await stokRepo.listBatchSummaries(detail.obat.id)).single;
      expect(finalBatch.saldoAktif, 4);
      expect(finalBatch.saldoKarantina, 0);
    });

    test('Bug 4: isBatchPraReturPbf independen untuk batasReturEdHari <= 90 tanpa menghilangkan Waspada/Kritis', () async {
      expect(
        isBatchPraReturPbf(
          sisaHari: 60,
          statusReturPbf: StatusReturPbf.batasHari,
          batasReturEdHari: 90,
        ),
        isTrue,
      );

      final detail = await seedObat(
        id: 'b4',
        sku: 'OBT-0004',
        statusRetur: StatusReturPbf.batasHari,
        batasReturHari: 60,
      );
      // 25 hari menuju ED -> Kritis <= 30 hr DAN Pra-Retur PBF (<= 60 hr).
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-PRARET',
        tanggalEdInput: '2026-12-31',
        satuan: detail.satuanList.first,
        qtyInput: 10,
        hargaBeliSatuanInput: 600,
      );

      final summary =
          await obatRepo.getObatSummary(detail.obat.id, hariIni: today);
      expect(summary!.hasEdKritisAtauLewat, isTrue);
      expect(summary.hasPraReturPbf, isTrue);

      final praReturFiltered = await obatRepo.listObatSummaries(
        hariIni: today,
        alertFilter: AlertFilter.praReturPbf,
      );
      expect(praReturFiltered.items.length, 1);
    });

    testWidgets('Bug 5: ObatFormScreen Stok Minimal kosong menjadi 0 dan menampilkan feedback validasi', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ObatFormScreen(
            obatRepository: obatRepo,
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Simpan saat Nama Obat kosong -> tampilkan pesan error + SnackBar.
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(find.text('Nama obat wajib diisi.'), findsWidgets);
      expect(find.text('Periksa isian form yang belum valid.'), findsOneWidget);

      // Isi Nama Obat dan kosongkan Stok Minimal -> simpan sebagai 0.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nama Obat *'),
        'Ibuprofen 400 mg',
      );
      final stokMinimalField = find.widgetWithText(TextFormField, 'Stok Minimal');
      await tester.scrollUntilVisible(
        stokMinimalField,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(stokMinimalField, '');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      final list = await obatRepo.listObatSummaries(hariIni: today);
      expect(list.items.length, 1);
      expect(list.items.first.obat.stokMinimal, 0);
    });

    testWidgets('Bug 6 & Bug 7: Prefix DUM, SKU normal, 4 field Detail Obat, & sembunyikan Retur Pelanggan pada batch Dimusnahkan', (tester) async {
      final seeder = DummyDataSeeder(
        obatRepository: obatRepo,
        stokRepository: stokRepo,
        clock: () => today,
      );
      await seeder.seedSampleCatalog();

      final all = await obatRepo.listObatSummaries(hariIni: today);
      expect(all.items.every((i) => i.obat.kodeSku.startsWith('DUM-')), isTrue);
      // Dummy tidak memicu loncatan ke OBT-A-9007.
      expect(await obatRepo.generateNextSku(), 'OBT-A-0001');

      // Uji batch dimusnahkan menyembunyikan tombol Retur Pelanggan & 4 field Ringkasan tampil.
      final d = await seedObat(id: 'b6', sku: 'OBT-0001');
      final batch = await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-DMN',
        tanggalEdInput: '12/2026',
        satuan: d.satuanList.first,
        qtyInput: 2,
        hargaBeliSatuanInput: 600,
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: d.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: d.satuanList.first,
        qtyInput: 2,
        catatan: 'ED',
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: d.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: d.satuanList.first,
        qtyInput: 2,
        noDokumenRef: 'BAP-001',
        catatan: 'Musnah',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ObatDetailScreen(
            obatId: d.obat.id,
            obatRepository: obatRepo,
            stokRepository: stokRepo,
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 4 field tambahan pada Ringkasan tampil.
      final catatanField = find.text('Catatan khusus uji');
      await tester.scrollUntilVisible(
        catatanField,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Status Penjualan'), findsOneWidget);
      expect(find.text('Analgesik Uji'), findsOneWidget);
      expect(find.text('Demam uji regresi'), findsOneWidget);
      expect(catatanField, findsOneWidget);

      await tester.tap(find.text('Batch & ED'));
      await tester.pumpAndSettle();
      expect(find.text('Retur Pelanggan'), findsNothing);
    });
  });
}
