import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/beranda_screen.dart';
import 'package:apotek_app/ui/screens/pengaturan_screen.dart';
import 'package:apotek_app/ui/screens/riwayat_screen.dart';
import 'package:apotek_app/ui/screens/sync_reconciliation_screen.dart';
import 'package:apotek_app/ui/screens/sync_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeSyncClient implements SyncApiClient {
  @override
  Future<SyncHealthResponse> checkHealth(String serverUrl) async {
    return const SyncHealthResponse(status: 'ok', latestServerSeq: 3);
  }

  @override
  Future<SyncPairingResult> bootstrap({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceId,
    required String deviceName,
  }) async {
    return SyncPairingResult(
      deviceId: deviceId,
      deviceCode: 'A',
      deviceRole: DeviceRole.utama,
      authToken: 'fake-token-a',
    );
  }

  @override
  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  }) async {
    return const SyncPairingCodeResult(
      pairingCode: 'PAIR999',
      expiresAt: '2026-12-06T10:15:00Z',
    );
  }

  @override
  Future<SyncPairingResult> claimPairingCode({
    required String serverUrl,
    required String pairingCode,
    required String deviceId,
    required String deviceName,
  }) async {
    return SyncPairingResult(
      deviceId: deviceId,
      deviceCode: 'B',
      deviceRole: DeviceRole.pendamping,
      authToken: 'fake-token-b',
    );
  }

  @override
  Future<SyncPushResponse> pushEvents({
    required String serverUrl,
    required String authToken,
    required List<Map<String, Object?>> events,
  }) async {
    var seq = 3;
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
  }) async {
    return SyncPullResponse(
      events: const <SyncPullEvent>[],
      nextSeq: sinceSeq,
      latestServerSeq: sinceSeq,
      hasMore: false,
    );
  }

  @override
  Future<List<RegisteredSyncDevice>> listDevices({
    required String serverUrl,
    required String authToken,
  }) async {
    return const <RegisteredSyncDevice>[
      RegisteredSyncDevice(
        deviceId: 'dev-a-1234',
        deviceCode: 'A',
        deviceName: 'HP Utama',
        deviceRole: DeviceRole.utama,
        revoked: false,
        createdAt: '2026-12-06T10:00:00Z',
      ),
    ];
  }

  @override
  Future<void> revokeDevice({
    required String serverUrl,
    required String authToken,
    required String targetDeviceId,
  }) async {}
}

void main() {
  sqfliteFfiInit();

  // Database futures dari sqflite_ffi tidak dijamin selesai di dalam pumpAndSettle
  // (fake async), jadi beri jeda async nyata sebelum settle setiap interaksi DB.
  Future<void> settleDb(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  group('Widget Test Fase 3 — SyncScreen, SyncReconciliationScreen & Banner Konflik', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PengaturanRepository pengaturanRepo;
    late TransaksiRepository trxRepo;
    late SyncRepository syncRepo;
    final fixedToday = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => fixedToday);
      stokRepo = StokRepository(appDb, clock: () => fixedToday);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => fixedToday);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => fixedToday,
      );
      syncRepo = SyncRepository(
        appDb,
        client: _FakeSyncClient(),
        clock: () => fixedToday,
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<String> seedCriticalConflict() async {
      const obat = Obat(
        id: 'o-ui-oot',
        kodeSku: 'OBT-A-0901',
        namaObat: 'Dextromethorphan UI Test',
        golonganObat: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.oot,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 2000,
        hargaBeliReferensi: 1000,
        createdAt: '2026-12-06T10:00:00Z',
        updatedAt: '2026-12-06T10:00:00Z',
      );
      const sat = SatuanObat(
        id: 's-ui-oot',
        obatId: 'o-ui-oot',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 2000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
      final masuk = await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-UI-OOT',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 2,
        hargaBeliSatuanInput: 1000,
      );

      // Sisipkan konflik kritis obat terkendali terbuka.
      const konflikId = 'konflik-ui-oot-1';
      await appDb.db.insert('sync_konflik', <String, Object?>{
        'id': konflikId,
        'tipe_konflik': TipeKonflikSync.stokNegatifGabungan.dbValue,
        'tingkat': TingkatKonflikSync.kritisTerkendali.dbValue,
        'status': StatusKonflikSync.terbuka.dbValue,
        'obat_id': obat.id,
        'batch_id': masuk.batch.id,
        'is_obat_terkendali': 1,
        'saldo_gabungan': -2,
        'ringkasan': 'Saldo gabungan batch B-UI-OOT negatif (-2 Tablet) akibat oversell offline.',
        'created_at': '2026-12-06T10:05:00Z',
      });
      return konflikId;
    }

    testWidgets(
      'SyncScreen: bootstrap, pairing, buka-kunci APJ & dispose controller dialog bersih',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: SyncScreen(syncRepository: syncRepo),
          ),
        );
        await settleDb(tester);

        expect(find.text('Sinkronisasi 2 Perangkat'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Bootstrap Perangkat Utama'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Bootstrap Perangkat Utama'), findsOneWidget);
        expect(find.text('Klaim Sebagai Pendamping'), findsOneWidget);

        // Buka dialog Bootstrap -> isi URL + secret -> submit -> tidak ada error dispose controller.
        final bootstrapBtn = find.text('Bootstrap Perangkat Utama');
        await tester.scrollUntilVisible(
          bootstrapBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(bootstrapBtn);
        await tester.pumpAndSettle();

        final fields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        );
        expect(fields, findsNWidgets(3));
        await tester.enterText(fields.at(0), 'https://apotek-sync.tailnet.ts.net');
        await tester.enterText(fields.at(1), 'secret-uji');
        await tester.enterText(fields.at(2), 'HP Utama UI');
        await tester.tap(find.text('Hubungkan'));
        await settleDb(tester);

        expect(find.text('Buat Kode Pairing'), findsOneWidget);

        // Buka dialog Klaim Pairing lalu Batal untuk memastikan dispose bersih.
        final claimBtn = find.text('Klaim Sebagai Pendamping');
        await tester.scrollUntilVisible(
          claimBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(claimBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Batal'));
        await tester.pumpAndSettle();

        // Ubah peran menjadi pendamping di DB lalu uji dialog Otorisasi Buka-Kunci APJ.
        await appDb.db.rawUpdate(
          "UPDATE sync_state SET device_role = 'pendamping', batasi_terkendali_utama = 1 WHERE id = 'default'",
        );
        await tester.tap(find.byTooltip('Muat Ulang'));
        await settleDb(tester);

        final unlockBtn = find.text('Buka-Kunci Kontrol APJ');
        await tester.scrollUntilVisible(
          unlockBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(unlockBtn);
        await tester.pumpAndSettle();

        expect(find.text('Otorisasi Buka-Kunci APJ'), findsOneWidget);
        final apjFields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        );
        await tester.enterText(apjFields.at(0), 'apt. Dian, S.Farm');
        await tester.enterText(apjFields.at(1), 'SIPA-UI-001');
        await tester.enterText(apjFields.at(2), 'Shift ramai apotek');
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Buka Kunci'),
          ),
        );
        await settleDb(tester);

        final updatedState = await syncRepo.getSyncState();
        expect(updatedState.batasiTerkendaliUtama, isFalse);
      },
    );

    testWidgets(
      'SyncReconciliationScreen: banner PerBPOM 12/2025 & Permenkes 5/2023 tampil, validasi APJ wajib, simpan Berita Acara & dispose bersih',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await seedCriticalConflict();

        await tester.pumpWidget(
          MaterialApp(
            home: SyncReconciliationScreen(syncRepository: syncRepo),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Rekonsiliasi Konflik Sync'), findsOneWidget);
        expect(find.textContaining('B-UI-OOT'), findsWidgets);

        await tester.tap(find.text('Buat Berita Acara Rekonsiliasi'));
        await tester.pumpAndSettle();

        // Pilih Kehilangan Fisik Terkonfirmasi -> banner PerBPOM 12/2025 & Permenkes 5/2023 WAJIB tampil.
        await tester.tap(find.text('Kehilangan Fisik Terkonfirmasi'));
        await tester.pumpAndSettle();
        expect(find.textContaining('PerBPOM 12/2025 Pasal 10'), findsOneWidget);
        expect(find.textContaining('Permenkes 5/2023 Pasal 86-88'), findsOneWidget);

        // Submit kosong -> validasi wajib gagal untuk obat terkendali.
        await tester.tap(find.text('Simpan Berita Acara'));
        await tester.pumpAndSettle();
        expect(
          find.text('Hasil investigasi wajib diisi untuk obat terkendali.'),
          findsOneWidget,
        );

        // Isi seluruh field wajib lalu simpan (gunakan Key agar stabil terhadap field opsional karantina).
        await tester.enterText(find.byKey(const Key('reconcile_qty_aktif')), '0');
        await tester.enterText(
          find.byKey(const Key('reconcile_alasan')),
          'Rak OOT kosong saat hitung ulang',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_investigasi')),
          'Investigasi & CAPA disiapkan oleh APJ',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_apj')),
          'apt. Dian, S.Farm',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_sipa')),
          'SIPA-001/2026',
        );

        await tester.tap(find.text('Simpan Berita Acara'));
        await tester.pumpAndSettle();

        expect(await syncRepo.countOpenConflicts(), 0);
        final batch = (await stokRepo.listBatchSummaries('o-ui-oot')).single;
        expect(batch.saldoAktif, 0);
      },
    );

    testWidgets(
      'Integrasi banner konflik di BerandaScreen, RiwayatScreen, & kartu Sync di PengaturanScreen',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await seedCriticalConflict();

        // 1) BerandaScreen menampilkan banner konflik kritis.
        await tester.pumpWidget(
          MaterialApp(
            home: BerandaScreen(
              obatRepository: obatRepo,
              stokRepository: stokRepo,
              syncRepository: syncRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('beranda_sync_conflict_banner')),
          findsOneWidget,
        );
        expect(find.text('Buka Rekonsiliasi'), findsOneWidget);

        // 2) RiwayatScreen menampilkan banner peringatan akurasi laporan SIPNAP/BPOM.
        await tester.pumpWidget(
          MaterialApp(
            home: RiwayatScreen(
              transaksiRepository: trxRepo,
              pengaturanRepository: pengaturanRepo,
              syncRepository: syncRepo,
              thermalPrinterService: FakeThermalPrinterService(),
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('riwayat_critical_sync_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('SIPNAP/BPOM'), findsWidgets);

        // 3) PengaturanScreen menampilkan kartu Sinkronisasi 2 Perangkat & dapat membuka SyncScreen.
        await tester.pumpWidget(
          MaterialApp(
            home: PengaturanScreen(
              pengaturanRepository: pengaturanRepo,
              thermalPrinterService: FakeThermalPrinterService(),
              syncRepository: syncRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final kelolaBtn = find.text('Kelola Sinkronisasi');
        await tester.scrollUntilVisible(
          kelolaBtn,
          250,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(kelolaBtn, findsOneWidget);
        await tester.tap(kelolaBtn);
        await tester.pumpAndSettle();
        expect(find.text('Sinkronisasi 2 Perangkat'), findsOneWidget);
      },
    );
  });
}
