import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'dart:convert';
import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/beranda_screen.dart';
import 'package:apotek_app/ui/screens/keuangan/jurnal_manual_screen.dart';
import 'package:apotek_app/ui/screens/pengaturan_screen.dart';
import 'package:apotek_app/ui/screens/riwayat_screen.dart';
import 'package:apotek_app/ui/screens/sync_reconciliation_screen.dart';
import 'package:apotek_app/ui/screens/sync_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeSyncClient implements SyncApiClient {
  _FakeSyncClient({this.jurnal});
  final SyncPullEvent? jurnal;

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
    if (jurnal != null && sinceSeq == 0) {
      return SyncPullResponse(events: [jurnal!], nextSeq: 1, latestServerSeq: 1, hasMore: false);
    }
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

    for (final kasus in ['tanpa bukti', 'isi berbeda']) {
      testWidgets('Konflik jurnal di layar rekonsiliasi setelah tarik biasa: $kasus',
          (tester) async {
        final lama = kasus == 'tanpa bukti';
        const waktu = '2026-12-06T10:00:00Z';
        final client = _FakeSyncClient(jurnal: const SyncPullEvent(
          eventId: 'jurnal-lama', serverSeq: 1, eventType: 'jurnal_posted',
          sourceDeviceId: 'pendamping', aggregateType: 'jurnal', aggregateId: 'j-1',
          hlcTimestamp: '1796551200000-0-B', createdAt: waktu, receivedAt: waktu,
          payload: {'jurnal': {'id': 'j-1', 'total_debit': 3000, 'total_kredit': 3000}},
        ));
        final repo = SyncRepository(appDb, client: client, clock: () => fixedToday);
        await repo.bootstrapAsPrimary(serverUrl: 'https://apotek-sync.tailnet.ts.net',
            bootstrapSecret: 'uji', deviceName: 'Utama sintetis');
        await appDb.db.insert('sync_konflik', {
          'id': 'lama', 'tipe_konflik': 'jurnal_beracun', 'entitas_id': 'jurnal-lama',
          'tingkat': 'sedang', 'status': lama ? 'selesai' : 'terbuka', 'is_obat_terkendali': 0,
          'ringkasan': lama ? 'Riwayat sintetis' : 'Jurnal sintetis tertunda',
          'detail_json': lama ? '{}' : jsonEncode({'jurnal_sha256': '0' * 64}),
          'created_at': waktu,
        });
        await repo.syncNow();
        await repo.syncNow();
        await tester.pumpWidget(MaterialApp(home: SyncReconciliationScreen(syncRepository: repo)));
        await settleDb(tester);
        expect(find.text('Konflik Terbuka (1)'), findsOneWidget);
        expect(find.textContaining('Periksa paket jurnal asli sebelum pembukuan.').hitTestable(), findsOneWidget);
        expect(find.text('Riwayat sintetis'), findsNothing);
      });
    }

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

    for (final sisi in ['A', 'B']) {
      testWidgets('Tempo tertahan $sisi sebelum dan setelah buka ulang', (tester) async {
        tester.view.physicalSize = const Size(1000, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const waktu = {'A': '2026-12-06T10:15:00Z', 'B': '2026-12-06T11:42:00Z'};
        final dir = Directory.systemTemp.createTempSync('tempo-ui-');
        addTearDown(() => dir.deleteSync(recursive: true));
        for (final pertama in [true, false]) {
          final db = (await tester.runAsync(() => AppDatabase.openAtPath(
              '${dir.path}/$sisi.db', factory: databaseFactoryFfiNoIsolate)))!;
          try {
            if (pertama) {
              for (final id in ['aktif', sisi, sisi == 'A' ? 'B' : 'A']) {
                final aktif = id == 'aktif';
                await db.db.insert('sync_konflik', {
                  'id': id, 'tipe_konflik': 'jurnal_beracun', 'tingkat': 'sedang',
                  'entitas_id': '${SyncKonflik.kelebihanCicilanTempoPrefix}nota-uji',
                  'status': aktif ? 'terbuka' : 'selesai',
                  'ringkasan': 'Sisa Rp30.000',
                  if (!aktif) 'nama_apoteker': 'APJ $id',
                  'created_at': fixedToday.toIso8601String(),
                  'detail_json': jsonEncode({
                    'transaksi_id': 'nota-uji', 'total_kelebihan': 30000,
                    'terverifikasi': 0, 'selisih_refund': 30000,
                    if (aktif) 'tahan_bukti': true,
                    if (!aktif) 'uang_keluar': {
                      'nominal': 20000, 'metode': 'Kas', 'referensi': 'REF-$id',
                      'pembayaran_id': 'asal', 'perangkat': 'utama',
                      'waktu': waktu[id],
                    },
                  }),
                });
              }
            }
            final repo = SyncRepository(db, client: _FakeSyncClient());
            await tester.pumpWidget(MaterialApp(
                home: SyncReconciliationScreen(syncRepository: repo)));
            await settleDb(tester);
            expect(find.text('Bukti berbeda. Jangan bayar ulang. Periksa kedua bukti bersama APJ.')
                .hitTestable(), findsOneWidget);
            expect(find.textContaining('Rp30.000'), findsNothing);
            expect(find.textContaining('Catat Penyelesaian'), findsNothing);
            expect(find.textContaining('Nominal keluar'), findsNothing);
            await tester.tap(find.text('Lihat riwayat bukti'));
            await tester.pumpAndSettle();
            for (final id in ['A', 'B']) {
              expect(find.textContaining('REF-$id'), findsOneWidget);
              expect(find.textContaining('APJ $id'), findsOneWidget);
              expect(find.textContaining('APJ $id · Verifikasi pada ${waktu[id]}'), findsOneWidget);
            }
            expect(find.text('Tiket dibuat pada ${fixedToday.toIso8601String()}'), findsNWidgets(2));
            expect(find.textContaining('Sisa'), findsNothing);
            expect(find.textContaining('Catat Penyelesaian'), findsNothing);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(db.close);
          }
        }
      });
    }

    testWidgets('Bukti keluar Tempo parsial melalui PIN APJ',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pengguna = PenggunaRepository(appDb, clock: () => fixedToday);
      await syncRepo.bootstrapAsPrimary(serverUrl: 'https://apotek-sync.tailnet.ts.net',
          bootstrapSecret: 'uji', deviceName: 'Utama sintetis');
      final keuangan = KeuanganRepository(appDb, clock: () => fixedToday);
      final pembuat = await pengguna.buatPengguna(
        nama: 'APJ Pembuat', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'UJI-1',
      );
      await pengguna.buatPengguna(
        nama: 'APJ Kedua', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'UJI-2',
      );
      final shift = await ShiftRepository(appDb, clock: () => fixedToday)
          .bukaShift(penggunaId: pembuat.id, modalAwal: 0);

      const obat = Obat(
        id: 'obat-tempo-ui', kodeSku: 'UJI-TEMPO-UI', namaObat: 'Obat Uji Tempo',
        golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
        wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
        hargaJualDasar: 10000, hargaBeliReferensi: 4000,
        createdAt: '2026-12-06T10:00:00Z', updatedAt: '2026-12-06T10:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'sat-tempo-ui', obatId: 'obat-tempo-ui', namaSatuan: 'Tablet',
        faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 10000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: [satuan]);
      await stokRepo.catatStokMasuk(
        obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'TMP-UI', tanggalEdInput: '12/2028', satuan: satuan,
        qtyInput: 10, hargaBeliSatuanInput: 4000,
      );
      final nota = await trxRepo.simpanPenjualan(
        items: [const CartItemRequest(obat: obat, satuan: satuan, qtyInput: 10)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo, shiftId: shift.id, petugasId: pembuat.id,
      );
      final piutang = await keuangan.buatPiutangDariTransaksi(
        transaksiId: nota.transaksi.id, namaDebitur: 'Contoh Uji',
        noHpDebitur: '080000000000', alamatDebitur: 'Alamat Dummy',
        jatuhTempoInput: '2026-12-31', apotekerId: pembuat.id,
      );
      await keuangan.catatPembayaranPiutang(
        piutangId: piutang.piutang.id, tanggalInput: '2026-12-06',
        nominal: 60000, metode: MetodeBayar.tunai,
        kasirId: pembuat.id, shiftId: shift.id,
      );
      await appDb.db.insert('piutang_pembayaran', {
        'id': 'kedua', 'piutang_id': piutang.piutang.id, 'nominal': 60000,
        'metode': 'tunai', 'tanggal': '2026-12-06', 'nomor_referensi': 'ASAL',
        'created_at': fixedToday.toIso8601String(),
      });
      await tester.pumpWidget(MaterialApp(
        home: SyncReconciliationScreen(syncRepository: syncRepo),
      ));
      await settleDb(tester);
      await tester.ensureVisible(find.text('Catat Penyelesaian'));
      await tester.tap(find.text('Catat Penyelesaian'));
      await settleDb(tester);
      Future<void> pilih(String label, String nilai) async {
        final field = find.widgetWithText(DropdownButtonFormField<String>, label);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(nilai).last);
        await tester.pumpAndSettle();
      }
      Future<void> isi(String label, String nilai) async {
        final field = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, nilai);
      }
      await pilih('Pembayaran asal', 'ASAL');
      await isi('Nominal keluar (Rp)', '5000');
      await pilih('Metode pengembalian', 'Kas');
      await isi('Referensi kas/bank unik', 'KAS-001');
      await pilih('APJ pemeriksa', 'APJ Pembuat');
      await isi('PIN konfirmasi APJ', '123456');
      await isi('Keputusan / Catatan Verifikasi *', 'Bukti kas diperiksa.');
      await tester.tap(find.text('Konfirmasi uang keluar'));
      await settleDb(tester);
      final tiket = (await syncRepo.listConflicts(statusFilter: StatusKonflikSync.terbuka)).single;
      final data = jsonDecode(tiket.detailJson!);
      expect(data['terverifikasi'], 5000);
      expect(data['selisih_refund'], 15000);
      final akses = await pengguna.verifikasiAksesLaporan(penggunaId: pembuat.id, pin: '123456');
      await expectLater(syncRepo.selesaikanKonflikNonStok(
        konflikId: tiket.id, alasanRekonsiliasi: 'Duplikat',
        buktiKeluar: (transaksiId: nota.transaksi.id, pembayaranId: 'kedua',
          nominal: 5000, metode: 'Kas', referensi: ' kas-001 ', apj: akses),
      ), throwsA(isA<DomainValidationException>()));
    });

    testWidgets('Kelebihan cicilan Tempo dari ketuk tombol sampai PIN, '
        'batal, simpan, dan buka ulang layar', (tester) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pengguna = PenggunaRepository(appDb, clock: () => fixedToday);
      await syncRepo.bootstrapAsPrimary(serverUrl: 'https://apotek-sync.tailnet.ts.net',
          bootstrapSecret: 'uji', deviceName: 'Utama sintetis');
      final keuangan = KeuanganRepository(appDb, clock: () => fixedToday);
      final pembuat = await pengguna.buatPengguna(
        nama: 'APJ Pembuat', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'UJI-1',
      );
      final shift = await ShiftRepository(appDb, clock: () => fixedToday)
          .bukaShift(penggunaId: pembuat.id, modalAwal: 0);

      const obat = Obat(
        id: 'obat-tempo-ui', kodeSku: 'UJI-TEMPO-UI', namaObat: 'Obat Uji Tempo',
        golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
        wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
        hargaJualDasar: 10000, hargaBeliReferensi: 4000,
        createdAt: '2026-12-06T10:00:00Z', updatedAt: '2026-12-06T10:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'sat-tempo-ui', obatId: 'obat-tempo-ui', namaSatuan: 'Tablet',
        faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 10000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: [satuan]);
      await stokRepo.catatStokMasuk(
        obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'TMP-UI', tanggalEdInput: '12/2028', satuan: satuan,
        qtyInput: 10, hargaBeliSatuanInput: 4000,
      );
      final nota = await trxRepo.simpanPenjualan(
        items: [const CartItemRequest(obat: obat, satuan: satuan, qtyInput: 10)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo, shiftId: shift.id, petugasId: pembuat.id,
      );
      final piutang = await keuangan.buatPiutangDariTransaksi(
        transaksiId: nota.transaksi.id, namaDebitur: 'Contoh Uji',
        noHpDebitur: '080000000000', alamatDebitur: 'Alamat Dummy',
        jatuhTempoInput: '2026-12-31', apotekerId: pembuat.id,
      );
      // Nota 100.000; cicilan pertama via repo, sisanya diinsert langsung agar
      // kelebihan 20.000 terbentuk tanpa memicu validasi overpay repo.
      await keuangan.catatPembayaranPiutang(
        piutangId: piutang.piutang.id, tanggalInput: '2026-12-06',
        nominal: 60000, metode: MetodeBayar.tunai,
        kasirId: pembuat.id, shiftId: shift.id,
      );
      await appDb.db.insert('piutang_pembayaran', {
        'id': 'kedua', 'piutang_id': piutang.piutang.id, 'nominal': 60000,
        'metode': 'transfer', 'tanggal': '2026-12-06', 'nomor_referensi': 'BANK-ASAL',
        'created_at': fixedToday.toIso8601String(),
      });
      final saldoSebelum = (await appDb.db.rawQuery('''
        SELECT akun_id, SUM(debit - kredit) AS saldo FROM jurnal_baris
        GROUP BY akun_id
      ''')).map((r) => Map<String, Object?>.from(r)).toList();

      Future<void> bukaLayar() async {
        await tester.pumpWidget(MaterialApp(
          home: SyncReconciliationScreen(syncRepository: syncRepo),
        ));
        await settleDb(tester);
      }

      await bukaLayar();
      expect(find.text('Kelebihan Cicilan Tempo'), findsOneWidget);
      expect(find.textContaining('Kelebihan cicilan Tempo'), findsWidgets);
      // Baris "Sisa" sah tampil pada tiket terbuka yang tidak menahan bukti.
      expect(find.textContaining('Total kelebihan Rp 20.000'), findsOneWidget);
      expect(find.textContaining('Sisa Rp 20.000'), findsOneWidget);
      await tester.ensureVisible(find.text('Catat Penyelesaian'));
      await tester.tap(find.text('Catat Penyelesaian'));
      await settleDb(tester);
      expect(find.text('Catat Penyelesaian Kelebihan Cicilan'), findsOneWidget);
      expect(find.text('Hanya catat uang yang sudah keluar. Tidak ada transfer otomatis.'),
          findsOneWidget);

      Future<void> isiPin(String pin) => tester.enterText(
        find.widgetWithText(TextFormField, 'PIN konfirmasi APJ'), pin,
      );
      Future<void> pilih(String label, String nilai) async {
        final field = find.widgetWithText(DropdownButtonFormField<String>, label);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(nilai).last);
        await tester.pumpAndSettle();
      }
      Future<void> isi(String label, String nilai) async {
        final field = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(field);
        await tester.enterText(field, nilai);
      }

      // 1) PIN salah: dialog tetap terbuka, pesan PIN salah, tiket tetap terbuka.
      await pilih('Pembayaran asal', 'BANK-ASAL');
      await isi('Nominal keluar (Rp)', '20000');
      await pilih('Metode pengembalian', 'Bank');
      await isi('Referensi kas/bank unik', 'BANK-UNIK-1');
      await pilih('APJ pemeriksa', 'APJ Pembuat');
      await isiPin('000000');
      await isi('Keputusan / Catatan Verifikasi *', 'Bukti bank diperiksa.');
      await tester.tap(find.text('Konfirmasi uang keluar'));
      await settleDb(tester);
      expect(find.textContaining('PIN salah untuk APJ Pembuat'), findsOneWidget);
      expect(find.text('Catat Penyelesaian Kelebihan Cicilan'), findsOneWidget);
      expect(
        (await appDb.db.query('pengguna', where: 'id = ?', whereArgs: [pembuat.id]))
            .single['pin_failed_count'],
        1,
      );
      expect(await syncRepo.listConflicts(statusFilter: StatusKonflikSync.selesai), isEmpty);
      expect(
        (await syncRepo.listConflicts(statusFilter: StatusKonflikSync.terbuka)).single.detailJson!,
        isNot(contains('uang_keluar')),
      );

      // 2) Batal: tiket tetap terbuka tanpa bukti dan tanpa perubahan kas.
      await tester.tap(find.widgetWithText(TextButton, 'Batal'));
      await settleDb(tester);
      expect(find.text('Catat Penyelesaian Kelebihan Cicilan'), findsNothing);
      final terbukaBatal = await syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.terbuka,
      );
      expect(terbukaBatal, hasLength(1));
      expect(terbukaBatal.single.detailJson!, isNot(contains('uang_keluar')));
      expect(await appDb.db.query('sync_audit_log',
          where: "aksi = 'rekonsiliasi_sync_selesai'"), isEmpty);

      // 3) Buka ulang dialog, PIN benar, alasan dan referensi terisi.
      await tester.ensureVisible(find.text('Catat Penyelesaian'));
      await tester.tap(find.text('Catat Penyelesaian'));
      await settleDb(tester);
      await pilih('Pembayaran asal', 'BANK-ASAL');
      await isi('Nominal keluar (Rp)', '20000');
      await pilih('Metode pengembalian', 'Bank');
      await isi('Referensi kas/bank unik', 'BANK-UNIK-1');
      await pilih('APJ pemeriksa', 'APJ Pembuat');
      await isiPin('123456');
      await isi('Keputusan / Catatan Verifikasi *', 'Bukti bank asli diperiksa.');
      await tester.tap(find.text('Konfirmasi uang keluar'));
      await settleDb(tester);
      expect(find.text('Catat Penyelesaian Kelebihan Cicilan'), findsNothing);

      // 4) Tiket selesai: identitas APJ, waktu, referensi, nominal tersimpan.
      final selesai = await syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.selesai,
      );
      expect(selesai, hasLength(1));
      final tiket = selesai.single;
      final data = jsonDecode(tiket.detailJson!) as Map<String, Object?>;
      final keluar = data['uang_keluar'] as Map<String, Object?>;
      expect(keluar['nominal'], 20000);
      expect(keluar['metode'], 'Bank');
      expect(keluar['referensi'], 'BANK-UNIK-1');
      expect(keluar['pembayaran_id'], isNotEmpty);
      expect(keluar['apj_id'], pembuat.id);
      expect(keluar['waktu'], fixedToday.toIso8601String());
      expect(keluar['perangkat'], isNotEmpty);
      expect(data['terverifikasi'], 20000);
      expect(data['selisih_refund'], 0);
      expect(tiket.namaApoteker, 'APJ Pembuat');
      expect(tiket.nomorSipa, 'UJI-1');
      expect(tiket.waktuVerifikasiApj, fixedToday.toIso8601String());
      expect(tiket.diselesaikanPada, isNotNull);
      expect(tiket.alasanRekonsiliasi, 'Bukti bank asli diperiksa.');
      expect(
        (await appDb.db.query('sync_audit_log',
            where: "aksi = 'rekonsiliasi_sync_selesai'")),
        hasLength(1),
      );

      // 5) Uang keluar tidak membuat jurnal kas baru; saldo jurnal tetap.
      expect((await appDb.db.rawQuery('''
        SELECT akun_id, SUM(debit - kredit) AS saldo FROM jurnal_baris
        GROUP BY akun_id
      ''')).map((r) => Map<String, Object?>.from(r)), saldoSebelum);

      // 6) Buka ulang layar: tiket pindah ke Riwayat dan ringkasan muncul.
      await tester.pumpWidget(const SizedBox.shrink());
      await settleDb(tester);
      await bukaLayar();
      // Tiket selesai tampil di tab Riwayat, bukan di Konflik Terbuka.
      final segment = find.widgetWithText(ChoiceChip, 'Riwayat (1)');
      await tester.ensureVisible(segment);
      await tester.tap(segment);
      await settleDb(tester);
      expect(find.text('Kelebihan Cicilan Tempo'), findsOneWidget);
      expect(find.textContaining('Pengeluaran tercatat'), findsOneWidget);
      expect(find.textContaining('BANK-UNIK-1'), findsOneWidget);
      expect(find.textContaining('Bukti bank asli diperiksa.'), findsOneWidget);
      expect(find.textContaining('Apoteker: APJ Pembuat'), findsOneWidget);
      expect(find.textContaining('Verifikasi pada ${fixedToday.toIso8601String()}'),
          findsOneWidget);
      expect(find.text('Catat Penyelesaian'), findsNothing);
      expect(find.textContaining('BANK-UNIK-1'), findsOneWidget);
      expect(find.textContaining('Catat Penyelesaian'), findsNothing);
    });

    testWidgets('Bukti bertentangan menahan tiket kelebihan cicilan dan '
        'hanya membuka riwayat bukti', (tester) async {
      tester.view.physicalSize = const Size(1000, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pengguna = PenggunaRepository(appDb, clock: () => fixedToday);
      final akun = AkuntansiRepository(appDb, clock: () => fixedToday);
      final keuangan = KeuanganRepository(appDb, clock: () => fixedToday);
      final pembuat = await pengguna.buatPengguna(
        nama: 'APJ Pembuat', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'UJI-1',
      );
      await pengguna.buatPengguna(
        nama: 'APJ Kedua', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'UJI-2',
      );
      final shift = await ShiftRepository(appDb, clock: () => fixedToday)
          .bukaShift(penggunaId: pembuat.id, modalAwal: 0);

      const obat = Obat(
        id: 'obat-tempo-ui', kodeSku: 'UJI-TEMPO-UI', namaObat: 'Obat Uji Tempo',
        golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
        wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
        hargaJualDasar: 10000, hargaBeliReferensi: 4000,
        createdAt: '2026-12-06T10:00:00Z', updatedAt: '2026-12-06T10:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'sat-tempo-ui', obatId: 'obat-tempo-ui', namaSatuan: 'Tablet',
        faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 10000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: [satuan]);
      await stokRepo.catatStokMasuk(
        obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'TMP-UI', tanggalEdInput: '12/2028', satuan: satuan,
        qtyInput: 10, hargaBeliSatuanInput: 4000,
      );
      final nota = await trxRepo.simpanPenjualan(
        items: [const CartItemRequest(obat: obat, satuan: satuan, qtyInput: 10)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo, shiftId: shift.id, petugasId: pembuat.id,
      );
      final piutang = await keuangan.buatPiutangDariTransaksi(
        transaksiId: nota.transaksi.id, namaDebitur: 'Contoh Uji',
        noHpDebitur: '080000000000', alamatDebitur: 'Alamat Dummy',
        jatuhTempoInput: '2026-12-31', apotekerId: pembuat.id,
      );
      await keuangan.catatPembayaranPiutang(
        piutangId: piutang.piutang.id, tanggalInput: '2026-12-06',
        nominal: 60000, metode: MetodeBayar.tunai,
        kasirId: pembuat.id, shiftId: shift.id,
      );
      final item = nota.items.single;
      await trxRepo.catatReturPenjualan(
        transaksiId: nota.transaksi.id, alasanRetur: 'Retur Rp50.000',
        metodeRefund: MetodeBayar.tunai,
        items: [ReturItemRequest(
          transaksiItemId: item.item.id, batchId: item.batches.single.batchId,
          qtyDasar: 5,
        )],
      );
      final retur = (await appDb.db.query('retur_penjualan')).single;
      expect(retur['nilai_potong_piutang'], 40000);
      expect(await syncRepo.listConflicts(statusFilter: StatusKonflikSync.terbuka), isEmpty);
      final jurnalAsal = (await appDb.db.query(
        'jurnal', where: 'kunci_idempoten = ?',
        whereArgs: ['retur_penjualan:${retur['id']}:nilai'],
      )).single['id'] as String;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: JurnalManualScreen(
          akuntansiRepository: akun, penggunaRepository: pengguna,
          clock: () => fixedToday,
        )),
      ));
      await settleDb(tester);
      await tester.tap(find.byType(DropdownButtonFormField<TemplateJurnalManual>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Koreksi Jurnal').last);
      await tester.pumpAndSettle();
      final dropdown = find.byType(DropdownButtonFormField<String>);
      for (final (index, kode) in [(0, '1-1000'), (1, '1-1200')]) {
        await tester.tap(dropdown.at(index));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('$kode - ').last);
        await tester.pumpAndSettle();
      }
      Future<void> isiDraf(int nominal) async {
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), '$nominal');
        await tester.enterText(fields.at(2), 'BUKTI-BALIK-$nominal');
        await tester.enterText(fields.at(3), jurnalAsal);
        await tester.enterText(fields.at(4), 'Pembalikan yang sudah dicatat petugas.');
        await tester.tap(find.text('Simpan Draf'));
        await settleDb(tester);
        await tester.tap(find.byTooltip('Setujui'));
        await settleDb(tester);
      }

      await isiDraf(10000);
      expect(find.text('Setujui jurnal manual?'), findsOneWidget);
      expect(find.textContaining('melebihi pengembalian tercatat'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Setujui'));
      await settleDb(tester);
      final terbuka = await syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.terbuka,
      );
      final data = jsonDecode(terbuka.single.detailJson!) as Map<String, Object?>;
      expect(data['selisih_refund'], 10000);
      expect(data['refund_tercatat'], 0);

      await isiDraf(3000);
      expect(find.textContaining('melebihi pengembalian tercatat sebesar Rp 3.000'),
          findsOneWidget);
      expect(find.textContaining(nota.transaksi.nomorNota), findsOneWidget);
      expect(await appDb.db.query('jurnal', where: "tipe_sumber = 'koreksi'"), hasLength(1));
      await tester.tap(find.widgetWithText(FilledButton, 'Setujui'));
      await settleDb(tester);
      final koreksi = (await appDb.db.query(
        'jurnal', where: 'no_bukti = ?', whereArgs: ['BUKTI-BALIK-3000'],
      )).single;
      expect(koreksi['total_debit'], 3000);
      expect(koreksi['jurnal_asal_id'], jurnalAsal);

      await tester.pumpWidget(MaterialApp(
        home: SyncReconciliationScreen(syncRepository: syncRepo),
      ));
      await settleDb(tester);
      expect(find.text('Periksa Bukti Pengembalian Retur Tempo'), findsOneWidget);
      expect(find.textContaining('BUKTI-BALIK-3000'), findsOneWidget);
      await tester.tap(find.text('Catat Hasil Pemeriksaan'));
      await tester.pumpAndSettle();
      expect(find.text('Tindakan ini hanya menyimpan catatan pemeriksaan.'),
          findsOneWidget);
      expect(await appDb.db.query('jurnal', where: "tipe_sumber = 'koreksi'"),
          hasLength(2));
    });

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
