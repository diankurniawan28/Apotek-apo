import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:apotek_app/ui/screens/sync_reconciliation_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
        authToken: 'tok',
      );

  @override
  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  }) async =>
      const SyncPairingCodeResult(
        pairingCode: 'PAIR1',
        expiresAt: '2026-12-31T12:00:00Z',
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
  }) async =>
      const SyncPushResponse(results: <SyncPushItemResult>[], latestServerSeq: 0);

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
        latestServerSeq: 0,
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
  final now = DateTime(2026, 12, 10, 9, 0);

  late AppDatabase appDb;
  late SyncRepository syncRepo;

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    syncRepo = SyncRepository(
      appDb,
      client: _NoopSyncClient(),
      clock: () => now,
      jurnalRepository: JurnalRepository(appDb, clock: () => now),
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<String> akunId(String kode) async {
    final rows = await appDb.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[kode],
      limit: 1,
    );
    return rows.first['id'] as String;
  }

  Future<void> seedKonflikPeriodeTertutup() async {
    await appDb.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-12',
      'kode': '2026-12',
      'tanggal_awal': '2026-12-01',
      'tanggal_akhir': '2026-12-31',
      'status': 'ditutup',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    await appDb.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2027-01',
      'kode': '2027-01',
      'tanggal_awal': '2027-01-01',
      'tanggal_akhir': '2027-01-31',
      'status': 'terbuka',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    final kasId = await akunId(AkunKode.kas);
    final penjualanId = await akunId(AkunKode.penjualanObat);
    await appDb.db.insert('sync_konflik', <String, Object?>{
      'id': 'konflik-ui-1',
      'tipe_konflik': 'periode_tertutup',
      'tingkat': 'sedang',
      'status': 'terbuka',
      'entitas_id': 'jurnal-asal-ui-1',
      'ringkasan': 'Jurnal JU-2026-12-A-099 untuk periode 2026-12 tiba '
          'setelah periode ditutup; menunggu periode tujuan dari APJ.',
      'detail_json': jsonEncode(<String, Object?>{
        'jurnal': <String, Object?>{
          'id': 'jurnal-asal-ui-1',
          'nomor_jurnal': 'JU-2026-12-A-099',
          'tanggal': '2026-12-15',
          'tanggal_kas': '2026-12-15',
          'waktu_posting': '2026-12-15T10:00:00.000Z',
          'tipe_sumber': 'penjualan',
          'sumber_id': 'TRX-UI-1',
          'kunci_idempoten': 'penjualan:TRX-UI-1:pendapatan',
          'jurnal_asal_id': null,
          'keterangan': 'Penjualan kas telat sync',
          'no_bukti': null,
          'jumlah_baris': 2,
          'total_debit': 12000,
          'total_kredit': 12000,
          'dibuat_oleh': 'ttk-ui',
          'created_at': '2026-12-15T10:00:00.000Z',
        },
        'peran': 'pendapatan',
        'baris': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'baris-ui-1',
            'jurnal_id': 'jurnal-asal-ui-1',
            'akun_id': kasId,
            'debit': 12000,
            'kredit': 0,
            'memo': 'Kas',
            'urutan': 1,
          },
          <String, Object?>{
            'id': 'baris-ui-2',
            'jurnal_id': 'jurnal-asal-ui-1',
            'akun_id': penjualanId,
            'debit': 0,
            'kredit': 12000,
            'memo': 'Penjualan',
            'urutan': 2,
          },
        ],
        'periode_kode': '2026-12',
      }),
      'source_device_id': 'device-lain',
      'created_at': '2026-12-20T08:00:00.000Z',
    });
  }

  void setLayarBesar(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2220);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
    'Konflik periode_tertutup: tombol repost khusus, dialog periode tujuan, '
    'jurnal ter-repost ke periode terbuka dengan tanggal_kas',
    (tester) async {
      setLayarBesar(tester);
      await seedKonflikPeriodeTertutup();

      await tester.pumpWidget(
        MaterialApp(
          home: SyncReconciliationScreen(syncRepository: syncRepo),
        ),
      );
      await tester.pumpAndSettle();

      // Tombol khusus periode_tertutup, bukan "Selesaikan Konflik Atribut".
      expect(find.text('Repost Jurnal ke Periode Terbuka'), findsOneWidget);
      expect(find.text('Selesaikan Konflik Atribut'), findsNothing);

      await tester.tap(find.text('Repost Jurnal ke Periode Terbuka'));
      await tester.pumpAndSettle();

      // Dialog khusus memuat periode tujuan terbuka.
      expect(find.text('Repost Jurnal ke Periode Terbuka'), findsWidgets);
      expect(find.text('2027-01 (s.d. 2027-01-31)'), findsOneWidget);

      // Validasi wajib: submit tanpa alasan/aktor gagal.
      await tester.tap(find.text('Repost Jurnal').last);
      await tester.pumpAndSettle();
      expect(find.text('Catatan verifikasi wajib diisi.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('reconcile_alasan_periode')),
        'Jurnal telat sync; dipindah ke periode berikutnya',
      );
      await tester.enterText(
        find.byKey(const Key('reconcile_aktor_periode')),
        'apt. Dian, S.Farm',
      );
      await tester.tap(find.text('Repost Jurnal').last);
      await tester.pumpAndSettle();

      // Dialog tertutup, konflik selesai, dan jurnal benar-benar repost.
      expect(find.byType(AlertDialog), findsNothing);
      expect(await syncRepo.countOpenConflicts(), 0);
      final repost = await appDb.db.query(
        'jurnal',
        where: 'kunci_idempoten = ?',
        whereArgs: <Object?>['koreksi:jurnal-asal-ui-1:2027-01'],
      );
      expect(repost, hasLength(1));
      expect(repost.first['tipe_sumber'], 'koreksi');
      expect(repost.first['tanggal'], '2027-01-15');
      // Perbaikan patch v0.6.1 terbukti dari jalur UI: tanggal_kas terbawa.
      expect(repost.first['tanggal_kas'], '2027-01-15');
      expect(repost.first['total_debit'], 12000);
      expect(repost.first['total_kredit'], 12000);
      final baris = await appDb.db.rawQuery(
        'SELECT * FROM jurnal_baris WHERE jurnal_id = ?',
        <Object?>[repost.first['id']],
      );
      expect(baris, hasLength(2));
    },
  );

  testWidgets(
    'Tanpa periode terbuka: dialog menampilkan peringatan dan tombol repost nonaktif',
    (tester) async {
      setLayarBesar(tester);
      // Seed konflik tanpa periode 2027-01 terbuka: buang periode terbuka
      // dengan mengubah statusnya menjadi menunggu_konfirmasi.
      await seedKonflikPeriodeTertutup();
      await appDb.db.update(
        'periode_akuntansi',
        <String, Object?>{'status': 'menunggu_konfirmasi'},
        where: 'id = ?',
        whereArgs: <Object?>['periode-2027-01'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SyncReconciliationScreen(syncRepository: syncRepo),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Repost Jurnal ke Periode Terbuka'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Tidak ada periode terbuka'), findsOneWidget);
      final tombol = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Repost Jurnal'),
      );
      expect(tombol.onPressed, isNull);
    },
  );
}
