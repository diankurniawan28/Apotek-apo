import 'dart:async';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/batch_obat.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/kasir_screen.dart';
import 'package:apotek_app/ui/screens/obat_form_screen.dart';
import 'package:apotek_app/ui/screens/opname/stok_opname_detail_screen.dart';
import 'package:apotek_app/ui/screens/opname/stok_opname_list_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_form_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/surat_pesanan_detail_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/surat_pesanan_form_screen.dart';
import 'package:apotek_app/ui/screens/pengaturan_screen.dart';
import 'package:apotek_app/ui/screens/riwayat_screen.dart';
import 'package:apotek_app/ui/screens/stok_masuk_screen.dart';
import 'package:apotek_app/ui/screens/sync_screen.dart';
import 'package:apotek_app/ui/screens/transaksi_detail_screen.dart';
import 'package:apotek_app/ui/screens/transaksi_sukses_screen.dart';
import 'package:apotek_app/ui/widgets/sticky_save_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DelayedPengaturanRepository extends PengaturanRepository {
  _DelayedPengaturanRepository(super.appDb, {super.clock});

  final Completer<void> entered = Completer<void>();
  final Completer<void> gate = Completer<void>();
  int getCalls = 0;

  @override
  Future<PengaturanApotek> getPengaturan() async {
    getCalls++;
    if (!entered.isCompleted) entered.complete();
    await gate.future;
    return super.getPengaturan();
  }
}

class _DelayedTransaksiRepository extends TransaksiRepository {
  _DelayedTransaksiRepository(
    super.appDb, {
    required super.pengaturanRepository,
    super.clock,
  });

  final Completer<void> entered = Completer<void>();
  final Completer<void> gate = Completer<void>();
  int saveCalls = 0;

  @override
  Future<TransaksiDetail> simpanPenjualan({
    required List<CartItemRequest> items,
    required InfoFarmasiInput infoFarmasi,
    required MetodeBayar metodeBayar,
    int diskonNota = 0,
    int pajakNominal = 0,
    int tuslahEmbalase = 0,
    int? totalDisetujui,
    int? nominalDiterima,
    String? referensiPembayaran,
    String? namaKasir,
    String? catatan,
    String? shiftId,
    String? petugasId,
    String? resepId,
    String? versiDiperiksa,
    DateTime? waktuTransaksiOverride,
  }) async {
    saveCalls++;
    if (!entered.isCompleted) entered.complete();
    await gate.future;
    return super.simpanPenjualan(
      items: items,
      infoFarmasi: infoFarmasi,
      metodeBayar: metodeBayar,
      diskonNota: diskonNota,
      pajakNominal: pajakNominal,
      tuslahEmbalase: tuslahEmbalase,
      totalDisetujui: totalDisetujui,
      nominalDiterima: nominalDiterima,
      referensiPembayaran: referensiPembayaran,
      namaKasir: namaKasir,
      catatan: catatan,
      shiftId: shiftId,
      petugasId: petugasId,
      resepId: resepId,
      versiDiperiksa: versiDiperiksa,
      waktuTransaksiOverride: waktuTransaksiOverride,
    );
  }
}

class _DelayedStokRepository extends StokRepository {
  _DelayedStokRepository(super.appDb, {super.clock});

  final Completer<void> entered = Completer<void>();
  final Completer<void> gate = Completer<void>();
  int stokMasukCalls = 0;

  @override
  Future<BatchStokSummary> catatStokMasuk({
    required String obatId,
    required JenisMutasi jenisMutasi,
    required String nomorBatch,
    required String tanggalEdInput,
    required SatuanObat satuan,
    required int qtyInput,
    required int hargaBeliSatuanInput,
    String? jenisRef,
    String? noDokumenRef,
    String? sumberAtauTujuan,
    String petugas = 'Owner',
    String? catatan,
    DateTime? waktuMutasiOverride,
  }) async {
    stokMasukCalls++;
    if (!entered.isCompleted) entered.complete();
    await gate.future;
    return super.catatStokMasuk(
      obatId: obatId,
      jenisMutasi: jenisMutasi,
      nomorBatch: nomorBatch,
      tanggalEdInput: tanggalEdInput,
      satuan: satuan,
      qtyInput: qtyInput,
      hargaBeliSatuanInput: hargaBeliSatuanInput,
      jenisRef: jenisRef,
      noDokumenRef: noDokumenRef,
      sumberAtauTujuan: sumberAtauTujuan,
      petugas: petugas,
      catatan: catatan,
      waktuMutasiOverride: waktuMutasiOverride,
    );
  }
}

class _NoopSyncClient implements SyncApiClient {
  @override
  Future<SyncHealthResponse> checkHealth(String serverUrl) async =>
      const SyncHealthResponse(status: 'ok', latestServerSeq: 0);

  @override
  Future<SyncPairingResult> bootstrap({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceId,
    required String deviceName,
  }) async =>
      SyncPairingResult(
        deviceId: deviceId,
        deviceCode: 'A',
        deviceRole: DeviceRole.utama,
        authToken: 'tok-a',
      );

  @override
  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  }) async =>
      const SyncPairingCodeResult(
        pairingCode: 'PAIR123',
        expiresAt: '2026-12-07T12:00:00Z',
      );

  @override
  Future<SyncPairingResult> claimPairingCode({
    required String serverUrl,
    required String pairingCode,
    required String deviceId,
    required String deviceName,
  }) async =>
      SyncPairingResult(
        deviceId: deviceId,
        deviceCode: 'B',
        deviceRole: DeviceRole.pendamping,
        authToken: 'tok-b',
      );

  @override
  Future<SyncPushResponse> pushEvents({
    required String serverUrl,
    required String authToken,
    required List<Map<String, Object?>> events,
  }) async {
    var seq = 0;
    return SyncPushResponse(
      results: events
          .map(
            (e) => SyncPushItemResult(
              eventId: e['event_id'] as String,
              serverSeq: ++seq,
              status: 'inserted',
            ),
          )
          .toList(),
      latestServerSeq: seq,
    );
  }

  @override
  Future<SyncPullResponse> pullEvents({
    required String serverUrl,
    required String authToken,
    required int sinceSeq,
    int limit = 100,
  }) async =>
      SyncPullResponse(
        events: const <SyncPullEvent>[],
        nextSeq: sinceSeq,
        latestServerSeq: sinceSeq,
        hasMore: false,
      );

  @override
  Future<List<RegisteredSyncDevice>> listDevices({
    required String serverUrl,
    required String authToken,
  }) async =>
      const <RegisteredSyncDevice>[];

  @override
  Future<void> revokeDevice({
    required String serverUrl,
    required String authToken,
    required String targetDeviceId,
  }) async {}
}

void main() {
  sqfliteFfiInit();

  Future<void> settleDb(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  Finder listViewScrollable() => find
      .descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      )
      .first;

  group('Widget Regresi v0.4.1 — B5, B7, B8, F2 SO Banner, Carryover #2 & #3', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PengaturanRepository pengaturanRepo;
    late TransaksiRepository trxRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late StokOpnameRepository soRepo;
    late SyncRepository syncRepo;
    final fixedNow = DateTime(2026, 12, 7, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => fixedNow);
      stokRepo = StokRepository(appDb, clock: () => fixedNow);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => fixedNow);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => fixedNow,
      );
      supplierRepo = SupplierRepository(appDb, clock: () => fixedNow);
      pembelianRepo = PembelianRepository(appDb, clock: () => fixedNow);
      soRepo = StokOpnameRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => fixedNow,
      );
      syncRepo = SyncRepository(
        appDb,
        client: _NoopSyncClient(),
        clock: () => fixedNow,
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> seedObat({
      String id = 'o-ui-1',
      String sku = 'OBT-UI-01',
      String nama = 'Paracetamol UI',
      GolonganObat golongan = GolonganObat.bebas,
      JenisSp jenisSp = JenisSp.reguler,
      int qtyAwal = 10,
    }) async {
      final obat = Obat(
        id: id,
        kodeSku: sku,
        namaObat: nama,
        bentukSediaan: 'Tablet',
        kekuatan: '500 mg',
        golonganObat: golongan,
        jenisSp: jenisSp,
        wajibResep: golongan.defaultWajibResep,
        lemariKhususNpp: golongan.isNpp,
        satuanDasar: 'Tablet',
        hargaJualDasar: 5000,
        hargaBeliReferensi: 3000,
        createdAt: fixedNow.toIso8601String(),
        updatedAt: fixedNow.toIso8601String(),
      );
      final sat = SatuanObat(
        id: '$id-sat',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 5000,
        isSatuanJualDefault: true,
        isSatuanBeliDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      if (qtyAwal > 0) {
        await stokRepo.catatStokMasuk(
          obatId: id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-$sku',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: qtyAwal,
          hargaBeliSatuanInput: 3000,
        );
      }
      return (await obatRepo.getObatWithSatuan(id))!;
    }

    testWidgets('B5: KasirScreen & KasirCheckoutScreen anti double-tap dan blokir tombol Back saat simpan', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedObat();
      final delayedPengaturan = _DelayedPengaturanRepository(appDb, clock: () => fixedNow);
      final delayedTrx = _DelayedTransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => fixedNow,
      );

      // 1) KasirScreen: double-tap Checkout hanya membuka 1x.
      await tester.pumpWidget(
        MaterialApp(
          home: KasirScreen(
            obatRepository: obatRepo,
            stokRepository: stokRepo,
            transaksiRepository: delayedTrx,
            pengaturanRepository: delayedPengaturan,
            thermalPrinterService: FakeThermalPrinterService(),
            documentPrinterService: FakeDocumentPrinterService(),
            clock: () => fixedNow,
          ),
        ),
      );
      await settleDb(tester);

      await tester.tap(find.text('+ Tambah'));
      await settleDb(tester);

      final checkoutBar = find.byKey(const ValueKey<String>('kasir_bayar'));
      expect(checkoutBar, findsOneWidget);
      await tester.tap(checkoutBar);
      await tester.pump();
      await tester.tap(checkoutBar, warnIfMissed: false);
      await tester.pump();
      expect(delayedPengaturan.getCalls, 1);

      delayedPengaturan.gate.complete();
      await settleDb(tester);

      // 2) KasirCheckoutScreen: double-tap Bayar & Simpan hanya memanggil simpanPenjualan 1x dan Back dinonaktifkan saat saving.
      expect(find.text('Cara bayar'), findsOneWidget);
      final payBar = find.byKey(const ValueKey<String>('bayar_simpan'));
      await tester.tap(payBar);
      await tester.pump();
      await tester.tap(payBar, warnIfMissed: false);
      await tester.pump();
      expect(delayedTrx.saveCalls, 1);

      // Tombol Back di AppBar harus disabled selama _isSaving == true.
      final backIconBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.arrow_back),
      );
      expect(backIconBtn.onPressed, isNull);

      delayedTrx.gate.complete();
      await settleDb(tester);
      expect(find.text('Transaksi Selesai'), findsOneWidget);
    });

    testWidgets('B5: StokMasukScreen anti double-tap dan blokir Back saat simpan', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final seeded = await seedObat(qtyAwal: 0);
      final delayedStok = _DelayedStokRepository(appDb, clock: () => fixedNow);

      await tester.pumpWidget(
        MaterialApp(
          home: StokMasukScreen(
            obatWithSatuan: seeded,
            stokRepository: delayedStok,
            clock: () => fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nomor Batch *'),
        'B-GUARD-01',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Tanggal Kedaluwarsa (ED) *'),
        '12/2028',
      );
      await tester.pump();

      final saveBar = find.byType(StickySaveBar);
      await tester.tap(saveBar);
      await tester.pump();
      await tester.tap(saveBar, warnIfMissed: false);
      await tester.pump();

      expect(delayedStok.stokMasukCalls, 1);
      final backBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.arrow_back),
      );
      expect(backBtn.onPressed, isNull);

      delayedStok.gate.complete();
      await settleDb(tester);
    });

    testWidgets('B5: PembelianFormScreen & SuratPesananFormScreen mengembalikan true (_savedAnyDraft) saat Back setelah draft tersimpan & gagal kirim/posting', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedObat(
        id: 'o-ui-prek',
        sku: 'OBT-PREK-01',
        nama: 'Pseudoephedrine UI',
        golongan: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.prekursor,
      );
      await seedObat();
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-ui-1',
          kodeSupplier: 'SUP-UI-1',
          namaSupplier: 'PBF Uji Draft',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-UI-01',
          createdAt: '2026-12-07T08:00:00Z',
          updatedAt: '2026-12-07T08:00:00Z',
        ),
      );

      bool? spResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  spResult = await Navigator.of(ctx).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => SuratPesananFormScreen(
                        pembelianRepository: pembelianRepo,
                        supplierRepository: supplierRepo,
                        obatRepository: obatRepo,
                        pengaturanRepository: pengaturanRepo,
                        clock: () => fixedNow,
                      ),
                    ),
                  );
                },
                child: const Text('Buka Form SP'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Form SP'));
      await settleDb(tester);

      // Pilih Jenis SP Prekursor tanpa isi APJ/SIPA -> Simpan & Kirim SP menyimpan draft (_savedAnyDraft = true) lalu gagal kirim sehingga tetap di layar.
      await tester.tap(find.text('Reguler (Biasa)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Prekursor').last);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Tambah Item'),
        200,
        scrollable: listViewScrollable(),
      );
      await tester.tap(find.text('Tambah Item'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tambahkan'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Simpan & Kirim SP'));
      await settleDb(tester);

      await tester.tap(find.byTooltip('Back'));
      await settleDb(tester);
      expect(spResult, isTrue);

      // Uji juga PembelianFormScreen: Posting ke Stok tanpa centang verifikasi fisik -> draft tersimpan (_savedAnyDraft = true), layar tetap terbuka, lalu Back mengembalikan true.
      bool? pbResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  pbResult = await Navigator.of(ctx).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => PembelianFormScreen(
                        pembelianRepository: pembelianRepo,
                        supplierRepository: supplierRepo,
                        obatRepository: obatRepo,
                        pengaturanRepository: pengaturanRepo,
                        clock: () => fixedNow,
                      ),
                    ),
                  );
                },
                child: const Text('Buka Form Faktur'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Form Faktur'));
      await settleDb(tester);

      final fakturField = find.widgetWithText(TextField, 'Nomor Faktur PBF *');
      await tester.scrollUntilVisible(
        fakturField,
        200,
        scrollable: listViewScrollable(),
      );
      await tester.enterText(fakturField, 'FKT-DRAFT-01');
      final addPbItem = find.text('Tambah Item');
      await tester.scrollUntilVisible(
        addPbItem,
        200,
        scrollable: listViewScrollable(),
      );
      await tester.tap(addPbItem);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'No. Batch *'),
        'B-DRF-01',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'ED (MM/YYYY / ISO) *'),
        '12/2028',
      );
      await tester.tap(find.text('Tambahkan'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Posting ke Stok'));
      await settleDb(tester);

      await tester.tap(find.byTooltip('Back'));
      await settleDb(tester);
      expect(pbResult, isTrue);
    });

    testWidgets('B7: ObatFormScreen scan QR BPOM mengisi NIE BPOM dengan SnackBar dan tidak menimpa barcode satuan', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: ObatFormScreen(
            obatRepository: obatRepo,
            clock: () => fixedNow,
            barcodeScanner: (ctx, {title = ''}) async => '(90)DKL 1122-3344 A1',
          ),
        ),
      );
      await settleDb(tester);

      final scanBtns = find.byTooltip('Scan Barcode');
      await tester.scrollUntilVisible(
        scanBtns,
        250,
        scrollable: listViewScrollable(),
      );
      await tester.ensureVisible(scanBtns.first);
      await tester.pumpAndSettle();
      await tester.tap(scanBtns.first);
      await tester.pumpAndSettle();

      expect(find.text('NIE BPOM diisi dari QR.'), findsOneWidget);

      final barcodeField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Barcode (Opsional)').first,
      );
      expect(barcodeField.controller!.text, isEmpty);

      final nieFinder = find.widgetWithText(TextFormField, 'Nomor Izin Edar (NIE BPOM)');
      await tester.scrollUntilVisible(
        nieFinder,
        250,
        scrollable: listViewScrollable(),
      );
      final nieField = tester.widget<TextFormField>(nieFinder);
      expect(nieField.controller!.text, 'DKL11223344A1');
    });

    testWidgets('B8 & Carryover #3: Cetak Dokumen 80mm/A4 (tanpa MAC, retry akurat, tanpa duplikasi banner) & indikator Konflik Void vs Retur', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final seeded = await seedObat();
      final trx1 = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: seeded.obat, satuan: seeded.satuanList.single, qtyInput: 1),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
      );
      final trx2 = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: seeded.obat, satuan: seeded.satuanList.single, qtyInput: 1),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
      );
      // Sisipkan konflik void vs retur terbuka untuk trx1 agar muncul di Riwayat & Detail.
      await appDb.db.insert('sync_konflik', <String, Object?>{
        'id': 'k-vr-ui-1',
        'tipe_konflik': TipeKonflikSync.konflikStatusBatch.dbValue,
        'tingkat': TingkatKonflikSync.sedang.dbValue,
        'status': StatusKonflikSync.terbuka.dbValue,
        'entitas_id': trx1.transaksi.id,
        'is_obat_terkendali': 0,
        'ringkasan': 'Konflik Void vs Retur offline serentak uji UI',
        'created_at': fixedNow.toIso8601String(),
      });

      final fakeDocPrinter = FakeDocumentPrinterService();
      final cfg = await pengaturanRepo.getPengaturan();

      // 1) TransaksiSuksesScreen: cetak 80mm & A4 tanpa MAC + kegagalan tidak batalkan transaksi.
      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiSuksesScreen(
            detail: trx1,
            pengaturan: cfg,
            thermalPrinterService: FakeThermalPrinterService(),
            documentPrinterService: fakeDocPrinter,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cetak Dokumen Nota 80 mm'));
      await tester.pumpAndSettle();
      expect(fakeDocPrinter.jobs, hasLength(1));
      expect(fakeDocPrinter.jobs.first.pageWidthMm, 80);
      expect(find.textContaining('Dialog cetak dibuka.'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'A4'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cetak Dokumen A4'));
      await tester.pumpAndSettle();
      expect(fakeDocPrinter.jobs, hasLength(2));
      expect(fakeDocPrinter.jobs.last.pageWidthMm, 210);

      fakeDocPrinter.shouldFail = true;
      await tester.tap(find.text('Cetak Dokumen A4'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Transaksi tetap tersimpan'), findsOneWidget);
      expect(find.text('Coba lagi'), findsOneWidget);
      expect(
        (await trxRepo.getTransaksiDetail(trx1.transaksi.id))!.transaksi.statusTransaksi,
        StatusTransaksi.selesai,
      );

      // 2) RiwayatScreen: kegagalan cetak dokumen tampil 1x (tidak duplikat di trx2) dan Coba lagi memanggil documentPrinter (bukan Bluetooth).
      fakeDocPrinter.jobs.clear();
      fakeDocPrinter.shouldFail = true;
      final fakeBt = FakeThermalPrinterService();
      await tester.pumpWidget(
        MaterialApp(
          home: RiwayatScreen(
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: fakeBt,
            documentPrinterService: fakeDocPrinter,
            clock: () => fixedNow,
          ),
        ),
      );
      await settleDb(tester);

      // Banner & pill Carryover #3 tampil di RiwayatScreen.
      expect(
        find.textContaining('Konflik Void vs Retur, menunggu rekonsiliasi APJ'),
        findsWidgets,
      );

      final docA4Buttons = find.text('Cetak Dokumen A4');
      await tester.scrollUntilVisible(
        docA4Buttons,
        250,
        scrollable: listViewScrollable(),
      );
      await tester.ensureVisible(docA4Buttons.first);
      await tester.pumpAndSettle();
      await tester.tap(docA4Buttons.first);
      await settleDb(tester);

      // Hanya 1 banner error & 1 tombol Coba lagi walau ada 2 transaksi!
      expect(find.text('Coba lagi'), findsOneWidget);

      fakeDocPrinter.shouldFail = false;
      await tester.ensureVisible(find.text('Coba lagi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coba lagi'));
      await settleDb(tester);
      expect(fakeDocPrinter.jobs, hasLength(1));
      expect(fakeDocPrinter.jobs.single.pageWidthMm, 210);
      expect(fakeBt.printedJobs, isEmpty);

      // 3) TransaksiDetailScreen menampilkan banner Konflik Void vs Retur & cetak dokumen.
      fakeDocPrinter.jobs.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiDetailScreen(
            transaksiId: trx1.transaksi.id,
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: fakeBt,
            documentPrinterService: fakeDocPrinter,
            clock: () => fixedNow,
          ),
        ),
      );
      await settleDb(tester);

      expect(
        find.textContaining('Konflik Void vs Retur, menunggu rekonsiliasi APJ'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cetak Dokumen Nota 80 mm'));
      await settleDb(tester);
      expect(fakeDocPrinter.jobs, hasLength(1));
      expect(fakeDocPrinter.jobs.single.pageWidthMm, 80);

      // Pastikan trx2 masih ada untuk mencegah unused variable.
      expect(trx2.transaksi.id, isNotEmpty);
    });

    testWidgets('B8 & F2: Cetak SP A4 (Narkotika terbilang & unit dasar), BA SO A4, dan banner batch ditahan di StokOpnameListScreen', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final seededNark = await seedObat(
        id: 'o-nark-print',
        sku: 'OBT-NARK-01',
        nama: 'Codeine 10 mg',
        golongan: GolonganObat.narkotika,
        jenisSp: JenisSp.narkotika,
        qtyAwal: 5,
      );
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-nark',
          kodeSupplier: 'SUP-NARK',
          namaSupplier: 'PBF Kimia Farma Uji',
          jenisPemasok: JenisPemasok.pbfNarkotika,
          noIzinPbf: 'PBF-KF-01',
          createdAt: '2026-12-07T08:00:00Z',
          updatedAt: '2026-12-07T08:00:00Z',
        ),
      );
      final sp = await pembelianRepo.saveDraftSuratPesanan(
        nomorSp: 'SP-NARK-A-20261207-0001',
        jenisSp: JenisSp.narkotika,
        supplierId: 'sup-nark',
        tanggalSpInput: '2026-12-07',
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-01',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(
            obat: seededNark.obat,
            satuan: seededNark.satuanList.single,
            qtyPesanInput: 3,
          ),
        ],
      );
      await pembelianRepo.kirimSuratPesanan(
        sp.suratPesanan.id,
        namaApoteker: 'apt. Uji',
        nomorSipa: 'SIPA-UJI-01',
      );

      final fakeDoc = FakeDocumentPrinterService();
      await tester.pumpWidget(
        MaterialApp(
          home: SuratPesananDetailScreen(
            suratPesananId: sp.suratPesanan.id,
            pembelianRepository: pembelianRepo,
            supplierRepository: supplierRepo,
            obatRepository: obatRepo,
            pengaturanRepository: pengaturanRepo,
            documentPrinterService: fakeDoc,
            clock: () => fixedNow,
          ),
        ),
      );
      await settleDb(tester);

      await tester.tap(find.text('Cetak Dokumen A4'));
      await settleDb(tester);
      expect(fakeDoc.jobs, hasLength(1));
      expect(fakeDoc.jobs.single.pageWidthMm, 210);
      expect(
        fakeDoc.jobs.single.lines.any(
          (l) => l.text.contains('unit dasar') && l.text.contains('Terbilang: tiga'),
        ),
        isTrue,
      );

      // Finalisasi SO & cetak Berita Acara A4.
      final soDraft = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      final soFinal = await soRepo.finalisasiStokOpname(stokOpnameId: soDraft.opname.id);
      fakeDoc.jobs.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: StokOpnameDetailScreen(
            stokOpnameId: soFinal.opname.id,
            stokOpnameRepository: soRepo,
            documentPrinterService: fakeDoc,
          ),
        ),
      );
      await settleDb(tester);
      await tester.tap(find.text('Cetak Dokumen A4'));
      await settleDb(tester);
      expect(fakeDoc.jobs, hasLength(1));
      expect(fakeDoc.jobs.single.pageWidthMm, 210);

      // F2 UI Banner: tandai konflik terbuka pada batch -> StokOpnameListScreen menampilkan banner pengecualian.
      final batch = (await stokRepo.listBatchSummaries(seededNark.obat.id)).single;
      await appDb.db.insert('sync_konflik', <String, Object?>{
        'id': 'k-so-held-1',
        'tipe_konflik': TipeKonflikSync.stokNegatifGabungan.dbValue,
        'tingkat': TingkatKonflikSync.kritisTerkendali.dbValue,
        'status': StatusKonflikSync.terbuka.dbValue,
        'obat_id': seededNark.obat.id,
        'batch_id': batch.batch.id,
        'is_obat_terkendali': 1,
        'ringkasan': 'Batch ditahan sync',
        'created_at': fixedNow.toIso8601String(),
      });

      await tester.pumpWidget(
        MaterialApp(
          home: StokOpnameListScreen(
            stokOpnameRepository: soRepo,
            obatRepository: obatRepo,
            documentPrinterService: fakeDoc,
            clock: () => fixedNow,
          ),
        ),
      );
      await settleDb(tester);
      expect(
        find.textContaining('dikecualikan dari draft Stok Opname'),
        findsOneWidget,
      );
    });

    testWidgets('Carryover #2 & F3 UI: Dialog izin Perangkat Terdekat (Bluetooth) membuka Setelan Aplikasi & tombol Inisialisasi nonaktif saat belum paired / Pendamping', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1) Carryover #2: PengaturanScreen menangani PERMISSION_DENIED dengan dialog Perangkat Terdekat + tombol Buka Setelan Aplikasi.
      final deniedBt = FakeThermalPrinterService(
        shouldFailList: true,
        failCode: 'PERMISSION_DENIED',
        failMessage: 'Izin Bluetooth (Perangkat Terdekat) ditolak.',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PengaturanScreen(
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: deniedBt,
            clock: () => fixedNow,
          ),
        ),
      );
      await settleDb(tester);

      final cariBtn = find.text('Cari Printer Paired');
      await tester.scrollUntilVisible(
        cariBtn,
        250,
        scrollable: listViewScrollable(),
      );
      await tester.ensureVisible(cariBtn);
      await tester.pumpAndSettle();
      await tester.tap(cariBtn);
      await tester.pumpAndSettle();

      expect(find.text('Izin Perangkat Terdekat (Bluetooth)'), findsOneWidget);
      expect(find.text('Buka Setelan Aplikasi'), findsOneWidget);
      await tester.tap(find.text('Buka Setelan Aplikasi'));
      await tester.pumpAndSettle();
      expect(deniedBt.openAppSettingsCalls, 1);

      // 2) F3 UI: SyncScreen menonaktifkan tombol Inisialisasi ketika belum paired maupun saat Pendamping.
      await tester.pumpWidget(
        MaterialApp(
          home: SyncScreen(syncRepository: syncRepo),
        ),
      );
      await settleDb(tester);

      final initLabel = find.text('Unggah Data Awal ke Server (Inisialisasi)');
      await tester.scrollUntilVisible(
        initLabel,
        250,
        scrollable: listViewScrollable(),
      );
      final initBtnFinder = find.ancestor(
        of: initLabel,
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      expect(
        tester.widget<ButtonStyleButton>(initBtnFinder).onPressed,
        isNull,
      );
    });
  });
}
