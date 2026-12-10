import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Patch v0.6.1 (audit pasca-rilis v0.6.0, main 3036aa1):
/// 1. Repost koreksi periode tertutup membawa tanggal_kas (arus kas).
/// 2. Void Tempo setelah bayar: refund Kas/Bank memakai tanggalKas = tanggal void.
/// 3. Event periode_diminta_tutup lama tidak menurunkan periode yang sudah ditutup.
/// Plus sync v9 minimal: jurnal_posted idempoten dan konflik periode_tertutup.
class _InMemorySyncHub {
  final List<Map<String, Object?>> _events = <Map<String, Object?>>[];
  final Map<String, int> _seqById = <String, int>{};
  final Map<String, String> _pairingCodes = <String, String>{};
  int _nextToken = 1;
  int _nextDeviceIdx = 1;

  int injectEvent({
    required String eventType,
    required String sourceDeviceId,
    required Map<String, Object?> payload,
    String? eventId,
    String? aggregateType,
    String? aggregateId,
  }) {
    final id = eventId ?? 'ev-${_events.length + 1}';
    final existing = _seqById[id];
    if (existing != null) return existing;
    final seq = _events.length + 1;
    _seqById[id] = seq;
    _events.add(<String, Object?>{
      'server_seq': seq,
      'event_id': id,
      'source_device_id': sourceDeviceId,
      'aggregate_type': aggregateType ?? 'jurnal',
      'aggregate_id': aggregateId ?? id,
      'event_type': eventType,
      'hlc_timestamp': '1765335600000-0000-A',
      'payload': payload,
      'created_at': '2026-12-10T03:00:00Z',
      'received_at': '2026-12-10T03:00:00Z',
    });
    return seq;
  }

  SyncPairingResult bootstrap({required String deviceId}) {
    return SyncPairingResult(
      deviceId: deviceId,
      deviceCode: 'A',
      deviceRole: DeviceRole.utama,
      authToken: 'tok-${_nextToken++}',
    );
  }

  SyncPairingCodeResult createPairingCode() {
    final code = 'PAIR${100 + _pairingCodes.length}';
    _pairingCodes[code] = 'open';
    return SyncPairingCodeResult(
      pairingCode: code,
      expiresAt: '2026-12-31T12:00:00Z',
    );
  }

  SyncPairingResult claimPairingCode({
    required String pairingCode,
    required String deviceId,
  }) {
    final upper = pairingCode.trim().toUpperCase();
    if (_pairingCodes[upper] != 'open') {
      throw const SyncClientException(
        'Kode pairing tidak valid.',
        statusCode: 400,
      );
    }
    _pairingCodes[upper] = 'used';
    final code = String.fromCharCode(65 + _nextDeviceIdx++);
    return SyncPairingResult(
      deviceId: deviceId,
      deviceCode: code,
      deviceRole: DeviceRole.pendamping,
      authToken: 'tok-${_nextToken++}',
    );
  }

  SyncPushResponse pushEvents(List<Map<String, Object?>> events) {
    final results = <SyncPushItemResult>[];
    for (final ev in events) {
      final id = ev['event_id'] as String;
      final existingSeq = _seqById[id];
      if (existingSeq != null) {
        results.add(
          SyncPushItemResult(
            eventId: id,
            serverSeq: existingSeq,
            status: 'duplicate',
          ),
        );
      } else {
        final seq = _events.length + 1;
        _seqById[id] = seq;
        _events.add(<String, Object?>{
          'server_seq': seq,
          'event_id': id,
          'source_device_id': ev['source_device_id'],
          'aggregate_type': ev['aggregate_type'],
          'aggregate_id': ev['aggregate_id'],
          'event_type': ev['event_type'],
          'hlc_timestamp': ev['hlc_timestamp'],
          'payload': ev['payload'],
          'created_at': ev['created_at'] ?? '2026-12-10T03:00:00Z',
          'received_at': '2026-12-10T03:00:00Z',
        });
        results.add(
          SyncPushItemResult(eventId: id, serverSeq: seq, status: 'inserted'),
        );
      }
    }
    return SyncPushResponse(results: results, latestServerSeq: _events.length);
  }

  SyncPullResponse pullEvents({required int sinceSeq, int limit = 100}) {
    final slice = _events
        .where((e) => (e['server_seq'] as int) > sinceSeq)
        .take(limit)
        .map(SyncPullEvent.fromJson)
        .toList();
    final nextSeq = slice.isEmpty ? sinceSeq : slice.last.serverSeq;
    return SyncPullResponse(
      events: slice,
      nextSeq: nextSeq,
      latestServerSeq: _events.length,
      hasMore: nextSeq < _events.length,
    );
  }
}

class _HubClient implements SyncApiClient {
  _HubClient(this.hub);

  final _InMemorySyncHub hub;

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
      hub.bootstrap(deviceId: deviceId);

  @override
  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  }) async =>
      hub.createPairingCode();

  @override
  Future<SyncPairingResult> claimPairingCode({
    required String serverUrl,
    required String pairingCode,
    required String deviceId,
    required String deviceName,
  }) async =>
      hub.claimPairingCode(pairingCode: pairingCode, deviceId: deviceId);

  @override
  Future<SyncPushResponse> pushEvents({
    required String serverUrl,
    required String authToken,
    required List<Map<String, Object?>> events,
  }) async =>
      hub.pushEvents(events);

  @override
  Future<SyncPullResponse> pullEvents({
    required String serverUrl,
    required String authToken,
    required int sinceSeq,
    int limit = 100,
  }) async =>
      hub.pullEvents(sinceSeq: sinceSeq, limit: limit);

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

  Future<(
    AppDatabase,
    JurnalRepository,
    SyncRepository,
    _InMemorySyncHub,
    String,
  )> makeCompanion({
    required String namaDb,
  }) async {
    final hub = _InMemorySyncHub();
    final utama = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    final pendamping = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    final jurnalUtama = JurnalRepository(utama, clock: () => now);
    final syncUtama = SyncRepository(
      utama,
      client: _HubClient(hub),
      clock: () => now,
      jurnalRepository: jurnalUtama,
    );
    await syncUtama.bootstrapAsPrimary(
      serverUrl: 'https://apotek-sync.tailnet.ts.net',
      bootstrapSecret: 'rahasia-uji',
      deviceName: 'Utama',
    );
    final pcode = await syncUtama.createPairingCode();
    final jurnalPendamping = JurnalRepository(pendamping, clock: () => now);
    final syncPendamping = SyncRepository(
      pendamping,
      client: _HubClient(hub),
      clock: () => now,
      jurnalRepository: jurnalPendamping,
    );
    await syncPendamping.claimAsCompanion(
      serverUrl: 'https://apotek-sync.tailnet.ts.net',
      pairingCode: pcode.pairingCode,
      deviceName: namaDb,
    );
    final deviceIdUtama = (await syncUtama.getSyncState()).deviceId;
    addTearDown(utama.close);
    addTearDown(pendamping.close);
    return (pendamping, jurnalPendamping, syncPendamping, hub, deviceIdUtama);
  }

  test('Patch 1: repost koreksi periode tertutup membawa tanggal_kas', () async {
    final (pendamping, _, syncPendamping, hub, deviceIdUtama) =
        await makeCompanion(namaDb: 'Pendamping');
    // Periode 2026-12 sudah ditutup; 2027-01 terbuka sebagai tujuan repost.
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-12',
      'kode': '2026-12',
      'tanggal_awal': '2026-12-01',
      'tanggal_akhir': '2026-12-31',
      'status': 'ditutup',
      'ditutup_pada': '2027-01-05T08:00:00.000Z',
      'ditutup_oleh': 'apj-uji',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2027-01',
      'kode': '2027-01',
      'tanggal_awal': '2027-01-01',
      'tanggal_akhir': '2027-01-31',
      'status': 'terbuka',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    final akunKas = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.kas],
      limit: 1,
    );
    final akunPenjualan = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.penjualanObat],
      limit: 1,
    );
    const barisId1 = 'baris-asal-1';
    const barisId2 = 'baris-asal-2';
    hub.injectEvent(
      eventType: 'jurnal_posted',
      sourceDeviceId: deviceIdUtama,
      eventId: 'ev-jurnal-kas-telat',
      payload: <String, Object?>{
        'jurnal': <String, Object?>{
          'id': 'jurnal-asal-1',
          'nomor_jurnal': 'JU-2026-12-A-099',
          'tanggal': '2026-12-15',
          'tanggal_kas': '2026-12-15',
          'waktu_posting': '2026-12-15T10:00:00.000Z',
          'tipe_sumber': 'penjualan',
          'sumber_id': 'TRX-UJI-1',
          'kunci_idempoten': 'penjualan:TRX-UJI-1:pendapatan',
          'jurnal_asal_id': null,
          'keterangan': 'Penjualan Tempo tunai',
          'no_bukti': null,
          'jumlah_baris': 2,
          'total_debit': 10000,
          'total_kredit': 10000,
          'dibuat_oleh': 'ttk-uji',
          'created_at': '2026-12-15T10:00:00.000Z',
        },
        'peran': 'pendapatan',
        'baris': <Map<String, Object?>>[
          <String, Object?>{
            'id': barisId1,
            'jurnal_id': 'jurnal-asal-1',
            'akun_id': akunKas.first['id'],
            'debit': 10000,
            'kredit': 0,
            'memo': 'Kas diterima',
            'urutan': 1,
          },
          <String, Object?>{
            'id': barisId2,
            'jurnal_id': 'jurnal-asal-1',
            'akun_id': akunPenjualan.first['id'],
            'debit': 0,
            'kredit': 10000,
            'memo': 'Penjualan',
            'urutan': 2,
          },
        ],
      },
    );
    final res1 = await syncPendamping.syncNow();
    expect(res1.appliedCount, 1);

    final konflik = await syncPendamping.listConflicts();
    final tiket = konflik
        .where((c) => c.tipeKonflik == TipeKonflikSync.periodeTertutup)
        .toList();
    expect(tiket, hasLength(1));
    expect(
      await pendamping.db.query(
        'jurnal',
        where: 'kunci_idempoten = ?',
        whereArgs: <Object?>['penjualan:TRX-UJI-1:pendapatan'],
      ),
      isEmpty,
    );

    await syncPendamping.selesaikanKonflikPeriodeTertutup(
      konflikId: tiket.first.id,
      periodeTujuanId: 'periode-2027-01',
      alasanRekonsiliasi: 'Repost ke periode berikutnya',
      aktorId: 'apj-uji',
    );
    final repost = await pendamping.db.query(
      'jurnal',
      where: 'kunci_idempoten = ?',
      whereArgs: <Object?>['koreksi:jurnal-asal-1:2027-01'],
    );
    expect(repost, hasLength(1));
    expect(repost.first['tanggal'], '2027-01-15');
    // Patch v0.6.1: tanggal_kas tidak hilang saat repost; arus kas
    // koreksi masuk periode tujuan, bukan mengambang tanpa tanggal kas.
    expect(repost.first['tanggal_kas'], '2027-01-15');
    expect(repost.first['total_debit'], 10000);
    expect(repost.first['total_kredit'], 10000);
    final barisRepost = await pendamping.db.rawQuery(
      'SELECT * FROM jurnal_baris WHERE jurnal_id = ?',
      <Object?>[repost.first['id']],
    );
    expect(barisRepost, hasLength(2));
  });

  test('Patch 1b: repost tanpa tanggal_kas tetap tidak mengarang tanggal kas',
      () async {
    final (pendamping, _, syncPendamping, hub, deviceIdUtama) =
        await makeCompanion(namaDb: 'Pendamping');
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-12',
      'kode': '2026-12',
      'tanggal_awal': '2026-12-01',
      'tanggal_akhir': '2026-12-31',
      'status': 'ditutup',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2027-01',
      'kode': '2027-01',
      'tanggal_awal': '2027-01-01',
      'tanggal_akhir': '2027-01-31',
      'status': 'terbuka',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    final akunPiutang = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.piutang],
      limit: 1,
    );
    final akunPenjualan = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.penjualanObat],
      limit: 1,
    );
    hub.injectEvent(
      eventType: 'jurnal_posted',
      sourceDeviceId: deviceIdUtama,
      eventId: 'ev-jurnal-piutang-telat',
      payload: <String, Object?>{
        'jurnal': <String, Object?>{
          'id': 'jurnal-asal-2',
          'nomor_jurnal': 'JU-2026-12-A-100',
          'tanggal': '2026-12-20',
          'tanggal_kas': null,
          'waktu_posting': '2026-12-20T10:00:00.000Z',
          'tipe_sumber': 'penjualan',
          'sumber_id': 'TRX-UJI-2',
          'kunci_idempoten': 'penjualan:TRX-UJI-2:pendapatan',
          'jurnal_asal_id': null,
          'keterangan': 'Penjualan Tempo',
          'no_bukti': null,
          'jumlah_baris': 2,
          'total_debit': 25000,
          'total_kredit': 25000,
          'dibuat_oleh': 'ttk-uji',
          'created_at': '2026-12-20T10:00:00.000Z',
        },
        'peran': 'pendapatan',
        'baris': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'baris-asal-3',
            'jurnal_id': 'jurnal-asal-2',
            'akun_id': akunPiutang.first['id'],
            'debit': 25000,
            'kredit': 0,
            'memo': 'Piutang',
            'urutan': 1,
          },
          <String, Object?>{
            'id': 'baris-asal-4',
            'jurnal_id': 'jurnal-asal-2',
            'akun_id': akunPenjualan.first['id'],
            'debit': 0,
            'kredit': 25000,
            'memo': 'Penjualan',
            'urutan': 2,
          },
        ],
      },
    );
    await syncPendamping.syncNow();
    final konflik = await syncPendamping.listConflicts();
    final tiket = konflik
        .where((c) => c.tipeKonflik == TipeKonflikSync.periodeTertutup)
        .single;
    await syncPendamping.selesaikanKonflikPeriodeTertutup(
      konflikId: tiket.id,
      periodeTujuanId: 'periode-2027-01',
      alasanRekonsiliasi: 'Repost',
      aktorId: 'apj-uji',
    );
    final repost = await pendamping.db.query(
      'jurnal',
      where: 'kunci_idempoten = ?',
      whereArgs: <Object?>['koreksi:jurnal-asal-2:2027-01'],
    );
    expect(repost, hasLength(1));
    // Jurnal asal tanpa kas: repost juga tanpa tanggal kas, tanpa arus kas palsu.
    expect(repost.first['tanggal_kas'], isNull);
  });

  test('Patch 2: refund Kas/Bank saat void Tempo lunas membawa tanggalKas',
      () async {
    final pendamping = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(pendamping.close);
    final jurnalRepo = JurnalRepository(pendamping, clock: () => now);
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-12',
      'kode': '2026-12',
      'tanggal_awal': '2026-12-01',
      'tanggal_akhir': '2026-12-31',
      'status': 'terbuka',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    await pendamping.db.transaction((txn) async {
      await jurnalRepo.postInTxn(
        txn,
        tipeSumber: 'penjualan',
        sumberId: 'TRX-VOID-1',
        peran: 'pendapatan',
        tanggal: '2026-12-01',
        baris: <JurnalBarisInput>[
          const JurnalBarisInput(
            kodeAkun: AkunKode.piutang,
            debit: 10000,
            memo: 'Piutang tempo',
          ),
          const JurnalBarisInput(
            kodeAkun: AkunKode.penjualanObat,
            kredit: 10000,
            memo: 'Penjualan',
          ),
        ],
      );
    });
    // Void setelah pelunasan: sisa piutang 0, seluruh nilai refund ke Kas.
    await pendamping.db.transaction((txn) async {
      final id = await jurnalRepo.postVoidPendapatanSetelahBayarInTxn(
        txn,
        sumberId: 'TRX-VOID-1',
        tanggal: '2026-12-10',
        sisaPiutang: 0,
        kodeAkunRefund: AkunKode.kas,
      );
      expect(id, isNotNull);
    });
    final voidJurnal = await pendamping.db.query(
      'jurnal',
      where: "tipe_sumber = 'void_penjualan' AND sumber_id = ?",
      whereArgs: <Object?>['TRX-VOID-1'],
    );
    expect(voidJurnal, hasLength(1));
    // Patch v0.6.1: refund ke Kas adalah arus kas hari void.
    expect(voidJurnal.first['tanggal_kas'], '2026-12-10');
  });

  test('Patch 2b: refund ke Saldo Pelanggan tanpa tanggalKas (tanpa arus kas)',
      () async {
    final pendamping = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(pendamping.close);
    final jurnalRepo = JurnalRepository(pendamping, clock: () => now);
    await pendamping.db.transaction((txn) async {
      await jurnalRepo.postInTxn(
        txn,
        tipeSumber: 'penjualan',
        sumberId: 'TRX-VOID-2',
        peran: 'pendapatan',
        tanggal: '2026-12-05',
        baris: <JurnalBarisInput>[
          const JurnalBarisInput(
            kodeAkun: AkunKode.piutang,
            debit: 40000,
            memo: 'Piutang tempo',
          ),
          const JurnalBarisInput(
            kodeAkun: AkunKode.penjualanObat,
            kredit: 40000,
            memo: 'Penjualan',
          ),
        ],
      );
      await jurnalRepo.postVoidPendapatanSetelahBayarInTxn(
        txn,
        sumberId: 'TRX-VOID-2',
        tanggal: '2026-12-10',
        sisaPiutang: 10000,
        kodeAkunRefund: AkunKode.saldoPelanggan,
        keterangan: 'Sebagian ke saldo pelanggan',
      );
    });
    final voidJurnal = await pendamping.db.query(
      'jurnal',
      where: "tipe_sumber = 'void_penjualan' AND sumber_id = ?",
      whereArgs: <Object?>['TRX-VOID-2'],
    );
    expect(voidJurnal, hasLength(1));
    // Saldo Pelanggan bukan kas: pergerakan tidak boleh dihitung arus kas.
    expect(voidJurnal.first['tanggal_kas'], isNull);
  });

  test('Patch 3: periode_diminta_tutup diabaikan bila periode sudah ditutup',
      () async {
    final (pendamping, _, syncPendamping, hub, deviceIdUtama) =
        await makeCompanion(namaDb: 'Pendamping');
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-11',
      'kode': '2026-11',
      'tanggal_awal': '2026-11-01',
      'tanggal_akhir': '2026-11-30',
      'status': 'ditutup',
      'ditutup_pada': '2026-12-01T08:00:00.000Z',
      'ditutup_oleh': 'apj-uji',
      'created_at': '2026-11-01T00:00:00.000Z',
    });
    hub.injectEvent(
      eventType: 'periode_diminta_tutup',
      sourceDeviceId: deviceIdUtama,
      aggregateType: 'periode',
      aggregateId: 'periode-2026-11',
      eventId: 'ev-periode-minta-tutup-lama',
      payload: <String, Object?>{
        'periode_id': 'periode-2026-11',
        'kode': '2026-11',
        'diminta_tutup_pada': '2026-11-30T23:00:00.000Z',
      },
    );
    await syncPendamping.syncNow();
    final periode = await pendamping.db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>['periode-2026-11'],
    );
    expect(periode.single['status'], 'ditutup');
    // ditutup_pada tidak boleh tersentuh event lama.
    expect(periode.single['ditutup_pada'], '2026-12-01T08:00:00.000Z');
    expect(periode.single['diminta_tutup_pada'], isNull);
    // Tidak ada baris konfirmasi lokal yang dibuat ulang.
    expect(
      await pendamping.db.query(
        'periode_tutup_konfirmasi',
        where: 'periode_id = ?',
        whereArgs: <Object?>['periode-2026-11'],
      ),
      isEmpty,
    );
  });

  test('Patch 3b: periode terbuka tetap diturunkan ke menunggu_konfirmasi',
      () async {
    final (pendamping, _, syncPendamping, hub, deviceIdUtama) =
        await makeCompanion(namaDb: 'Pendamping');
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-10',
      'kode': '2026-10',
      'tanggal_awal': '2026-10-01',
      'tanggal_akhir': '2026-10-31',
      'status': 'terbuka',
      'created_at': '2026-10-01T00:00:00.000Z',
    });
    hub.injectEvent(
      eventType: 'periode_diminta_tutup',
      sourceDeviceId: deviceIdUtama,
      aggregateType: 'periode',
      aggregateId: 'periode-2026-10',
      eventId: 'ev-periode-minta-tutup-aktif',
      payload: <String, Object?>{
        'periode_id': 'periode-2026-10',
        'kode': '2026-10',
        'diminta_tutup_pada': '2026-11-01T08:00:00.000Z',
      },
    );
    await syncPendamping.syncNow();
    final periode = await pendamping.db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>['periode-2026-10'],
    );
    // Perilaku lama yang benar tetap: event aktif menurunkan status.
    expect(periode.single['status'], 'menunggu_konfirmasi');
    expect(
      periode.single['diminta_tutup_pada'],
      '2026-11-01T08:00:00.000Z',
    );
  });

  test('Sync v9: jurnal_posted idempoten, event dobel tidak menggandakan',
      () async {
    final (pendamping, _, syncPendamping, hub, deviceIdUtama) =
        await makeCompanion(namaDb: 'Pendamping');
    final akunKas = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.kas],
      limit: 1,
    );
    final akunPenjualan = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.penjualanObat],
      limit: 1,
    );
    Map<String, Object?> payload(int debit) => <String, Object?>{
          'jurnal': <String, Object?>{
            'id': 'jurnal-idem-1',
            'nomor_jurnal': 'JU-2026-12-A-101',
            'tanggal': '2026-12-08',
            'tanggal_kas': null,
            'waktu_posting': '2026-12-08T10:00:00.000Z',
            'tipe_sumber': 'penjualan',
            'sumber_id': 'TRX-IDEM-1',
            'kunci_idempoten': 'penjualan:TRX-IDEM-1:pendapatan',
            'jurnal_asal_id': null,
            'keterangan': 'Tunai',
            'no_bukti': null,
            'jumlah_baris': 2,
            'total_debit': debit,
            'total_kredit': debit,
            'dibuat_oleh': 'ttk-uji',
            'created_at': '2026-12-08T10:00:00.000Z',
          },
          'peran': 'pendapatan',
          'baris': <Map<String, Object?>>[
            <String, Object?>{
              'id': 'baris-idem-1',
              'jurnal_id': 'jurnal-idem-1',
              'akun_id': akunKas.first['id'],
              'debit': debit,
              'kredit': 0,
              'memo': 'Kas',
              'urutan': 1,
            },
            <String, Object?>{
              'id': 'baris-idem-2',
              'jurnal_id': 'jurnal-idem-1',
              'akun_id': akunPenjualan.first['id'],
              'debit': 0,
              'kredit': debit,
              'memo': 'Penjualan',
              'urutan': 2,
            },
          ],
        };
    hub.injectEvent(
      eventType: 'jurnal_posted',
      sourceDeviceId: deviceIdUtama,
      eventId: 'ev-jurnal-idem-1',
      payload: payload(15000),
    );
    await syncPendamping.syncNow();
    // Event dobel: event_id sama (idempotensi level event).
    hub.injectEvent(
      eventType: 'jurnal_posted',
      sourceDeviceId: deviceIdUtama,
      eventId: 'ev-jurnal-idem-1',
      payload: payload(15000),
    );
    final res2 = await syncPendamping.syncNow();
    expect(res2.appliedCount, 0);
    // Event beda id, kunci idempoten sama (retransmisi server).
    hub.injectEvent(
      eventType: 'jurnal_posted',
      sourceDeviceId: deviceIdUtama,
      eventId: 'ev-jurnal-idem-1-retransmisi',
      payload: payload(15000),
    );
    await syncPendamping.syncNow();
    expect(
      await pendamping.db.query(
        'jurnal',
        where: 'kunci_idempoten = ?',
        whereArgs: <Object?>['penjualan:TRX-IDEM-1:pendapatan'],
      ),
      hasLength(1),
    );
    expect(
      await pendamping.db.query(
        'jurnal_baris',
        where: 'jurnal_id = ?',
        whereArgs: <Object?>['jurnal-idem-1'],
      ),
      hasLength(2),
    );
  });

  test('Sync v9: jurnal_posted ke periode tertutup jadi konflik periode_tertutup',
      () async {
    final (pendamping, _, syncPendamping, hub, deviceIdUtama) =
        await makeCompanion(namaDb: 'Pendamping');
    await pendamping.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-2026-12',
      'kode': '2026-12',
      'tanggal_awal': '2026-12-01',
      'tanggal_akhir': '2026-12-31',
      'status': 'ditutup',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    final akunKas = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.kas],
      limit: 1,
    );
    final akunPenjualan = await pendamping.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[AkunKode.penjualanObat],
      limit: 1,
    );
    hub.injectEvent(
      eventType: 'jurnal_posted',
      sourceDeviceId: deviceIdUtama,
      eventId: 'ev-jurnal-telat-1',
      payload: <String, Object?>{
        'jurnal': <String, Object?>{
          'id': 'jurnal-telat-1',
          'nomor_jurnal': 'JU-2026-12-A-102',
          'tanggal': '2026-12-25',
          'tanggal_kas': '2026-12-25',
          'waktu_posting': '2026-12-25T10:00:00.000Z',
          'tipe_sumber': 'penjualan',
          'sumber_id': 'TRX-TELAT-1',
          'kunci_idempoten': 'penjualan:TRX-TELAT-1:pendapatan',
          'jurnal_asal_id': null,
          'keterangan': 'Tunai telat',
          'no_bukti': null,
          'jumlah_baris': 2,
          'total_debit': 5000,
          'total_kredit': 5000,
          'dibuat_oleh': 'ttk-uji',
          'created_at': '2026-12-25T10:00:00.000Z',
        },
        'peran': 'pendapatan',
        'baris': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'baris-telat-1',
            'jurnal_id': 'jurnal-telat-1',
            'akun_id': akunKas.first['id'],
            'debit': 5000,
            'kredit': 0,
            'memo': 'Kas',
            'urutan': 1,
          },
          <String, Object?>{
            'id': 'baris-telat-2',
            'jurnal_id': 'jurnal-telat-1',
            'akun_id': akunPenjualan.first['id'],
            'debit': 0,
            'kredit': 5000,
            'memo': 'Penjualan',
            'urutan': 2,
          },
        ],
      },
    );
    await syncPendamping.syncNow();
    // Jurnal telat tidak diposting diam-diam; ditahan sebagai konflik.
    expect(
      await pendamping.db.query(
        'jurnal',
        where: 'kunci_idempoten = ?',
        whereArgs: <Object?>['penjualan:TRX-TELAT-1:pendapatan'],
      ),
      isEmpty,
    );
    final konflik = await syncPendamping.listConflicts();
    final tiket = konflik
        .where((c) => c.tipeKonflik == TipeKonflikSync.periodeTertutup)
        .toList();
    expect(tiket, hasLength(1));
    expect(tiket.first.status, StatusKonflikSync.terbuka);
    expect(await syncPendamping.countOpenConflicts(), 1);
  });
}
