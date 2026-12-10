import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/kepatuhan_evaluator.dart';
import 'package:apotek_app/domain/utils/obat_rules.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/kasir_checkout_screen.dart';
import 'package:apotek_app/ui/screens/kasir_screen.dart';
import 'package:apotek_app/ui/screens/obat_form_screen.dart';
import 'package:apotek_app/ui/screens/pengaturan_screen.dart';
import 'package:apotek_app/ui/screens/riwayat_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  final today = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => today);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => today,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Regresi 4 Temuan Audit v0.2.0', () {
    testWidgets('Perbaikan 1a: validateObatDanSatuan & ObatFormScreen menolak is_owa=true tanpa batas_maks_owa > 0', (tester) async {
      const owaNoLimit = Obat(
        id: 'owa-nolimit',
        kodeSku: 'OBT-0001',
        namaObat: 'Asam Mefenamat Tanpa Batas',
        golonganObat: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        isOwa: true,
        batasMaksOwa: null,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1000,
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      const sat = SatuanObat(
        id: 's-owa-nl',
        obatId: 'owa-nolimit',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
      );

      expect(
        () => validateObatDanSatuan(
          obat: owaNoLimit,
          satuanList: const <SatuanObat>[sat],
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => validateObatDanSatuan(
          obat: owaNoLimit.copyWith(batasMaksOwa: 0),
          satuanList: const <SatuanObat>[sat],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ObatFormScreen(obatRepository: obatRepo, clock: () => today),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nama Obat *'),
        'Asam Mefenamat Uji Form',
      );
      final golDropdown = find.text('Obat Bebas');
      await tester.scrollUntilVisible(
        golDropdown,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(golDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Obat Keras').last);
      await tester.pumpAndSettle();

      final yaOwa = find.text('Ya (OWA)');
      await tester.scrollUntilVisible(
        yaOwa,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(yaOwa);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      expect(find.text('Periksa isian form yang belum valid.'), findsOneWidget);
      final owaErr = find.text('Batas maksimal OWA wajib diisi (> 0)');
      await tester.scrollUntilVisible(
        owaErr,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(owaErr, findsOneWidget);
      expect((await obatRepo.listObatSummaries(hariIni: today)).items, isEmpty);
    });

    testWidgets('Perbaikan 1b: Legacy OWA tanpa batas dieskalasi ke kerasResep penuh + tampil banner peringatan di Kasir & Checkout', (tester) async {
      // Sisipkan data legacy (is_owa=1, batas_maks_owa=NULL) langsung ke SQLite.
      await appDb.db.rawInsert('''
        INSERT INTO obat (
          id, kode_sku, nama_obat, golongan_obat, jenis_sp, wajib_resep,
          is_owa, batas_maks_owa, is_lasa, lemari_khusus_npp, kondisi_suhu,
          satuan_dasar, harga_jual_dasar, harga_beli_referensi, stok_minimal,
          status_retur_pbf, status_dijual, is_aktif, created_at, updated_at
        ) VALUES (
          'o-leg-owa', 'OBT-0077', 'Salbutamol Legacy OWA', 'keras', 'reguler', 0,
          1, NULL, 0, 0, 'suhu_ruang', 'Tablet', 1500, 900, 0,
          'bebas', 1, 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z'
        )
      ''');
      await appDb.db.rawInsert('''
        INSERT INTO satuan_obat (
          id, obat_id, nama_satuan, faktor_ke_dasar, is_satuan_dasar, harga_jual,
          is_satuan_jual_default, is_satuan_beli_default
        ) VALUES (
          's-leg-owa', 'o-leg-owa', 'Tablet', 1, 1, 1500, 1, 1
        )
      ''');
      final detail = (await obatRepo.getObatWithSatuan('o-leg-owa'))!;
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-LEG-OWA',
        tanggalEdInput: '12/2028',
        satuan: detail.satuanList.first,
        qtyInput: 10,
        hargaBeliSatuanInput: 900,
      );

      final cartItems = <CartItemRequest>[
        CartItemRequest(
          obat: detail.obat,
          satuan: detail.satuanList.first,
          qtyInput: 1,
        ),
      ];
      final eval = evaluasiKepatuhanKeranjang(cartItems);
      expect(eval.kategori, KategoriKepatuhan.kerasResep);
      expect(eval.owaTanpaBatas.length, 1);
      expect(eval.requiresFullOwaResep, isTrue);

      // Penjualan tanpa resep lengkap atau tanpa itemJumlahSesuaiResep ditolak.
      await expectLater(
        trxRepo.simpanPenjualan(
          items: cartItems,
          infoFarmasi: const InfoFarmasiInput(
            namaPasien: 'Budi',
            konfirmasiEdukasiOwa: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 2000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        trxRepo.simpanPenjualan(
          items: cartItems,
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'R/01',
            tanggalResep: '2026-12-06',
            namaDokter: 'dr. Sari',
            namaPasien: 'Budi',
            verifikasiResepAsli: true,
            itemJumlahSesuaiResep: false,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 2000,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final ok = await trxRepo.simpanPenjualan(
        items: cartItems,
        infoFarmasi: const InfoFarmasiInput(
          noResep: 'R/01',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sari',
          sipDokter: 'SIP-SARI-01',
          namaPasien: 'Budi',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 2000,
      );
      expect(ok.infoFarmasi.kategoriKepatuhan, KategoriKepatuhan.kerasResep);
      expect(ok.infoFarmasi.itemJumlahSesuaiResep, isTrue);

      // Verifikasi banner peringatan tampil di Kasir & KasirCheckoutScreen.
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: KasirCheckoutScreen(
            items: cartItems,
            evaluasi: eval,
            pengaturan: PengaturanApotek.defaultConfig(
              updatedAt: today.toIso8601String(),
            ),
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Batas maksimal OWA belum diisi di Master Obat'),
        findsWidgets,
      );
      final noResepField = find.text('Nomor / Kode Arsip Resep *');
      await tester.scrollUntilVisible(
        noResepField,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(noResepField, findsOneWidget);
      final skriningCheckbox = find.textContaining('kesesuaian obat');
      await tester.scrollUntilVisible(
        skriningCheckbox,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(skriningCheckbox, findsOneWidget);

      // KasirScreen juga menampilkan status/banner bila item legacy ditambahkan ke keranjang.
      await tester.pumpWidget(
        MaterialApp(
          home: KasirScreen(
            obatRepository: obatRepo,
            stokRepository: stokRepo,
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            barcodeScanner: (_, {String title = ''}) async => null,
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('+ Tambah').first);
      await tester.pumpAndSettle();
      expect(find.text('OWA Tanpa Batas: Wajib Resep'), findsOneWidget);
      expect(
        find.textContaining('penyerahan tanpa resep dinonaktifkan'),
        findsOneWidget,
      );
    });

    testWidgets('Perbaikan 2: getRingkasanHarian lintas hari, metode_refund Tunai vs Non-Tunai, omzet negatif tidak di-clamp, & UI Riwayat', (tester) async {
      const obat = Obat(
        id: 'o-r2',
        kodeSku: 'OBT-0080',
        namaObat: 'Vitamin C Uji',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1000,
        createdAt: '2026-12-05T00:00:00Z',
        updatedAt: '2026-12-05T00:00:00Z',
      );
      const sat = SatuanObat(
        id: 's-r2',
        obatId: 'o-r2',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
      );
      await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
      await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-R2',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 100,
        hargaBeliSatuanInput: 500,
      );

      final tgl5 = DateTime(2026, 12, 5, 11, 0);
      final tgl6 = DateTime(2026, 12, 6, 11, 0);
      final tgl7 = DateTime(2026, 12, 7, 11, 0);

      // Jual Rp 10.000 pada tgl 5 (Tunai).
      final trx5 = await trxRepo.simpanPenjualan(
        items: const <CartItemRequest>[
          CartItemRequest(obat: obat, satuan: sat, qtyInput: 10),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
        waktuTransaksiOverride: tgl5,
      );

      // Jual Rp 25.000 pada tgl 6 (QRIS / Non-Tunai).
      final trx6 = await trxRepo.simpanPenjualan(
        items: const <CartItemRequest>[
          CartItemRequest(obat: obat, satuan: sat, qtyInput: 25),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.qris,
        waktuTransaksiOverride: tgl6,
      );

      // Retur Rp 4.000 dari nota tgl 5 diproses pada tgl 6 dengan refund Tunai.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx5.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx5.items.single.item.id,
            batchId: trx5.items.single.batches.single.batchId,
            qtyDasar: 4,
          ),
        ],
        alasanRetur: 'Retur lintas hari tgl 6',
        metodeRefund: MetodeBayar.tunai,
        waktuReturOverride: tgl6,
      );

      // Ringkasan tgl 5 tetap utuh Rp 10.000.
      final ring5 = await trxRepo.getRingkasanHarian(tanggal: tgl5);
      expect(ring5.totalOmzetKotor, 10000);
      expect(ring5.totalReturHariIni, 0);
      expect(ring5.totalOmzetBersih, 10000);
      expect(ring5.jumlahRetur, 0);
      expect(ring5.jumlahReturLintasHari, 0);
      expect(ring5.totalTunai, 10000);

      // Ringkasan tgl 6 memotong retur Rp 4.000 pada hari tgl 6 & tunai menjadi -4.000 (tidak clamp ke 0).
      final ring6 = await trxRepo.getRingkasanHarian(tanggal: tgl6);
      expect(ring6.totalOmzetKotor, 25000);
      expect(ring6.totalReturHariIni, 4000);
      expect(ring6.totalOmzetBersih, 21000);
      expect(ring6.jumlahRetur, 1);
      expect(ring6.jumlahReturLintasHari, 1);
      expect(ring6.totalRefundTunai, 4000);
      expect(ring6.totalTunai, -4000);
      expect(ring6.totalRefundNonTunai, 0);
      expect(ring6.totalNonTunai, 25000);

      // Hari tgl 7 dengan 0 penjualan dan retur Rp 5.000 (refund Transfer / Non-Tunai) -> omzet bersih -5.000.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx6.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx6.items.single.item.id,
            batchId: trx6.items.single.batches.single.batchId,
            qtyDasar: 5,
          ),
        ],
        alasanRetur: 'Retur hari tanpa jual',
        metodeRefund: MetodeBayar.transfer,
        waktuReturOverride: tgl7,
      );
      final ring7 = await trxRepo.getRingkasanHarian(tanggal: tgl7);
      expect(ring7.totalOmzetKotor, 0);
      expect(ring7.totalReturHariIni, 5000);
      expect(ring7.totalOmzetBersih, -5000);
      expect(ring7.totalNonTunai, -5000);
      expect(ring7.jumlahReturLintasHari, 1);

      // Tampilan RiwayatScreen menampilkan Omzet Kotor, Retur Hari Ini (lintas hari), & Omzet Bersih.
      await tester.pumpWidget(
        MaterialApp(
          home: RiwayatScreen(
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => tgl6,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Omzet Kotor'), findsOneWidget);
      expect(find.textContaining('Retur/Refund Hari Ini'), findsOneWidget);
      expect(find.textContaining('1 lintas hari'), findsOneWidget);
      expect(find.textContaining('Rp 21.000'), findsOneWidget);
    });

    testWidgets('Perbaikan 3 (diperbarui Fase 5): saklar Mode PKP berfungsi, info pajak mengikuti mode', (tester) async {
      final saved = await pengaturanRepo.savePengaturan(
        PengaturanApotek.defaultConfig(updatedAt: today.toIso8601String())
            .copyWith(modePkp: true),
      );
      expect(saved.modePkp, isTrue,
          reason: 'Fase 5: mode_pkp disimpan apa adanya (owner: apotek PKP)');

      await tester.pumpWidget(
        MaterialApp(
          home: PengaturanScreen(
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => today,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final saklar = find.byKey(const Key('pengaturan_mode_pkp_switch'));
      await tester.scrollUntilVisible(
        saklar,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(saklar, findsOneWidget);
      final pkpInfo = find.textContaining('Status Pajak: PKP');
      expect(pkpInfo, findsOneWidget);

      // Matikan saklar, simpan: banner kembali ke Non-PKP dan tersimpan.
      await tester.tap(saklar);
      await tester.pumpAndSettle();
      expect(find.textContaining('Status Pajak: Non-PKP UMKM'), findsOneWidget);
      await tester.tap(find.text('Simpan Pengaturan'));
      await tester.pumpAndSettle();
      final reloaded = await pengaturanRepo.getPengaturan();
      expect(reloaded.modePkp, isFalse);
    });

    test('Perbaikan 4: MainActivity.kt memuat timeout Bluetooth 10.000 ms (PRINT_TIMEOUT) & single-reply AtomicBoolean', () {
      final kotlinFile = File(
        'android/app/src/main/kotlin/id/apotekpribadi/app/MainActivity.kt',
      );
      expect(kotlinFile.existsSync(), isTrue);
      final source = kotlinFile.readAsStringSync();
      expect(source, contains('CONNECT_TIMEOUT_MS = 10_000L'));
      expect(source, contains('"PRINT_TIMEOUT"'));
      expect(source, contains('AtomicBoolean'));
      expect(source, contains('timeoutExecutor.schedule'));
      expect(source, contains('activeSocket.close()'));
    });
  });
}
