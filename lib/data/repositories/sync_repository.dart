import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/akuntansi_enums.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/enums/pembelian_enums.dart';
import '../../domain/enums/sync_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/akuntansi.dart';
import '../../domain/models/keuangan.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/sync_models.dart';
import '../../domain/utils/hlc_clock.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/sync_client.dart';
import '../db/app_database.dart';
import '../db/schema.dart';
import 'akuntansi_repository.dart';
import 'jurnal_repository.dart';
import 'konsinyasi_repository.dart';
import 'mutasi_stok_writer.dart';
import 'pengguna_repository.dart';
import 'retur_luar_shift.dart';
import 'putusan_sengketa_retur.dart';
import 'retur_tempo_refund.dart';
import 'sync_db_helper.dart';

class _PiutangRecoveryConflict extends DomainValidationException {
  const _PiutangRecoveryConflict(
    super.message, {
    required this.transaksiId,
    required this.incomingId,
    required this.localId,
  });

  final String transaksiId;
  final String incomingId;
  final String localId;
}

class _DuplikatFaktur implements Exception {
  const _DuplikatFaktur();
}

class _KonflikResep implements Exception {
  final String id;
  const _KonflikResep(this.id);
}

typedef BuktiKeluarTempo = ({
  String transaksiId, String pembayaranId, String metode, String referensi,
  int nominal, AksesLaporan apj,
});

class SyncRepository {
  SyncRepository(
    this._appDb, {
    SyncApiClient? client,
    Uuid? uuid,
    DateTime Function()? clock,
    JurnalRepository? jurnalRepository,
  })  : _client = client ?? HttpSyncClient(),
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now,
        _jurnalRepository = jurnalRepository;

  final AppDatabase _appDb;
  final SyncApiClient _client;
  final Uuid _uuid;
  final DateTime Function() _clock;

  /// Dipakai untuk menyelesaikan konflik `periode_tertutup`: jurnal telat
  /// diposting ulang ke periode tujuan yang masih terbuka.
  JurnalRepository? _jurnalRepository;

  /// Mesin jurnal belum tersedia saat repositori dibangun (mis. di uji
  /// yang membuat KeuanganRepository lebih dulu); sambungkan belakangan.
  void perbaikiJurnalRepository(JurnalRepository jurnalRepository) {
    _jurnalRepository = jurnalRepository;
  }

  Database get _db => _appDb.db;

  KonsinyasiRepository get konsinyasi =>
      KonsinyasiRepository(_appDb, clock: _clock, uuid: _uuid);

  PenggunaRepository get pengguna => PenggunaRepository(_appDb, clock: _clock);

  Future<int> countKonflikSetoranKonsinyasi() => countKonflikSetoran(_db);

  Future<SyncState> getSyncState() async {
    final existing = await getSyncStateInExecutor(_db);
    if (existing != null) return existing;
    await AppDatabase.applyV6Schema(_db, now: _clock(), uuid: _uuid);
    return (await getSyncStateInExecutor(_db))!;
  }

  Future<SyncState> updateDeviceConfig({
    String? deviceName,
    String? serverUrl,
  }) async {
    final nowIso = _clock().toUtc().toIso8601String();
    String? validatedUrl;
    if (serverUrl != null && serverUrl.trim().isNotEmpty) {
      validatedUrl = HttpSyncClient.normalizeServerUrl(serverUrl);
    }

    await _db.transaction((txn) async {
      final existing = await getSyncStateInExecutor(txn);
      final updates = <String, Object?>{'updated_at': nowIso};
      if (deviceName != null) {
        final cleanName = deviceName.trim();
        if (cleanName.isEmpty) {
          throw const DomainValidationException('Nama perangkat wajib diisi.');
        }
        updates['device_name'] = cleanName;
      }
      if (serverUrl != null) {
        updates['server_url'] = validatedUrl;
        final prevUrl = existing?.serverUrl?.trim();
        if (prevUrl != validatedUrl) {
          updates['last_pulled_seq'] = 0;
        }
      }
      await txn.update(
        'sync_state',
        updates,
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
    });
    return getSyncState();
  }

  Future<SyncHealthResponse> testConnection(String serverUrl) async {
    final normalized = HttpSyncClient.normalizeServerUrl(serverUrl);
    return _client.checkHealth(normalized);
  }

  Future<SyncState> bootstrapAsPrimary({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceName,
    String petugas = 'Owner',
  }) async {
    if (_bootstrapBerjalan) {
      throw const DomainValidationException('Tunggu pendaftaran Perangkat Utama selesai.');
    }
    _bootstrapBerjalan = true;
    try {
      final sync = _syncInFlight;
      if (sync != null) await sync;
      return await _bootstrapPrimary(
        serverUrl: serverUrl,
        bootstrapSecret: bootstrapSecret,
        deviceName: deviceName,
        petugas: petugas,
      );
    } finally {
      _bootstrapBerjalan = false;
    }
  }

  Future<SyncState> _bootstrapPrimary({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceName,
    required String petugas,
  }) async {
    final cleanSecret = bootstrapSecret.trim();
    if (cleanSecret.isEmpty) {
      throw const DomainValidationException('Bootstrap secret wajib diisi.');
    }
    final cleanName = deviceName.trim().isEmpty
        ? 'Perangkat Utama'
        : deviceName.trim();
    final normalizedUrl = HttpSyncClient.normalizeServerUrl(serverUrl);
    final current = await getSyncState();

    final res = await _client.bootstrap(
      serverUrl: normalizedUrl,
      bootstrapSecret: cleanSecret,
      deviceId: current.deviceId,
      deviceName: cleanName,
    );

    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();

    await _db.transaction((txn) async {
      await txn.update(
        'sync_state',
        <String, Object?>{
          'device_code': HlcClock.sanitizeDeviceCode(res.deviceCode),
          'device_name': cleanName,
          'device_role': res.deviceRole.dbValue,
          'batasi_terkendali_utama': 1,
          'server_url': normalizedUrl,
          'auth_token': res.authToken,
          'last_pulled_seq': 0,
          'last_sync_error': null,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
      final idSnapshot = 'init-${current.deviceId}-*';
      // Bangun ulang data awal yang pernah dikirim supaya urutan dan isinya
      // mengikuti basis data sekarang setelah Perangkat Utama terdaftar lagi.
      final snapshotTerkirim = await txn.query(
        'sync_outbox',
        columns: ['id'],
        where: 'event_id GLOB ? AND pushed_at IS NOT NULL',
        whereArgs: [idSnapshot],
        limit: 1,
      );
      if (snapshotTerkirim.isNotEmpty) {
        await txn.delete('sync_outbox', where: 'event_id GLOB ?', whereArgs: [idSnapshot]);
      }
      await _insertAuditLog(
        txn,
        waktuLog: formatWaktuMutasi(now),
        deviceId: current.deviceId,
        aksi: 'pairing_bootstrap',
        petugas: petugasFinal,
        catatan:
            'Bootstrap perangkat utama "$cleanName" (kode ${res.deviceCode}) ke $normalizedUrl',
      );
    });
    return getSyncState();
  }

  Future<SyncPairingCodeResult> createPairingCode() async {
    final state = await getSyncState();
    if (!state.isPaired) {
      throw const DomainValidationException(
        'Perangkat belum terhubung ke server sync.',
      );
    }
    if (state.deviceRole != DeviceRole.utama) {
      throw const DomainValidationException(
        'Hanya Perangkat Utama yang dapat membuat kode pairing.',
      );
    }
    return _client.createPairingCode(
      serverUrl: state.serverUrl!,
      authToken: state.authToken!,
    );
  }

  Future<SyncState> claimAsCompanion({
    required String serverUrl,
    required String pairingCode,
    required String deviceName,
    String petugas = 'Owner',
  }) async {
    final cleanCode = pairingCode.trim().toUpperCase();
    if (cleanCode.isEmpty) {
      throw const DomainValidationException('Kode pairing wajib diisi.');
    }
    final cleanName = deviceName.trim().isEmpty
        ? 'Perangkat Pendamping'
        : deviceName.trim();
    final normalizedUrl = HttpSyncClient.normalizeServerUrl(serverUrl);
    final current = await getSyncState();

    final res = await _client.claimPairingCode(
      serverUrl: normalizedUrl,
      pairingCode: cleanCode,
      deviceId: current.deviceId,
      deviceName: cleanName,
    );

    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();
    final serverChanged = current.serverUrl?.trim() != normalizedUrl;

    await _db.transaction((txn) async {
      await txn.update(
        'sync_state',
        <String, Object?>{
          'device_code': HlcClock.sanitizeDeviceCode(res.deviceCode),
          'device_name': cleanName,
          'device_role': res.deviceRole.dbValue,
          'batasi_terkendali_utama': 1,
          'server_url': normalizedUrl,
          'auth_token': res.authToken,
          if (serverChanged) 'last_pulled_seq': 0,
          'last_sync_error': null,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
      // Bila pendamping belum pernah menyimpan profil apotek sendiri,
      // turunkan updated_at baris default agar profil dari Perangkat Utama
      // selalu menang saat tarik snapshot pertama tanpa menyentuh printer lokal.
      final localPengaturanOutbox = await txn.query(
        'sync_outbox',
        columns: const <String>['event_id'],
        where: 'event_type = ?',
        whereArgs: const <Object?>['pengaturan_updated'],
        limit: 1,
      );
      if (localPengaturanOutbox.isEmpty) {
        await txn.update(
          'pengaturan_apotek',
          const <String, Object?>{'updated_at': '1970-01-01T00:00:00.000Z'},
          where: 'id = ?',
          whereArgs: const <Object?>['default'],
        );
      }
      await _insertAuditLog(
        txn,
        waktuLog: formatWaktuMutasi(now),
        deviceId: current.deviceId,
        aksi: 'pairing_claim',
        petugas: petugasFinal,
        catatan:
            'Klaim pairing perangkat pendamping "$cleanName" (kode ${res.deviceCode})',
      );
    });
    return getSyncState();
  }

  Future<List<RegisteredSyncDevice>> listRegisteredDevices() async {
    final state = await getSyncState();
    if (!state.isPaired) {
      throw const DomainValidationException(
        'Perangkat belum terhubung ke server sync.',
      );
    }
    return _client.listDevices(
      serverUrl: state.serverUrl!,
      authToken: state.authToken!,
    );
  }

  Future<void> revokeDevice(
    String targetDeviceId, {
    String petugas = 'Owner',
    String? catatan,
  }) async {
    final state = await getSyncState();
    if (!state.isPaired || state.deviceRole != DeviceRole.utama) {
      throw const DomainValidationException(
        'Hanya Perangkat Utama yang terhubung dapat mencabut perangkat lain.',
      );
    }
    await _client.revokeDevice(
      serverUrl: state.serverUrl!,
      authToken: state.authToken!,
      targetDeviceId: targetDeviceId,
    );
    final now = _clock();
    await _db.transaction((txn) async {
      await _insertAuditLog(
        txn,
        waktuLog: formatWaktuMutasi(now),
        deviceId: state.deviceId,
        aksi: 'device_revoke',
        petugas: petugas.trim().isEmpty ? 'Owner' : petugas.trim(),
        catatan: catatan?.trim().isNotEmpty == true
            ? catatan!.trim()
            : 'Cabut akses perangkat $targetDeviceId',
        detailJson: jsonEncode(<String, Object?>{
          'target_device_id': targetDeviceId,
        }),
      );
    });
  }

  Future<SyncState> setBatasiTerkendaliUtama({
    required bool batasi,
    String? namaApoteker,
    String? nomorSipa,
    String? alasan,
    String petugas = 'Owner',
  }) async {
    final cleanApj = (namaApoteker ?? '').trim();
    final cleanSipa = (nomorSipa ?? '').trim();
    final cleanAlasan = (alasan ?? '').trim();

    if (!batasi) {
      if (cleanApj.isEmpty || cleanSipa.isEmpty || cleanAlasan.isEmpty) {
        throw const DomainValidationException(
          'Buka-kunci kontrol obat terkendali pada Perangkat Pendamping wajib mengisi Nama Apoteker, Nomor SIPA, dan alasan operasional.',
        );
      }
    }

    final now = _clock();
    final nowIso = now.toIso8601String();
    final state = await getSyncState();

    await _db.transaction((txn) async {
      await txn.update(
        'sync_state',
        <String, Object?>{
          'batasi_terkendali_utama': batasi ? 1 : 0,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
      final auditEntry = await _insertAuditLog(
        txn,
        waktuLog: formatWaktuMutasi(now),
        deviceId: state.deviceId,
        aksi: batasi
            ? 'tutup_kunci_terkendali_pendamping'
            : 'buka_kunci_terkendali_pendamping',
        petugas: petugas.trim().isEmpty ? 'Owner' : petugas.trim(),
        namaApoteker: cleanApj.isEmpty ? null : cleanApj,
        nomorSipa: cleanSipa.isEmpty ? null : cleanSipa,
        catatan: cleanAlasan.isEmpty
            ? 'Aktifkan kembali kunci obat terkendali ke Perangkat Utama.'
            : cleanAlasan,
      );
      await enqueueOutboxEvent(
        txn,
        aggregateType: 'sync_audit_log',
        aggregateId: auditEntry.id,
        eventType: 'sync_audit_log_recorded',
        payload: <String, Object?>{'audit_log': auditEntry.toDbMap()},
        now: now,
        uuid: _uuid,
      );
    });

    return getSyncState();
  }

  Future<int> countPendingOutbox() async {
    if (!await hasV5SyncSchema(_db)) return 0;
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM sync_outbox WHERE pushed_at IS NULL',
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  Future<int> countOpenConflicts({bool criticalOnly = false}) async {
    return (await listConflicts(
      statusFilter: StatusKonflikSync.terbuka,
      onlyCritical: criticalOnly,
    )).length + (criticalOnly ? 0 : await countKonflikSetoranKonsinyasi());
  }

  Future<List<SyncKonflik>> listConflicts({
    StatusKonflikSync? statusFilter,
    bool onlyCritical = false,
  }) async {
    if (!await hasV5SyncSchema(_db)) return const <SyncKonflik>[];
    if (!onlyCritical) await _detectTempoOverpayments();
    final clauses = <String>[];
    final args = <Object?>[];
    if (statusFilter != null) {
      clauses.add('status = ?');
      args.add(statusFilter.dbValue);
    }
    if (onlyCritical) {
      clauses.add("tingkat = 'kritis_terkendali'");
    }
    final rows = await _db.query(
      'sync_konflik',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: "CASE WHEN status = 'terbuka' THEN 0 ELSE 1 END, created_at DESC, id DESC",
    );
    final tickets = rows.map(SyncKonflik.fromDbMap).toList();
    return statusFilter == StatusKonflikSync.terbuka
        ? tickets.where((ticket) => ticket.isTerbuka).toList()
        : tickets;
  }

  Future<SyncKonflik?> getConflictById(String id) async {
    if (!await hasV5SyncSchema(_db)) return null;
    final rows = await _db.query(
      'sync_konflik',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SyncKonflik.fromDbMap(rows.first);
  }

  Future<({int saldoAktif, int saldoKarantina})?> getBatchCurrentBalances(
    String batchId,
  ) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        COALESCE(SUM(efek_stok_aktif), 0) AS saldo_aktif,
        COALESCE(SUM(efek_stok_karantina), 0) AS saldo_karantina
      FROM mutasi_stok
      WHERE batch_id = ?
      ''',
      <Object?>[batchId],
    );
    if (rows.isEmpty) return null;
    return (
      saldoAktif: (rows.first['saldo_aktif'] as int?) ?? 0,
      saldoKarantina: (rows.first['saldo_karantina'] as int?) ?? 0,
    );
  }

  Future<List<SyncAuditLogEntry>> listAuditLogs({int limit = 50}) async {
    if (!await hasV5SyncSchema(_db)) return const <SyncAuditLogEntry>[];
    final rows = await _db.query(
      'sync_audit_log',
      orderBy: 'waktu_log DESC, id DESC',
      limit: limit,
    );
    return rows.map(SyncAuditLogEntry.fromDbMap).toList();
  }

  Future<int> enqueueInitialSnapshot() async {
    final now = _clock();
    final syncState = await getSyncState();
    final did = syncState.deviceId;
    var insertedCount = 0;

    Future<bool> enqueueIfNotExists(
      Transaction txn, {
      required String eventId,
      required String aggregateType,
      required String aggregateId,
      required String eventType,
      required Map<String, Object?> payload,
    }) async {
      final exists = await txn.rawQuery(
        'SELECT 1 FROM sync_outbox WHERE event_id = ? LIMIT 1',
        <Object?>[eventId],
      );
      if (exists.isNotEmpty) return false;
      final added = await enqueueOutboxEvent(
        txn,
        aggregateType: aggregateType,
        aggregateId: aggregateId,
        eventType: eventType,
        payload: payload,
        now: now,
        eventIdOverride: eventId,
        uuid: _uuid,
      );
      if (added != null) {
        insertedCount++;
        return true;
      }
      return false;
    }

    await _db.transaction((txn) async {
      final versi = await AppDatabase.readSchemaVersion(txn);
      final adaPenandaLuarShift = versi >= 26;

      final voidMutasiByTrx = await _matchSnapshotVoidMutations(txn);
      // 1. Pengaturan apotek (tanpa printer lokal).
      final cfgRows = await txn.query(
        'pengaturan_apotek',
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
        limit: 1,
      );
      if (cfgRows.isNotEmpty) {
        final cfgPayload = Map<String, Object?>.from(cfgRows.first)
          ..remove('printer_mac_address')
          ..remove('printer_nama')
          ..remove('auto_cut_thermal')
          ..['mode_pkp'] = 0;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-pengaturan-default',
          aggregateType: 'pengaturan_apotek',
          aggregateId: 'default',
          eventType: 'pengaturan_updated',
          payload: <String, Object?>{'pengaturan': cfgPayload},
        );
      }

      final hasV7 = await hasV7Fase4Schema(txn);
      if (hasV7) {
        // 1b. Pengguna RBAC (tanpa PIN polos & tanpa status kunci PIN lokal).
        final penggunaRows = await txn.query(
          'pengguna',
          orderBy: 'created_at ASC, id ASC',
        );
        for (final uRow in penggunaRows) {
          final uid = uRow['id'] as String;
          final sanitizedUser = Map<String, Object?>.from(uRow)
            ..remove('pin_failed_count')
            ..remove('pin_locked_until');
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-pengguna-$uid',
            aggregateType: 'pengguna',
            aggregateId: uid,
            eventType: 'pengguna_upserted',
            payload: <String, Object?>{'pengguna': sanitizedUser},
          );
        }

        // 1c. Shift kasir.
        final shiftRows = await txn.query(
          'shift_kasir',
          orderBy: 'created_at ASC, id ASC',
        );
        for (final sRow in shiftRows) {
          final sid = sRow['id'] as String;
          final isClosed = sRow['status'] == 'ditutup';
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-shift-$sid',
            aggregateType: 'shift_kasir',
            aggregateId: sid,
            eventType: isClosed ? 'shift_closed' : 'shift_opened',
            payload: <String, Object?>{'shift': Map<String, Object?>.from(sRow)},
          );
        }
      }

      final rakRows = await txn.query(
        'rak',
        orderBy: 'created_at ASC, id ASC',
      );
      for (final row in rakRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-rak-$id',
          aggregateType: 'rak',
          aggregateId: id,
          eventType: 'rak_upserted',
          payload: <String, Object?>{'rak': Map<String, Object?>.from(row)},
        );
      }

      // 2. Master obat & satuan.
      final obatRows = await txn.query(
        'obat',
        orderBy: 'created_at ASC, id ASC',
      );
      for (final oRow in obatRows) {
        final obatId = oRow['id'] as String;
        final satuanRows = await txn.query(
          'satuan_obat',
          where: 'obat_id = ?',
          whereArgs: <Object?>[obatId],
          orderBy: 'is_satuan_dasar DESC, faktor_ke_dasar ASC, nama_satuan ASC',
        );
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-obat-$obatId',
          aggregateType: 'obat',
          aggregateId: obatId,
          eventType: 'obat_upserted',
          payload: <String, Object?>{
            'obat': Map<String, Object?>.from(oRow),
            'satuan_list':
                satuanRows.map((s) => Map<String, Object?>.from(s)).toList(),
            'base_updated_at': oRow['updated_at'],
          },
        );
      }

      // 3. Supplier.
      if (hasV7) {
        // 2b. Resep non-draft + item + komunikasi (sebelum transaksi agar FK resep_id aman).
        final resepRows = await txn.query(
          'resep',
          where: "status != 'draft'",
          orderBy: 'created_at ASC, id ASC',
        );
        for (final rRow in resepRows) {
          final rid = rRow['id'] as String;
          final rItems = await txn.query(
            'resep_item',
            where: 'resep_id = ?',
            whereArgs: <Object?>[rid],
            orderBy: 'urutan_baris ASC',
          );
          final rKom = await txn.query(
            'resep_komunikasi',
            where: 'resep_id = ?',
            whereArgs: <Object?>[rid],
          );
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-resep-$rid',
            aggregateType: 'resep',
            aggregateId: rid,
            eventType: 'resep_synced',
            payload: <String, Object?>{
              if (const {'draft', 'ditangguhkan'}.contains(rRow['status']))
                'versi_draf': versiDraf(rRow, rItems),
              'resep': Map<String, Object?>.from(rRow),
              'items': rItems.map(Map<String, Object?>.from).toList(),
              'komunikasi_list': rKom.map(Map<String, Object?>.from).toList(),
            },
          );
        }
      }
      final supplierRows = await txn.query(
        'supplier',
        orderBy: 'created_at ASC, id ASC',
      );
      for (final supRow in supplierRows) {
        final supId = supRow['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-supplier-$supId',
          aggregateType: 'supplier',
          aggregateId: supId,
          eventType: 'supplier_upserted',
          payload: <String, Object?>{
            'supplier': Map<String, Object?>.from(supRow),
          },
        );
      }
      if (await hasKonsinyasiSchema(txn)) {
        final setoran = await txn.query('konsinyasi_setoran', orderBy: 'created_at, id');
        for (final row in setoran) {
          final id = row['id'] as String;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-konsinyasi-setoran-$id',
            aggregateType: 'konsinyasi_setoran',
            aggregateId: id,
            eventType: 'konsinyasi_setoran_recorded',
            payload: {
              'setoran': Map<String, Object?>.of(row)
                ..removeWhere((key, value) => key == 'tunggu_apj' && value == 0),
            },
          );
        }
      }

      if (await hasSetoranReviewSchema(txn)) {
        for (final row in await txn.query('konsinyasi_keputusan_setoran')) {
          final id = row['setoran_id'] as String;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-konsinyasi-keputusan-setoran-$id',
            aggregateType: 'konsinyasi_keputusan_setoran',
            aggregateId: id,
            eventType: 'konsinyasi_keputusan_setoran_recorded',
            payload: {
              'keputusan': Map<String, Object?>.of(row)
                ..removeWhere((key, value) => key == 'pembanding_id' && value == null),
            },
          );
        }
      }

      final akunKasRows = await txn.query(
        'akun_kas',
        orderBy: 'created_at ASC, id ASC',
      );
      for (final row in akunKasRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-akun_kas-$id',
          aggregateType: 'akun_kas',
          aggregateId: id,
          eventType: 'akun_kas_upserted',
          payload: <String, Object?>{
            'akun_kas': Map<String, Object?>.from(row),
          },
        );
      }

      final absensiRows = await txn.query(
        'absensi',
        orderBy: 'tanggal ASC, id ASC',
      );
      for (final row in absensiRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-absensi-$id',
          aggregateType: 'absensi',
          aggregateId: id,
          eventType: 'absensi_upserted',
          payload: <String, Object?>{
            'absensi': Map<String, Object?>.from(row),
          },
        );
      }

      final jadwalRows = await txn.query(
        'jadwal_shift',
        orderBy: 'tanggal ASC, id ASC',
      );
      for (final row in jadwalRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-jadwal-$id',
          aggregateType: 'jadwal_shift',
          aggregateId: id,
          eventType: 'jadwal_shift_upserted',
          payload: <String, Object?>{
            'jadwal': Map<String, Object?>.from(row),
          },
        );
      }

      final targetRows = await txn.query(
        'target_penjualan',
        orderBy: 'periode ASC, id ASC',
      );
      for (final row in targetRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-target-$id',
          aggregateType: 'target_penjualan',
          aggregateId: id,
          eventType: 'target_penjualan_upserted',
          payload: <String, Object?>{
            'target': Map<String, Object?>.from(row),
          },
        );
      }

      final memberRows = await txn.query(
        'member',
        orderBy: 'created_at ASC, id ASC',
      );
      for (final row in memberRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-member-$id',
          aggregateType: 'member',
          aggregateId: id,
          eventType: 'member_upserted',
          payload: <String, Object?>{
            'member': Map<String, Object?>.from(row),
          },
        );
      }

      final poinRows = await txn.query(
        'member_poin_mutasi',
        orderBy: 'waktu ASC, id ASC',
      );
      for (final row in poinRows) {
        final id = row['id'] as String;
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-member-poin-$id',
          aggregateType: 'member_poin_mutasi',
          aggregateId: id,
          eventType: 'member_poin_recorded',
          payload: <String, Object?>{
            'mutasi': Map<String, Object?>.from(row),
          },
        );
      }

      // 4. Surat Pesanan non-draft.
      final spRows = await txn.query(
        'surat_pesanan',
        where: "status_sp != 'draft'",
        orderBy: 'created_at ASC, id ASC',
      );
      for (final spRow in spRows) {
        final spId = spRow['id'] as String;
        final spItems = await txn.query(
          'surat_pesanan_item',
          where: 'surat_pesanan_id = ?',
          whereArgs: <Object?>[spId],
          orderBy: 'urutan_baris ASC, id ASC',
        );
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-sp-$spId',
          aggregateType: 'surat_pesanan',
          aggregateId: spId,
          eventType: 'surat_pesanan_synced',
          payload: <String, Object?>{
            'surat_pesanan': Map<String, Object?>.from(spRow),
            'items':
                spItems.map((it) => Map<String, Object?>.from(it)).toList(),
          },
        );
      }

      // 5. Header batch + mutasi masuk standalone (mis. saldo_awal) lebih dulu.
      //    Mutasi keluar standalone & status dimusnahkan_lot ditunda ke langkah 9
      //    setelah seluruh sumber penambahan stok (pembelian, SO) terkirim (F3a).
      final batchRows = await txn.query(
        'batch_obat',
        orderBy: 'created_at ASC, id ASC',
      );
      final deferredOutMutasiByBatch = <String, List<Map<String, Object?>>>{};
      final deferredFinalBatches = <String, Map<String, Object?>>{};
      for (final bRow in batchRows) {
        final batchId = bRow['id'] as String;
        final mutasiRows = await txn.rawQuery(
          '''
          SELECT *
          FROM mutasi_stok
          WHERE batch_id = ?
            AND (jenis_ref IS NULL OR jenis_ref NOT IN (
              'faktur_pbf', 'batal_faktur_pbf', 'transaksi',
              'void_transaksi', 'retur_penjualan', 'stok_opname',
              'rekonsiliasi_sync'
            ))
          ORDER BY waktu_mutasi ASC, hlc_timestamp ASC, id ASC
          ''',
          <Object?>[batchId],
        );
        final inflowMutasi = <Map<String, Object?>>[];
        final outflowMutasi = <Map<String, Object?>>[];
        for (final m in mutasiRows) {
          final mutMap = Map<String, Object?>.from(m);
          final efekAktif = (mutMap['efek_stok_aktif'] as int?) ?? 0;
          final efekKarantina = (mutMap['efek_stok_karantina'] as int?) ?? 0;
          if (efekAktif > 0 || (efekAktif == 0 && efekKarantina > 0)) {
            inflowMutasi.add(mutMap);
          } else {
            outflowMutasi.add(mutMap);
          }
        }

        final finalStatus = (bRow['status_batch'] as String?) ?? 'aktif';
        final isDestroyedStatus = finalStatus == 'dimusnahkan_lot' ||
            finalStatus == 'dimusnahkan';
        final initialBatchPayload = Map<String, Object?>.from(bRow);
        if (isDestroyedStatus) {
          // Tahan status dimusnahkan_lot sampai mutasi pemusnahan+BAP tiba di langkah 9.
          initialBatchPayload['status_batch'] = 'aktif';
          deferredFinalBatches[batchId] = Map<String, Object?>.from(bRow);
        }
        if (outflowMutasi.isNotEmpty) {
          deferredOutMutasiByBatch[batchId] = outflowMutasi;
          deferredFinalBatches.putIfAbsent(
            batchId,
            () => Map<String, Object?>.from(bRow),
          );
        }

        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-batch-$batchId',
          aggregateType: 'batch_obat',
          aggregateId: batchId,
          eventType: 'batch_snapshot_synced',
          payload: <String, Object?>{
            'batch': initialBatchPayload,
            'mutasi_list': inflowMutasi,
          },
        );
      }

      // 6. Pembelian non-draft.
      final pbRows = await txn.query(
        'pembelian',
        where: "status_faktur != 'draft'",
        orderBy: 'created_at ASC, id ASC',
      );
      for (final pbRow in pbRows) {
        final pbId = pbRow['id'] as String;
        final statusFaktur = pbRow['status_faktur'] as String;
        final pbItems = await txn.query(
          'pembelian_item',
          where: 'pembelian_id = ?',
          whereArgs: <Object?>[pbId],
          orderBy: 'urutan_baris ASC, id ASC',
        );

        final postMutIds = pbItems
            .map((it) => it['mutasi_stok_id'] as String?)
            .whereType<String>()
            .toList();
        final postMutRows = postMutIds.isEmpty
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'mutasi_stok',
                where:
                    'id IN (${List<String>.filled(postMutIds.length, '?').join(',')})',
                whereArgs: postMutIds,
                orderBy: 'hlc_timestamp ASC, id ASC',
              );

        final batchIds = pbItems
            .map((it) => it['batch_id'] as String?)
            .whereType<String>()
            .toSet()
            .toList();
        final pbBatches = batchIds.isEmpty
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'batch_obat',
                where:
                    'id IN (${List<String>.filled(batchIds.length, '?').join(',')})',
                whereArgs: batchIds,
              );

        final postedHeader = Map<String, Object?>.from(pbRow)
          ..['status_faktur'] = 'diposting'
          ..['dibatalkan_pada'] = null
          ..['alasan_batal'] = null
          ..['dibatalkan_oleh'] = null;
        final postedItems = pbItems
            .map(
              (it) => Map<String, Object?>.from(it)
                ..['mutasi_reversal_id'] = null,
            )
            .toList();

        final safePbBatches = pbBatches.map((b) {
          final copy = Map<String, Object?>.from(b);
          final st = (copy['status_batch'] as String?) ?? 'aktif';
          if (st == 'dimusnahkan_lot' || st == 'dimusnahkan') {
            copy['status_batch'] = 'aktif';
          }
          return copy;
        }).toList();

        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-pb-$pbId',
          aggregateType: 'pembelian',
          aggregateId: pbId,
          eventType: 'pembelian_posted',
          payload: <String, Object?>{
            'pembelian': postedHeader,
            'items': postedItems,
            'batches': safePbBatches,
            'mutasi_list':
                postMutRows.map((m) => Map<String, Object?>.from(m)).toList(),
            'is_snapshot': true,
          },
        );

        if (statusFaktur == 'diposting' &&
            pbRow['status_pembayaran'] ==
                StatusPembayaranPembelian.lunas.dbValue) {
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-pb-lunas-$pbId',
            aggregateType: 'pembelian',
            aggregateId: pbId,
            eventType: 'pembelian_dilunasi',
            payload: <String, Object?>{
              'pembelian_id': pbId,
              'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
              'tanggal_lunas': pbRow['tanggal_lunas'],
              'catatan_pelunasan': pbRow['catatan_pelunasan'],
              'updated_at': pbRow['updated_at'],
              'is_snapshot': true,
            },
          );
        }

        if (statusFaktur == 'dibatalkan') {
          final revMutIds = pbItems
              .map((it) => it['mutasi_reversal_id'] as String?)
              .whereType<String>()
              .toList();
          final revMutRows = revMutIds.isEmpty
              ? const <Map<String, Object?>>[]
              : await txn.query(
                  'mutasi_stok',
                  where:
                      'id IN (${List<String>.filled(revMutIds.length, '?').join(',')})',
                  whereArgs: revMutIds,
                );
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-pb-rev-$pbId',
            aggregateType: 'pembelian',
            aggregateId: pbId,
            eventType: 'pembelian_reversed',
            payload: <String, Object?>{
              'pembelian_id': pbId,
              'dibatalkan_pada': pbRow['dibatalkan_pada'],
              'alasan_batal': pbRow['alasan_batal'],
              'dibatalkan_oleh': pbRow['dibatalkan_oleh'],
              'updated_at': pbRow['updated_at'],
              'item_reversal_ids': <String, Object?>{
                for (final it in pbItems)
                  if (it['mutasi_reversal_id'] != null)
                    it['id'] as String: it['mutasi_reversal_id'],
              },
              'mutasi_list':
                  revMutRows.map((m) => Map<String, Object?>.from(m)).toList(),
              'is_snapshot': true,
            },
          );
        }
      }

      // 7. Stok Opname non-draft (menyertakan batch temuan sebelum mutasi keluar).
      final soRows = await txn.query(
        'stok_opname',
        where: "status_opname IN ('final', 'dibatalkan')",
        orderBy: 'created_at ASC, id ASC',
      );
      for (final soRow in soRows) {
        final soId = soRow['id'] as String;
        final statusSo = soRow['status_opname'] as String;
        final soItems = await txn.query(
          'stok_opname_item',
          where: 'stok_opname_id = ?',
          whereArgs: <Object?>[soId],
          orderBy: 'urutan_baris ASC, id ASC',
        );
        if (statusSo == 'dibatalkan') {
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-so-cancel-$soId',
            aggregateType: 'stok_opname',
            aggregateId: soId,
            eventType: 'stok_opname_cancelled',
            payload: <String, Object?>{
              'stok_opname': Map<String, Object?>.from(soRow),
              'items':
                  soItems.map((it) => Map<String, Object?>.from(it)).toList(),
            },
          );
        } else {
          final mutIds = <String>{
            for (final it in soItems)
              if (it['mutasi_opname_id'] != null)
                it['mutasi_opname_id'] as String,
            for (final it in soItems)
              if (it['mutasi_karantina_id'] != null)
                it['mutasi_karantina_id'] as String,
          }.toList();
          final mutRows = mutIds.isEmpty
              ? const <Map<String, Object?>>[]
              : await txn.query(
                  'mutasi_stok',
                  where:
                      'id IN (${List<String>.filled(mutIds.length, '?').join(',')})',
                  whereArgs: mutIds,
                );
          final batchIds = soItems
              .map((it) => it['batch_id'] as String?)
              .whereType<String>()
              .toSet()
              .toList();
          final batches = batchIds.isEmpty
              ? const <Map<String, Object?>>[]
              : await txn.query(
                  'batch_obat',
                  where:
                      'id IN (${List<String>.filled(batchIds.length, '?').join(',')})',
                  whereArgs: batchIds,
                );
          final safeBatches = batches.map((b) {
            final copy = Map<String, Object?>.from(b);
            final st = (copy['status_batch'] as String?) ?? 'aktif';
            if (st == 'dimusnahkan_lot' || st == 'dimusnahkan') {
              copy['status_batch'] = 'aktif';
            }
            return copy;
          }).toList();
          final quarantinedIds = <String>[
            for (final it in soItems)
              if (it['mutasi_karantina_id'] != null &&
                  (it['qty_fisik_layak'] as int) == 0 &&
                  it['batch_id'] != null)
                it['batch_id'] as String,
          ];
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-so-$soId',
            aggregateType: 'stok_opname',
            aggregateId: soId,
            eventType: 'stok_opname_finalized',
            payload: <String, Object?>{
              'stok_opname': Map<String, Object?>.from(soRow),
              'items':
                  soItems.map((it) => Map<String, Object?>.from(it)).toList(),
              'batches': safeBatches,
              'mutasi_list':
                  mutRows.map((m) => Map<String, Object?>.from(m)).toList(),
              'quarantined_batch_ids': quarantinedIds,
            },
          );
        }
      }

      // 8. Transaksi kasir (+ void + retur).
      final trxRows = await txn.query(
        'transaksi',
        orderBy: 'waktu_transaksi ASC, created_at ASC, id ASC',
      );
      for (final tRow in trxRows) {
        final trxId = tRow['id'] as String;
        final statusTrx = tRow['status_transaksi'] as String;
        final infoRows = await txn.query(
          'transaksi_info_farmasi',
          where: 'transaksi_id = ?',
          whereArgs: <Object?>[trxId],
          limit: 1,
        );
        final itemRows = await txn.query(
          'transaksi_item',
          where: 'transaksi_id = ?',
          whereArgs: <Object?>[trxId],
          orderBy: 'urutan_baris ASC, id ASC',
        );
        final itemIds = itemRows.map((r) => r['id'] as String).toList();
        final tibRows = itemIds.isEmpty
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'transaksi_item_batch',
                where:
                    'transaksi_item_id IN (${List<String>.filled(itemIds.length, '?').join(',')})',
                whereArgs: itemIds,
                orderBy: 'urutan_baris ASC, id ASC',
              );
        final mutIds = tibRows
            .map((r) => r['mutasi_stok_id'] as String)
            .toList();
        final mutRows = mutIds.isEmpty
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'mutasi_stok',
                where:
                    'id IN (${List<String>.filled(mutIds.length, '?').join(',')})',
                whereArgs: mutIds,
              );
        final batchIds = tibRows
            .map((r) => r['batch_id'] as String)
            .toSet()
            .toList();
        final trxBatches = batchIds.isEmpty
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'batch_obat',
                where:
                    'id IN (${List<String>.filled(batchIds.length, '?').join(',')})',
                whereArgs: batchIds,
              );
        final safeTrxBatches = trxBatches.map((r) {
          final copy = Map<String, Object?>.from(r);
          final st = (copy['status_batch'] as String?) ?? 'aktif';
          if (st == 'dimusnahkan_lot' || st == 'dimusnahkan') {
            copy['status_batch'] = 'aktif';
          }
          return copy;
        }).toList();

        final initialHeader = Map<String, Object?>.from(tRow)
          ..['status_transaksi'] = 'selesai'
          ..['dibatalkan_pada'] = null
          ..['alasan_batal'] = null
          ..['dibatalkan_oleh'] = null;

        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-trx-$trxId',
          aggregateType: 'transaksi',
          aggregateId: trxId,
          eventType: 'transaksi_created',
          payload: <String, Object?>{
            'transaksi': initialHeader,
            if (infoRows.isNotEmpty)
              'info_farmasi': Map<String, Object?>.from(infoRows.first),
            'items':
                itemRows.map((r) => Map<String, Object?>.from(r)).toList(),
            'item_batches': [
              for (final row in tibRows)
                Map<String, Object?>.of(row)
                  ..removeWhere((key, value) =>
                      key == 'setoran_satuan_dasar' && value == null),
            ],
            'batches': safeTrxBatches,
            'mutasi_list':
                mutRows.map((r) => Map<String, Object?>.from(r)).toList(),
          },
        );

        if (statusTrx == 'dibatalkan') {
          final voidMutRows = voidMutasiByTrx[trxId] ?? const [];
          _validateSnapshotVoidMutations(
            tRow['nomor_nota'] as String,
            tibRows,
            voidMutRows,
          );
          await enqueueIfNotExists(
            txn,
            // Snapshot lama bisa sudah tercatat tanpa mutasi batal.
            eventId: 'init-$did-trx-void-v2-$trxId',
            aggregateType: 'transaksi',
            aggregateId: trxId,
            eventType: 'transaksi_voided',
            payload: <String, Object?>{
              'transaksi_id': trxId,
              'status_transaksi': 'dibatalkan',
              'dibatalkan_pada': tRow['dibatalkan_pada'],
              'alasan_batal': tRow['alasan_batal'],
              'dibatalkan_oleh': tRow['dibatalkan_oleh'],
              'mutasi_list': voidMutRows,
            },
          );
          if (tRow['metode_bayar'] == MetodeBayar.tempo.dbValue) {
            final refund = await _recordedPiutangVoidRefund(txn, trxId);
            if (refund != null && tRow['dibatalkan_pada'] != null) {
              await enqueueIfNotExists(
                txn,
                eventId: 'init-$did-piutang-void-refund-$trxId',
                aggregateType: 'transaksi',
                aggregateId: trxId,
                eventType: 'piutang_void_refund_snapshot',
                payload: {
                  'transaksi_id': trxId,
                  'dibatalkan_pada': tRow['dibatalkan_pada'],
                  'jurnal_id': refund.jurnalId,
                  'nominal': refund.nominal,
                },
              );
            }
          }
        }

        final penandaLuarShift = adaPenandaLuarShift ? '''
          EXISTS (SELECT 1 FROM retur_tunai_luar_shift l WHERE l.retur_id = r.id)
        ''' : '0';
        final returRows = await txn.rawQuery('''
          SELECT r.*, $penandaLuarShift AS luar_shift_eksplisit
          FROM retur_penjualan r WHERE r.transaksi_id = ?
          ORDER BY r.waktu_retur ASC, r.created_at ASC, r.id ASC
        ''', [trxId]);
        for (var rIdx = 0; rIdx < returRows.length; rIdx++) {
          final rRow = returRows[rIdx];
          final rId = rRow['id'] as String;
          final riRows = await txn.query(
            'retur_penjualan_item',
            where: 'retur_penjualan_id = ?',
            whereArgs: <Object?>[rId],
            orderBy: 'urutan_baris ASC, id ASC',
          );
          final rMutIds = riRows
              .map((r) => r['mutasi_stok_id'] as String)
              .toList();
          final rMutRows = rMutIds.isEmpty
              ? const <Map<String, Object?>>[]
              : await txn.query(
                  'mutasi_stok',
                  where:
                      'id IN (${List<String>.filled(rMutIds.length, '?').join(',')})',
                  whereArgs: rMutIds,
                );
          final targetStatus = rIdx == returRows.length - 1
              ? statusTrx
              : 'retur_sebagian';
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-rtr-$rId',
            aggregateType: 'retur_penjualan',
            aggregateId: rId,
            eventType: 'retur_penjualan_created',
            payload: <String, Object?>{
              'retur': Map<String, Object?>.of(rRow)
                ..remove('shift_refund_id')
                ..remove('luar_shift_eksplisit'),
              if (rRow['shift_refund_id'] != null || rRow['luar_shift_eksplisit'] == 1)
                'shift_refund_id': rRow['shift_refund_id'],
              'items':
                  riRows.map((r) => Map<String, Object?>.from(r)).toList(),
              'mutasi_list':
                  rMutRows.map((r) => Map<String, Object?>.from(r)).toList(),
              'transaksi_status': targetStatus,
            },
          );
        }
      }

      // 9. Mutasi keluar standalone (karantina, retur PBF, pemusnahan) & status akhir lot.
      for (final entry in deferredFinalBatches.entries) {
        final batchId = entry.key;
        final outList =
            deferredOutMutasiByBatch[batchId] ?? const <Map<String, Object?>>[];
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-mutasi-$batchId',
          aggregateType: 'batch_obat',
          aggregateId: batchId,
          eventType: 'batch_snapshot_synced',
          payload: <String, Object?>{
            'batch': entry.value,
            'mutasi_list': outList,
          },
        );
      }

      // 10. Konflik yang sudah diselesaikan, beserta seluruh koreksi aktif dan karantina.
      final recRows = await txn.query(
        'sync_konflik',
        where: "status = 'selesai' AND id NOT LIKE 'rsp:%'",
        orderBy: 'created_at ASC, id ASC',
      );
      for (final recRow in recRows) {
        final recId = recRow['id'] as String;
        final nomorRekonsiliasi = recRow['nomor_rekonsiliasi'] as String?;
        final mutRows = nomorRekonsiliasi == null
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'mutasi_stok',
                where: "jenis_ref = 'rekonsiliasi_sync' AND no_dokumen_ref = ?",
                whereArgs: <Object?>[nomorRekonsiliasi],
                orderBy: 'hlc_timestamp ASC, id ASC',
              );
        await enqueueIfNotExists(
          txn,
          eventId: 'init-$did-rec-$recId',
          aggregateType: 'sync_konflik',
          aggregateId: recId,
          eventType: 'rekonsiliasi_sync_selesai',
          payload: <String, Object?>{
            'konflik': Map<String, Object?>.from(recRow),
            'mutasi_list':
                mutRows.map((m) => Map<String, Object?>.from(m)).toList(),
          },
        );
      }

      if (hasV7) {
        // 12. Racikan + bahan, salinan resep, pembayaran utang/piutang, & audit apotek.
        final racRows = await txn.query(
          'racikan',
          orderBy: 'created_at ASC, id ASC',
        );
        for (final racRow in racRows) {
          final racId = racRow['id'] as String;
          final bahanRows = await txn.query(
            'racikan_bahan',
            where: 'racikan_id = ?',
            whereArgs: <Object?>[racId],
            orderBy: 'urutan_baris ASC',
          );
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-racikan-$racId',
            aggregateType: 'racikan',
            aggregateId: racId,
            eventType: 'racikan_recorded',
            payload: <String, Object?>{
              'racikan': Map<String, Object?>.from(racRow),
              'bahan_list': bahanRows.map(Map<String, Object?>.from).toList(),
            },
          );
        }

        final salRows = await txn.query(
          'salinan_resep',
          orderBy: 'created_at ASC, id ASC',
        );
        for (final sRow in salRows) {
          final sid = sRow['id'] as String;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-salinan-$sid',
            aggregateType: 'salinan_resep',
            aggregateId: sid,
            eventType: 'salinan_resep_created',
            payload: <String, Object?>{
              'salinan_resep': Map<String, Object?>.from(sRow),
            },
          );
        }

        final pbPayRows = await txn.query(
          'pembelian_pembayaran',
          orderBy: 'created_at ASC, id ASC',
        );
        for (final pRow in pbPayRows) {
          final pid = pRow['id'] as String;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-pbpay-$pid',
            aggregateType: 'pembelian_pembayaran',
            aggregateId: pid,
            eventType: 'utang_pbf_payment_recorded',
            payload: <String, Object?>{
              'pembayaran': Map<String, Object?>.from(pRow),
            },
          );
        }

        final ptgRows = await txn.query(
          'piutang',
          orderBy: 'created_at ASC, id ASC',
        );
        for (final pRow in ptgRows) {
          final pid = pRow['id'] as String;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-piutang-$pid',
            aggregateType: 'piutang',
            aggregateId: pid,
            eventType: 'piutang_created',
            payload: <String, Object?>{
              'piutang': Map<String, Object?>.from(pRow),
            },
          );
        }

        final ptgPayRows = await txn.query(
          'piutang_pembayaran',
          orderBy: 'created_at ASC, id ASC',
        );
        // Snapshot tidak membawa jurnal pelunasan. Jangan kirim pembalikan tanpa induknya.
        for (final pRow in ptgPayRows) {
          final pid = pRow['id'] as String;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-ptgpay-$pid',
            aggregateType: 'piutang_pembayaran',
            aggregateId: pid,
            eventType: 'piutang_payment_recorded',
            payload: <String, Object?>{
              'pembayaran': Map<String, Object?>.from(pRow),
            },
          );
        }

        if (versi >= versiOtorisasiSengketa) {
          final jurnalRetur = await txn.rawQuery('''
            WITH retur_sengketa AS (
              SELECT DISTINCT entitas_id FROM audit_apotek
              WHERE aksi = ? AND entitas = 'retur_penjualan'
            )
            SELECT j.* FROM retur_sengketa a
            JOIN retur_penjualan r ON r.id = a.entitas_id
            JOIN jurnal j ON j.kunci_idempoten = 'retur_penjualan:' || r.id || ':nilai'
            WHERE r.metode_refund = 'tunai' AND r.total_nilai_retur > r.nilai_potong_piutang
              AND j.tipe_sumber = 'retur_penjualan' AND j.sumber_id = r.id
              AND j.jurnal_asal_id IS NULL
            ORDER BY j.created_at, j.id
          ''', [aksiPutusSengketa]);
          for (final kepala in jurnalRetur) {
            final id = kepala['id'] as String;
            final baris = await txn.query(
              'jurnal_baris', where: 'jurnal_id = ?', whereArgs: [id], orderBy: 'urutan',
            );
            await enqueueIfNotExists(
              txn,
              eventId: 'init-$did-jurnal-retur-$id',
              aggregateType: 'jurnal',
              aggregateId: id,
              eventType: 'jurnal_posted',
              payload: {
                'jurnal': Map<String, Object?>.of(kepala)
                  ..remove('source_device_id')
                  ..remove('synced_at'),
                'peran': 'nilai',
                'baris': baris,
              },
            );
          }
        }

        final auditRows = await txn.query(
          'audit_apotek',
          orderBy: 'created_at ASC, id ASC',
        );
        final putusanPenerbit =
            versi >= versiOtorisasiSengketa
                ? await putusanEfektifPenerbit(txn)
                : const <String>{};
        for (final aRow in auditRows) {
          final aid = aRow['id'] as String;
          final bukti = putusanPenerbit.contains(aid) ? sidikPutusanSnapshot(aRow, did) : null;
          await enqueueIfNotExists(
            txn,
            eventId: 'init-$did-audit-$aid',
            aggregateType: 'audit_apotek',
            aggregateId: aid,
            eventType: 'audit_apotek_recorded',
            payload: <String, Object?>{
              'audit_apotek': Map<String, Object?>.from(aRow),
              kBuktiPutusanSnapshot: ?bukti,
            },
          );
        }
      }
    });

    return insertedCount;
  }

  Future<Map<String, List<Map<String, Object?>>>> _matchSnapshotVoidMutations(
    Transaction txn,
  ) async {
    final rows = await txn.rawQuery('''
      SELECT m.*, t.id AS void_trx_id
      FROM mutasi_stok m
      LEFT JOIN transaksi t ON t.status_transaksi = 'dibatalkan'
        AND t.dibatalkan_pada = m.waktu_mutasi
        AND t.dibatalkan_oleh = m.petugas
        AND m.catatan = 'Void ' || m.no_dokumen_ref || ': ' || t.alasan_batal
        AND (
          t.nomor_nota = m.no_dokumen_ref
          OR instr(t.nomor_nota, m.no_dokumen_ref || ?) = 1
        )
        AND EXISTS (
          SELECT 1
          FROM transaksi_item i JOIN transaksi_item_batch b
            ON b.transaksi_item_id = i.id
          WHERE i.transaksi_id = t.id AND i.obat_id = m.obat_id
            AND b.batch_id = m.batch_id AND b.qty_dasar = m.qty_masuk
        )
      WHERE m.jenis_ref = 'void_transaksi'
      ORDER BY m.hlc_timestamp, m.id
    ''', <Object?>[_syncCodeSuffix]);
    final byTrx = <String, List<Map<String, Object?>>>{};
    final matchedIds = <String>{};
    for (final row in rows) {
      final trxId = row['void_trx_id'] as String?;
      if (trxId == null || !matchedIds.add(row['id'] as String)) {
        throw DomainValidationException(
          'Mutasi pembatalan ${row['id']} (nota ${row['no_dokumen_ref']}) '
          'tidak dapat dipasangkan ke satu nota. '
          'Cocokkan nota dan buku mutasi sebelum mengunggah data awal.',
        );
      }
      final mutation = Map<String, Object?>.of(row)..remove('void_trx_id');
      (byTrx[trxId] ??= []).add(mutation);
    }
    return byTrx;
  }

  void _validateSnapshotVoidMutations(
    String nomorNota,
    List<Map<String, Object?>> alokasi,
    List<Map<String, Object?>> mutasi,
  ) {
    final tersisa = <(Object?, Object?), int>{};
    for (final row in alokasi) {
      final key = (row['batch_id'], row['qty_dasar']);
      tersisa.update(key, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final row in mutasi) {
      final key = (row['batch_id'], row['efek_stok_aktif']);
      tersisa.update(key, (n) => n - 1, ifAbsent: () => -1);
    }
    if (mutasi.any((row) =>
            row['jenis_mutasi'] != JenisMutasi.batalTransaksiMasuk.dbValue ||
            row['qty_keluar'] != 0 ||
            row['qty_masuk'] != row['efek_stok_aktif'] ||
            row['efek_stok_karantina'] != 0) ||
        tersisa.values.any((n) => n != 0)) {
      throw DomainValidationException(
        'Mutasi pembatalan nota $nomorNota tidak cocok dengan alokasi penjualan. '
        'Cocokkan nota dan buku mutasi sebelum mengunggah data awal.',
      );
    }
  }

  Future<SyncRunResult>? _syncInFlight;
  bool _bootstrapBerjalan = false;

  Future<SyncRunResult> syncNow() {
    if (_bootstrapBerjalan) {
      return Future.error(const DomainValidationException('Tunggu pendaftaran Perangkat Utama selesai.'));
    }
    final pending = _syncInFlight;
    if (pending != null) return pending;
    final run = _runSyncCycle().whenComplete(() {
      _syncInFlight = null;
    });
    _syncInFlight = run;
    return run;
  }

  // Server menyaring ID sebelum membaca isi. Dua salinan bisa membawa ID lokal sama.
  // Identitas keputusan APJ memuat alasan, APJ, dan waktu penyelesaian, bukan hanya
  // bukti uang: dua keputusan berbeda untuk bukti sama harus menjadi dua record.
  String? _idBuktiTempo(Map<String, Object?>? tiket) {
    if (tiket == null) return null;
    final detail = _decodeDetailJsonMap(tiket['detail_json'] as String?);
    final bukti = _asMap(detail['uang_keluar']);
    if (bukti == null) return null;
    final keys = bukti.keys.toList()..sort();
    final isi = jsonEncode([
      tiket['id'],
      {for (final k in keys) k: bukti[k]},
      (tiket['alasan_rekonsiliasi'] as String?) ?? '',
      (tiket['hasil_investigasi'] as String?) ?? '',
      (tiket['diselesaikan_pada'] as String?) ?? '',
      (tiket['diselesaikan_oleh'] as String?) ?? '',
    ]);
    return 'tempo-apj:${sha256.convert(utf8.encode(isi))}';
  }

  Future<void> _periksaBuktiLama(String url, String token) async {
    final rows = await _db.query('sync_outbox',
        where: "event_type = 'rekonsiliasi_sync_selesai' AND pushed_at IS NOT NULL "
            "AND server_seq IS NOT NULL AND payload_json LIKE '%uang_keluar%'");
    for (final row in rows) {
      final lokal = SyncOutboxEntry.fromDbMap(row);
      final id = _idBuktiTempo(_asMap(jsonDecode(lokal.payloadJson)['konflik']));
      if (id == null) continue;
      final sudah = await _db.query('sync_applied_events', columns: ['event_id'],
          where: "event_id = ? AND status IN ('skipped_self','applied')", whereArgs: [id]);
      if (sudah.isNotEmpty) continue;
      final seq = lokal.serverSeq!;
      final page = await _client.pullEvents(serverUrl: url, authToken: token,
          sinceSeq: seq - 1, limit: 1);
      final event = page.events.firstOrNull;
      if (event == null || event.serverSeq != seq ||
          event.eventType != lokal.eventType || event.aggregateId != lokal.aggregateId ||
          _idBuktiTempo(_asMap(event.payload['konflik'])) == null) {
        throw const SyncClientException('Riwayat bukti Tempo belum dapat dicocokkan.');
      }
      final cocok = _idBuktiTempo(_asMap(event.payload['konflik'])) == id;
      if (cocok) continue;
      // Posisi tarik kandidat bisa sudah melewati bukti pertama dengan ID yang sama.
      await _applyRemoteEventInTransaction(event);
      await _db.transaction((txn) async {
        await _selaraskanPembalikan(txn, _clock().toIso8601String());
        final ulang = Map<String, Object?>.of(row)..remove('id');
        ulang.addAll({'event_id': id, 'pushed_at': null, 'server_seq': null});
        if ((await txn.query('sync_outbox', columns: ['id'],
            where: 'event_id = ?', whereArgs: [id])).isEmpty) {
          await txn.insert('sync_outbox', ulang);
        }
      });
    }
  }

  Future<SyncRunResult> _runSyncCycle() async {
    final startState = await getSyncState();
    if (!startState.isPaired) {
      throw const DomainValidationException(
        'Atur URL Tailscale server sync dan lakukan pairing perangkat terlebih dahulu.',
      );
    }

    final serverUrl = startState.serverUrl!;
    final authToken = startState.authToken!;
    var pushedCount = 0;
    var pulledCount = 0;
    var appliedCount = 0;
    var skippedCount = 0;
    final failedInPull = <String>{};
    final jurnalDitahan = <String>{};
    var latestServerSeq = startState.lastPulledSeq;

    try {
      final obatColumns = await _db.rawQuery('PRAGMA table_info(obat)');
      final columnNames = obatColumns.map((row) => row['name']).toSet();
      if (!columnNames.containsAll(_obatAnalitikKeys)) {
        throw const SyncClientException(
          'Perbarui Apotek ke v0.9.1 dan buka ulang aplikasi sebelum '
          'sinkronisasi. Antrean obat masih tersimpan.',
          code: 'upgrade_obat_schema_required',
        );
      }

      await _periksaBuktiLama(serverUrl, authToken);
      // 1. Push pending outbox secara bertahap (maks 200 per batch).
      while (true) {
        final pendingRows = await _db.query(
          'sync_outbox',
          where: 'pushed_at IS NULL',
          orderBy: 'id ASC',
          limit: 200,
        );
        if (pendingRows.isEmpty) break;

        final entries = pendingRows.map(SyncOutboxEntry.fromDbMap).toList();
        final eventPayloads = entries.map((e) {
          final decoded = jsonDecode(e.payloadJson);
          final payloadMap = decoded is Map
              ? decoded.cast<String, Object?>()
              : <String, Object?>{};
          final idBukti = e.eventType == 'rekonsiliasi_sync_selesai'
              ? _idBuktiTempo(_asMap(payloadMap['konflik'])) : null;
          return <String, Object?>{
            'event_id': idBukti ?? e.eventId,
            'source_device_id': e.sourceDeviceId,
            'aggregate_type': e.aggregateType,
            'aggregate_id': e.aggregateId,
            'event_type': e.eventType,
            'hlc_timestamp': e.hlcTimestamp,
            'payload': e.eventType == 'obat_upserted'
                ? _obatPayloadForSync(payloadMap)
                : payloadMap,
            'created_at': e.createdAt,
          };
        }).toList();

        final pushRes = await _client.pushEvents(
          serverUrl: serverUrl,
          authToken: authToken,
          events: eventPayloads,
        );
        latestServerSeq = pushRes.latestServerSeq;

        final nowIso = _clock().toUtc().toIso8601String();
        final ackedSeqByEventId = <String, int>{};
        for (final item in pushRes.results) {
          if (item.status != 'inserted' && item.status != 'duplicate') continue;
          if (item.eventId.startsWith('tempo-apj:')) {
            // Nomor urut bisa menunjuk bukti lain meski server mengakui kiriman.
            final page = await _client.pullEvents(
              serverUrl: serverUrl, authToken: authToken,
              sinceSeq: item.serverSeq - 1, limit: 1,
            );
            final stored = page.events.firstOrNull;
            if (stored == null || stored.serverSeq != item.serverSeq ||
                stored.eventType != 'rekonsiliasi_sync_selesai' ||
                _idBuktiTempo(_asMap(stored.payload['konflik'])) != item.eventId) {
              throw const SyncClientException(
                'Bukti APJ di server tidak cocok. Kiriman tetap dalam antrean.',
              );
            }
          }
          ackedSeqByEventId[item.eventId] = item.serverSeq;
        }
        var ackedCount = 0;
        await _db.transaction((txn) async {
          for (final (index, entry) in entries.indexed) {
            final seq = ackedSeqByEventId[eventPayloads[index]['event_id']];
            if (seq == null) continue;
            ackedCount++;
            await txn.update(
              'sync_outbox',
              <String, Object?>{
                'pushed_at': nowIso,
                'server_seq': seq,
              },
              where: 'id = ?',
              whereArgs: <Object?>[entry.id],
            );
          }
        });
        if (ackedCount == 0) {
          throw const SyncClientException(
            'Server sync tidak mengonfirmasi penerimaan event outbox.',
          );
        }
        pushedCount += ackedCount;
        if (entries.length < 200 || ackedCount < entries.length) break;
      }

      // 2. Pull paginasi hingga has_more == false.
      var cursorSeq = startState.lastPulledSeq;
      final pullTouchedBatches = <String, String>{};
      final snapshotTouchedBatchIds = <String>{};
      final legacyPiutangCreations = <String, SyncPullEvent?>{};
      void trackApplied(SyncPullEvent event, Map<String, String> touched) {
        appliedCount++;
        pullTouchedBatches.addAll(touched);
        if (event.eventId.startsWith('init-')) {
          snapshotTouchedBatchIds.addAll(touched.keys);
        }
      }
      void trackRecovered(SyncPullEvent event, Map<String, String> touched) {
        failedInPull.remove(event.eventId);
        if (event.serverSeq <= startState.lastPulledSeq) pulledCount++;
        trackApplied(event, touched);
      }

      var pullCompleted = false;
      try {
        while (true) {
          final pullRes = await _client.pullEvents(
            serverUrl: serverUrl,
            authToken: authToken,
            sinceSeq: cursorSeq,
            limit: 100,
          );
          latestServerSeq = pullRes.latestServerSeq;

          if (pullRes.events.isNotEmpty) {
            for (final event in pullRes.events) {
              pulledCount++;
              if (event.eventType == 'jurnal_posted' &&
                  await _tahanJurnalTarikBiasa(event)) {
                jurnalDitahan.add(event.eventId);
                failedInPull.add(event.eventId);
                continue;
              }
              final eventTouched = <String, String>{};
              final legacyPiutang = await _findLegacyPiutangCreation(
                dependent: event,
                serverUrl: serverUrl,
                authToken: authToken,
                checkedEvents: legacyPiutangCreations,
                includePayments: false,
              );
              try {
                final outcome = await _applyRemoteEventInTransaction(
                  event,
                  deferNegativeCheck: true,
                  touchedBatchesOut: eventTouched,
                  legacyPiutang: legacyPiutang,
                  onRecoveredPiutang: (creation) => trackRecovered(creation, const {}),
                );
                if (outcome == 'applied') {
                  trackApplied(event, eventTouched);
                } else if (outcome == 'gagal') {
                  failedInPull.add(event.eventId);
                } else {
                  skippedCount++;
                }
              } catch (e) {
                // Satu event "beracun" (mis. jurnal bentrok/CHECK gagal) tidak
                // boleh menggagalkan seluruh halaman dan mengulang selamanya.
                // Catat tiket konflik dengan sebab sebenarnya, tandai event
                // sudah diproses, lalu lanjut ke event berikutnya sehingga
                // last_pulled_seq tetap maju.
                failedInPull.add(event.eventId);
                await _catatEventGagal(event, e);
              }
            }
          }

          var maxEventSeq = cursorSeq;
          for (final ev in pullRes.events) {
            if (ev.serverSeq > maxEventSeq) {
              maxEventSeq = ev.serverSeq;
            }
          }
          final candidateNextSeq =
              pullRes.nextSeq > maxEventSeq ? pullRes.nextSeq : maxEventSeq;
          if (pullRes.events.isNotEmpty && candidateNextSeq <= cursorSeq) {
            throw const SyncClientException(
              'Respons pull server tidak memajukan cursor sequence (next_seq <= cursorSeq).',
            );
          }
          final nextSeq =
              candidateNextSeq > cursorSeq ? candidateNextSeq : cursorSeq;
          await _db.update(
            'sync_state',
            <String, Object?>{
              'last_pulled_seq': nextSeq,
              'updated_at': _clock().toUtc().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: const <Object?>['default'],
          );
          cursorSeq = nextSeq;
          if (!pullRes.hasMore || pullRes.events.isEmpty) break;
        }
        await _retryDependencyFailures(
          jurnalDitahan: jurnalDitahan,
          serverUrl: serverUrl,
          authToken: authToken,
          onApplied: trackRecovered,
        );
        if (await _db.getVersion() >= 23) {
          final refundLinks = await _repairLegacyRefundLinks(
            serverUrl: serverUrl,
            authToken: authToken,
          );
          pulledCount += refundLinks;
          appliedCount += refundLinks;
        }
        final legacyVoidsRepaired = await _repairLegacyVoidHeaders(
          serverUrl: serverUrl,
          authToken: authToken,
        );
        pulledCount += legacyVoidsRepaired;
        appliedCount += legacyVoidsRepaired;
        pullCompleted = true;
      } finally {
        if (pullTouchedBatches.isNotEmpty || pullCompleted) {
          final checkNowIso = _clock().toIso8601String();
          await _db.transaction((txn) async {
            for (final entry in pullTouchedBatches.entries) {
              await _checkNegativeBatchBalance(
                txn,
                batchId: entry.key,
                sourceDeviceId: entry.value,
                nowIso: checkNowIso,
                provisionalInterruptedPull:
                    !pullCompleted && snapshotTouchedBatchIds.contains(entry.key),
              );
            }
            if (pullCompleted) {
              await _selaraskanPembalikan(txn, checkNowIso);
              await _finalizeProvisionalNegativeBalanceTickets(
                txn,
                snapshotTouchedBatchIds: snapshotTouchedBatchIds,
                nowIso: checkNowIso,
              );
            }
          });
        }
      }

      final openCount = await countOpenConflicts();
      final openCriticalCount = await countOpenConflicts(criticalOnly: true);
      final doneNowIso = _clock().toIso8601String();
      await _db.update(
        'sync_state',
        <String, Object?>{
          'last_sync_at': doneNowIso,
          'last_sync_status': openCount > 0
              ? SyncStatus.peringatanKonflik.dbValue
              : SyncStatus.sukses.dbValue,
          'last_sync_error': null,
          'updated_at': doneNowIso,
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );

      return SyncRunResult(
        pushedCount: pushedCount,
        pulledCount: pulledCount,
        appliedCount: appliedCount,
        skippedCount: skippedCount,
        failedCount: failedInPull.length,
        openConflictCount: openCount,
        openCriticalConflictCount: openCriticalCount,
        latestServerSeq: latestServerSeq,
      );
    } catch (e) {
      // Bila basis data ditutup saat siklus masih berjalan (mis. teardown
      // tes), penanda gagal tidak bisa dan tidak perlu ditulis lagi.
      if (e is DatabaseException && e.toString().contains('database_closed')) {
        rethrow;
      }
      final errNowIso = _clock().toIso8601String();
      await _db.update(
        'sync_state',
        <String, Object?>{
          'last_sync_status': SyncStatus.gagal.dbValue,
          'last_sync_error': e.toString(),
          'updated_at': errNowIso,
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
      rethrow;
    }
  }

  Future<SyncKonflik> selesaikanRekonsiliasiStok({
    required String konflikId,
    required int qtyFisikAktual,
    required KategoriTemuanSync kategoriTemuan,
    required String alasanRekonsiliasi,
    int? qtyKarantinaAktual,
    String? hasilInvestigasi,
    String? namaApoteker,
    String? nomorSipa,
    String petugas = 'Owner',
  }) async {
    if (qtyFisikAktual < 0) {
      throw const DomainValidationException(
        'Qty fisik aktual tidak boleh negatif.',
      );
    }
    if (qtyKarantinaAktual != null && qtyKarantinaAktual < 0) {
      throw const DomainValidationException(
        'Qty karantina aktual tidak boleh negatif.',
      );
    }
    final cleanAlasan = alasanRekonsiliasi.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Alasan rekonsiliasi wajib diisi.',
      );
    }
    if (kategoriTemuan == KategoriTemuanSync.resolusiAtribut) {
      throw const DomainValidationException(
        'Rekonsiliasi stok wajib memilih Selisih Administratif Sync atau Kehilangan Fisik Terkonfirmasi.',
      );
    }

    final cleanInvestigasi = (hasilInvestigasi ?? '').trim();
    final cleanApj = (namaApoteker ?? '').trim();
    final cleanSipa = (nomorSipa ?? '').trim();
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();
    final now = _clock();
    final nowIso = now.toIso8601String();
    final waktuStr = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final syncState = await getSyncStateInExecutor(txn);
      if (syncState == null || syncState.deviceRole != DeviceRole.utama) {
        throw const DomainValidationException(
          'Rekonsiliasi stok hanya dapat diselesaikan pada Perangkat Utama.',
        );
      }
      final rows = await txn.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException(
          'Tiket konflik sync tidak ditemukan.',
        );
      }
      final konflik = SyncKonflik.fromDbMap(rows.first);
      if (konflik.status == StatusKonflikSync.selesai) {
        throw const DomainValidationException(
          'Tiket konflik ini sudah diselesaikan.',
        );
      }
      if (!konflik.tipeKonflik.requiresStockReconciliation ||
          konflik.batchId == null) {
        throw const DomainValidationException(
          'Tiket konflik ini bukan rekonsiliasi saldo batch.',
        );
      }

      if (konflik.isObatTerkendali) {
        if (cleanInvestigasi.isEmpty ||
            cleanApj.isEmpty ||
            cleanSipa.isEmpty) {
          throw const DomainValidationException(
            'Konflik pada obat terkendali (NPP/OOT/Prekursor) wajib mengisi Hasil Investigasi, Nama Apoteker, dan Nomor SIPA sesuai Permenkes 5/2023 & PerBPOM 12/2025.',
          );
        }
      }

      final batchRows = await txn.query(
        'batch_obat',
        where: 'id = ?',
        whereArgs: <Object?>[konflik.batchId!],
        limit: 1,
      );
      if (batchRows.isEmpty) {
        throw const DomainValidationException(
          'Batch terkait konflik tidak ditemukan.',
        );
      }
      final batch = batchRows.first;
      final obatId = batch['obat_id'] as String;
      final nomorBatch = batch['nomor_batch'] as String;
      final tanggalEd = batch['tanggal_ed'] as String;
      final hpp = (batch['harga_beli_satuan_dasar'] as int?) ?? 0;

      final obatRows = await txn.query(
        'obat',
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
        limit: 1,
      );
      final satuanDasar = obatRows.isNotEmpty
          ? (obatRows.first['satuan_dasar'] as String)
          : 'Unit';
      if (obatRows.isNotEmpty) {
        await assertCompanionAllowedForControlledObat(
          txn,
          obat: Obat.fromDbMap(obatRows.first),
          actionLabel: 'Rekonsiliasi saldo batch',
        );
      }

      final nomorRekonsiliasi = await _generateNextDocNumber(
        txn,
        table: 'sync_konflik',
        column: 'nomor_rekonsiliasi',
        prefix: 'REC',
        date: now,
      );

      final saldoAktifSekarang = await _getSaldoAktifBatch(txn, konflik.batchId!);
      final saldoKarantinaSekarang =
          await _getSaldoKarantinaBatch(txn, konflik.batchId!);
      final saldoObatSekarang = await _getSaldoAktifObat(txn, obatId);

      String? targetSaldo;
      if ((konflik.detailJson ?? '').trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(konflik.detailJson!);
          if (decoded is Map && decoded['target_saldo'] is String) {
            targetSaldo = decoded['target_saldo'] as String;
          }
        } catch (_) {
          targetSaldo = null;
        }
      }

      final isPureKarantina = (saldoAktifSekarang >= 0 &&
              saldoKarantinaSekarang < 0 &&
              qtyKarantinaAktual == null) ||
          (targetSaldo == 'karantina' &&
              saldoAktifSekarang >= 0 &&
              qtyKarantinaAktual == null);

      final deltaAktif =
          isPureKarantina ? 0 : (qtyFisikAktual - saldoAktifSekarang);
      final targetKarantinaQty = isPureKarantina
          ? qtyFisikAktual
          : (qtyKarantinaAktual ??
              (saldoKarantinaSekarang < 0 ? 0 : saldoKarantinaSekarang));
      final deltaKarantina = targetKarantinaQty - saldoKarantinaSekarang;

      final mutasiMaps = <Map<String, Object?>>[];
      String? mutasiKoreksiId;
      String? eventHlc;

      if (deltaAktif != 0) {
        final hlcAlloc = (await allocateNextHlc(txn, now: now))!;
        eventHlc = hlcAlloc.hlc;
        final mId = _uuid.v4();
        mutasiKoreksiId = mId;
        final isMasuk = deltaAktif > 0;
        final absDelta = deltaAktif.abs();
        final rawObatAfter = saldoObatSekarang + deltaAktif;
        final safeObatAfter = rawObatAfter < 0 ? 0 : rawObatAfter;
        final safeBatchAfter =
            (saldoAktifSekarang + deltaAktif) < 0 ? 0 : (saldoAktifSekarang + deltaAktif);

        final mutasi = MutasiStok(
          id: mId,
          waktuMutasi: waktuStr,
          obatId: obatId,
          batchId: konflik.batchId!,
          nomorBatchSnapshot: nomorBatch,
          tanggalEdSnapshot: tanggalEd,
          jenisMutasi: isMasuk
              ? JenisMutasi.penyesuaianOpnameMasuk
              : JenisMutasi.penyesuaianOpnameKeluar,
          qtyMasuk: isMasuk ? absDelta : 0,
          qtyKeluar: isMasuk ? 0 : absDelta,
          efekStokAktif: deltaAktif,
          efekStokKarantina: 0,
          satuanInput: satuanDasar,
          qtyInput: absDelta,
          faktorKonversiInput: 1,
          hargaSatuanDasar: hpp,
          saldoAkhirBatch: safeBatchAfter,
          saldoAkhirObat: safeObatAfter,
          jenisRef: 'rekonsiliasi_sync',
          noDokumenRef: nomorRekonsiliasi,
          sumberAtauTujuan: 'Berita Acara Rekonsiliasi $nomorRekonsiliasi',
          petugas: petugasFinal,
          catatan:
              '[${kategoriTemuan.label}] $cleanAlasan${cleanInvestigasi.isEmpty ? '' : ' | Investigasi: $cleanInvestigasi'}',
          sourceDeviceId: hlcAlloc.deviceId,
          hlcTimestamp: hlcAlloc.hlc,
        );
        final map = await insertMutasiStok(txn, mutasi, includeV5: true);
        mutasiMaps.add(map);
      }

      if (deltaKarantina != 0) {
        final hlcAlloc = (await allocateNextHlc(txn, now: now))!;
        eventHlc ??= hlcAlloc.hlc;
        final mId = _uuid.v4();
        mutasiKoreksiId ??= mId;
        final isMasuk = deltaKarantina > 0;
        final absDelta = deltaKarantina.abs();
        final safeBatchAktif = (saldoAktifSekarang + deltaAktif) < 0
            ? 0
            : (saldoAktifSekarang + deltaAktif);
        final safeObatAktif = (saldoObatSekarang + deltaAktif) < 0
            ? 0
            : (saldoObatSekarang + deltaAktif);

        final mutasiKarantina = MutasiStok(
          id: mId,
          waktuMutasi: waktuStr,
          obatId: obatId,
          batchId: konflik.batchId!,
          nomorBatchSnapshot: nomorBatch,
          tanggalEdSnapshot: tanggalEd,
          jenisMutasi: isMasuk
              ? JenisMutasi.penyesuaianOpnameMasuk
              : JenisMutasi.penyesuaianOpnameKeluar,
          qtyMasuk: isMasuk ? absDelta : 0,
          qtyKeluar: isMasuk ? 0 : absDelta,
          efekStokAktif: 0,
          efekStokKarantina: deltaKarantina,
          satuanInput: satuanDasar,
          qtyInput: absDelta,
          faktorKonversiInput: 1,
          hargaSatuanDasar: hpp,
          saldoAkhirBatch: safeBatchAktif,
          saldoAkhirObat: safeObatAktif,
          jenisRef: 'rekonsiliasi_sync',
          noDokumenRef: nomorRekonsiliasi,
          sumberAtauTujuan: 'Berita Acara Rekonsiliasi $nomorRekonsiliasi',
          petugas: petugasFinal,
          catatan:
              '[${kategoriTemuan.label}] [Rekonsiliasi Karantina: $saldoKarantinaSekarang -> $targetKarantinaQty] $cleanAlasan${cleanInvestigasi.isEmpty ? '' : ' | Investigasi: $cleanInvestigasi'}',
          sourceDeviceId: hlcAlloc.deviceId,
          hlcTimestamp: hlcAlloc.hlc,
        );
        final map = await insertMutasiStok(txn, mutasiKarantina, includeV5: true);
        mutasiMaps.add(map);
      }

      final Map<String, Object?>? mutasiMap =
          mutasiMaps.isEmpty ? null : mutasiMaps.first;

      await txn.update(
        'sync_konflik',
        <String, Object?>{
          'nomor_rekonsiliasi': nomorRekonsiliasi,
          'status': StatusKonflikSync.selesai.dbValue,
          'kategori_temuan': kategoriTemuan.dbValue,
          'qty_fisik_aktual': qtyFisikAktual,
          'alasan_rekonsiliasi': cleanAlasan,
          'hasil_investigasi':
              cleanInvestigasi.isEmpty ? null : cleanInvestigasi,
          'nama_apoteker': cleanApj.isEmpty ? null : cleanApj,
          'nomor_sipa': cleanSipa.isEmpty ? null : cleanSipa,
          'mutasi_koreksi_id': mutasiKoreksiId,
          'diselesaikan_oleh': petugasFinal,
          'diselesaikan_pada': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
      );

      final updatedKonflikRow = (await txn.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
        limit: 1,
      ))
          .first;

      final auditEntry = await _insertAuditLog(
        txn,
        waktuLog: waktuStr,
        deviceId: syncState.deviceId,
        aksi: 'rekonsiliasi_sync_selesai',
        petugas: petugasFinal,
        namaApoteker: cleanApj.isEmpty ? null : cleanApj,
        nomorSipa: cleanSipa.isEmpty ? null : cleanSipa,
        catatan: isPureKarantina
            ? 'BA $nomorRekonsiliasi (${kategoriTemuan.label}): saldo karantina batch $nomorBatch dari $saldoKarantinaSekarang -> $targetKarantinaQty ($cleanAlasan)'
            : 'BA $nomorRekonsiliasi (${kategoriTemuan.label}): saldo batch $nomorBatch aktif $saldoAktifSekarang -> ${saldoAktifSekarang + deltaAktif}, karantina $saldoKarantinaSekarang -> $targetKarantinaQty ($cleanAlasan)',
        detailJson: jsonEncode(<String, Object?>{
          'konflik_id': konflikId,
          'nomor_rekonsiliasi': nomorRekonsiliasi,
          'batch_id': konflik.batchId,
          'saldo_aktif_sebelum': saldoAktifSekarang,
          'saldo_karantina_sebelum': saldoKarantinaSekarang,
          'qty_fisik_aktual': qtyFisikAktual,
          'qty_karantina_aktual': targetKarantinaQty,
          'delta_aktif': deltaAktif,
          'delta_karantina': deltaKarantina,
        }),
      );

      await enqueueOutboxEvent(
        txn,
        aggregateType: 'sync_konflik',
        aggregateId: konflikId,
        eventType: 'rekonsiliasi_sync_selesai',
        hlcOverride: eventHlc,
        payload: <String, Object?>{
          'konflik': Map<String, Object?>.from(updatedKonflikRow),
          'mutasi': ?mutasiMap,
          if (mutasiMaps.isNotEmpty) 'mutasi_list': mutasiMaps,
          'audit_log': auditEntry.toDbMap(),
        },
        now: now,
        uuid: _uuid,
      );
    });

    return (await getConflictById(konflikId))!;
  }

  Future<List<Map<String, Object?>>> _pengembalianTempo(Transaction txn) async {
    final rows = await txn.query('sync_konflik',
        columns: ['id', 'detail_json', 'entitas_id'],
        where: "status = 'selesai' AND entitas_id LIKE ?",
        whereArgs: ['${SyncKonflik.kelebihanCicilanTempoPrefix}%'],
        orderBy: 'id');
    final hasil = <Map<String, Object?>>[];
    final terlihat = <String>{};
    for (final row in rows) {
      final detail = _decodeDetailJsonMap(row['detail_json'] as String?);
      final bukti = _asMap(detail['uang_keluar']);
      if (bukti != null) {
        final id = row['id'] as String;
        final tiket = id.startsWith('apj-tempo:') ? id.split(':')[1] : id;
        final ref = (bukti['referensi'] as String).trim().toUpperCase();
        // Konfirmasi APJ bisa berbeda untuk satu pengeluaran yang sama.
        final identitas = jsonEncode([bukti['transaksi_id'],
          bukti['pembayaran_id'], bukti['metode'], ref, bukti['nominal']]);
        if (terlihat.add(identitas)) {
          hasil.add({...bukti, 'entitas': row['entitas_id'], 'tiket': tiket,
            'referensi': ref});
        }
      }
    }
    return hasil;
  }

  Future<void> catatPenahananTempo(String tiket, AksesLaporan akses, String alasan) async {
    await _db.transaction((txn) async {
      final state = await getSyncStateInExecutor(txn);
      final aktor = await akses.aktorBerwenang(_db,
          AksiRbac.finalisasiSelisihAtauVoidTerkendali, executor: txn);
      final rows = await txn.query('sync_konflik', where: 'id = ?', whereArgs: [tiket]);
      final konflik = rows.isEmpty ? null : SyncKonflik.fromDbMap(rows.single);
      if (state == null || state.deviceRole != DeviceRole.utama ||
          aktor.peran != PeranPengguna.apj || konflik == null || !konflik.isTerbuka ||
          !konflik.buktiDitahan || alasan.trim().isEmpty) {
        throw const DomainValidationException('Periksa hak APJ, tiket dan alasan penahanan.');
      }
      final now = _clock();
      final bukti = await txn.query('sync_konflik', columns: ['id', 'detail_json'],
          where: "entitas_id = ? AND status = 'selesai'", whereArgs: [konflik.entitasId]);
      final log = await _insertAuditLog(txn, waktuLog: formatWaktuMutasi(now),
          deviceId: state.deviceId, aksi: 'tahan_bukti_tempo', petugas: aktor.nama,
          namaApoteker: aktor.nama, nomorSipa: aktor.nomorSipa, catatan: alasan.trim(),
          detailJson: jsonEncode({'tiket': tiket, 'apj': aktor.id,
            'bukti': bukti.map(_idBuktiTempo).whereType<String>().toList()}));
      await enqueueOutboxEvent(txn, aggregateType: 'sync_audit_log', aggregateId: log.id,
          eventType: 'sync_audit_log_recorded', payload: {'audit_log': log.toDbMap()},
          now: now, uuid: _uuid);
    });
  }

  Future<SyncKonflik> selesaikanKonflikNonStok({
    required String konflikId,
    required String alasanRekonsiliasi,
    String? hasilInvestigasi,
    String? namaApoteker,
    String? nomorSipa,
    String petugas = 'Owner',
    BuktiKeluarTempo? buktiKeluar,
  }) async {
    final cleanAlasan = alasanRekonsiliasi.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Catatan penyelesaian konflik wajib diisi.',
      );
    }
    final cleanInvestigasi = (hasilInvestigasi ?? '').trim();
    var cleanApj = (namaApoteker ?? '').trim();
    var cleanSipa = (nomorSipa ?? '').trim();
    var petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();
    final now = _clock();
    final nowIso = now.toIso8601String();
    final waktuStr = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final syncState = await getSyncStateInExecutor(txn);
      if (syncState == null || syncState.deviceRole != DeviceRole.utama) {
        throw const DomainValidationException(
          'Penyelesaian konflik sync hanya dapat dilakukan pada Perangkat Utama.',
        );
      }
      final rows = await txn.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Tiket konflik tidak ditemukan.');
      }
      final konflik = SyncKonflik.fromDbMap(rows.first);
      if (konflik.status == StatusKonflikSync.selesai) {
        throw const DomainValidationException(
          'Tiket konflik ini sudah diselesaikan.',
        );
      }
      if (konflik.id.startsWith('rsp:')) {
        throw const DomainValidationException('Selesaikan konflik di detail resep dengan PIN apoteker.');
      }
      if (!konflik.isTerbuka || konflik.menungguBuktiRefund ||
          konflik.menungguBuktiRetur) {
        throw const DomainValidationException(
          'Periksa temuan terbaru dan bukti pengembalian sebelum mencatat penyelesaian.',
        );
      }
      if (konflik.isObatTerkendali &&
          (cleanApj.isEmpty || cleanSipa.isEmpty)) {
        throw const DomainValidationException(
          'Konflik pada obat terkendali wajib mencantumkan Nama Apoteker dan Nomor SIPA.',
        );
      }

      final detail = _decodeDetailJsonMap(konflik.detailJson);
      Map<String, Object?>? keluar;
      if (detail['tahan_bukti'] == true) {
        throw const DomainValidationException('Bukti bertentangan. Periksa riwayat APJ.');
      }
      if (buktiKeluar != null) {
        final bukti = buktiKeluar;
        final aktor = await bukti.apj.aktorBerwenang(_db,
            AksiRbac.finalisasiSelisihAtauVoidTerkendali, executor: txn);
        final ref = bukti.referensi.trim().toUpperCase();
        final lama = await _pengembalianTempo(txn);
        if (!konflik.isKelebihanCicilanTempo ||
            detail['transaksi_id'] != bukti.transaksiId ||
            detail['total_kelebihan'] == null ||
            ref.isEmpty || lama.any((r) => r['referensi'] == ref) ||
            !const ['Kas', 'Bank'].contains(bukti.metode)) {
          throw const DomainValidationException('Periksa nota, metode dan referensi unik.');
        }
        final saldo = await txn.rawQuery('''
          SELECT SUM(b.nominal) - p.total_piutang - p.retur_offset_awal AS total,
                 SUM(CASE WHEN b.id = ? THEN b.nominal ELSE 0 END) AS asal
          FROM piutang p JOIN transaksi t ON t.id = p.transaksi_id
          JOIN piutang_pembayaran b ON b.piutang_id = p.id
          WHERE t.id = ? AND t.status_transaksi = ? AND t.metode_bayar = 'tempo'
          GROUP BY p.id
        ''', [bukti.pembayaranId, bukti.transaksiId, StatusTransaksi.selesai.dbValue]);
        final sebelumnya = lama.where((r) => r['entitas'] == konflik.entitasId);
        final terbayar = sebelumnya.fold<int>(0, (n, r) => n + (r['nominal'] as int));
        final alokasi = sebelumnya.where((r) => r['pembayaran_id'] == bukti.pembayaranId)
            .fold<int>(0, (n, r) => n + (r['nominal'] as int));
        if (saldo.length != 1 || saldo.single['total'] != detail['total_kelebihan'] ||
            terbayar != detail['terverifikasi'] || bukti.nominal <= 0 ||
            bukti.nominal > (saldo.single['total'] as int) - terbayar ||
            bukti.nominal > (saldo.single['asal'] as int) - alokasi) {
          throw const DomainValidationException('Periksa pembayaran asal dan sisa terbaru.');
        }
        cleanApj = petugasFinal = aktor.nama;
        cleanSipa = aktor.nomorSipa ?? '';
        keluar = {
          'transaksi_id': bukti.transaksiId, 'pembayaran_id': bukti.pembayaranId,
          'nominal': bukti.nominal, 'metode': bukti.metode, 'referensi': ref,
          'apj_id': aktor.id, 'perangkat': syncState.deviceId, 'waktu': nowIso,
        };
      }
      final buktiGabungan = await _legacyReturResolutionEvidence(txn, rows.single);
      final nomorRekonsiliasi = await _generateNextDocNumber(
        txn,
        table: 'sync_konflik',
        column: 'nomor_rekonsiliasi',
        prefix: 'REC',
        date: now,
      );

      await txn.update(
        'sync_konflik',
        <String, Object?>{
          'nomor_rekonsiliasi': nomorRekonsiliasi,
          'status': StatusKonflikSync.selesai.dbValue,
          'kategori_temuan': KategoriTemuanSync.resolusiAtribut.dbValue,
          'alasan_rekonsiliasi': cleanAlasan,
          'hasil_investigasi':
              cleanInvestigasi.isEmpty ? null : cleanInvestigasi,
          'nama_apoteker': cleanApj.isEmpty ? null : cleanApj,
          'nomor_sipa': cleanSipa.isEmpty ? null : cleanSipa,
          'diselesaikan_oleh': petugasFinal,
          'diselesaikan_pada': nowIso,
          if (keluar != null) ...{
            'detail_json': jsonEncode({
              ...detail,
              'uang_keluar': keluar,
              // Uang keluar yang baru sah mengganti hitungan sementara saat
              // tiket terbuka; tanpa ini snapshot "terverifikasi: 0" dari masa
              // terbuka ikut tersimpan padahal bukti sudah tercatat.
              'terverifikasi': (detail['terverifikasi'] as int? ?? 0) +
                  (buktiKeluar?.nominal ?? 0),
              'selisih_refund': (detail['total_kelebihan'] as int? ?? 0) -
                  ((detail['terverifikasi'] as int? ?? 0) +
                      (buktiKeluar?.nominal ?? 0)),
              // Semua keputusan APJ tersimpan sebagai daftar append-only;
              // keputusan kedua tidak menimpa yang pertama.
              'keputusan_apj': [
                ...((detail['keputusan_apj'] as List?) ?? const []),
                {
                  'id': _idBuktiTempo({
                    'id': konflikId,
                    'detail_json': jsonEncode({...detail, 'uang_keluar': keluar}),
                    'alasan_rekonsiliasi': cleanAlasan,
                    'hasil_investigasi': cleanInvestigasi,
                    'diselesaikan_pada': nowIso,
                    'diselesaikan_oleh': petugasFinal,
                  }),
                  'alasan': cleanAlasan,
                  if (cleanInvestigasi.isNotEmpty)
                    'hasil_investigasi': cleanInvestigasi,
                  'nama_apoteker': cleanApj,
                  'nomor_sipa': cleanSipa,
                  'diselesaikan_oleh': petugasFinal,
                  'diselesaikan_pada': nowIso,
                  'perangkat': syncState.deviceId,
                },
              ],
            }),
            'ringkasan': '${konflik.ringkasan}\nAPJ $cleanApj memverifikasi '
                '${formatRupiah(buktiKeluar!.nominal)} via ${buktiKeluar.metode} '
                '· ${keluar['referensi']} · ${buktiKeluar.pembayaranId}',
          },
          if (buktiGabungan != null)
            'detail_json': jsonEncode({
              ..._decodeDetailJsonMap(konflik.detailJson),
              'bukti_gabungan': buktiGabungan,
            }),
        },
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
      );

      final updatedKonflikRow = (await txn.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
        limit: 1,
      ))
          .first;

      final auditEntry = await _insertAuditLog(
        txn,
        waktuLog: waktuStr,
        deviceId: syncState.deviceId,
        aksi: 'rekonsiliasi_sync_selesai',
        petugas: petugasFinal,
        namaApoteker: cleanApj.isEmpty ? null : cleanApj,
        nomorSipa: cleanSipa.isEmpty ? null : cleanSipa,
        catatan: 'Resolusi $nomorRekonsiliasi (${konflik.tipeKonflik.label}): $cleanAlasan',
      );

      await enqueueOutboxEvent(
        txn,
        aggregateType: 'sync_konflik',
        aggregateId: konflikId,
        eventType: 'rekonsiliasi_sync_selesai',
        payload: <String, Object?>{
          'konflik': Map<String, Object?>.from(updatedKonflikRow),
          'audit_log': auditEntry.toDbMap(),
        },
        now: now,
        uuid: _uuid,
      );
    });

    return (await getConflictById(konflikId))!;
  }

  /// Tindakan "buat jurnal koreksi" dari tiket konflik saldo awal. Baris
  /// final yang sudah beku tidak disentuh; selisih nilai diposting lewat
  /// jurnal koreksi resmi, lalu tiket ditutup dengan catatan alasan.
  /// Daftar akun APJ aktif untuk pemilih petugas pada aksi koreksi.
  Future<List<Map<String, Object?>>> listAkunApjAktif() async {
    final rows = await _db.query(
      'pengguna',
      columns: <String>['id', 'nama', 'nomor_sipa'],
      where: "peran = 'apj' AND is_aktif = 1",
      orderBy: 'nama COLLATE NOCASE ASC',
    );
    return rows.map((r) => Map<String, Object?>.from(r)).toList();
  }

  Future<KoreksiSaldoAwalResult> buatJurnalKoreksiSaldoAwalDariKonflik({
    required String konflikId,
    required String aktorId,
    required int nominalBaru,
    required String alasan,
    String? namaApoteker,
    String? nomorSipa,
  }) async {
    final rows = await _db.query(
      'sync_konflik',
      where: 'id = ?',
      whereArgs: <Object?>[konflikId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException('Tiket konflik tidak ditemukan.');
    }
    final konflik = SyncKonflik.fromDbMap(rows.first);
    if (konflik.tipeKonflik != TipeKonflikSync.konflikSaldoAwalNominal) {
      throw const DomainValidationException(
        'Tiket ini bukan konflik saldo awal; gunakan penyelesaian konflik biasa.',
      );
    }
    final detailJson = konflik.detailJson;
    final detail = detailJson == null || detailJson.isEmpty
        ? null
        : _asMap(jsonDecode(detailJson));
    final akunId = detail?['akun_id'] as String?;
    if (akunId == null) {
      throw const DomainValidationException(
        'Tiket tidak memuat akun saldo awal yang dapat dikoreksi.',
      );
    }
    // Petugas pemanggil wajib APJ yang benar-benar ada dan aktif. Tidak lagi
    // memakai APJ pertama di database, sehingga jejak jurnal dapat dipercaya.
    final aktorRows = await _db.query(
      'pengguna',
      where: 'id = ?',
      whereArgs: <Object?>[aktorId.trim()],
      limit: 1,
    );
    if (aktorRows.isEmpty) {
      throw const AuthorizationException(
        'Petugas yang membuat jurnal koreksi tidak ditemukan.',
      );
    }
    final aktor = Pengguna.fromDbMap(aktorRows.first);
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: AksiRbac.finalisasiSelisihAtauVoidTerkendali,
      now: _clock(),
    );
    final result = await AkuntansiRepository(_appDb, clock: _clock)
        .buatJurnalKoreksiSaldoAwal(
      akunId: akunId,
      nominalBaru: nominalBaru,
      alasan: alasan,
      aktorId: aktor.id,
      aktorPeran: PeranPengguna.apj,
      tanggal: _clock().toIso8601String().substring(0, 10),
    );
    await selesaikanKonflikNonStok(
      konflikId: konflikId,
      alasanRekonsiliasi:
          '${alasan.trim()} (jurnal koreksi ${result.jurnalId})',
      hasilInvestigasi:
          'Nilai final lama ${result.nilaiLama} dikoreksi ke ${result.nilaiBaru} '
          'lewat jurnal, bukan dengan mengubah baris beku.',
      namaApoteker: namaApoteker ?? aktor.nama,
      nomorSipa: nomorSipa ?? aktor.nomorSipa,
      petugas: aktor.nama,
    );
    return result;
  }

  static const _obatAnalitikKeys = ['lead_time_hari', 'safety_stock'];
  static const _syncCodeSuffix = '-SYNC-';
  static const _voidWithoutSale =
      'Event void menunggu nota penjualan dari sinkronisasi.';
  static const _voidWithoutPayments =
      'Pembatalan menunggu pembayaran yang sudah tercakup dalam pengembalian.';
  static const _piutangWithoutMatch =
      'Event menunggu bukti kecocokan Piutang dari sinkronisasi.';
  static const _fakturBelumAda =
      'Menunggu faktur sumber dari sinkronisasi.';
  static const _jurnalWithoutReference =
      'Jurnal menunggu bukti jurnal asal dari sinkronisasi.';
  static const _refundWithoutShift =
      'Retur tunai menunggu shift pembayar dari sinkronisasi.';
  static const _piutangReplacementConflict =
      'memiliki pembayaran atau data tagihan berbeda';

  Map<String, Object?> _obatPayloadForSync(Map<String, Object?> payload) {
    final obat = _asMap(payload['obat']);
    if (obat == null) return payload;
    final wireObat = Map<String, Object?>.of(obat);
    final analitik = <String, Object?>{
      for (final key in _obatAnalitikKeys)
        if (wireObat.containsKey(key)) key: wireObat.remove(key),
    };
    return <String, Object?>{
      ...payload,
      'obat': wireObat,
      if (analitik.isNotEmpty) 'analitik_obat': analitik,
    };
  }

  static const _periksaJurnal = 'Periksa paket jurnal asli sebelum pembukuan.';

  String _buktiJurnal(SyncPullEvent event) {
    // Urutan kunci objek dapat berubah saat server menyandikan ulang JSON.
    Object? urut(Object? nilai) {
      if (nilai is Map) {
        final kunci = nilai.keys.cast<String>().toList()..sort();
        return {for (final key in kunci) key: urut(nilai[key])};
      }
      if (nilai is List) return nilai.map(urut).toList();
      return nilai;
    }

    return sha256.convert(utf8.encode(jsonEncode([
      event.eventId, event.serverSeq, event.sourceDeviceId, event.eventType,
      event.aggregateType, event.aggregateId, event.hlcTimestamp, urut(event.payload),
    ]))).toString();
  }

  Future<bool> _cocokJurnalAwal(String id, SyncPullEvent? event) async {
    final tiket = await _db.query('sync_konflik',
        where: "tipe_konflik = 'jurnal_beracun' AND entitas_id = ?",
        whereArgs: [id]);
    final bukti = event == null ? null : _buktiJurnal(event);
    if (bukti != null && tiket.isNotEmpty && tiket.every((row) =>
        _decodeDetailJsonMap(row['detail_json'] as String?)['jurnal_sha256'] == bukti)) {
      return true;
    }

    // Tiket yang sudah direkonsiliasi tetap utuh. Jangan ambil bukti dari paket ulang.
    if (!tiket.any((row) => row['status'] == 'terbuka')) {
      await _db.insert('sync_konflik', {
        'id': _uuid.v4(),
        'tipe_konflik': 'jurnal_beracun',
        'tingkat': 'sedang',
        'status': 'terbuka',
        'entitas_id': id,
        'is_obat_terkendali': 0,
        'ringkasan': _periksaJurnal,
        'detail_json': tiket.isEmpty ? '{}' : tiket.first['detail_json'] ?? '{}',
        'created_at': _clock().toIso8601String(),
      });
    } else {
      await _db.rawUpdate('''
        UPDATE sync_konflik SET ringkasan = ? || ' ' || ringkasan
        WHERE tipe_konflik = 'jurnal_beracun' AND entitas_id = ?
          AND status = 'terbuka' AND instr(ringkasan, ?) = 0
      ''', [_periksaJurnal, id, _periksaJurnal]);
    }
    return false;
  }

  Future<bool> _tahanJurnalTarikBiasa(SyncPullEvent event) async {
    // Putus setelah tiket tersimpan dapat meninggalkan kursor dan status di posisi lama.
    final rows = await _db.rawQuery('''
      SELECT k.detail_json, e.status FROM sync_konflik k
      LEFT JOIN sync_applied_events e ON e.event_id = k.entitas_id
      WHERE k.tipe_konflik = 'jurnal_beracun' AND k.entitas_id = ?
        AND (e.status IS NULL OR e.status = 'gagal')
      LIMIT 1
    ''', [event.eventId]);
    if (rows.isEmpty) return false;
    if (rows.single['status'] == null) {
      final awal = _decodeDetailJsonMap(rows.single['detail_json'] as String?);
      await _db.insert('sync_applied_events', {
        'event_id': event.eventId,
        'server_seq': awal['server_seq'] is int ? awal['server_seq'] : event.serverSeq,
        'source_device_id': awal['source_device_id'] is String
            ? awal['source_device_id'] : event.sourceDeviceId,
        'event_type': 'jurnal_posted',
        'applied_at': _clock().toIso8601String(),
        'status': 'gagal',
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    return !await _cocokJurnalAwal(event.eventId, event);
  }

  Future<void> _retryDependencyFailures({
    required Set<String> jurnalDitahan,
    required String serverUrl,
    required String authToken,
    required void Function(SyncPullEvent, Map<String, String>) onApplied,
  }) async {
    final schemaVersion = await _db.getVersion();
    final failures = await _db.rawQuery('''
      SELECT DISTINCT e.event_id, e.server_seq, e.event_type
      FROM sync_applied_events e
      LEFT JOIN sync_konflik k ON k.entitas_id = e.event_id
        AND k.tipe_konflik = 'jurnal_beracun'
        AND (k.status = 'terbuka' OR instr(k.ringkasan, ?) > 0
          OR e.event_type = 'jurnal_posted')
      WHERE e.status = 'gagal' AND e.server_seq > 0
        AND (
          (e.event_type = 'jurnal_posted' AND (k.id IS NULL OR instr(k.ringkasan, ?) > 0))
          OR e.event_type = 'konsinyasi_keputusan_setoran_recorded'
          OR
          (e.event_type = 'konsinyasi_setoran_recorded'
            AND ? >= 18
            AND k.ringkasan LIKE '%no column named tunggu_apj%')
          OR
          (e.event_type = 'obat_upserted'
            AND (k.ringkasan LIKE '%no column named lead_time_hari%'
              OR k.ringkasan LIKE '%no column named safety_stock%'))
          OR
          (e.event_type IN ('obat_upserted', 'batch_snapshot_synced',
              'stok_masuk_recorded', 'stok_keluar_fefo_recorded',
              'konsinyasi_stok_recorded', 'konsinyasi_setoran_recorded',
              'stok_mutasi_spesifik_recorded', 'batch_status_changed',
              'transaksi_created', 'retur_penjualan_created', 'transaksi_voided',
              'piutang_created', 'piutang_payment_recorded')
            AND k.ringkasan LIKE '%FOREIGN KEY constraint failed%')
          OR
          (e.event_type = 'transaksi_voided'
            AND (instr(k.ringkasan, ?) > 0 OR instr(k.ringkasan, ?) > 0))
          OR
          (e.event_type IN ('transaksi_voided', 'retur_penjualan_created')
            AND instr(k.ringkasan, ?) > 0)
          OR
          (e.event_type = 'retur_penjualan_created'
            AND instr(k.ringkasan, ?) > 0)
          OR
          (e.event_type IN ('pembelian_reversed', 'jurnal_posted')
            AND instr(k.ringkasan, ?) > 0)
          OR
          (e.event_type IN ('jurnal_posted', 'jurnal_manual_draf_upserted')
            AND (instr(k.ringkasan, ?) > 0
              OR k.ringkasan LIKE '%FOREIGN KEY constraint failed%'))
        )
      ORDER BY CASE WHEN e.event_type = 'obat_upserted' THEN 0 ELSE 1 END,
        e.server_seq
    ''', <Object?>[
      _fakturBelumAda, _periksaJurnal, schemaVersion, _voidWithoutSale, _voidWithoutPayments,
      _piutangWithoutMatch, _refundWithoutShift, _fakturBelumAda, _jurnalWithoutReference,
    ]);
    final legacyCreations = <String, SyncPullEvent?>{};
    for (final row in failures) {
      if (jurnalDitahan.contains(row['event_id'])) continue;
      final seq = row['server_seq'] as int;
      final event = await _fetchStoredEvent(
        serverUrl: serverUrl,
        authToken: authToken,
        seq: seq,
        eventId: row['event_id'] as String,
      );
      if (row['event_type'] == 'jurnal_posted' &&
          !await _cocokJurnalAwal(row['event_id'] as String, event)) {
        continue;
      }
      if (event == null || event.eventType != row['event_type']) continue;
      final touched = <String, String>{};
      final legacyPiutang = await _findLegacyPiutangCreation(
        dependent: event,
        serverUrl: serverUrl,
        authToken: authToken,
        checkedEvents: legacyCreations,
      );
      try {
        final outcome = await _applyRemoteEventInTransaction(
          event,
          deferNegativeCheck: true,
          touchedBatchesOut: touched,
          retryFailed: true,
          legacyPiutang: legacyPiutang,
          onRecoveredPiutang: (creation) => onApplied(creation, const {}),
        );
        if (outcome == 'applied') {
          onApplied(event, touched);
        }
      } on DatabaseException catch (error) {
        if (event.eventType == 'piutang_created' || legacyPiutang != null) {
          await _catatEventGagal(
            event,
            error,
            piutangAsal: _asMap(legacyPiutang?.payload['piutang']),
          );
        }
      } on DomainValidationException catch (error) {
        if (error is _PiutangRecoveryConflict) {
          await _catatEventGagal(event, error);
        } else if (error.message != _voidWithoutSale &&
            error.message != _fakturBelumAda &&
            error.message != _jurnalWithoutReference) {
          rethrow;
        }
      }
    }
  }

  Future<SyncPullEvent?> _findLegacyPiutangCreation({
    required SyncPullEvent dependent,
    required String serverUrl,
    required String authToken,
    required Map<String, SyncPullEvent?> checkedEvents,
    bool includePayments = true,
  }) async {
    final (piutangId, transaksiId) = piutangSyncReference(
      dependent.eventType, dependent.payload,
    );
    if (piutangId == null) return null;
    final hasLink = _piutangLink(dependent.payload) != null;
    if (!includePayments && !hasLink &&
        dependent.eventType == 'piutang_payment_recorded') {
      return null;
    }
    final canonicalId = await _resolveCanonicalId(_db, 'piutang', piutangId);
    final existing = await _db.query(
      'piutang', columns: ['id'], where: 'id = ?', whereArgs: [canonicalId],
    );
    if (existing.isNotEmpty) return null;
    if (transaksiId != null) {
      final replacements = await _db.query(
        'piutang', columns: ['id'], where: 'transaksi_id = ?',
        whereArgs: [transaksiId],
      );
      if (replacements.isEmpty) return null;
    }

    // v0.9.1 bisa menandai event sebagai applied meski INSERT OR IGNORE
    // melewatkan tagihan. Hanya payload asli yang membuktikan ID notanya.
    final candidates = await _db.rawQuery('''
      SELECT e.server_seq, e.event_id, e.status
      FROM sync_applied_events e
      WHERE e.event_type = 'piutang_created'
        AND e.server_seq > 0 AND e.server_seq < ?
        AND (e.status = 'applied' OR (
          e.status = 'gagal' AND ? = 1 AND e.source_device_id = ?
          AND EXISTS (
            SELECT 1 FROM sync_konflik k WHERE k.entitas_id = e.event_id
              AND k.tipe_konflik = 'jurnal_beracun' AND k.status = 'terbuka'
              AND instr(k.ringkasan, ?) > 0
          )
        ))
      ORDER BY e.server_seq DESC
    ''', [dependent.serverSeq, hasLink ? 1 : 0,
      dependent.sourceDeviceId, _piutangReplacementConflict]);
    for (final row in candidates) {
      final id = row['event_id'] as String;
      if (!checkedEvents.containsKey(id)) {
        checkedEvents[id] = await _fetchStoredEvent(
          serverUrl: serverUrl,
          authToken: authToken,
          seq: row['server_seq'] as int,
          eventId: id,
        );
      }
      final event = checkedEvents[id];
      if (event == null || event.eventType != 'piutang_created') continue;
      final piutang = _asMap(event.payload['piutang']);
      if (piutang?['id'] == piutangId &&
          (transaksiId == null || piutang?['transaksi_id'] == transaksiId) &&
          (row['status'] == 'applied' ||
              event.sourceDeviceId == dependent.sourceDeviceId)) {
        return event;
      }
    }
    return null;
  }

  ({Set<String> originIds, Set<String> paymentIds})? _piutangLink(
    Map<String, Object?> payload,
  ) {
    final link = _asMap(payload['piutang_kaitan']);
    final origins = link?['asal_ids'];
    final payments = link?['pembayaran_ids'];
    if (origins is! List || origins.isEmpty || payments is! List) return null;
    if (origins.any((id) => id is! String) || payments.any((id) => id is! String)) {
      return null;
    }
    return (originIds: origins.cast<String>().toSet(),
        paymentIds: payments.cast<String>().toSet());
  }

  Future<SyncPullEvent?> _fetchStoredEvent({
    required String serverUrl,
    required String authToken,
    required int seq,
    required String eventId,
  }) async {
    final response = await _client.pullEvents(
      serverUrl: serverUrl,
      authToken: authToken,
      sinceSeq: seq - 1,
      limit: 1,
    );
    if (response.events.isEmpty) return null;
    final event = response.events.first;
    return event.serverSeq == seq && event.eventId == eventId ? event : null;
  }

  Future<int> _repairLegacyRefundLinks({
    required String serverUrl,
    required String authToken,
  }) async {
    final pending = await _db.query(
      'sync_applied_events',
      columns: ['event_id', 'server_seq'],
      where: 'refund_link_checked = 0',
      orderBy: 'server_seq',
    );
    if (pending.isEmpty) return 0;
    final versi = await _db.getVersion();
    var repaired = 0;
    var batasHalaman = 0;
    var halaman = <int, SyncPullEvent>{};
    for (final row in pending) {
      final seq = row['server_seq'] as int;
      if (seq > batasHalaman) {
        final response = await _client.pullEvents(
          serverUrl: serverUrl, authToken: authToken,
          sinceSeq: seq - 1, limit: 100,
        );
        if (response.events.isEmpty) break;
        halaman = {for (final event in response.events) event.serverSeq: event};
        batasHalaman = response.events.last.serverSeq;
      }
      final event = halaman[seq];
      if (event == null || event.eventId != row['event_id'] ||
          event.eventType != 'retur_penjualan_created') {
        continue;
      }
      final linked = await _db.transaction((txn) async {
        final shiftId = event.payload['shift_refund_id'];
        final retur = _asMap(event.payload['retur']);
        bool? restored = false;
        if (retur != null && shiftId is String) {
          restored = await _restoreRefundLink(txn, retur, shiftId);
        } else if (retur != null && versi >= 27 && shiftId == null &&
            event.payload.containsKey('shift_refund_id')) {
          await _simpanPenandaLuarShift(txn, retur, versi);
        }
        if (restored != null) {
          await txn.update(
            'sync_applied_events',
            {'refund_link_checked': 1},
            where: 'event_id = ?',
            whereArgs: [event.eventId],
          );
        }
        return restored;
      });
      if (linked == true) repaired++;
    }
    return repaired;
  }

  Future<void> _simpanPenandaLuarShift(
    Transaction txn,
    Map<String, Object?> retur,
    int versi,
  ) async {
    final returId = retur['id'];
    if (returId is! String || retur['metode_refund'] != 'tunai') return;
    await txn.rawInsert('''
      INSERT OR IGNORE INTO retur_tunai_luar_shift(retur_id)
      SELECT id FROM retur_penjualan
      WHERE id = ? AND transaksi_id = ? AND total_nilai_retur = ?
        AND metode_refund = 'tunai' AND shift_refund_id IS NULL
    ''', [returId, retur['transaksi_id'], retur['total_nilai_retur']]);
    if (versi >= 27) await simpanAuditReturLuarShift(txn, returId, _clock());
  }

  Future<bool?> _restoreRefundLink(
    Transaction txn,
    Map<String, Object?> retur,
    String shiftId,
  ) async {
    if (retur['metode_refund'] != 'tunai' || shiftId.isEmpty) return false;
    final id = retur['id'];
    final match = await txn.query(
      'retur_penjualan',
      columns: ['id'],
      where: "id = ? AND transaksi_id = ? AND total_nilai_retur = ? "
          "AND metode_refund = 'tunai' AND shift_refund_id IS NULL",
      whereArgs: [id, retur['transaksi_id'], retur['total_nilai_retur']],
    );
    if (match.isEmpty) return false;
    final shift = await txn.query(
      'shift_kasir',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [shiftId],
    );
    if (shift.isEmpty) return null;

    // Izinkan hanya pengisian tautan yang hilang, dalam transaksi yang sama.
    await txn.execute('DROP TRIGGER trg_retur_penjualan_no_update');
    await txn.update(
      'retur_penjualan',
      {'shift_refund_id': shiftId},
      where: 'id = ?',
      whereArgs: [id],
    );
    await txn.execute(kTriggerReturPenjualanNoUpdate);
    return true;
  }

  Future<int> _repairLegacyVoidHeaders({
    required String serverUrl,
    required String authToken,
  }) async {
    // Penerima lama bisa mencatat mutasi dan event pada waktu yang sama tanpa nota.
    final candidates = await _db.rawQuery('''
      SELECT DISTINCT e.event_id, e.server_seq
      FROM sync_applied_events e
      JOIN mutasi_stok m ON m.synced_at = e.applied_at
      JOIN transaksi t ON (
        t.nomor_nota = m.no_dokumen_ref
        OR instr(t.nomor_nota, m.no_dokumen_ref || ?) = 1
      )
      WHERE e.event_type = 'transaksi_voided' AND e.status = 'applied'
        AND e.server_seq > 0 AND m.jenis_ref = 'void_transaksi'
        AND (t.status_transaksi = 'selesai' OR (
          t.status_transaksi = 'dibatalkan' AND EXISTS (
            SELECT 1 FROM piutang p WHERE p.transaksi_id = t.id
              AND (p.status != 'dibatalkan' OR p.sisa_piutang != 0)
          )
        ))
      ORDER BY e.server_seq
    ''', <Object?>[_syncCodeSuffix]);
    var repaired = 0;
    final legacyCreations = <String, SyncPullEvent?>{};
    for (final row in candidates) {
      final event = await _fetchStoredEvent(
        serverUrl: serverUrl,
        authToken: authToken,
        seq: row['server_seq'] as int,
        eventId: row['event_id'] as String,
      );
      if (event == null || event.eventType != 'transaksi_voided') continue;
      final trxId = event.payload['transaksi_id'] as String?;
      final mutations = _asMapList(event.payload['mutasi_list']);
      if (trxId == null || mutations.isEmpty) continue;
      final legacyPiutang = await _findLegacyPiutangCreation(
        dependent: event,
        serverUrl: serverUrl,
        authToken: authToken,
        checkedEvents: legacyCreations,
      );
      try {
        final updated = await _db.transaction((txn) async {
          final rows = await txn.rawQuery('''
            SELECT t.status_transaksi FROM transaksi t
            WHERE t.id = ? AND (t.status_transaksi = 'selesai' OR (
              t.status_transaksi = 'dibatalkan' AND EXISTS (
                SELECT 1 FROM piutang p WHERE p.transaksi_id = t.id
                  AND (p.status != 'dibatalkan' OR p.sisa_piutang != 0)
              )
            ))
          ''', [trxId]);
          if (rows.isEmpty) return false;
          for (final mutation in mutations) {
            final stored = await txn.query(
              'mutasi_stok',
              columns: <String>['id'],
              where: "id = ? AND jenis_ref = 'void_transaksi'",
              whereArgs: <Object?>[mutation['id']],
            );
            if (stored.isEmpty) return false;
          }
          final nowIso = _clock().toIso8601String();
          final link = legacyPiutang?.sourceDeviceId == event.sourceDeviceId
              ? _piutangLink(event.payload)
              : null;
          if (legacyPiutang != null) {
            await _applyRemotePiutangCreated(
              txn,
              payload: legacyPiutang.payload,
              remoteCode: _extractRemoteDeviceCode(legacyPiutang.hlcTimestamp),
              sourceDeviceId: legacyPiutang.sourceDeviceId,
              nowIso: nowIso,
              link: link,
              dependentVoid: event.payload,
            );
          }
          if (rows.single['status_transaksi'] == 'dibatalkan') {
            if (!await _applyRemotePiutangVoid(
              txn, trxId: trxId, payload: event.payload, nowIso: nowIso,
            )) {
              return false;
            }
          } else {
            await _updateRemoteVoidHeader(
              txn, trxId: trxId, payload: event.payload, nowIso: nowIso,
            );
          }
          if (legacyPiutang != null && link != null) {
            await _markRecovered(txn, legacyPiutang.eventId, nowIso);
          }
          await _markRecovered(txn, event.eventId, nowIso);
          return true;
        });
        if (updated) repaired++;
      } on _PiutangRecoveryConflict catch (error) {
        await _catatEventGagal(event, error);
      }
    }
    return repaired;
  }

  Future<String> _applyRemoteEventInTransaction(
    SyncPullEvent event, {
    bool deferNegativeCheck = false,
    Map<String, String>? touchedBatchesOut,
    bool retryFailed = false,
    SyncPullEvent? legacyPiutang,
    void Function(SyncPullEvent)? onRecoveredPiutang,
  }) async {
    var creationRecovered = false;
    final outcome = await _db.transaction((txn) async {
      final localState = (await getSyncStateInExecutor(txn))!;
      final now = _clock();
      final nowIso = now.toIso8601String();

      final rekonsiliasi = event.eventType == 'rekonsiliasi_sync_selesai'
          ? _asMap(event.payload['konflik']) : null;
      final idBukti = _idBuktiTempo(rekonsiliasi);
      final idTerapan = idBukti ?? event.eventId;
      final alreadyApplied = await txn.query(
        'sync_applied_events',
        columns: <String>['status'],
        where: 'event_id = ?',
        whereArgs: <Object?>[idTerapan],
        limit: 1,
      );
      final wasFailed = alreadyApplied.isNotEmpty &&
          alreadyApplied.single['status'] == 'gagal';
      if (retryFailed ? !wasFailed : alreadyApplied.isNotEmpty) {
        return 'skipped_duplicate';
      }

      var milikSendiri = event.sourceDeviceId == localState.deviceId;
      if (milikSendiri && idBukti != null) {
        // Hash keputusan kini memuat id tiket, alasan, dan metadata penyelesaian.
        // Bandingkan baris dengan kolom lengkap itu, dan bila id agregat sudah
        // berganti (salinan DB / tiket turunan), kenali lewat jejak uang keluar.
        final lokal = await txn.query('sync_konflik',
            columns: ['id', 'detail_json', 'alasan_rekonsiliasi',
              'hasil_investigasi', 'diselesaikan_pada', 'diselesaikan_oleh'],
            where: 'id = ?', whereArgs: [event.aggregateId]);
        if (_idBuktiTempo(lokal.firstOrNull) == idBukti) {
          milikSendiri = true;
        } else {
          // Fallback hanya untuk salinan/tiket yang identitasnya benar-benar
          // sama: cocokkan hash penuh, bukan sekadar kemunculan id tiket di
          // detail_json (id tiket asal bisa ikut di nomor asal salinan).
          final kandidat = await txn.query('sync_konflik',
              columns: ['id', 'detail_json', 'alasan_rekonsiliasi',
                'hasil_investigasi', 'diselesaikan_pada', 'diselesaikan_oleh'],
              where: "status = 'selesai' AND entitas_id LIKE ?",
              whereArgs: ['${SyncKonflik.kelebihanCicilanTempoPrefix}%']);
          final incoming = rekonsiliasi!;
          final buktiMasuk = _asMap(
              _decodeDetailJsonMap(incoming['detail_json'] as String?)['uang_keluar']);
          milikSendiri = kandidat.any((row) =>
              _idBuktiTempo(row) == idBukti ||
              (buktiMasuk != null &&
              _asMap(_decodeDetailJsonMap(
                      row['detail_json'] as String?)['uang_keluar'])
                  .toString() == buktiMasuk.toString()));
        }
      }
      if (milikSendiri) {
        await txn.insert(
          'sync_applied_events',
          <String, Object?>{
            'event_id': idTerapan,
            'server_seq': event.serverSeq,
            'source_device_id': event.sourceDeviceId,
            'event_type': event.eventType,
            'applied_at': nowIso,
            'status': 'skipped_self',
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        return 'skipped_self';
      }

      // Perbarui HLC lokal agar tetap kausal terhadap event remote.
      final observed = HlcClock.observeRemote(
        lastMs: localState.hlcLastMs,
        lastCounter: localState.hlcCounter,
        nowMs: now.toUtc().millisecondsSinceEpoch,
        remoteHlc: event.hlcTimestamp,
      );
      await txn.rawUpdate(
        'UPDATE sync_state SET hlc_last_ms = ?, hlc_counter = ?, updated_at = ? WHERE id = ?',
        <Object?>[observed.lastMs, observed.lastCounter, nowIso, 'default'],
      );

      final remoteCode = _extractRemoteDeviceCode(event.hlcTimestamp);
      final touchedBatchIds = <String>{};

      final link = legacyPiutang?.sourceDeviceId == event.sourceDeviceId
          ? _piutangLink(event.payload)
          : null;
      if (legacyPiutang != null) {
        await _applyRemotePiutangCreated(
          txn,
          payload: legacyPiutang.payload,
          remoteCode: _extractRemoteDeviceCode(legacyPiutang.hlcTimestamp),
          sourceDeviceId: legacyPiutang.sourceDeviceId,
          nowIso: nowIso,
          link: link,
          dependentVoid:
              event.eventType == 'transaksi_voided' ? event.payload : null,
        );
      }
      var hasil = 'applied';
      try {
        await _dispatchRemoteEvent(
          txn, event: event, remoteCode: remoteCode, nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      } on _DuplikatFaktur {
        hasil = 'skipped_duplicate';
      } on _KonflikResep catch (konflik) {
        hasil = 'gagal';
        final tiket = await konflikResepAktif(txn, konflik.id);
        final data = {
          'ringkasan': 'Konflik versi resep. Periksa kedua perangkat di detail resep.',
          'detail_json': jsonEncode({
            'event_id': event.eventId,
            'jumlah_masuk': [for (final i in _asMapList(event.payload['items'])) i['qty_input']],
            'versi': event.payload['versi_draf'],
          }),
          'source_device_id': event.sourceDeviceId,
        };
        if (tiket == null) {
          await txn.insert('sync_konflik', {
            ...data, 'id': 'rsp:${_uuid.v4()}', 'entitas_id': konflik.id,
            'tipe_konflik': 'konflik_kode_unik', 'tingkat': 'sedang',
            'status': 'terbuka', 'created_at': nowIso,
          });
        } else {
          await txn.update('sync_konflik', data, where: 'id = ?', whereArgs: [tiket['id']]);
        }
      }

      if (deferNegativeCheck) {
        for (final batchId in touchedBatchIds) {
          touchedBatchesOut?[batchId] = event.sourceDeviceId;
        }
      } else {
        for (final batchId in touchedBatchIds) {
          await _checkNegativeBatchBalance(
            txn,
            batchId: batchId,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
        }
        if (event.eventId.startsWith('init-') && touchedBatchIds.isNotEmpty) {
          await _finalizeProvisionalNegativeBalanceTickets(
            txn,
            snapshotTouchedBatchIds: touchedBatchIds,
            nowIso: nowIso,
          );
        }
      }

      if (legacyPiutang != null && link != null) {
        creationRecovered = await _markRecovered(
          txn, legacyPiutang.eventId, nowIso,
        );
      }
      if (retryFailed) {
        await _markRecovered(txn, event.eventId, nowIso, status: hasil);
        return hasil;
      }
      await txn.insert(
        'sync_applied_events',
        <String, Object?>{
          'event_id': idTerapan,
          'server_seq': event.serverSeq,
          'source_device_id': event.sourceDeviceId,
          'event_type': event.eventType,
          'applied_at': nowIso,
          'status': hasil,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return hasil;
    });
    if (creationRecovered) onRecoveredPiutang?.call(legacyPiutang!);
    return outcome;
  }

  Future<bool> _markRecovered(
    Transaction txn,
    String eventId,
    String nowIso, {
    String status = 'applied',
  }) async {
    final updated = await txn.update(
      'sync_applied_events',
      <String, Object?>{'status': status, 'applied_at': nowIso},
      where: "event_id = ? AND status = 'gagal'",
      whereArgs: <Object?>[eventId],
    );
    await txn.update(
      'sync_konflik',
      <String, Object?>{
        'status': 'selesai',
        'diselesaikan_pada': nowIso,
        'hasil_investigasi': status == 'skipped_duplicate'
            ? 'Duplikat faktur ditolak.' : 'Event berhasil diterapkan ulang.',
      },
      where: "entitas_id = ? AND tipe_konflik = 'jurnal_beracun' "
          "AND status = 'terbuka'",
      whereArgs: <Object?>[eventId],
    );
    return updated != 0;
  }

  /// Menandai satu event pull yang gagal diterapkan: tiket konflik
  /// `jurnal_beracun` (idempoten per event) plus baris `sync_applied_events`
  /// berstatus `gagal` agar event tidak direplay tanpa akhir. Sebab diambil
  /// dari pesan exception sebenarnya, bukan tebakan "nomor jurnal bentrok".
  Future<void> _catatEventGagal(
    SyncPullEvent event,
    Object error, {
    Map<String, Object?>? piutangAsal,
  }) async {
    final nowIso = _clock().toIso8601String();
    piutangAsal ??= event.eventType == 'piutang_created'
        ? _asMap(event.payload['piutang'])
        : null;
    await _recordEventConflict(
      _db, event, error, nowIso: nowIso, piutangAsal: piutangAsal,
    );
    await _db.insert(
      'sync_applied_events',
      <String, Object?>{
        'event_id': event.eventId,
        'server_seq': event.serverSeq,
        'source_device_id': event.sourceDeviceId,
        'event_type': event.eventType,
        'applied_at': nowIso,
        'status': 'gagal',
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> _recordEventConflict(
    DatabaseExecutor db,
    SyncPullEvent event,
    Object error, {
    required String nowIso,
    Map<String, Object?>? piutangAsal,
    bool applied = false,
  }) async {
    final sebab = error is DomainValidationException
        ? error.message
        : error.toString();
    final transaksiId = error is _PiutangRecoveryConflict
        ? error.transaksiId
        : piutangAsal?['transaksi_id'];
    final detail = jsonEncode(<String, Object?>{
      'event_type': event.eventType,
      'server_seq': event.serverSeq,
      'source_device_id': event.sourceDeviceId,
      'error': sebab,
      if (event.eventType == 'jurnal_posted') 'jurnal_sha256': _buktiJurnal(event),
      'transaksi_id': ?transaksiId,
      if (error is _PiutangRecoveryConflict) ...{
        'piutang_asal_id': error.incomingId,
        'piutang_lokal_id': error.localId,
      },
    });
    final ringkasan =
        'Event ${event.eventType} (seq ${event.serverSeq}) dari perangkat '
        '${event.sourceDeviceId} ${applied ? 'perlu diperiksa' : 'gagal diterapkan'}: $sebab';
    final sudahAda = await db.query(
      'sync_konflik',
      columns: <String>['id'],
      where: "tipe_konflik = 'jurnal_beracun' AND entitas_id = ? "
          "AND status = 'terbuka'",
      whereArgs: <Object?>[event.eventId],
      limit: 1,
    );
    if (sudahAda.isEmpty) {
      await db.insert(
        'sync_konflik',
        <String, Object?>{
          'id': _uuid.v4(),
          'tipe_konflik': 'jurnal_beracun',
          'tingkat': 'sedang',
          'status': 'terbuka',
          'entitas_id': event.eventId,
          'is_obat_terkendali': 0,
          'ringkasan': ringkasan,
          'detail_json': detail,
          'source_device_id': event.sourceDeviceId,
          'created_at': nowIso,
        },
      );
    } else if (transaksiId != null) {
      await db.update(
        'sync_konflik',
        {'ringkasan': ringkasan, 'detail_json': detail},
        where: 'id = ?',
        whereArgs: [sudahAda.single['id']],
      );
    }
  }

  Future<void> _dispatchRemoteEvent(
    Transaction txn, {
    required SyncPullEvent event,
    required String remoteCode,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final p = event.payload;
    switch (event.eventType) {
      case 'sync_audit_log_recorded':
        final auditMap = _asMap(p['audit_log']);
        if (auditMap != null) {
          await _applyRemoteAuditLog(txn, auditMap: auditMap);
        }
      case 'pengaturan_updated':
        final cfg = _asMap(p['pengaturan']);
        if (cfg != null) {
          await _applyRemotePengaturan(txn, cfg);
        }
      case 'obat_upserted':
        final obatMap = _asMap(p['obat']);
        if (obatMap != null) {
          final satuanList = _asMapList(p['satuan_list']);
          final analitik = _asMap(p['analitik_obat']);
          if (analitik != null) {
            for (final key in _obatAnalitikKeys) {
              if (analitik.containsKey(key)) obatMap[key] = analitik[key];
            }
          }
          await _applyRemoteObat(
            txn,
            obatMap: obatMap,
            satuanList: satuanList,
            baseUpdatedAt: p['base_updated_at'] as String?,
            remoteCode: remoteCode,
            remoteHlc: event.hlcTimestamp,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
        }
      case 'supplier_upserted':
        final supMap = _asMap(p['supplier']);
        if (supMap != null) {
          await _applyRemoteSupplier(
            txn,
            supMap: supMap,
            remoteCode: remoteCode,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
        }
      case 'akun_kas_upserted':
        final akKasMap = _asMap(p['akun_kas']);
        if (akKasMap != null) {
          await _applyRemoteAkunKas(
            txn,
            akunKasMap: akKasMap,
            remoteCode: remoteCode,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
        }
      case 'rak_upserted':
        final rakMap = _asMap(p['rak']);
        if (rakMap != null) {
          await _applyRemoteRak(
            txn,
            rakMap: rakMap,
            remoteCode: remoteCode,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
        }
      case 'absensi_upserted':
        final absensiMap = _asMap(p['absensi']);
        if (absensiMap != null) {
          await _applyRemoteAbsensi(
            txn,
            absensiMap: absensiMap,
            nowIso: nowIso,
          );
        }
      case 'jadwal_shift_upserted':
        final jadwalMap = _asMap(p['jadwal']);
        if (jadwalMap != null) {
          await _applyRemoteJadwalShift(
            txn,
            jadwalMap: jadwalMap,
            nowIso: nowIso,
          );
        }
      case 'jadwal_shift_revisi_recorded':
        final revisiMap = _asMap(p['revisi']);
        if (revisiMap != null) {
          await txn.insert(
            'jadwal_shift_revisi',
            revisiMap,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      case 'target_penjualan_upserted':
        final targetMap = _asMap(p['target']);
        if (targetMap != null) {
          await _applyRemoteTarget(
            txn,
            targetMap: targetMap,
            nowIso: nowIso,
          );
        }
      case 'target_penjualan_deleted':
        final targetId = p['id'] as String?;
        if (targetId != null) {
          await txn.delete(
            'target_penjualan',
            where: 'id = ?',
            whereArgs: <Object?>[targetId],
          );
        }
      case 'member_upserted':
        final memberMap = _asMap(p['member']);
        if (memberMap != null) {
          await _applyRemoteMember(
            txn,
            memberMap: memberMap,
            nowIso: nowIso,
          );
        }
      case 'member_poin_recorded':
        final mutasiMap = _asMap(p['mutasi']);
        if (mutasiMap != null) {
          await txn.insert(
            'member_poin_mutasi',
            mutasiMap,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      case 'stok_masuk_recorded':
      case 'konsinyasi_stok_recorded':
        final mutMap = _asMap(p['mutasi']);
        final batchMap = _asMap(p['batch']);
        if (batchMap != null) {
          final canonicalBatchId = await _upsertRemoteBatch(
            txn,
            batchMap: batchMap,
            validPemusnahanMap: const <String, bool>{},
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
          if (mutMap != null) {
            await _insertRemoteMutasi(
              txn,
              mutMap,
              nowIso: nowIso,
              touchedBatchIds: touchedBatchIds,
            );
          }
          touchedBatchIds.add(canonicalBatchId);
        }
      case 'konsinyasi_setoran_recorded':
        final row = _asMap(p['setoran']);
        if (row != null) {
          await txn.insert('konsinyasi_setoran', row,
              conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      case 'konsinyasi_keputusan_setoran_recorded':
        if (!await hasSetoranReviewSchema(txn)) break;
        final row = _asMap(p['keputusan']);
        if (row != null) {
          await txn.insert('konsinyasi_keputusan_setoran', row,
              conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      case 'stok_keluar_fefo_recorded':
        for (final mutMap in _asMapList(p['mutasi_list'])) {
          await _insertRemoteMutasi(
            txn,
            mutMap,
            nowIso: nowIso,
            touchedBatchIds: touchedBatchIds,
          );
        }
      case 'stok_mutasi_spesifik_recorded':
        final batchMap = _asMap(p['batch']);
        final mutList = _asMapList(p['mutasi_list']);
        final mutMap = _asMap(p['mutasi']);
        final pemusnahanValid = _extractValidPemusnahanBatches(mutList);
        if (mutMap != null && _isValidPemusnahanMap(mutMap)) {
          pemusnahanValid[mutMap['batch_id'] as String] = true;
        }
        // F1: header batch wajib ada sebelum mutasi agar FK batch_id tidak gagal.
        if (batchMap != null) {
          final canonicalBatchId = await _upsertRemoteBatch(
            txn,
            batchMap: batchMap,
            validPemusnahanMap: pemusnahanValid,
            requestedStatusOverride: p['requested_status_batch'] as String?,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
          touchedBatchIds.add(canonicalBatchId);
        }
        if (mutMap != null) {
          await _insertRemoteMutasi(
            txn,
            mutMap,
            nowIso: nowIso,
            touchedBatchIds: touchedBatchIds,
          );
        }
      case 'batch_status_changed':
        final batchMap = _asMap(p['batch']);
        if (batchMap != null) {
          final canonicalBatchId = await _upsertRemoteBatch(
            txn,
            batchMap: batchMap,
            validPemusnahanMap: const <String, bool>{},
            requestedStatusOverride: p['requested_status_batch'] as String?,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
          touchedBatchIds.add(canonicalBatchId);
        }
      case 'batch_snapshot_synced':
        final batchMap = _asMap(p['batch']);
        final mutList = _asMapList(p['mutasi_list']);
        final mutMap = _asMap(p['mutasi']);
        final allMutations = <Map<String, Object?>>[
          ?mutMap,
          ...mutList,
        ];
        final pemusnahanValid = _extractValidPemusnahanBatches(allMutations);
        // F1: create/resolve the batch first so every mutation satisfies its FK.
        if (batchMap != null) {
          final canonicalBatchId = await _upsertRemoteBatch(
            txn,
            batchMap: batchMap,
            validPemusnahanMap: pemusnahanValid,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
          touchedBatchIds.add(canonicalBatchId);
        }
        for (final m in allMutations) {
          await _insertRemoteMutasi(
            txn,
            m,
            nowIso: nowIso,
            touchedBatchIds: touchedBatchIds,
          );
        }
      case 'transaksi_created':
        await _applyRemoteTransaksiCreated(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'transaksi_voided':
        await _applyRemoteTransaksiVoided(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'piutang_void_refund_snapshot':
        await _applyPiutangVoidRefundSnapshot(txn, p);
      case 'retur_penjualan_created':
        await _applyRemoteReturCreated(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'surat_pesanan_synced':
        final spMap = _asMap(p['surat_pesanan']);
        final spItems = _asMapList(p['items']);
        if (spMap != null) {
          await _upsertRemoteSuratPesanan(
            txn,
            spMap: spMap,
            items: spItems,
            remoteCode: remoteCode,
            sourceDeviceId: event.sourceDeviceId,
            nowIso: nowIso,
          );
        }
      case 'pembelian_posted':
        await _applyRemotePembelianPosted(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'pembelian_reversed':
        await _applyRemotePembelianReversed(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'pembelian_dilunasi':
        await _applyRemotePembelianDilunasi(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'stok_opname_finalized':
        await _applyRemoteStokOpnameFinalized(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'stok_opname_cancelled':
        await _applyRemoteStokOpnameCancelled(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'rekonsiliasi_sync_selesai':
        await _applyRemoteRekonsiliasiSelesai(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'pengguna_upserted':
        await _applyRemotePenggunaUpserted(
          txn,
          payload: p,
          nowIso: nowIso,
        );
      case 'audit_apotek_recorded':
        await _applyRemoteAuditApotekRecorded(txn, event);
      case 'shift_opened':
      case 'shift_closed':
        await _applyRemoteShiftEvent(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'resep_synced':
        await _applyRemoteResepSynced(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'resep_komunikasi_recorded':
        await _applyRemoteResepKomunikasi(txn, payload: p);
      case 'racikan_recorded':
        await _applyRemoteRacikanRecorded(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'racikan_cancelled':
        await _applyRemoteRacikanCancelled(
          txn,
          payload: p,
          nowIso: nowIso,
          touchedBatchIds: touchedBatchIds,
        );
      case 'salinan_resep_created':
        await _applyRemoteSalinanResepCreated(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'utang_pbf_payment_recorded':
        await _applyRemoteUtangPbfPayment(
          txn,
          payload: p,
          nowIso: nowIso,
        );
      case 'piutang_created':
        await _applyRemotePiutangCreated(
          txn,
          payload: p,
          remoteCode: remoteCode,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'piutang_payment_recorded':
        await _applyRemotePiutangPayment(
          txn,
          event: event,
          nowIso: nowIso,
        );
      case 'jurnal_posted':
        final hasilJurnal = await _applyRemoteJurnalPosted(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
        if (hasilJurnal == 'skipped_duplicate') throw const _DuplikatFaktur();
      case 'saldo_awal_difinalisasi':
        await _applyRemoteSaldoAwalDifinalisasi(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'jurnal_manual_draf_upserted':
        await _applyRemoteJurnalManualDraf(
          txn,
          payload: p,
          sourceDeviceId: event.sourceDeviceId,
          nowIso: nowIso,
        );
      case 'periode_dibuka':
        await _applyRemotePeriodeDibuka(txn, payload: p, nowIso: nowIso);
      case 'periode_diminta_tutup':
        await _applyRemotePeriodeDimintaTutup(txn, payload: p, nowIso: nowIso);
      case 'periode_konfirmasi_perangkat':
        await _applyRemotePeriodeKonfirmasi(txn, payload: p, nowIso: nowIso);
      case 'periode_ditutup':
        await _applyRemotePeriodeDitutup(txn, payload: p, nowIso: nowIso);
    }
  }

  Future<void> _applyRemotePengaturan(
    Transaction txn,
    Map<String, Object?> cfg,
  ) async {
    final hasV7 = await hasV7Fase4Schema(txn);
    final existing = await txn.query(
      'pengaturan_apotek',
      where: 'id = ?',
      whereArgs: const <Object?>['default'],
      limit: 1,
    );
    final sanitized = <String, Object?>{
      if (cfg['nama_apotek'] != null) 'nama_apotek': cfg['nama_apotek'],
      'alamat_apotek': cfg['alamat_apotek'],
      'telepon_apotek': cfg['telepon_apotek'],
      'nomor_sia': cfg['nomor_sia'],
      'nama_apoteker': cfg['nama_apoteker'],
      'nomor_sipa': cfg['nomor_sipa'],
      if (cfg['footer_struk'] != null) 'footer_struk': cfg['footer_struk'],
      if (cfg['lebar_kertas_mm'] != null)
        'lebar_kertas_mm': cfg['lebar_kertas_mm'],
      if (cfg['tampilkan_batch_ed_struk'] != null)
        'tampilkan_batch_ed_struk': cfg['tampilkan_batch_ed_struk'],
      if (cfg['nama_kasir_default'] != null)
        'nama_kasir_default': cfg['nama_kasir_default'],
      'mode_pkp': 0,
      if (cfg['pembulatan_tunai_kelipatan'] != null)
        'pembulatan_tunai_kelipatan': cfg['pembulatan_tunai_kelipatan'],
      if (hasV7 && cfg['wajib_pin_shift'] != null)
        'wajib_pin_shift': cfg['wajib_pin_shift'],
      if (hasV7 && cfg['wajib_apj_aksi_sensitif'] != null)
        'wajib_apj_aksi_sensitif': cfg['wajib_apj_aksi_sensitif'],
      if (hasV7 && cfg.containsKey('jam_operasional'))
        'jam_operasional': cfg['jam_operasional'],
      'updated_at':
          (cfg['updated_at'] as String?) ?? _clock().toUtc().toIso8601String(),
    };
    if (existing.isEmpty) {
      await txn.insert(
        'pengaturan_apotek',
        <String, Object?>{
          'id': 'default',
          'nama_apotek': sanitized['nama_apotek'] ?? 'Apotek Pribadi',
          'footer_struk': sanitized['footer_struk'] ?? '',
          ...sanitized,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    final localUpdated = existing.first['updated_at'] as String;
    final remoteUpdated = sanitized['updated_at'] as String;
    if (_compareUtcIso(remoteUpdated, localUpdated) >= 0) {
      // Tidak pernah menyentuh printer_mac_address / printer_nama / auto_cut_thermal lokal.
      await txn.update(
        'pengaturan_apotek',
        sanitized,
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
    }
  }

  Future<void> _applyRemoteObat(
    Transaction txn, {
    required Map<String, Object?> obatMap,
    required List<Map<String, Object?>> satuanList,
    required String? baseUpdatedAt,
    required String remoteCode,
    required String remoteHlc,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final obatId = obatMap['id'] as String;
    final incomingSku = (obatMap['kode_sku'] as String).trim();
    final existingRows = await txn.query(
      'obat',
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );

    var allowUpdateExistingSatuan = true;
    if (existingRows.isEmpty) {
      final resolvedSku = await _resolveUniqueCode(
        txn,
        table: 'obat',
        column: 'kode_sku',
        candidate: incomingSku,
        excludeId: obatId,
        remoteCode: remoteCode,
      );
      final toInsert = Map<String, Object?>.from(obatMap)
        ..['kode_sku'] = resolvedSku.value;
      await txn.insert('obat', toInsert);
      if (resolvedSku.conflicted) {
        await _insertConflictTicket(
          txn,
          tipe: TipeKonflikSync.konflikKodeUnik,
          tingkat: _tingkatFromObatMap(toInsert),
          isObatTerkendali: _isObatMapTerkendali(toInsert),
          obatId: obatId,
          entitasId: obatId,
          ringkasan:
              'Bentrok Kode SKU "$incomingSku" (${toInsert['nama_obat']}): diubah sementara menjadi "${resolvedSku.value}".',
          detail: <String, Object?>{
            'original_sku': incomingSku,
            'resolved_sku': resolvedSku.value,
          },
          sourceDeviceId: sourceDeviceId,
          nowIso: nowIso,
        );
      }
    } else {
      final local = existingRows.first;
      final localUpdatedAt = local['updated_at'] as String;
      final remoteUpdatedAt = (obatMap['updated_at'] as String?) ?? nowIso;
      final remoteCmp = _compareUtcIso(remoteUpdatedAt, localUpdatedAt);
      final remoteIsNewer = remoteCmp >= 0;
      final isStrictlyOlder = remoteCmp < 0;
      final hasBaseVersion = baseUpdatedAt != null && baseUpdatedAt.isNotEmpty;
      final isConcurrent =
          hasBaseVersion && baseUpdatedAt != localUpdatedAt && localUpdatedAt != remoteUpdatedAt;
      final safetyDiffers = _safetyAttributesDiffer(local, obatMap);

      // Event obat_upserted lama (snapshot usang / out-of-order non-konkuren)
      // tidak boleh menimpa atribut obat atau satuan yang lebih baru.
      if (isStrictlyOlder) {
        allowUpdateExistingSatuan = false;
        if (!isConcurrent || !safetyDiffers) {
          await _applyRemoteSatuanList(
            txn,
            obatId: obatId,
            satuanList: satuanList,
            allowUpdateExisting: false,
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
          return;
        }
      }

      final merged = Map<String, Object?>.from(local);

      // Jaga satuan_dasar bila obat sudah memiliki mutasi stok.
      final hasMutations = await txn.rawQuery(
        'SELECT 1 FROM mutasi_stok WHERE obat_id = ? LIMIT 1',
        <Object?>[obatId],
      );
      final effectiveSatuanDasar = hasMutations.isNotEmpty
          ? local['satuan_dasar'] as String
          : (remoteIsNewer
              ? obatMap['satuan_dasar'] as String
              : local['satuan_dasar'] as String);

      // Kolom reguler (non-safety): LWW berdasarkan updated_at.
      final nonSafetyKeys = <String>[
        'nama_obat',
        'zat_aktif',
        'bentuk_sediaan',
        'kekuatan',
        'harga_jual_dasar',
        'harga_beli_referensi',
        'stok_minimal',
        'status_retur_pbf',
        'batas_retur_ed_hari',
        'lokasi_rak',
        'rak_id',
        ..._obatAnalitikKeys,
        'kategori_terapi',
        'nie_bpom',
        'pabrik_prinsipal',
        'indikasi',
        'catatan',
      ];
      final sourceWin = remoteIsNewer ? obatMap : local;
      for (final key in nonSafetyKeys) {
        if (sourceWin.containsKey(key)) merged[key] = sourceWin[key];
      }
      merged['satuan_dasar'] = effectiveSatuanDasar;

      // Atribut keselamatan & regulasi: merge monotonik konservatif saat edit konkuren;
      // edit sekuensial yang lebih baru (!isConcurrent && remoteIsNewer) menerapkan pembaruan sah APJ.
      if (isConcurrent) {
        _applyConservativeObatMerge(merged, local: local, remote: obatMap);
      } else if (remoteIsNewer) {
        for (final key in <String>[
          'golongan_obat',
          'jenis_sp',
          'wajib_resep',
          'is_owa',
          'batas_maks_owa',
          'is_lasa',
          'lemari_khusus_npp',
          'kondisi_suhu',
          'status_dijual',
          'is_aktif',
        ]) {
          merged[key] = obatMap[key];
        }
      }

      final candidateSku = (sourceWin['kode_sku'] as String).trim();
      final resolvedSku = await _resolveUniqueCode(
        txn,
        table: 'obat',
        column: 'kode_sku',
        candidate: candidateSku,
        excludeId: obatId,
        remoteCode: remoteCode,
      );
      merged['kode_sku'] = resolvedSku.value;
      merged['updated_at'] =
          remoteIsNewer ? remoteUpdatedAt : localUpdatedAt;

      await txn.update(
        'obat',
        merged,
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
      );

      if (resolvedSku.conflicted) {
        await _insertConflictTicket(
          txn,
          tipe: TipeKonflikSync.konflikKodeUnik,
          tingkat: _tingkatFromObatMap(merged),
          isObatTerkendali: _isObatMapTerkendali(merged),
          obatId: obatId,
          entitasId: obatId,
          ringkasan:
              'Bentrok Kode SKU "$candidateSku" (${merged['nama_obat']}): diubah sementara menjadi "${resolvedSku.value}".',
          sourceDeviceId: sourceDeviceId,
          nowIso: nowIso,
        );
      }

      if (isConcurrent && safetyDiffers) {
        await _insertConflictTicket(
          txn,
          tipe: TipeKonflikSync.konflikAtributObat,
          tingkat: _tingkatFromObatMap(merged),
          isObatTerkendali: _isObatMapTerkendali(merged),
          obatId: obatId,
          entitasId: obatId,
          ringkasan:
              'Edit konkuren master "${merged['nama_obat']}": diterapkan penggabungan monotonik konservatif (nilai terketat menang).',
          detail: <String, Object?>{
            'local': local,
            'remote': obatMap,
            'merged': merged,
            'remote_hlc': remoteHlc,
          },
          sourceDeviceId: sourceDeviceId,
          nowIso: nowIso,
        );
      }
    }

    await _applyRemoteSatuanList(
      txn,
      obatId: obatId,
      satuanList: satuanList,
      allowUpdateExisting: allowUpdateExistingSatuan,
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
    );
  }

  Future<void> _applyRemoteSatuanList(
    Transaction txn, {
    required String obatId,
    required List<Map<String, Object?>> satuanList,
    required bool allowUpdateExisting,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (satuanList.isEmpty) return;

    final obatRow = (await txn.query(
      'obat',
      columns: <String>['nama_obat', 'golongan_obat', 'jenis_sp'],
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    ))
        .first;

    // Pastikan maksimal 1 satuan dasar tetap konsisten.
    for (final sMap in satuanList) {
      final origId = sMap['id'] as String;
      final namaSatuan = (sMap['nama_satuan'] as String).trim();
      final isDasar = ((sMap['is_satuan_dasar'] as int?) ?? 0) == 1;
      final incomingBarcode = _trimOrNull(sMap['barcode'] as String?);

      // Cari satuan lokal via id, alias, is_satuan_dasar=1, atau (obat_id, LOWER(nama_satuan)).
      var targetId = await _resolveCanonicalId(txn, 'satuan_obat', origId);
      var existing = await txn.query(
        'satuan_obat',
        where: 'id = ?',
        whereArgs: <Object?>[targetId],
        limit: 1,
      );
      if (existing.isEmpty && isDasar) {
        existing = await txn.query(
          'satuan_obat',
          where: 'obat_id = ? AND is_satuan_dasar = 1',
          whereArgs: <Object?>[obatId],
          limit: 1,
        );
      }
      if (existing.isEmpty) {
        existing = await txn.query(
          'satuan_obat',
          where: 'obat_id = ? AND LOWER(nama_satuan) = LOWER(?)',
          whereArgs: <Object?>[obatId, namaSatuan],
          limit: 1,
        );
      }

      if (existing.isNotEmpty) {
        targetId = existing.first['id'] as String;
        if (targetId != origId) {
          await _saveAlias(txn, 'satuan_obat', origId, targetId, nowIso);
        }
      }

      // Cek bentrok barcode lintas obat.
      var safeBarcode = incomingBarcode;
      if (safeBarcode != null) {
        final conflictRows = await txn.query(
          'satuan_obat',
          where: 'barcode = ? AND id != ?',
          whereArgs: <Object?>[safeBarcode, targetId],
          limit: 1,
        );
        if (conflictRows.isNotEmpty) {
          final existingObatId = conflictRows.first['obat_id'] as String;
          await _insertConflictTicket(
            txn,
            tipe: TipeKonflikSync.konflikBarcode,
            tingkat: _tingkatFromObatMap(obatRow),
            isObatTerkendali: _isObatMapTerkendali(obatRow),
            obatId: obatId,
            entitasId: targetId,
            ringkasan:
                'Bentrok barcode "$safeBarcode" pada "${obatRow['nama_obat']}" ($namaSatuan) sudah dipakai obat ID $existingObatId; barcode remote dikosongkan sementara.',
            detail: <String, Object?>{
              'barcode': safeBarcode,
              'existing_obat_id': existingObatId,
              'incoming_satuan_id': targetId,
            },
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
          safeBarcode = null;
        }
      }

      final hasDasarAlready = isDasar &&
          (await txn.query(
            'satuan_obat',
            columns: <String>['id'],
            where: 'obat_id = ? AND is_satuan_dasar = 1 AND id != ?',
            whereArgs: <Object?>[obatId, targetId],
            limit: 1,
          ))
              .isNotEmpty;

      if (existing.isEmpty) {
        final effectiveIsDasar = isDasar && !hasDasarAlready ? 1 : 0;
        final toInsert = <String, Object?>{
          'id': targetId,
          'obat_id': obatId,
          'nama_satuan': namaSatuan,
          'faktor_ke_dasar': sMap['faktor_ke_dasar'],
          'is_satuan_dasar': effectiveIsDasar,
          'harga_jual': sMap['harga_jual'],
          'barcode': safeBarcode,
          'is_satuan_jual_default': sMap['is_satuan_jual_default'],
          'is_satuan_beli_default': sMap['is_satuan_beli_default'],
        };
        await txn.insert('satuan_obat', toInsert);
      } else if (allowUpdateExisting) {
        // Perbarui harga, default flag, dan barcode jika aman (hindari ubah nama satuan dasar bila sudah dipakai).
        final updates = <String, Object?>{
          'harga_jual': sMap['harga_jual'],
          'is_satuan_jual_default': sMap['is_satuan_jual_default'],
          'is_satuan_beli_default': sMap['is_satuan_beli_default'],
          'barcode': incomingBarcode == null ? null : safeBarcode,
        };
        if ((existing.first['is_satuan_dasar'] as int) == 0 && !isDasar) {
          updates['faktor_ke_dasar'] = sMap['faktor_ke_dasar'];
        }
        await txn.update(
          'satuan_obat',
          updates,
          where: 'id = ?',
          whereArgs: <Object?>[targetId],
        );
      }
    }
  }

  Future<void> _applyRemoteSupplier(
    Transaction txn, {
    required Map<String, Object?> supMap,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final supId = supMap['id'] as String;
    final incomingCode = (supMap['kode_supplier'] as String).trim();
    final existing = await txn.query(
      'supplier',
      where: 'id = ?',
      whereArgs: <Object?>[supId],
      limit: 1,
    );

    if (existing.isNotEmpty) {
      final localUpdated = existing.first['updated_at'] as String;
      final remoteUpdated = (supMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) {
        return;
      }
    }

    final resolved = await _resolveUniqueCode(
      txn,
      table: 'supplier',
      column: 'kode_supplier',
      candidate: incomingCode,
      excludeId: supId,
      remoteCode: remoteCode,
    );
    final sanitized = Map<String, Object?>.from(supMap)
      ..['kode_supplier'] = resolved.value;

    if (existing.isEmpty) {
      await txn.insert('supplier', sanitized);
    } else {
      await txn.update(
        'supplier',
        Map<String, Object?>.from(sanitized),
        where: 'id = ?',
        whereArgs: <Object?>[supId],
      );
    }

    if (resolved.conflicted) {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikKodeUnik,
        tingkat: TingkatKonflikSync.sedang,
        isObatTerkendali: false,
        entitasId: supId,
        ringkasan:
            'Bentrok Kode Supplier "$incomingCode" (${supMap['nama_supplier']}): diubah sementara menjadi "${resolved.value}".',
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
  }

  Future<void> _applyRemoteAkunKas(
    Transaction txn, {
    required Map<String, Object?> akunKasMap,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final id = akunKasMap['id'] as String?;
    final akunId = akunKasMap['akun_id'] as String?;
    if (id == null || akunId == null) return;
    final akunRows = await txn.query(
      'akun',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[akunId],
      limit: 1,
    );
    if (akunRows.isEmpty) return;

    final existing = await txn.query(
      'akun_kas',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final localUpdated = existing.first['updated_at'] as String;
      final remoteUpdated = (akunKasMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) return;
    }

    final resolved = await _resolveUniqueCode(
      txn,
      table: 'akun_kas',
      column: 'kode',
      candidate: (akunKasMap['kode'] as String? ?? '').trim(),
      excludeId: id,
      remoteCode: remoteCode,
    );
    final sanitized = Map<String, Object?>.from(akunKasMap)
      ..['kode'] = resolved.value;
    if ((sanitized['is_default'] as int? ?? 0) == 1) {
      await txn.update(
        'akun_kas',
        <String, Object?>{'is_default': 0},
        where: 'is_default = 1 AND id != ?',
        whereArgs: <Object?>[id],
      );
    }
    if (existing.isEmpty) {
      await txn.insert('akun_kas', sanitized);
    } else {
      await txn.update(
        'akun_kas',
        sanitized,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    }
    if (resolved.conflicted) {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikKodeUnik,
        tingkat: TingkatKonflikSync.sedang,
        isObatTerkendali: false,
        entitasId: id,
        ringkasan:
            'Bentrok kode akun kas "${akunKasMap['kode']}" (${akunKasMap['nama']}): '
            'diubah sementara menjadi "${resolved.value}".',
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
  }

  Future<void> _applyRemoteRak(
    Transaction txn, {
    required Map<String, Object?> rakMap,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final id = rakMap['id'] as String?;
    if (id == null) return;
    final existing = await txn.query(
      'rak',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final localUpdated = existing.first['updated_at'] as String;
      final remoteUpdated = (rakMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) return;
    }
    final resolved = await _resolveUniqueCode(
      txn,
      table: 'rak',
      column: 'kode',
      candidate: (rakMap['kode'] as String? ?? '').trim(),
      excludeId: id,
      remoteCode: remoteCode,
    );
    final sanitized = Map<String, Object?>.from(rakMap)
      ..['kode'] = resolved.value;
    if (existing.isEmpty) {
      await txn.insert('rak', sanitized);
    } else {
      await txn.update(
        'rak',
        sanitized,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      // Pertahankan teks lama agar filter opname/FEFO konsisten.
      await txn.update(
        'obat',
        <String, Object?>{'lokasi_rak': sanitized['nama']},
        where: 'rak_id = ?',
        whereArgs: <Object?>[id],
      );
    }
    if (resolved.conflicted) {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikKodeUnik,
        tingkat: TingkatKonflikSync.sedang,
        isObatTerkendali: false,
        entitasId: id,
        ringkasan:
            'Bentrok kode rak "${rakMap['kode']}" (${rakMap['nama']}): '
            'diubah sementara menjadi "${resolved.value}".',
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
  }

  Future<void> _applyRemoteAbsensi(
    Transaction txn, {
    required Map<String, Object?> absensiMap,
    required String nowIso,
  }) async {
    final id = absensiMap['id'] as String?;
    if (id == null) return;
    final petugas = absensiMap['petugas_id'] as String?;
    final tanggal = absensiMap['tanggal'] as String?;
    final shift = absensiMap['shift_id'] as String?;
    if (petugas == null || tanggal == null || shift == null) return;
    final existing = await txn.query(
      'absensi',
      where: 'id = ? OR (petugas_id = ? AND tanggal = ? AND shift_id = ?)',
      whereArgs: <Object?>[id, petugas, tanggal, shift],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final localUpdated = (existing.first['updated_at'] as String?) ?? '';
      final remoteUpdated = (absensiMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) return;
    }
    await txn.insert(
      'absensi',
      absensiMap,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _applyRemoteJadwalShift(
    Transaction txn, {
    required Map<String, Object?> jadwalMap,
    required String nowIso,
  }) async {
    final id = jadwalMap['id'] as String?;
    if (id == null) return;
    final tanggal = jadwalMap['tanggal'] as String?;
    final petugas = jadwalMap['petugas_id'] as String?;
    if (tanggal == null || petugas == null) return;
    final existing = await txn.query(
      'jadwal_shift',
      where: 'id = ? OR (tanggal = ? AND petugas_id = ?)',
      whereArgs: <Object?>[id, tanggal, petugas],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final localUpdated = (existing.first['updated_at'] as String?) ?? '';
      final remoteUpdated = (jadwalMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) return;
    }
    await txn.insert(
      'jadwal_shift',
      jadwalMap,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _applyRemoteTarget(
    Transaction txn, {
    required Map<String, Object?> targetMap,
    required String nowIso,
  }) async {
    final id = targetMap['id'] as String?;
    if (id == null) return;
    final existing = await txn.query(
      'target_penjualan',
      where: "id = ? OR (periode = ? AND sasaran = ? "
          "AND COALESCE(petugas_id, '') = ?)",
      whereArgs: <Object?>[
        id,
        targetMap['periode'],
        targetMap['sasaran'],
        (targetMap['petugas_id'] as String?) ?? '',
      ],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final localUpdated = (existing.first['updated_at'] as String?) ?? '';
      final remoteUpdated = (targetMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) return;
    }
    await txn.insert(
      'target_penjualan',
      targetMap,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _applyRemoteMember(
    Transaction txn, {
    required Map<String, Object?> memberMap,
    required String nowIso,
  }) async {
    final id = memberMap['id'] as String?;
    if (id == null) return;
    final existing = await txn.query(
      'member',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final localUpdated = (existing.first['updated_at'] as String?) ?? '';
      final remoteUpdated = (memberMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) < 0) return;
    }
    await txn.insert(
      'member',
      memberMap,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String> _upsertRemoteBatch(
    Transaction txn, {
    required Map<String, Object?> batchMap,
    required Map<String, bool> validPemusnahanMap,
    String? requestedStatusOverride,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final origId = batchMap['id'] as String;
    final origObatId = batchMap['obat_id'] as String;
    final obatId = await _resolveCanonicalId(txn, 'obat', origObatId);
    final nomorBatch = (batchMap['nomor_batch'] as String).trim();
    final tanggalEd = batchMap['tanggal_ed'] as String;
    final supplierTitipan = batchMap['supplier_konsinyasi_id'] as String?;
    final remoteHarga = (batchMap['harga_beli_satuan_dasar'] as int?) ?? 0;
    final rawStatus = _normalizeRemoteBatchStatus(
      requestedStatusOverride ?? (batchMap['status_batch'] as String?) ?? 'aktif',
    );

    final obatRows = await txn.query(
      'obat',
      columns: <String>['nama_obat', 'golongan_obat', 'jenis_sp'],
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );
    final obatRow = obatRows.isEmpty ? null : obatRows.first;
    final isTerkendali =
        obatRow != null && _isObatMapTerkendali(obatRow);
    final tingkat = isTerkendali
        ? TingkatKonflikSync.kritisTerkendali
        : TingkatKonflikSync.sedang;

    final aliasId = await _resolveCanonicalId(txn, 'batch_obat', origId);
    var existingRows = await txn.query(
      'batch_obat',
      where: 'id = ?',
      whereArgs: <Object?>[aliasId],
      limit: 1,
    );
    if (existingRows.isEmpty && supplierTitipan == null) {
      final milikApotek = await filterBatchMilikApotek(txn);
      existingRows = await txn.query(
        'batch_obat',
        where: 'obat_id = ? AND nomor_batch = ? AND tanggal_ed = ?$milikApotek',
        whereArgs: <Object?>[obatId, nomorBatch, tanggalEd],
        limit: 1,
      );
    }

    Future<bool> hasValidDestroy(String checkBatchId) async {
      if (validPemusnahanMap[origId] == true ||
          validPemusnahanMap[checkBatchId] == true) {
        return true;
      }
      return _hasValidPemusnahanMutation(txn, checkBatchId);
    }

    if (existingRows.isEmpty) {
      var targetStatus = rawStatus;
      if (rawStatus == StatusBatch.dimusnahkanLot.dbValue &&
          !await hasValidDestroy(aliasId)) {
        targetStatus = StatusBatch.karantinaLot.dbValue;
        await _insertConflictTicket(
          txn,
          tipe: TipeKonflikSync.konflikStatusBatch,
          tingkat: tingkat,
          isObatTerkendali: isTerkendali,
          obatId: obatId,
          batchId: aliasId,
          ringkasan:
              'Status dimusnahkan pada batch $nomorBatch ($tanggalEd) ditolak karena tidak disertai mutasi pemusnahan + No. BAP valid; ditahan pada Karantina.',
          sourceDeviceId: sourceDeviceId,
          nowIso: nowIso,
        );
      }

      await txn.insert(
        'batch_obat',
        <String, Object?>{
          'id': aliasId,
          'obat_id': obatId,
          'nomor_batch': nomorBatch,
          'tanggal_ed': tanggalEd,
          'tanggal_masuk': batchMap['tanggal_masuk'] ?? nowIso,
          'harga_beli_satuan_dasar': remoteHarga,
          if (supplierTitipan != null) ...{
            'supplier_konsinyasi_id': supplierTitipan,
            'setoran_satuan_dasar': batchMap['setoran_satuan_dasar'],
          },
          'status_batch': targetStatus,
          'created_at': batchMap['created_at'] ?? nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return aliasId;
    }

    final local = existingRows.first;
    final canonicalId = local['id'] as String;
    if (canonicalId != origId) {
      await _saveAlias(txn, 'batch_obat', origId, canonicalId, nowIso);
      await _remapBatchReferences(txn, fromBatchId: origId, toBatchId: canonicalId);
    }

    final localHarga = (local['harga_beli_satuan_dasar'] as int?) ?? 0;
    if (origId != canonicalId &&
        localHarga > 0 &&
        remoteHarga > 0 &&
        localHarga != remoteHarga) {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikBatchIdentik,
        tingkat: tingkat,
        isObatTerkendali: isTerkendali,
        obatId: obatId,
        batchId: canonicalId,
        ringkasan:
            'Batch identik $nomorBatch ($tanggalEd) memiliki perbedaan HPP/harga beli (lokal Rp $localHarga vs remote Rp $remoteHarga); digabung ke batch kanonis dan ditahan untuk verifikasi APJ.',
        detail: <String, Object?>{
          'local_harga': localHarga,
          'remote_harga': remoteHarga,
          'remote_batch_id': origId,
          'canonical_batch_id': canonicalId,
        },
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }

    final localStatus = _normalizeRemoteBatchStatus(
      local['status_batch'] as String,
    );
    final batchPayloadStatus = _normalizeRemoteBatchStatus(
      (batchMap['status_batch'] as String?) ?? 'aktif',
    );
    var mergedStatus = localStatus;
    if (localStatus != StatusBatch.dimusnahkanLot.dbValue) {
      if (rawStatus == StatusBatch.dimusnahkanLot.dbValue) {
        if (await hasValidDestroy(canonicalId)) {
          mergedStatus = StatusBatch.dimusnahkanLot.dbValue;
        } else {
          final hasRecallSide =
              localStatus == StatusBatch.recall.dbValue ||
                  batchPayloadStatus == StatusBatch.recall.dbValue;
          mergedStatus = hasRecallSide
              ? StatusBatch.recall.dbValue
              : StatusBatch.karantinaLot.dbValue;
          await _insertConflictTicket(
            txn,
            tipe: TipeKonflikSync.konflikStatusBatch,
            tingkat: tingkat,
            isObatTerkendali: isTerkendali,
            obatId: obatId,
            batchId: canonicalId,
            ringkasan:
                'Permintaan ubah status batch $nomorBatch menjadi dimusnahkan ditolak karena tanpa mutasi pemusnahan + BAP sah; ditahan di ${hasRecallSide ? 'Recall' : 'Karantina'}.',
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
        }
      } else if (_batchStatusRank(rawStatus) > _batchStatusRank(localStatus)) {
        // Urutan monotonik ketat: aktif < karantina_lot < recall < dimusnahkan_lot.
        mergedStatus = rawStatus;
      }
    }

    if (mergedStatus != localStatus) {
      await txn.update(
        'batch_obat',
        <String, Object?>{'status_batch': mergedStatus},
        where: 'id = ?',
        whereArgs: <Object?>[canonicalId],
      );
    }
    return canonicalId;
  }

  Future<void> _insertRemoteMutasi(
    Transaction txn,
    Map<String, Object?> rawMut, {
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final origBatchId = rawMut['batch_id'] as String;
    final origObatId = rawMut['obat_id'] as String;
    final canonicalBatchId =
        await _resolveCanonicalId(txn, 'batch_obat', origBatchId);
    final canonicalObatId =
        await _resolveCanonicalId(txn, 'obat', origObatId);

    final toInsert = Map<String, Object?>.from(rawMut)
      ..['obat_id'] = canonicalObatId
      ..['batch_id'] = canonicalBatchId
      ..['synced_at'] = nowIso;

    if (await hasNppSnapshotColumns(txn)) {
      await _fillIncomingNppSnapshot(txn, toInsert);
    }

    await txn.insert(
      'mutasi_stok',
      toInsert,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    touchedBatchIds.add(canonicalBatchId);
  }

  /// Lengkapi snapshot Register NPP untuk payload dari perangkat versi lama yang
  /// belum mengirim kolom snapshot. Diambil dari master lokal saat penerimaan.
  Future<void> _fillIncomingNppSnapshot(
    Transaction txn,
    Map<String, Object?> map,
  ) async {
    final obatId = map['obat_id'] as String?;
    if (map['nama_obat_snapshot'] == null && obatId != null) {
      final rows = await txn.query(
        'obat',
        columns: <String>[
          'nama_obat',
          'bentuk_sediaan',
          'kekuatan',
          'golongan_obat',
          'jenis_sp',
        ],
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final obat = rows.first;
        map['nama_obat_snapshot'] = obat['nama_obat'];
        map['bentuk_sediaan_snapshot'] = obat['bentuk_sediaan'];
        map['kekuatan_snapshot'] = obat['kekuatan'];
        map['golongan_obat_snapshot'] = obat['golongan_obat'];
        map['jenis_sp_snapshot'] = obat['jenis_sp'];
      }
    }

    final jenisRef = map['jenis_ref'] as String?;
    final jenisMutasi = map['jenis_mutasi'] as String?;
    final noDokumen = map['no_dokumen_ref'] as String?;
    if (map['nomor_resep_snapshot'] == null) {
      if (jenisRef == 'racikan' || jenisRef == 'pembatalan_racikan') {
        map['nomor_resep_snapshot'] = noDokumen;
      } else if (noDokumen != null) {
        final rows = await txn.rawQuery('''
          SELECT rs.nomor_resep
          FROM transaksi t
          JOIN resep rs ON rs.id = t.resep_id
          WHERE t.nomor_nota = ?
          LIMIT 1
        ''', <Object?>[noDokumen]);
        if (rows.isNotEmpty) {
          map['nomor_resep_snapshot'] = rows.first['nomor_resep'];
        }
      }
    }

    if (map['pasien_snapshot'] == null) {
      if (jenisRef == 'racikan' || jenisRef == 'pembatalan_racikan') {
        final rows = await txn.query(
          'resep',
          columns: <String>['nama_pasien'],
          where: 'nomor_resep = ?',
          whereArgs: <Object?>[noDokumen],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          map['pasien_snapshot'] = rows.first['nama_pasien'];
        }
      } else if (jenisMutasi == 'penjualan_dispensing' ||
          jenisMutasi == 'retur_pelanggan_karantina') {
        map['pasien_snapshot'] = map['sumber_atau_tujuan'];
      }
    }
  }

  Future<void> _applyRemoteTransaksiCreated(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final trxMap = _asMap(payload['transaksi']);
    if (trxMap == null) return;
    final trxId = trxMap['id'] as String;

    final existingTrx = await txn.query(
      'transaksi',
      columns: <String>['id', 'nomor_nota'],
      where: 'id = ?',
      whereArgs: <Object?>[trxId],
      limit: 1,
    );
    final origNota = (trxMap['nomor_nota'] as String?)?.trim();
    final resolvedTrx = existingTrx.isEmpty
        ? await _resolveUniqueHeaderDocs(
            txn,
            table: 'transaksi',
            header: trxMap,
            columns: const <String>['nomor_nota'],
            remoteCode: _remoteCodeLabel(sourceDeviceId),
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          )
        : trxMap;
    final resolvedNota = (resolvedTrx['nomor_nota'] as String?)?.trim();

    for (final bMap in _asMapList(payload['batches'])) {
      await _upsertRemoteBatch(
        txn,
        batchMap: bMap,
        validPemusnahanMap: const <String, bool>{},
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
    for (final mMap in _asMapList(payload['mutasi_list'])) {
      final mutable = Map<String, Object?>.from(mMap);
      if (origNota != null &&
          resolvedNota != null &&
          origNota != resolvedNota &&
          (mutable['no_dokumen_ref'] as String?) == origNota) {
        mutable['no_dokumen_ref'] = resolvedNota;
      }
      await _insertRemoteMutasi(
        txn,
        mutable,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }

    if (existingTrx.isEmpty) {
      await txn.insert(
        'transaksi',
        <String, Object?>{
          ...resolvedTrx,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    final infoMap = _asMap(payload['info_farmasi']);
    if (infoMap != null) {
      await txn.insert(
        'transaksi_info_farmasi',
        infoMap,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    for (final itemMap in _asMapList(payload['items'])) {
      final canonicalObatId = await _resolveCanonicalId(
        txn,
        'obat',
        itemMap['obat_id'] as String,
      );
      final canonicalSatuanId = await _resolveCanonicalId(
        txn,
        'satuan_obat',
        itemMap['satuan_id'] as String,
      );
      await txn.insert(
        'transaksi_item',
        <String, Object?>{
          ...itemMap,
          'obat_id': canonicalObatId,
          'satuan_id': canonicalSatuanId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    for (final tibMap in _asMapList(payload['item_batches'])) {
      final canonicalBatchId = await _resolveCanonicalId(
        txn,
        'batch_obat',
        tibMap['batch_id'] as String,
      );
      await txn.insert(
        'transaksi_item_batch',
        <String, Object?>{
          ...tibMap,
          'batch_id': canonicalBatchId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _applyRemoteTransaksiVoided(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final trxId = payload['transaksi_id'] as String;
    final rows = await txn.query(
      'transaksi',
      columns: <String>['status_transaksi', 'nomor_nota'],
      where: 'id = ?',
      whereArgs: <Object?>[trxId],
      limit: 1,
    );
    if (rows.isEmpty) throw const DomainValidationException(_voidWithoutSale);

    final voidMutasiList = _asMapList(payload['mutasi_list']);
    final voidBatchIds = <String>{};
    for (final mMap in voidMutasiList) {
      final canonicalBatchId = await _resolveCanonicalId(
        txn,
        'batch_obat',
        mMap['batch_id'] as String,
      );
      voidBatchIds.add(canonicalBatchId);
      await _insertRemoteMutasi(
        txn,
        mMap,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    final currentStatus = rows.first['status_transaksi'] as String;
    final nomorNota = (rows.first['nomor_nota'] as String?) ?? trxId;
    if (currentStatus == StatusTransaksi.dibatalkan.dbValue) {
      await _applyRemotePiutangVoid(
        txn, trxId: trxId, payload: payload, nowIso: nowIso,
      );
      return;
    }
    if (currentStatus == StatusTransaksi.selesai.dbValue) {
      await _updateRemoteVoidHeader(
        txn,
        trxId: trxId,
        payload: payload,
        nowIso: nowIso,
      );
      return;
    }

    // Defensif anti-macet: transaksi lokal sudah retur_sebagian / retur_penuh
    // saat perangkat lain melakukan void offline serentak. Hindari ABORT dari
    // trigger trg_transaksi_immutable_fields dan catat konflik + audit log aman.
    await _recordVoidVsReturConflict(
      txn,
      trxId: trxId,
      nomorNota: nomorNota,
      localStatus: currentStatus,
      remoteAction: 'transaksi_voided',
      affectedBatchIds: voidBatchIds,
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
    );
  }

  Future<void> _updateRemoteVoidHeader(
    Transaction txn, {
    required String trxId,
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    final alasan = (payload['alasan_batal'] as String?)?.trim() ?? '';
    final dibatalkanPada =
        (payload['dibatalkan_pada'] as String?)?.trim() ?? '';
    await txn.update(
      'transaksi',
      <String, Object?>{
        'status_transaksi': StatusTransaksi.dibatalkan.dbValue,
        'status_bayar': StatusBayar.voided.dbValue,
        'sisa_piutang': 0,
        'dibatalkan_pada': dibatalkanPada.isNotEmpty ? dibatalkanPada : nowIso,
        'alasan_batal':
            alasan.isNotEmpty ? alasan : 'Pembatalan dari sinkronisasi',
        'dibatalkan_oleh': payload['dibatalkan_oleh'],
      },
      where: 'id = ?',
      whereArgs: <Object?>[trxId],
    );
    await _applyRemotePiutangVoid(
      txn, trxId: trxId, payload: payload, nowIso: nowIso,
    );
  }

  Future<bool> _applyRemotePiutangVoid(
    Transaction txn, {
    required String trxId,
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    final piutangVoid = _asMap(payload['piutang_void']);
    final piutangVoidId = piutangVoid?['id'] as String?;
    if (piutangVoidId == null) return false;
    final canonicalId = await _resolvePiutangForReceipt(txn, piutangVoidId, trxId);
    if (canonicalId == null) return false;
    await _checkPiutangVoidPayments(txn, payload, canonicalId);
    final updated = await txn.update(
      'piutang',
      <String, Object?>{
        'status': 'dibatalkan',
        'voided_at': (piutangVoid!['voided_at'] as String?) ?? nowIso,
        'sisa_piutang': 0,
        'updated_at': nowIso,
        'synced_at': nowIso,
      },
      where: "id = ? AND (status != 'dibatalkan' OR sisa_piutang != 0)",
      whereArgs: <Object?>[canonicalId],
    );
    return updated != 0;
  }

  Future<void> _checkPiutangVoidPayments(
    Transaction txn,
    Map<String, Object?> payload,
    String localId,
  ) async {
    final cancellation = _asMap(payload['piutang_void'])!;
    final incomingId = cancellation['id'] as String;
    final transaksiId = payload['transaksi_id'] as String;
    final refund = (cancellation['sudah_dibayar'] as int?) ?? 0;
    final knownIds = _piutangLink(payload)?.paymentIds;
    final payments = await txn.query(
      'piutang_pembayaran',
      columns: ['id', 'nominal'],
      where: 'piutang_id = ?',
      whereArgs: [localId],
    );
    final paid =
        payments.fold<int>(0, (total, row) => total + (row['nominal'] as int));
    final hasUnknownPayment =
        knownIds != null && payments.any((row) => !knownIds.contains(row['id']));
    if (paid == refund && !hasUnknownPayment) return;
    if (paid < refund && !hasUnknownPayment) {
      throw _PiutangRecoveryConflict(
        _voidWithoutPayments,
        transaksiId: transaksiId,
        incomingId: incomingId,
        localId: localId,
      );
    }
    final bills = await txn.rawQuery('''
      SELECT total_piutang + retur_offset_awal AS tagihan_awal
      FROM piutang WHERE id = ?
    ''', [localId]);
    throw _piutangRefundConflict(
      transaksiId: transaksiId,
      incomingId: incomingId,
      localId: localId,
      paid: paid,
      initialBill: bills.single['tagihan_awal'] as int,
      refund: refund,
    );
  }

  Future<({String jurnalId, int nominal})?> _recordedPiutangVoidRefund(
    DatabaseExecutor db,
    String transaksiId,
  ) async {
    if (!await hasV9AkuntansiSchema(db)) return null;
    final rows = await db.rawQuery('''
      SELECT j.id AS jurnal_id,
             SUM(CASE WHEN a.kode IN (?, ?, ?) THEN b.kredit ELSE 0 END) AS nominal
      FROM jurnal j
      JOIN jurnal_baris b ON b.jurnal_id = j.id
      JOIN akun a ON a.id = b.akun_id
      WHERE j.kunci_idempoten = ?
      GROUP BY j.id
    ''', [
      AkunKode.kas, AkunKode.bank, AkunKode.saldoPelanggan,
      'void_penjualan:$transaksiId:pendapatan',
    ]);
    final journal = rows.firstOrNull;
    if (journal != null) {
      final id = journal['jurnal_id'] as String;
      final adjustment = (await _recordedRefundAdjustment(db, [id])).nominal;
      return (jurnalId: id, nominal: max(0, (journal['nominal'] as int) + adjustment));
    }
    Map<String, Object?>? evidence;
    if (await _hasPiutangVoidRefundSnapshot(db)) {
      final snapshots = await db.rawQuery('''
        SELECT e.jurnal_id, e.nominal
        FROM piutang_void_refund_snapshot e
        JOIN transaksi t ON t.id = e.transaksi_id
        WHERE e.transaksi_id = ? AND t.metode_bayar = 'tempo'
          AND t.status_transaksi = 'dibatalkan'
          AND t.dibatalkan_pada = e.dibatalkan_pada
      ''', [transaksiId]);
      evidence = snapshots.firstOrNull;
    }
    if (evidence == null) return null;
    return (
      jurnalId: evidence['jurnal_id'] as String,
      nominal: evidence['nominal'] as int,
    );
  }

  Future<bool> _hasPiutangVoidRefundSnapshot(DatabaseExecutor db) async =>
      (await db.rawQuery('''
        SELECT 1 FROM sqlite_master
        WHERE type = 'table' AND name = 'piutang_void_refund_snapshot'
      ''')).isNotEmpty;

  Future<void> _applyPiutangVoidRefundSnapshot(
    Transaction txn,
    Map<String, Object?> payload,
  ) async {
    if (!await _hasPiutangVoidRefundSnapshot(txn)) return;
    final trxId = payload['transaksi_id'];
    final waktuVoid = payload['dibatalkan_pada'];
    final jurnalId = payload['jurnal_id'];
    final nominal = payload['nominal'];
    if (trxId is! String || waktuVoid is! String || waktuVoid.isEmpty ||
        jurnalId is! String || jurnalId.isEmpty || nominal is! int || nominal < 0) {
      throw const DomainValidationException(
        'Bukti pengembalian pembatalan Tempo tidak lengkap.',
      );
    }
    final receipts = await txn.query(
      'transaksi',
      columns: ['id'],
      where: "id = ? AND metode_bayar = 'tempo' AND status_transaksi = 'dibatalkan' "
          'AND dibatalkan_pada = ?',
      whereArgs: [trxId, waktuVoid],
    );
    if (receipts.isEmpty) {
      throw DomainValidationException(
        'Bukti pengembalian tidak cocok dengan pembatalan nota $trxId.',
      );
    }
    final existing = await _recordedPiutangVoidRefund(txn, trxId);
    if (existing != null && (existing.nominal != nominal ||
        existing.jurnalId != jurnalId)) {
      throw DomainValidationException(
        'Bukti pengembalian pembatalan nota $trxId berbeda. Periksa Rekonsiliasi.',
      );
    }
    await txn.insert(
      'piutang_void_refund_snapshot',
      {
        'transaksi_id': trxId,
        'dibatalkan_pada': waktuVoid,
        'jurnal_id': jurnalId,
        'nominal': nominal,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  _PiutangRecoveryConflict _piutangRefundConflict({
    required String transaksiId,
    required String incomingId,
    required String localId,
    required int paid,
    required int initialBill,
    required int? refund,
  }) {
    final String detail;
    if (refund == null) {
      detail = 'Jumlah pengembalian belum dapat diverifikasi.';
    } else if (paid == refund) {
      detail = 'Pengembalian tercatat ${formatRupiah(refund)}, '
          'dengan rincian cicilan berbeda.';
    } else {
      final overpayment = min(max(0, paid - initialBill), max(0, paid - refund));
      final additional = (paid - refund).abs() - overpayment;
      detail = 'Pengembalian tercatat ${formatRupiah(refund)}.'
          '${additional > 0 ? ' Selisih ${formatRupiah(additional)}.' : ''}'
          '${overpayment > 0 ? ' Periksa bagian kelebihan cicilan pada temuan nota yang sama.' : ''}';
    }
    return _PiutangRecoveryConflict(
      'Pembayaran Piutang ${formatRupiah(paid)} pada nota yang dibatalkan. '
      '$detail Periksa Rekonsiliasi.',
      transaksiId: transaksiId,
      incomingId: incomingId,
      localId: localId,
    );
  }

  Future<void> _applyRemoteReturCreated(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final returMap = _asMap(payload['retur']);
    String? origRetur;
    String? resolvedReturNo;
    Map<String, Object?>? resolvedRetur;
    var returSudahAda = false;
    if (returMap != null) {
      origRetur = (returMap['nomor_retur'] as String?)?.trim();
      final existingRetur = await txn.query(
        'retur_penjualan',
        columns: <String>['id'],
        where: 'id = ?',
        whereArgs: <Object?>[returMap['id']],
        limit: 1,
      );
      returSudahAda = existingRetur.isNotEmpty;
      resolvedRetur = !returSudahAda
          ? await _resolveUniqueHeaderDocs(
              txn,
              table: 'retur_penjualan',
              header: returMap,
              columns: const <String>['nomor_retur'],
              remoteCode: _remoteCodeLabel(sourceDeviceId),
              sourceDeviceId: sourceDeviceId,
              nowIso: nowIso,
            )
          : returMap;
      resolvedReturNo = (resolvedRetur['nomor_retur'] as String?)?.trim();
    }
    for (final mMap in _asMapList(payload['mutasi_list'])) {
      final mutable = Map<String, Object?>.from(mMap);
      if (origRetur != null &&
          resolvedReturNo != null &&
          origRetur != resolvedReturNo &&
          (mutable['no_dokumen_ref'] as String?) == origRetur) {
        mutable['no_dokumen_ref'] = resolvedReturNo;
      }
      await _insertRemoteMutasi(
        txn,
        mutable,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    if (returMap != null && resolvedRetur != null) {
      final explicitShift = payload['shift_refund_id'] as String?;
      final versiRetur = await AppDatabase.readSchemaVersion(txn);
      final shiftRefundId = versiRetur >= 22 ? explicitShift : null;
      if (returSudahAda && shiftRefundId != null) {
        final restored = await _restoreRefundLink(txn, returMap, shiftRefundId);
        if (restored == null) {
          throw const DomainValidationException(_refundWithoutShift);
        }
      }
      await txn.insert(
        'retur_penjualan',
        <String, Object?>{
          ...resolvedRetur,
          'shift_refund_id': ?shiftRefundId,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      if (versiRetur >= 26 && explicitShift == null &&
          payload.containsKey('shift_refund_id')) {
        await _simpanPenandaLuarShift(txn, returMap, versiRetur);
      } else if (versiRetur >= 27 && shiftRefundId == null) {
        await pulihkanPenandaDariAuditLuarShift(txn, returId: returMap['id'] as String);
      }
      for (final riMap in _asMapList(payload['items'])) {
        final canonicalBatchId = await _resolveCanonicalId(
          txn,
          'batch_obat',
          riMap['batch_id'] as String,
        );
        await txn.insert(
          'retur_penjualan_item',
          <String, Object?>{
            ...riMap,
            'batch_id': canonicalBatchId,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      final trxId = returMap['transaksi_id'] as String;
      final trxRows = await txn.query(
        'transaksi',
        columns: <String>['status_transaksi', 'nomor_nota', 'total_bayar'],
        where: 'id = ?',
        whereArgs: <Object?>[trxId],
        limit: 1,
      );
      final targetStatus = payload['transaksi_status'] as String?;
      if (trxRows.isNotEmpty) {
        final cur = trxRows.first['status_transaksi'] as String;
        final nomorNota = (trxRows.first['nomor_nota'] as String?) ?? trxId;
        final totalBayar = (trxRows.first['total_bayar'] as int?) ?? 0;

        // Evaluasi total retur kumulatif lintas perangkat untuk deteksi over-retur offline
        // sekaligus memastikan status retur_penuh akurat bila 2 retur parsial offline mencapai 100%.
        final soldRows = await txn.rawQuery('''
          SELECT tib.transaksi_item_id, tib.batch_id, tib.qty_dasar AS sold_qty,
                 ti.obat_id,
                 COALESCE((
                   SELECT SUM(rpi.qty_dasar)
                   FROM retur_penjualan_item rpi
                   JOIN retur_penjualan rp ON rp.id = rpi.retur_penjualan_id
                   WHERE rp.transaksi_id = ?
                     AND rpi.transaksi_item_id = tib.transaksi_item_id
                     AND rpi.batch_id = tib.batch_id
                 ), 0) AS returned_qty
          FROM transaksi_item_batch tib
          JOIN transaksi_item ti ON ti.id = tib.transaksi_item_id
          WHERE ti.transaksi_id = ?
        ''', <Object?>[trxId, trxId]);

        var allFullyReturned = soldRows.isNotEmpty;
        final overReturnedBatches = <({String batchId, String obatId, int sold, int returned})>[];
        for (final row in soldRows) {
          final sold = (row['sold_qty'] as int?) ?? 0;
          final returned = (row['returned_qty'] as int?) ?? 0;
          if (returned < sold) {
            allFullyReturned = false;
          }
          if (returned > sold) {
            overReturnedBatches.add((
              batchId: row['batch_id'] as String,
              obatId: row['obat_id'] as String,
              sold: sold,
              returned: returned,
            ));
          }
        }
        final refundRows = await txn.rawQuery(
          'SELECT COALESCE(SUM(total_nilai_retur - COALESCE(nilai_potong_piutang, 0)), 0) AS total_refund FROM retur_penjualan WHERE transaksi_id = ?',
          <Object?>[trxId],
        );
        final totalRefund = (refundRows.first['total_refund'] as int?) ?? 0;
        final refundOver = totalRefund > totalBayar;

        final computedStatus = allFullyReturned
            ? StatusTransaksi.returPenuh.dbValue
            : (targetStatus ?? StatusTransaksi.returSebagian.dbValue);

        // Trigger SQLite mengunci nota begitu statusnya menjadi retur_penuh.
        final piutangUpdate = _asMap(payload['piutang_update']);
        final pid = piutangUpdate?['id'] as String?;
        final piutangTransaksiPatch = <String, Object?>{};
        if (piutangUpdate != null &&
            pid != null &&
            cur != StatusTransaksi.dibatalkan.dbValue) {
          final canonicalId = await _resolvePiutangForReceipt(txn, pid, trxId);
          final sisaSnapshot = piutangUpdate['sisa_piutang'] as int?;
          var sisa = sisaSnapshot ?? 0;
          if (canonicalId != null) {
            final sisaBuku = await _refreshRemotePiutangBalance(
              txn,
              piutangId: canonicalId,
              sourceDeviceId: sourceDeviceId,
              nowIso: nowIso,
              snapshotBalance: sisaSnapshot,
              updateNota: false,
            );
            sisa = sisaBuku ?? sisa;
          }
          piutangTransaksiPatch['sisa_piutang'] = sisa;
          piutangTransaksiPatch['status_bayar'] = StatusBayar.hitung(
            statusTransaksi: StatusTransaksi.fromDb(computedStatus),
            metodeBayar: MetodeBayar.tempo,
            sisaPiutang: sisa,
          ).dbValue;
        }
        final trxPiutang = _asMap(payload['transaksi_piutang']);
        if (trxPiutang != null &&
            cur != StatusTransaksi.dibatalkan.dbValue &&
            piutangTransaksiPatch.isEmpty) {
          final sisa = trxPiutang['sisa_piutang'] as int?;
          if (sisa != null) {
            piutangTransaksiPatch['sisa_piutang'] = sisa;
            piutangTransaksiPatch['status_bayar'] =
                (trxPiutang['status_bayar'] as String?) ??
                    StatusBayar.hitung(
                      statusTransaksi: StatusTransaksi.fromDb(computedStatus),
                      metodeBayar: MetodeBayar.tempo,
                      sisaPiutang: sisa,
                    ).dbValue;
          }
        }

        if (cur == StatusTransaksi.selesai.dbValue ||
            (cur == StatusTransaksi.returSebagian.dbValue &&
                computedStatus == StatusTransaksi.returPenuh.dbValue)) {
          await txn.update(
            'transaksi',
            <String, Object?>{
              'status_transaksi': computedStatus,
              ...piutangTransaksiPatch,
            },
            where: 'id = ?',
            whereArgs: <Object?>[trxId],
          );
        } else if (cur == StatusTransaksi.dibatalkan.dbValue) {
          final returBatchIds = <String>{};
          for (final riMap in _asMapList(payload['items'])) {
            final canonicalBatchId = await _resolveCanonicalId(
              txn,
              'batch_obat',
              riMap['batch_id'] as String,
            );
            returBatchIds.add(canonicalBatchId);
          }
          await _recordVoidVsReturConflict(
            txn,
            trxId: trxId,
            nomorNota: nomorNota,
            localStatus: cur,
            remoteAction: 'retur_penjualan_created',
            affectedBatchIds: returBatchIds,
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
        } else if (piutangTransaksiPatch.isNotEmpty &&
            cur != StatusTransaksi.returPenuh.dbValue) {
          // Status retur_sebagian tidak berubah; hanya mirror piutang.
          await txn.update(
            'transaksi',
            piutangTransaksiPatch,
            where: 'id = ?',
            whereArgs: <Object?>[trxId],
          );
        }

        if (overReturnedBatches.isNotEmpty || refundOver) {
          await _insertAuditLog(
            txn,
            waktuLog: formatWaktuMutasi(_clock()),
            deviceId: sourceDeviceId,
            aksi: 'konflik_over_retur_offline',
            petugas: 'Sync',
            catatan:
                'Over-retur offline terdeteksi pada nota $nomorNota (total refund $totalRefund vs total bayar $totalBayar).',
            detailJson: jsonEncode(<String, Object?>{
              'transaksi_id': trxId,
              'nomor_nota': nomorNota,
              'total_refund': totalRefund,
              'total_bayar': totalBayar,
              'over_batches': overReturnedBatches.length,
            }),
          );
          final hasV7 = await hasV7Fase4Schema(txn);
          final conflictType = hasV7
              ? TipeKonflikSync.konflikOverRetur
              : TipeKonflikSync.konflikStatusBatch;
          if (overReturnedBatches.isNotEmpty) {
            for (final ob in overReturnedBatches) {
              final obatRows = await txn.query(
                'obat',
                where: 'id = ?',
                whereArgs: <Object?>[ob.obatId],
                limit: 1,
              );
              final isTerkendali =
                  obatRows.isNotEmpty && _isObatMapTerkendali(obatRows.first);
              await _insertConflictTicket(
                txn,
                tipe: conflictType,
                tingkat: isTerkendali
                    ? TingkatKonflikSync.kritisTerkendali
                    : TingkatKonflikSync.sedang,
                isObatTerkendali: isTerkendali,
                obatId: ob.obatId,
                batchId: ob.batchId,
                entitasId: trxId,
                ringkasan:
                    'Over-retur offline pada nota $nomorNota: total qty retur (${ob.returned}) melebihi qty terjual (${ob.sold}). Batch ditahan untuk rekonsiliasi APJ.',
                detail: <String, Object?>{
                  'transaksi_id': trxId,
                  'nomor_nota': nomorNota,
                  'batch_id': ob.batchId,
                  'sold_qty': ob.sold,
                  'returned_qty': ob.returned,
                  'total_refund': totalRefund,
                  'total_bayar': totalBayar,
                },
                sourceDeviceId: sourceDeviceId,
                nowIso: nowIso,
              );
            }
          } else {
            await _insertConflictTicket(
              txn,
              tipe: conflictType,
              tingkat: TingkatKonflikSync.sedang,
              isObatTerkendali: false,
              entitasId: trxId,
              ringkasan:
                  'Over-retur offline pada nota $nomorNota: akumulasi refund ($totalRefund) melebihi total bayar ($totalBayar).',
              detail: <String, Object?>{
                'transaksi_id': trxId,
                'nomor_nota': nomorNota,
                'total_refund': totalRefund,
                'total_bayar': totalBayar,
              },
              sourceDeviceId: sourceDeviceId,
              nowIso: nowIso,
            );
          }
        }
      }
    }
  }

  Future<void> _upsertRemoteSuratPesanan(
    Transaction txn, {
    required Map<String, Object?> spMap,
    required List<Map<String, Object?>> items,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final spId = spMap['id'] as String;
    final existing = await txn.query(
      'surat_pesanan',
      where: 'id = ?',
      whereArgs: <Object?>[spId],
      limit: 1,
    );
    if (existing.isEmpty) {
      final resolvedSp = await _resolveUniqueHeaderDocs(
        txn,
        table: 'surat_pesanan',
        header: spMap,
        columns: const <String>['nomor_sp'],
        remoteCode: remoteCode,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      await txn.insert(
        'surat_pesanan',
        <String, Object?>{
          ...resolvedSp,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } else {
      final localUpdated = existing.first['updated_at'] as String;
      final remoteUpdated = (spMap['updated_at'] as String?) ?? nowIso;
      if (_compareUtcIso(remoteUpdated, localUpdated) >= 0) {
        final resolvedSp = await _resolveUniqueHeaderDocs(
          txn,
          table: 'surat_pesanan',
          header: spMap,
          columns: const <String>['nomor_sp'],
          remoteCode: remoteCode,
          sourceDeviceId: sourceDeviceId,
          nowIso: nowIso,
        );
        final updates = Map<String, Object?>.from(resolvedSp)
          ..remove('id')
          ..remove('synced_at');
        await txn.update(
          'surat_pesanan',
          updates,
          where: 'id = ?',
          whereArgs: <Object?>[spId],
        );
      }
    }

    for (final it in items) {
      final itId = it['id'] as String;
      final existingItem = await txn.query(
        'surat_pesanan_item',
        where: 'id = ?',
        whereArgs: <Object?>[itId],
        limit: 1,
      );
      final canonicalObatId = await _resolveCanonicalId(
        txn,
        'obat',
        it['obat_id'] as String,
      );
      final canonicalSatuanId = await _resolveCanonicalId(
        txn,
        'satuan_obat',
        it['satuan_id'] as String,
      );
      if (existingItem.isEmpty) {
        await txn.insert(
          'surat_pesanan_item',
          <String, Object?>{
            ...it,
            'obat_id': canonicalObatId,
            'satuan_id': canonicalSatuanId,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      } else {
        final localRec = (existingItem.first['qty_diterima_dasar'] as int?) ?? 0;
        final remoteRec = (it['qty_diterima_dasar'] as int?) ?? 0;
        if (remoteRec > localRec) {
          await txn.update(
            'surat_pesanan_item',
            <String, Object?>{'qty_diterima_dasar': remoteRec},
            where: 'id = ?',
            whereArgs: <Object?>[itId],
          );
        }
      }
    }
  }

  Future<bool> _fakturDitahan(Transaction txn, String id) async {
    final tiket = await txn.query('sync_konflik', columns: ['status', 'detail_json'],
        where: "tipe_konflik = 'duplikat_faktur_pbf' AND entitas_id = ?", whereArgs: [id]);
    if (tiket.isEmpty) return false;
    // Sebelum v30, nomor sama pada tanggal berbeda juga diberi akhiran KONFLIK.
    final sumber = await txn.query('pembelian', where: 'id = ?', whereArgs: [id]);
    if (sumber.isEmpty) return true;
    final faktur = sumber.single;
    for (final t in tiket) {
      if (t['status'] != 'selesai') return true;
      final raw = t['detail_json'] as String?;
      if (raw == null) return true;
      try {
        final data = jsonDecode(raw);
        if (data is! Map || data['pembelian_id'] != id ||
            data['resolved_nomor_faktur'] != faktur['nomor_faktur']) {
          return true;
        }
        final nomor = data['original_nomor_faktur'];
        if (nomor is! String || nomor.trim().isEmpty) return true;
        final pembanding = await txn.query('pembelian', columns: ['tanggal_faktur'],
            where: 'supplier_id = ? AND nomor_faktur = ? AND id != ?',
            whereArgs: [faktur['supplier_id'], nomor.trim(), id]);
        if (pembanding.isEmpty ||
            pembanding.any((p) => p['tanggal_faktur'] == faktur['tanggal_faktur'])) {
          return true;
        }
      } on FormatException {
        return true;
      }
    }
    return false;
  }

  Future<String?> _fakturKembar(Transaction txn, String id, Map<String, Object?> header) async {
    final rows = await txn.rawQuery('''
      SELECT id FROM pembelian WHERE supplier_id = ? AND nomor_faktur = ?
        AND tanggal_faktur = ? AND status_faktur != 'dibatalkan'
        AND NOT EXISTS (SELECT 1 FROM pembelian WHERE id = ?) LIMIT 1
    ''', [header['supplier_id'], (header['nomor_faktur'] as String).trim(),
          header['tanggal_faktur'], id]);
    return rows.isEmpty ? null : rows.single['id'] as String;
  }

  Future<void> _applyRemotePembelianPosted(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final pbMap = _asMap(payload['pembelian']);
    if (pbMap == null) return;
    final pbId = pbMap['id'] as String;
    if (await _fakturDitahan(txn, pbId)) throw const _DuplikatFaktur();
    final lokal = await _fakturKembar(txn, pbId, pbMap);
    if (lokal != null) {
      final items = _asMapList(payload['items']);
      var hasControlled = false;
      String? firstObatId;
      for (final it in items) {
        final oid = await _resolveCanonicalId(
          txn,
          'obat',
          it['obat_id'] as String,
        );
        firstObatId ??= oid;
        final oRows = await txn.query(
          'obat',
          columns: <String>['golongan_obat', 'jenis_sp'],
          where: 'id = ?',
          whereArgs: <Object?>[oid],
          limit: 1,
        );
        if (oRows.isNotEmpty && _isObatMapTerkendali(oRows.first)) {
          hasControlled = true;
        }
      }
      await _insertConflictTicket(
        txn, tipe: TipeKonflikSync.duplikatFakturPbf,
        tingkat: hasControlled ? TingkatKonflikSync.kritisTerkendali : TingkatKonflikSync.sedang,
        isObatTerkendali: hasControlled, obatId: firstObatId, entitasId: pbId,
        ringkasan: 'Faktur ${pbMap['nomor_faktur']} tanggal ${pbMap['tanggal_faktur']} '
            'sudah ada untuk pemasok ini. Kiriman ditahan, periksa faktur asli.',
        detail: {'pembelian_id': pbId, 'lokal': lokal, 'supplier_id': pbMap['supplier_id'],
            'nomor_faktur': pbMap['nomor_faktur'], 'tanggal_faktur': pbMap['tanggal_faktur']},
        sourceDeviceId: sourceDeviceId, nowIso: nowIso,
      );
      throw const _DuplikatFaktur();
    }
    final resolvedPbMap = await _resolveUniqueHeaderDocs(
      txn,
      table: 'pembelian',
      header: pbMap,
      columns: const <String>['nomor_penerimaan'],
      remoteCode: _remoteCodeLabel(sourceDeviceId),
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
    );

    // 1. Auto SP jika ada.
    final autoSpMap = _asMap(payload['auto_sp']);
    if (autoSpMap != null) {
      await _upsertRemoteSuratPesanan(
        txn,
        spMap: autoSpMap,
        items: _asMapList(payload['auto_sp_items']),
        remoteCode: remoteCode,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }

    // 2. Batch & mutasi terlebih dahulu (sebelum insert pembelian_item FK).
    for (final bMap in _asMapList(payload['batches'])) {
      final canonical = await _upsertRemoteBatch(
        txn,
        batchMap: bMap,
        validPemusnahanMap: const <String, bool>{},
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      touchedBatchIds.add(canonical);
    }
    for (final mMap in _asMapList(payload['mutasi_list'])) {
      await _insertRemoteMutasi(
        txn,
        mMap,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    final existingPb = await txn.query(
      'pembelian',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[pbId],
      limit: 1,
    );
    final isNewPembelian = existingPb.isEmpty;
    if (isNewPembelian) {
      await txn.insert(
        'pembelian',
        <String, Object?>{
          ...resolvedPbMap,
          'nomor_faktur': (pbMap['nomor_faktur'] as String).trim(),
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      final items = _asMapList(payload['items']);
      final linkedSpId = pbMap['surat_pesanan_id'] as String?;
      final hasAutoSp = autoSpMap != null;
      final isSnapshot = (payload['is_snapshot'] as bool?) ?? false;

      for (final it in items) {
        final origBatchId = it['batch_id'] as String?;
        final canonicalBatchId = origBatchId == null
            ? null
            : await _resolveCanonicalId(txn, 'batch_obat', origBatchId);
        final canonicalObatId = await _resolveCanonicalId(
          txn,
          'obat',
          it['obat_id'] as String,
        );
        final canonicalSatuanId = await _resolveCanonicalId(
          txn,
          'satuan_obat',
          it['satuan_id'] as String,
        );
        await txn.insert(
          'pembelian_item',
          <String, Object?>{
            ...it,
            'obat_id': canonicalObatId,
            'satuan_id': canonicalSatuanId,
            'batch_id': canonicalBatchId,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );

        final spiId = it['surat_pesanan_item_id'] as String?;
        if (!isSnapshot && spiId != null && !hasAutoSp && linkedSpId != null) {
          final qtyTotal = (it['qty_total_dasar'] as int?) ?? 0;
          await txn.rawUpdate(
            '''
            UPDATE surat_pesanan_item
            SET qty_diterima_dasar = qty_diterima_dasar + ?
            WHERE id = ?
            ''',
            <Object?>[qtyTotal, spiId],
          );
        }
      }

      if (!isSnapshot && !hasAutoSp && linkedSpId != null) {
        await _refreshSuratPesananStatus(txn, linkedSpId, nowIso);
      }

    }

    for (final hppUpdate in _asMapList(payload['updated_obat_hpp'])) {
      final oid = await _resolveCanonicalId(
        txn,
        'obat',
        hppUpdate['obat_id'] as String,
      );
      final hpp = (hppUpdate['harga_beli_referensi'] as int?) ?? 0;
      if (hpp > 0) {
        final oRows = await txn.query(
          'obat',
          columns: <String>['updated_at'],
          where: 'id = ?',
          whereArgs: <Object?>[oid],
          limit: 1,
        );
        final remoteUpd = (hppUpdate['updated_at'] as String?) ?? nowIso;
        if (oRows.isNotEmpty &&
            _compareUtcIso(remoteUpd, oRows.first['updated_at'] as String) >=
                0) {
          await txn.update(
            'obat',
            <String, Object?>{
              'harga_beli_referensi': hpp,
              'updated_at': remoteUpd,
            },
            where: 'id = ?',
            whereArgs: <Object?>[oid],
          );
        }
      }
    }
  }

  Future<void> _applyRemotePembelianReversed(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final pbId = payload['pembelian_id'] as String?;
    if (pbId == null) return;
    if (await _fakturDitahan(txn, pbId)) throw const _DuplikatFaktur();
    final pbRows = await txn.query(
      'pembelian',
      where: 'id = ?',
      whereArgs: <Object?>[pbId],
      limit: 1,
    );
    if (pbRows.isEmpty) throw const DomainValidationException(_fakturBelumAda);
    final statusFaktur = pbRows.first['status_faktur'] as String;
    if (statusFaktur != StatusFaktur.diposting.dbValue) return;

    for (final mMap in _asMapList(payload['mutasi_list'])) {
      await _insertRemoteMutasi(
        txn,
        mMap,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    final isSnapshot = (payload['is_snapshot'] as bool?) ?? false;
    final statusPembayaranLokal = pbRows.first['status_pembayaran'] as String;
    final metodeLokal = pbRows.first['metode_pembayaran'] as String;
    final nomorFaktur = (pbRows.first['nomor_faktur'] as String?) ?? pbId;
    if (!isSnapshot &&
        metodeLokal == MetodePembayaranPembelian.tempo.dbValue &&
        statusPembayaranLokal == StatusPembayaranPembelian.lunas.dbValue) {
      await _recordPembelianLunasVsBatalConflict(
        txn,
        pembelianId: pbId,
        nomorFaktur: nomorFaktur,
        localState: 'lunas',
        remoteAction: 'pembelian_reversed',
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
    final revMap = _asMap(payload['item_reversal_ids']) ?? const <String, Object?>{};
    final pbItems = await txn.query(
      'pembelian_item',
      where: 'pembelian_id = ?',
      whereArgs: <Object?>[pbId],
    );
    for (final it in pbItems) {
      final itId = it['id'] as String;
      final revId = revMap[itId] as String?;
      if (revId != null && it['mutasi_reversal_id'] == null) {
        await txn.update(
          'pembelian_item',
          <String, Object?>{'mutasi_reversal_id': revId},
          where: 'id = ?',
          whereArgs: <Object?>[itId],
        );
      }
      final spiId = it['surat_pesanan_item_id'] as String?;
      if (!isSnapshot && spiId != null) {
        await txn.rawUpdate(
          'UPDATE surat_pesanan_item SET qty_diterima_dasar = MAX(0, qty_diterima_dasar - ?) WHERE id = ?',
          <Object?>[it['qty_total_dasar'], spiId],
        );
      }
    }

    final spId = pbRows.first['surat_pesanan_id'] as String?;
    final updAt = (payload['updated_at'] as String?) ?? nowIso;
    if (!isSnapshot && spId != null) {
      final spRows = await txn.query(
        'surat_pesanan',
        where: 'id = ?',
        whereArgs: <Object?>[spId],
        limit: 1,
      );
      if (spRows.isNotEmpty) {
        if ((spRows.first['is_auto_dari_faktur'] as int) == 1) {
          // Lepas nomor SP agar re-post faktur dengan nomor sama tidak tertahan
          // UNIQUE(nomor_sp) dan meninggalkan baris anak yatim.
          final currentNomorSp = (spRows.first['nomor_sp'] as String?) ?? '';
          final spShort = spId.length >= 8 ? spId.substring(0, 8) : spId;
          final suffixTag = '-BATAL-$spShort';
          final candidateNomorSp = currentNomorSp.endsWith(suffixTag)
              ? currentNomorSp
              : '$currentNomorSp$suffixTag';
          final resolvedNomorSp = await _resolveUniqueCode(
            txn,
            table: 'surat_pesanan',
            column: 'nomor_sp',
            candidate: candidateNomorSp,
            excludeId: spId,
            remoteCode: spShort,
          );
          await txn.update(
            'surat_pesanan',
            <String, Object?>{
              'nomor_sp': resolvedNomorSp.value,
              'status_sp': StatusSp.dibatalkan.dbValue,
              'alasan_batal': 'Faktur dibatalkan: ${payload['alasan_batal']}',
              'updated_at': updAt,
            },
            where: 'id = ?',
            whereArgs: <Object?>[spId],
          );
        } else {
          await _refreshSuratPesananStatus(txn, spId, updAt);
        }
      }
    }

    await txn.update(
      'pembelian',
      <String, Object?>{
        'status_faktur': StatusFaktur.dibatalkan.dbValue,
        'dibatalkan_pada': payload['dibatalkan_pada'],
        'alasan_batal': payload['alasan_batal'],
        'dibatalkan_oleh': payload['dibatalkan_oleh'],
        'updated_at': updAt,
      },
      where: 'id = ?',
      whereArgs: <Object?>[pbId],
    );
  }

  Future<void> _applyRemotePembelianDilunasi(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final pbId = payload['pembelian_id'] as String?;
    if (pbId == null) return;
    final pbRows = await txn.query(
      'pembelian',
      columns: <String>['nomor_faktur', 'status_faktur', 'status_pembayaran'],
      where: 'id = ?',
      whereArgs: <Object?>[pbId],
      limit: 1,
    );
    if (pbRows.isEmpty) return;
    final statusFaktur = pbRows.first['status_faktur'] as String;
    final statusPembayaran = pbRows.first['status_pembayaran'] as String;
    final nomorFaktur = (pbRows.first['nomor_faktur'] as String?) ?? pbId;
    final isSnapshot = (payload['is_snapshot'] as bool?) ?? false;
    if (statusFaktur == StatusFaktur.dibatalkan.dbValue) {
      if (!isSnapshot) {
        await _recordPembelianLunasVsBatalConflict(
          txn,
          pembelianId: pbId,
          nomorFaktur: nomorFaktur,
          localState: 'dibatalkan',
          remoteAction: 'pembelian_dilunasi',
          sourceDeviceId: sourceDeviceId,
          nowIso: nowIso,
        );
      }
      return;
    }
    // Trigger trg_pembelian_immutable_posted hanya mengizinkan pelunasan saat
    // faktur diposting & belum_lunas; jika sudah lunas, lewati idempoten.
    if (statusFaktur != StatusFaktur.diposting.dbValue ||
        statusPembayaran != StatusPembayaranPembelian.belumLunas.dbValue) {
      return;
    }
    final rawTanggalLunas = (payload['tanggal_lunas'] as String?)?.trim() ?? '';
    final tanggalLunas =
        rawTanggalLunas.isNotEmpty ? rawTanggalLunas : nowIso.substring(0, 10);
    final rawCatatan = (payload['catatan_pelunasan'] as String?)?.trim();
    final updAt = (payload['updated_at'] as String?) ?? nowIso;

    await txn.update(
      'pembelian',
      <String, Object?>{
        'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
        'tanggal_lunas': tanggalLunas,
        'catatan_pelunasan':
            (rawCatatan == null || rawCatatan.isEmpty) ? null : rawCatatan,
        'updated_at': updAt,
      },
      where: 'id = ?',
      whereArgs: <Object?>[pbId],
    );
  }

  Future<void> _applyRemoteStokOpnameFinalized(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final soMap = _asMap(payload['stok_opname']);
    if (soMap == null) return;
    final soId = soMap['id'] as String;

    final existing = await txn.query(
      'stok_opname',
      columns: <String>['status_opname'],
      where: 'id = ?',
      whereArgs: <Object?>[soId],
      limit: 1,
    );
    final origBa = (soMap['nomor_ba'] as String?)?.trim();
    final resolvedSo = existing.isEmpty
        ? await _resolveUniqueHeaderDocs(
            txn,
            table: 'stok_opname',
            header: soMap,
            columns: const <String>['nomor_ba'],
            remoteCode: _remoteCodeLabel(sourceDeviceId),
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          )
        : soMap;
    final resolvedBa = (resolvedSo['nomor_ba'] as String?)?.trim();

    for (final bMap in _asMapList(payload['batches'])) {
      final canonical = await _upsertRemoteBatch(
        txn,
        batchMap: bMap,
        validPemusnahanMap: const <String, bool>{},
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      touchedBatchIds.add(canonical);
    }
    for (final mMap in _asMapList(payload['mutasi_list'])) {
      final mutable = Map<String, Object?>.from(mMap);
      if (origBa != null &&
          resolvedBa != null &&
          origBa != resolvedBa &&
          (mutable['no_dokumen_ref'] as String?) == origBa) {
        mutable['no_dokumen_ref'] = resolvedBa;
      }
      await _insertRemoteMutasi(
        txn,
        mutable,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }

    if (existing.isEmpty) {
      await txn.insert(
        'stok_opname',
        <String, Object?>{
          ...resolvedSo,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      for (final it in _asMapList(payload['items'])) {
        final origBId = it['batch_id'] as String?;
        final canonicalBId = origBId == null
            ? null
            : await _resolveCanonicalId(txn, 'batch_obat', origBId);
        final canonicalObatId = await _resolveCanonicalId(
          txn,
          'obat',
          it['obat_id'] as String,
        );
        await txn.insert(
          'stok_opname_item',
          <String, Object?>{
            ...it,
            'obat_id': canonicalObatId,
            'batch_id': canonicalBId,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
  }

  Future<void> _applyRemoteStokOpnameCancelled(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final soMap = _asMap(payload['stok_opname']);
    if (soMap == null) return;
    final soId = soMap['id'] as String;
    final existing = await txn.query(
      'stok_opname',
      columns: <String>['status_opname'],
      where: 'id = ?',
      whereArgs: <Object?>[soId],
      limit: 1,
    );
    if (existing.isEmpty) {
      final resolvedSo = await _resolveUniqueHeaderDocs(
        txn,
        table: 'stok_opname',
        header: soMap,
        columns: const <String>['nomor_ba'],
        remoteCode: remoteCode.isNotEmpty
            ? remoteCode
            : _remoteCodeLabel(sourceDeviceId),
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      await txn.insert(
        'stok_opname',
        <String, Object?>{
          ...resolvedSo,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      for (final it in _asMapList(payload['items'])) {
        final origBId = it['batch_id'] as String?;
        final canonicalBId = origBId == null
            ? null
            : await _resolveCanonicalId(txn, 'batch_obat', origBId);
        final canonicalObatId = await _resolveCanonicalId(
          txn,
          'obat',
          it['obat_id'] as String,
        );
        await txn.insert(
          'stok_opname_item',
          <String, Object?>{
            ...it,
            'obat_id': canonicalObatId,
            'batch_id': canonicalBId,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    } else if (existing.first['status_opname'] == 'draft') {
      await txn.update(
        'stok_opname',
        <String, Object?>{
          'status_opname': 'dibatalkan',
          'updated_at': soMap['updated_at'] ?? nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[soId],
      );
    }
  }

  Future<void> _applyRemoteRekonsiliasiSelesai(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    final sumber = _asMap(payload['konflik']);
    final konflikMap = sumber == null ? null : {...sumber};
    String? origNomorRek;
    String? resolvedNomorRek;
    Map<String, Object?>? toUpsert;
    String? kId;
    String? canonicalBatchId;

    if (konflikMap != null) {
      var incomingId = konflikMap['id'] as String;
      if (incomingId.startsWith('rsp:')) return;
      final data = _decodeDetailJsonMap(konflikMap['detail_json'] as String?);
      final bukti = _asMap(data['uang_keluar']);
      if (bukti != null &&
          (bukti['perangkat'] != sourceDeviceId ||
           bukti['transaksi_id'] != data['transaksi_id'] ||
           konflikMap['entitas_id'] != '${SyncKonflik.kelebihanCicilanTempoPrefix}${data['transaksi_id']}' ||
           bukti['apj_id'] is! String || bukti['referensi'] is! String ||
           (bukti['referensi'] as String).trim().isEmpty ||
           !const ['Kas', 'Bank'].contains(bukti['metode']) ||
           bukti['nominal'] is! int || (bukti['nominal'] as int) <= 0 ||
           konflikMap['status'] != StatusKonflikSync.selesai.dbValue)) {
        throw const DomainValidationException('Bukti uang keluar tidak lengkap.');
      }
      final tersimpan = await txn.query('sync_konflik',
          columns: ['id', 'detail_json', 'nomor_rekonsiliasi', 'alasan_rekonsiliasi',
            'hasil_investigasi', 'diselesaikan_pada', 'diselesaikan_oleh'],
          where: 'id = ?', whereArgs: [incomingId]);
      if (tersimpan.isNotEmpty) {
        final lama = _decodeDetailJsonMap(tersimpan.single['detail_json'] as String?);
        if (lama['uang_keluar'] != null) {
          final jejak = _idBuktiTempo(konflikMap);
          if (jejak == null || _idBuktiTempo(tersimpan.single) == jejak) return;
          // Kedua salinan utama juga memakai penghitung nomor berita acara yang sama.
          final nomor = konflikMap['nomor_rekonsiliasi'];
          if (nomor is String && nomor == tersimpan.single['nomor_rekonsiliasi']) {
            konflikMap['nomor_rekonsiliasi'] = '$nomor-APJ-${jejak.substring(jejak.length - 12)}';
            konflikMap['detail_json'] = jsonEncode({...data, 'nomor_rekonsiliasi_asal': nomor});
          }
          incomingId = 'apj-tempo:$incomingId:$jejak';
          konflikMap['id'] = incomingId;
          if ((await txn.query('sync_konflik', columns: ['id'],
              where: 'id = ?', whereArgs: [incomingId])).isNotEmpty) {
            return;
          }
        }
      }
      // Tiket turunan (keputusan APJ kedua dst.) harus menjadi barisnya
      // sendiri: alias ke tiket asal membuat kId kembali ke tiket asal sehingga
      // keputusan kedua menimpa detail tiket pertama saat merge.
      if (incomingId.startsWith('apj-tempo:')) {
        kId = incomingId;
      } else {
        kId = await _resolveCanonicalId(txn, 'sync_konflik', incomingId);
        if (kId.startsWith('rsp:')) return;
        if (kId == incomingId) {
          final legacyId = await _matchLegacyReturResolution(txn, konflikMap);
          if (legacyId != null) {
            kId = legacyId;
            await _saveAlias(txn, 'sync_konflik', incomingId, kId, nowIso);
          }
        }
      }
      final origBatchId = konflikMap['batch_id'] as String?;
      canonicalBatchId = origBatchId == null
          ? null
          : await _resolveCanonicalId(txn, 'batch_obat', origBatchId);
      final origObatId = konflikMap['obat_id'] as String?;
      final canonicalObatId = origObatId == null
          ? null
          : await _resolveCanonicalId(txn, 'obat', origObatId);

      final baseUpsert = Map<String, Object?>.from(konflikMap)
        ..['id'] = kId
        ..['batch_id'] = canonicalBatchId
        ..['obat_id'] = canonicalObatId;
      origNomorRek = (baseUpsert['nomor_rekonsiliasi'] as String?)?.trim();
      toUpsert = await _resolveUniqueHeaderDocs(
        txn,
        table: 'sync_konflik',
        header: baseUpsert,
        columns: const <String>['nomor_rekonsiliasi'],
        remoteCode: remoteCode.isNotEmpty
            ? remoteCode
            : _remoteCodeLabel(sourceDeviceId),
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      resolvedNomorRek = (toUpsert['nomor_rekonsiliasi'] as String?)?.trim();
    }

    Map<String, Object?> adjustMutRef(Map<String, Object?> raw) {
      final mutable = Map<String, Object?>.from(raw);
      if (origNomorRek != null &&
          resolvedNomorRek != null &&
          origNomorRek != resolvedNomorRek &&
          (mutable['no_dokumen_ref'] as String?) == origNomorRek) {
        mutable['no_dokumen_ref'] = resolvedNomorRek;
      }
      return mutable;
    }

    final mutMap = _asMap(payload['mutasi']);
    if (mutMap != null) {
      await _insertRemoteMutasi(
        txn,
        adjustMutRef(mutMap),
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    for (final m in _asMapList(payload['mutasi_list'])) {
      await _insertRemoteMutasi(
        txn,
        adjustMutRef(m),
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }

    if (konflikMap != null && toUpsert != null && kId != null) {
      final existingById = await txn.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>[kId],
        limit: 1,
      );
      if (existingById.isEmpty) {
        await txn.insert(
          'sync_konflik',
          toUpsert,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      } else {
        final update = Map<String, Object?>.from(toUpsert)..remove('id');
        if (kId != konflikMap['id']) {
          final local = existingById.single;
          final remoteDetail = _decodeDetailJsonMap(konflikMap['detail_json'] as String?);
          update
            ..['ringkasan'] = local['ringkasan']
            ..['created_at'] = local['created_at']
            ..['source_device_id'] = local['source_device_id']
            ..['detail_json'] = jsonEncode({
              ..._decodeDetailJsonMap(local['detail_json'] as String?),
              'bukti_gabungan': remoteDetail['bukti_gabungan'],
            });
        }
        await txn.update(
          'sync_konflik',
          update,
          where: 'id = ?',
          whereArgs: <Object?>[kId],
        );
      }

      final detail = _decodeDetailJsonMap(konflikMap['detail_json'] as String?);
      final trxId = detail['transaksi_id'];
      if (trxId is String &&
          konflikMap['entitas_id'] == 'retur-piutang:$trxId' &&
          konflikMap['tipe_konflik'] == TipeKonflikSync.jurnalBeracun.dbValue &&
          konflikMap['status'] == StatusKonflikSync.selesai.dbValue &&
          detail['cakupan'] == 'retur' &&
          detail['bukti_retur'] is String) {
        final rows = await _returPiutangTickets(txn, trxId);
        if (!rows.map(SyncKonflik.fromDbMap).any((ticket) => ticket.isTerbuka) &&
            !existingById.any((row) =>
                _decodeDetailJsonMap(row['detail_json'] as String?)['bukti_retur'] ==
                detail['bukti_retur'])) {
          await _insertConflictTicket(
            txn,
            tipe: TipeKonflikSync.jurnalBeracun,
            tingkat: TingkatKonflikSync.sedang,
            isObatTerkendali: false,
            entitasId: 'retur-piutang:$trxId',
            ringkasan: 'Periksa bukti pembayaran dan retur nota ${detail['nomor_nota']} '
                'untuk mencocokkan penyelesaian dari Perangkat Utama.',
            detail: {
              'transaksi_id': trxId,
              'nomor_nota': detail['nomor_nota'],
              'cakupan': 'retur',
              'menunggu_bukti_retur': true,
            },
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
        }
      }

      // Tutup tiket lokal setipe yang terbuka untuk batch yang sama jika sudah direkonsiliasi lintas perangkat.
      if (canonicalBatchId != null) {
        final nomorBa = konflikMap['nomor_rekonsiliasi'] as String?;
        await txn.rawUpdate(
          '''
          UPDATE sync_konflik
          SET status = 'selesai',
              kategori_temuan = COALESCE(kategori_temuan, ?),
              qty_fisik_aktual = COALESCE(qty_fisik_aktual, ?),
              alasan_rekonsiliasi = COALESCE(alasan_rekonsiliasi, ?),
              hasil_investigasi = COALESCE(hasil_investigasi, ?),
              nama_apoteker = COALESCE(nama_apoteker, ?),
              nomor_sipa = COALESCE(nomor_sipa, ?),
              mutasi_koreksi_id = COALESCE(mutasi_koreksi_id, ?),
              diselesaikan_oleh = COALESCE(diselesaikan_oleh, ?),
              diselesaikan_pada = COALESCE(diselesaikan_pada, ?)
          WHERE status = 'terbuka'
            AND batch_id = ?
            AND tipe_konflik = ?
            AND id != ?
          ''',
          <Object?>[
            konflikMap['kategori_temuan'],
            konflikMap['qty_fisik_aktual'],
            'Diselesaikan oleh perangkat lain${nomorBa != null ? ' ($nomorBa)' : ''}: ${konflikMap['alasan_rekonsiliasi'] ?? ''}',
            konflikMap['hasil_investigasi'],
            konflikMap['nama_apoteker'],
            konflikMap['nomor_sipa'],
            konflikMap['mutasi_koreksi_id'],
            konflikMap['diselesaikan_oleh'],
            konflikMap['diselesaikan_pada'] ?? nowIso,
            canonicalBatchId,
            konflikMap['tipe_konflik'],
            kId,
          ],
        );
      }
    }

    final auditMap = _asMap(payload['audit_log']);
    if (auditMap != null) {
      await txn.insert(
        'sync_audit_log',
        auditMap,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Map<String, Object?> _decodeDetailJsonMap(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) {
      return <String, Object?>{};
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        return decoded.map(
          (Object? key, Object? value) => MapEntry(key.toString(), value),
        );
      }
    } catch (_) {
      // Abaikan detail JSON yang tidak valid agar evaluasi konflik tidak gagal.
    }
    return <String, Object?>{};
  }

  /// Hanya menutup tiket sementara (`provisional_interrupted_pull == true`) pada
  /// obat non-terkendali yang benar-benar dipulihkan oleh event snapshot `init-...`.
  /// Tiket konflik oversell riil atau obat terkendali TIDAK PERNAH ditutup otomatis
  /// dan tetap mewajibkan BA Rekonsiliasi APJ.
  Future<void> _finalizeProvisionalNegativeBalanceTickets(
    Transaction txn, {
    required Set<String> snapshotTouchedBatchIds,
    required String nowIso,
  }) async {
    final openRows = await txn.query(
      'sync_konflik',
      columns: <String>[
        'id',
        'batch_id',
        'is_obat_terkendali',
        'detail_json',
      ],
      where: "status = 'terbuka' AND tipe_konflik = 'stok_negatif_gabungan'",
    );
    for (final row in openRows) {
      final id = row['id'] as String;
      final batchId = row['batch_id'] as String?;
      final isTerkendali = ((row['is_obat_terkendali'] as int?) ?? 0) == 1;
      final detailMap = _decodeDetailJsonMap(row['detail_json'] as String?);
      if (detailMap['provisional_interrupted_pull'] != true) continue;

      var canAutoClose = false;
      if (!isTerkendali &&
          batchId != null &&
          snapshotTouchedBatchIds.contains(batchId)) {
        final saldo = await txn.rawQuery(
          '''
          SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo_aktif,
                 COALESCE(SUM(efek_stok_karantina), 0) AS saldo_karantina
          FROM mutasi_stok WHERE batch_id = ?
          ''',
          <Object?>[batchId],
        );
        final aktif = (saldo.first['saldo_aktif'] as int?) ?? 0;
        final karantina = (saldo.first['saldo_karantina'] as int?) ?? 0;
        if (aktif >= 0 && karantina >= 0) {
          canAutoClose = true;
        }
      }

      detailMap['provisional_interrupted_pull'] = false;
      if (canAutoClose) {
        await txn.update(
          'sync_konflik',
          <String, Object?>{
            'status': StatusKonflikSync.selesai.dbValue,
            'alasan_rekonsiliasi':
                'Konflik sementara snapshot dari pull terputus tertutup otomatis setelah event snapshot selesai diterapkan; saldo akhir non-negatif.',
            'diselesaikan_oleh': 'Sync',
            'diselesaikan_pada': nowIso,
            'detail_json': jsonEncode(detailMap),
          },
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
      } else {
        await txn.update(
          'sync_konflik',
          <String, Object?>{
            'detail_json': jsonEncode(detailMap),
          },
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
      }
    }
  }

  Future<void> _checkNegativeBatchBalance(
    Transaction txn, {
    required String batchId,
    required String sourceDeviceId,
    required String nowIso,
    bool provisionalInterruptedPull = false,
  }) async {
    final saldoRows = await txn.rawQuery(
      '''
      SELECT
        COALESCE(SUM(efek_stok_aktif), 0) AS saldo_aktif,
        COALESCE(SUM(efek_stok_karantina), 0) AS saldo_karantina
      FROM mutasi_stok
      WHERE batch_id = ?
      ''',
      <Object?>[batchId],
    );
    final saldoAktif = (saldoRows.first['saldo_aktif'] as int?) ?? 0;
    final saldoKarantina = (saldoRows.first['saldo_karantina'] as int?) ?? 0;
    if (saldoAktif >= 0 && saldoKarantina >= 0) return;

    final isAktifNeg = saldoAktif < 0;
    final isKarantinaNeg = saldoKarantina < 0;
    final reportedSaldo = isAktifNeg && isKarantinaNeg
        ? (saldoAktif < saldoKarantina ? saldoAktif : saldoKarantina)
        : (isAktifNeg ? saldoAktif : saldoKarantina);
    final targetSaldo = isAktifNeg && isKarantinaNeg
        ? 'aktif_dan_karantina'
        : (isKarantinaNeg ? 'karantina' : 'aktif');

    final batchRows = await txn.query(
      'batch_obat',
      where: 'id = ?',
      whereArgs: <Object?>[batchId],
      limit: 1,
    );
    if (batchRows.isEmpty) return;
    final batch = batchRows.first;
    final obatId = batch['obat_id'] as String;
    final nomorBatch = batch['nomor_batch'] as String;

    final obatRows = await txn.query(
      'obat',
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );
    final obatName = obatRows.isNotEmpty
        ? (obatRows.first['nama_obat'] as String)
        : obatId;
    final isTerkendali =
        obatRows.isNotEmpty && _isObatMapTerkendali(obatRows.first);
    final tingkat = isTerkendali
        ? TingkatKonflikSync.kritisTerkendali
        : TingkatKonflikSync.sedang;

    final existingOpen = await txn.query(
      'sync_konflik',
      where:
          "status = 'terbuka' AND tipe_konflik = 'stok_negatif_gabungan' AND batch_id = ?",
      whereArgs: <Object?>[batchId],
      limit: 1,
    );
    final summaryText = isAktifNeg && isKarantinaNeg
        ? 'Saldo gabungan batch $nomorBatch ($obatName) negatif (aktif: $saldoAktif, karantina: $saldoKarantina) setelah sinkronisasi offline serentak. Batch ditahan hingga rekonsiliasi APJ.'
        : (isKarantinaNeg
            ? 'Saldo karantina gabungan batch $nomorBatch ($obatName) menjadi $saldoKarantina setelah sinkronisasi offline serentak. Batch ditahan hingga rekonsiliasi APJ.'
            : 'Saldo gabungan batch $nomorBatch ($obatName) menjadi $saldoAktif setelah sinkronisasi offline serentak. Batch ditahan dari FEFO hingga rekonsiliasi APJ.');
    final existingDetail = existingOpen.isNotEmpty
        ? _decodeDetailJsonMap(existingOpen.first['detail_json'] as String?)
        : const <String, Object?>{};
    final isProvisional = !isTerkendali &&
        (existingOpen.isNotEmpty
            ? (provisionalInterruptedPull &&
                existingDetail['provisional_interrupted_pull'] == true)
            : provisionalInterruptedPull);
    final detailMap = <String, Object?>{
      ...existingDetail,
      'batch_id': batchId,
      'nomor_batch': nomorBatch,
      'saldo_gabungan': reportedSaldo,
      'saldo_aktif': saldoAktif,
      'saldo_karantina': saldoKarantina,
      'target_saldo': targetSaldo,
      'provisional_interrupted_pull': isProvisional,
    };
    if (existingOpen.isNotEmpty) {
      await txn.update(
        'sync_konflik',
        <String, Object?>{
          'saldo_gabungan': reportedSaldo,
          'ringkasan': summaryText,
          'detail_json': jsonEncode(detailMap),
        },
        where: 'id = ?',
        whereArgs: <Object?>[existingOpen.first['id']],
      );
    } else {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.stokNegatifGabungan,
        tingkat: tingkat,
        isObatTerkendali: isTerkendali,
        obatId: obatId,
        batchId: batchId,
        entitasId: batchId,
        saldoGabungan: reportedSaldo,
        ringkasan: summaryText,
        detail: detailMap,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
  }

  Future<void> _recordVoidVsReturConflict(
    Transaction txn, {
    required String trxId,
    required String nomorNota,
    required String localStatus,
    required String remoteAction,
    required Set<String> affectedBatchIds,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final ringkasan =
        'Konflik Void vs Retur offline serentak pada nota $nomorNota (status lokal: $localStatus, event remote: $remoteAction). Transaksi dipertahankan agar sync tidak macet; harap verifikasi stok oleh APJ.';
    await _insertAuditLog(
      txn,
      waktuLog: formatWaktuMutasi(_clock()),
      deviceId: sourceDeviceId,
      aksi: 'konflik_void_vs_retur',
      petugas: 'Sync',
      catatan: ringkasan,
      detailJson: jsonEncode(<String, Object?>{
        'transaksi_id': trxId,
        'nomor_nota': nomorNota,
        'local_status': localStatus,
        'remote_action': remoteAction,
        'batch_ids': affectedBatchIds.toList(),
      }),
    );

    if (affectedBatchIds.isEmpty) {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikStatusBatch,
        tingkat: TingkatKonflikSync.sedang,
        isObatTerkendali: false,
        entitasId: trxId,
        ringkasan: ringkasan,
        detail: <String, Object?>{
          'transaksi_id': trxId,
          'nomor_nota': nomorNota,
          'local_status': localStatus,
          'remote_action': remoteAction,
        },
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      return;
    }

    for (final batchId in affectedBatchIds) {
      final batchRows = await txn.query(
        'batch_obat',
        columns: <String>['obat_id', 'nomor_batch'],
        where: 'id = ?',
        whereArgs: <Object?>[batchId],
        limit: 1,
      );
      final obatId =
          batchRows.isNotEmpty ? (batchRows.first['obat_id'] as String) : null;
      var isTerkendali = false;
      if (obatId != null) {
        final obatRows = await txn.query(
          'obat',
          columns: <String>['golongan_obat', 'jenis_sp'],
          where: 'id = ?',
          whereArgs: <Object?>[obatId],
          limit: 1,
        );
        isTerkendali =
            obatRows.isNotEmpty && _isObatMapTerkendali(obatRows.first);
      }
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikStatusBatch,
        tingkat: isTerkendali
            ? TingkatKonflikSync.kritisTerkendali
            : TingkatKonflikSync.sedang,
        isObatTerkendali: isTerkendali,
        obatId: obatId,
        batchId: batchId,
        entitasId: trxId,
        ringkasan: ringkasan,
        detail: <String, Object?>{
          'transaksi_id': trxId,
          'nomor_nota': nomorNota,
          'local_status': localStatus,
          'remote_action': remoteAction,
          'batch_id': batchId,
        },
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
  }

  /// Disambiguasi nomor dokumen UNIQUE lintas perangkat. Header yang bentrok
  /// tidak boleh di-drop oleh INSERT OR IGNORE, karena baris anaknya akan yatim.
  Future<Map<String, Object?>> _resolveUniqueHeaderDocs(
    Transaction txn, {
    required String table,
    required Map<String, Object?> header,
    required List<String> columns,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final id = header['id'] as String;
    final resolved = Map<String, Object?>.from(header);
    final conflicts = <String, Map<String, String>>{};

    for (final column in columns) {
      final candidate = (resolved[column] as String?)?.trim();
      if (candidate == null || candidate.isEmpty) continue;
      final result = await _resolveUniqueCode(
        txn,
        table: table,
        column: column,
        candidate: candidate,
        excludeId: id,
        remoteCode: remoteCode,
      );
      if (result.conflicted) {
        resolved[column] = result.value;
        conflicts[column] = <String, String>{
          'original': candidate,
          'resolved': result.value,
        };
      }
    }

    if (conflicts.isNotEmpty) {
      await _insertConflictTicket(
        txn,
        tipe: TipeKonflikSync.konflikKodeUnik,
        tingkat: TingkatKonflikSync.sedang,
        isObatTerkendali: false,
        entitasId: id,
        ringkasan:
            'Nomor dokumen bentrok lintas perangkat pada $table: ${conflicts.keys.join(', ')}. Nilai disimpan dengan akhiran sync untuk mencegah data yatim.',
        detail: <String, Object?>{
          'table': table,
          'document_id': id,
          'conflicts': conflicts,
        },
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
    return resolved;
  }

  Future<void> _insertConflictTicket(
    Transaction txn, {
    required TipeKonflikSync tipe,
    required TingkatKonflikSync tingkat,
    required bool isObatTerkendali,
    String? obatId,
    String? batchId,
    String? entitasId,
    int? saldoGabungan,
    required String ringkasan,
    Map<String, Object?>? detail,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    await txn.insert(
      'sync_konflik',
      SyncKonflik(
        id: _uuid.v4(),
        tipeKonflik: tipe,
        tingkat: tingkat,
        status: StatusKonflikSync.terbuka,
        obatId: obatId,
        batchId: batchId,
        entitasId: entitasId,
        isObatTerkendali: isObatTerkendali,
        saldoGabungan: saldoGabungan,
        ringkasan: ringkasan,
        detailJson: detail == null ? null : jsonEncode(detail),
        sourceDeviceId: sourceDeviceId,
        createdAt: nowIso,
      ).toDbMap(),
    );
  }

  Future<void> _remapBatchReferences(
    Transaction txn, {
    required String fromBatchId,
    required String toBatchId,
  }) async {
    if (fromBatchId == toBatchId) return;
    // mutasi_stok bersifat append-only (hanya insert setelah remap sebelum insert),
    // namun jika ada anak draft lokal (surat_pesanan/opname draft/pembelian draft), remapping aman:
    await txn.rawUpdate(
      '''
      UPDATE stok_opname_item
      SET batch_id = ?
      WHERE batch_id = ?
        AND (SELECT status_opname FROM stok_opname WHERE id = stok_opname_item.stok_opname_id) = 'draft'
      ''',
      <Object?>[toBatchId, fromBatchId],
    );
    await txn.rawUpdate(
      '''
      UPDATE pembelian_item
      SET batch_id = ?
      WHERE batch_id = ?
        AND (SELECT status_faktur FROM pembelian WHERE id = pembelian_item.pembelian_id) = 'draft'
      ''',
      <Object?>[toBatchId, fromBatchId],
    );
  }

  String _normalizeRemoteBatchStatus(String value) {
    return switch (value) {
      'karantina' => StatusBatch.karantinaLot.dbValue,
      'dimusnahkan' => StatusBatch.dimusnahkanLot.dbValue,
      'karantina_lot' => StatusBatch.karantinaLot.dbValue,
      'dimusnahkan_lot' => StatusBatch.dimusnahkanLot.dbValue,
      'recall' => StatusBatch.recall.dbValue,
      _ => value,
    };
  }

  int _batchStatusRank(String status) {
    return switch (_normalizeRemoteBatchStatus(status)) {
      'dimusnahkan_lot' => 4,
      'recall' => 3,
      'karantina_lot' => 2,
      _ => 1,
    };
  }

  Future<bool> _hasValidPemusnahanMutation(
    Transaction txn,
    String batchId,
  ) async {
    final rows = await txn.rawQuery(
      '''
      SELECT 1
      FROM mutasi_stok
      WHERE batch_id = ?
        AND jenis_mutasi = 'pemusnahan'
        AND length(trim(COALESCE(no_dokumen_ref, ''))) > 0
      LIMIT 1
      ''',
      <Object?>[batchId],
    );
    return rows.isNotEmpty;
  }

  Map<String, bool> _extractValidPemusnahanBatches(
    List<Map<String, Object?>> mutasiList,
  ) {
    final res = <String, bool>{};
    for (final m in mutasiList) {
      if (_isValidPemusnahanMap(m)) {
        final bId = m['batch_id'] as String?;
        if (bId != null) res[bId] = true;
      }
    }
    return res;
  }

  bool _isValidPemusnahanMap(Map<String, Object?> m) {
    final jenis = m['jenis_mutasi'] as String?;
    final ref = (m['no_dokumen_ref'] as String?) ?? '';
    return jenis == JenisMutasi.pemusnahan.dbValue && ref.trim().isNotEmpty;
  }

  Future<String> _resolveCanonicalId(
    DatabaseExecutor executor,
    String entityType,
    String rawId,
  ) async {
    var current = rawId;
    for (var depth = 0; depth < 5; depth++) {
      final rows = await executor.query(
        'sync_id_alias',
        columns: <String>['canonical_id'],
        where: 'entity_type = ? AND alias_id = ?',
        whereArgs: <Object?>[entityType, current],
        limit: 1,
      );
      if (rows.isEmpty) return current;
      final next = rows.first['canonical_id'] as String;
      if (next == current) return current;
      current = next;
    }
    return current;
  }

  Future<void> _saveAlias(
    DatabaseExecutor executor,
    String entityType,
    String aliasId,
    String canonicalId,
    String nowIso,
  ) async {
    if (aliasId == canonicalId) return;
    await executor.insert(
      'sync_id_alias',
      <String, Object?>{
        'entity_type': entityType,
        'alias_id': aliasId,
        'canonical_id': canonicalId,
        'created_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<({String value, bool conflicted})> _resolveUniqueCode(
    DatabaseExecutor executor, {
    required String table,
    required String column,
    required String candidate,
    required String excludeId,
    required String remoteCode,
  }) async {
    final clean = candidate.trim();
    final rows = await executor.rawQuery(
      'SELECT 1 FROM $table WHERE $column = ? AND id != ? LIMIT 1',
      <Object?>[clean, excludeId],
    );
    if (rows.isEmpty) {
      return (value: clean, conflicted: false);
    }

    final firstTry = '$clean$_syncCodeSuffix$remoteCode';
    final checkFirst = await executor.rawQuery(
      'SELECT 1 FROM $table WHERE $column = ? AND id != ? LIMIT 1',
      <Object?>[firstTry, excludeId],
    );
    if (checkFirst.isEmpty) {
      return (value: firstTry, conflicted: true);
    }

    final shortId =
        excludeId.length > 4 ? excludeId.substring(0, 4) : excludeId;
    var candidateWithId = '$firstTry-$shortId';
    var counter = 2;
    while (true) {
      final checkNext = await executor.rawQuery(
        'SELECT 1 FROM $table WHERE $column = ? AND id != ? LIMIT 1',
        <Object?>[candidateWithId, excludeId],
      );
      if (checkNext.isEmpty) {
        return (value: candidateWithId, conflicted: true);
      }
      candidateWithId = '$firstTry-$shortId-$counter';
      counter++;
    }
  }

  bool _safetyAttributesDiffer(
    Map<String, Object?> a,
    Map<String, Object?> b,
  ) {
    const keys = <String>[
      'golongan_obat',
      'jenis_sp',
      'wajib_resep',
      'is_owa',
      'batas_maks_owa',
      'is_lasa',
      'lemari_khusus_npp',
      'kondisi_suhu',
      'status_dijual',
      'is_aktif',
    ];
    for (final k in keys) {
      if (a[k] != b[k]) return true;
    }
    return false;
  }

  void _applyConservativeObatMerge(
    Map<String, Object?> merged, {
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
  }) {
    final wajibResep = ((local['wajib_resep'] as int?) == 1 ||
            (remote['wajib_resep'] as int?) == 1)
        ? 1
        : 0;
    final isLasa =
        ((local['is_lasa'] as int?) == 1 || (remote['is_lasa'] as int?) == 1)
            ? 1
            : 0;
    final lemariNpp = ((local['lemari_khusus_npp'] as int?) == 1 ||
            (remote['lemari_khusus_npp'] as int?) == 1)
        ? 1
        : 0;
    final statusDijual = ((local['status_dijual'] as int?) == 0 ||
            (remote['status_dijual'] as int?) == 0)
        ? 0
        : 1;
    final isAktif =
        ((local['is_aktif'] as int?) == 0 || (remote['is_aktif'] as int?) == 0)
            ? 0
            : 1;

    final suhuA = local['kondisi_suhu'] as String;
    final suhuB = remote['kondisi_suhu'] as String;
    final suhuMerged =
        _suhuRank(suhuA) >= _suhuRank(suhuB) ? suhuA : suhuB;

    final golA = local['golongan_obat'] as String;
    final golB = remote['golongan_obat'] as String;
    final spA = local['jenis_sp'] as String;
    final spB = remote['jenis_sp'] as String;

    var mergedGol = _golonganRank(golA) >= _golonganRank(golB) ? golA : golB;
    var mergedSp = _jenisSpRank(spA) >= _jenisSpRank(spB) ? spA : spB;

    var mergedWajibResep = wajibResep;
    var mergedLemariNpp = lemariNpp;
    var mergedIsOwa = 0;
    int? mergedBatasOwa;

    if (mergedGol == 'narkotika' || mergedGol == 'psikotropika') {
      // Jaga invarian CHECK SQLite untuk NPP.
      mergedSp = mergedGol;
      mergedWajibResep = 1;
      mergedLemariNpp = 1;
      mergedIsOwa = 0;
      mergedBatasOwa = null;
    } else if (mergedSp == 'narkotika' || mergedSp == 'psikotropika') {
      mergedGol = mergedSp;
      mergedWajibResep = 1;
      mergedLemariNpp = 1;
      mergedIsOwa = 0;
      mergedBatasOwa = null;
    } else if (mergedWajibResep == 1 ||
        mergedGol != 'keras' ||
        mergedSp != 'reguler') {
      // Mutual-exclusive v0.3.2 P1-14: OWA hanya sah untuk Obat Keras + SP Reguler
      // yang tidak bertanda Wajib Resep.
      mergedIsOwa = 0;
      mergedBatasOwa = null;
    } else {
      // Kedua sisi Obat Keras + SP Reguler + bukan Wajib Resep.
      // Non-OWA (wajib resep penuh) lebih ketat daripada OWA, sehingga OWA hanya
      // dipertahankan bila kedua sisi sama-sama menandai OWA dengan batas > 0.
      final bothOwa =
          (local['is_owa'] as int?) == 1 && (remote['is_owa'] as int?) == 1;
      if (bothOwa) {
        final bA = local['batas_maks_owa'] as int?;
        final bB = remote['batas_maks_owa'] as int?;
        final pos = <int>[
          if (bA != null && bA > 0) bA,
          if (bB != null && bB > 0) bB,
        ];
        if (pos.isNotEmpty) {
          pos.sort();
          mergedIsOwa = 1;
          mergedBatasOwa = pos.first;
        }
      }
    }

    merged['golongan_obat'] = mergedGol;
    merged['jenis_sp'] = mergedSp;
    merged['wajib_resep'] = mergedWajibResep;
    merged['is_owa'] = mergedIsOwa;
    merged['batas_maks_owa'] = mergedBatasOwa;
    merged['is_lasa'] = isLasa;
    merged['lemari_khusus_npp'] = mergedLemariNpp;
    merged['kondisi_suhu'] = suhuMerged;
    merged['status_dijual'] = statusDijual;
    merged['is_aktif'] = isAktif;
  }

  int _suhuRank(String s) {
    switch (s) {
      case 'beku':
        return 4;
      case 'dingin_kulkas':
        return 3;
      case 'sejuk':
        return 2;
      default:
        return 1;
    }
  }

  int _jenisSpRank(String sp) {
    switch (sp) {
      case 'narkotika':
        return 5;
      case 'psikotropika':
        return 4;
      case 'oot':
        return 3;
      case 'prekursor':
        return 2;
      default:
        return 1;
    }
  }

  int _golonganRank(String gol) {
    switch (gol) {
      case 'narkotika':
        return 6;
      case 'psikotropika':
        return 5;
      case 'keras':
        return 4;
      case 'bebas_terbatas':
        return 3;
      case 'bebas':
        return 2;
      default:
        return 1;
    }
  }

  bool _isObatMapTerkendali(Map<String, Object?> obatMap) {
    final gol = GolonganObat.fromDb(obatMap['golongan_obat'] as String);
    final sp = JenisSp.fromDb(obatMap['jenis_sp'] as String);
    return isObatTerkendali(golonganObat: gol, jenisSp: sp);
  }

  TingkatKonflikSync _tingkatFromObatMap(Map<String, Object?> obatMap) {
    return _isObatMapTerkendali(obatMap)
        ? TingkatKonflikSync.kritisTerkendali
        : TingkatKonflikSync.sedang;
  }

  Future<void> _refreshSuratPesananStatus(
    Transaction txn,
    String spId,
    String nowIso,
  ) async {
    final rows = await txn.query(
      'surat_pesanan_item',
      where: 'surat_pesanan_id = ?',
      whereArgs: <Object?>[spId],
    );
    if (rows.isEmpty) return;
    final allDone = rows.every(
      (r) =>
          (r['qty_diterima_dasar'] as int) >= (r['qty_pesan_dasar'] as int),
    );
    final anyDone = rows.any((r) => (r['qty_diterima_dasar'] as int) > 0);
    final nextStatus = allDone
        ? StatusSp.selesai.dbValue
        : (anyDone ? StatusSp.parsial.dbValue : StatusSp.dikirim.dbValue);
    await txn.update(
      'surat_pesanan',
      <String, Object?>{'status_sp': nextStatus, 'updated_at': nowIso},
      where: 'id = ?',
      whereArgs: <Object?>[spId],
    );
  }

  Future<int> _getSaldoAktifBatch(
    DatabaseExecutor executor,
    String batchId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo FROM mutasi_stok WHERE batch_id = ?',
      <Object?>[batchId],
    );
    return rows.first['saldo'] as int;
  }

  Future<int> _getSaldoKarantinaBatch(
    DatabaseExecutor executor,
    String batchId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_karantina), 0) AS saldo FROM mutasi_stok WHERE batch_id = ?',
      <Object?>[batchId],
    );
    return rows.first['saldo'] as int;
  }

  Future<int> _getSaldoAktifObat(
    DatabaseExecutor executor,
    String obatId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo FROM mutasi_stok WHERE obat_id = ?',
      <Object?>[obatId],
    );
    return rows.first['saldo'] as int;
  }

  Future<String> _generateNextDocNumber(
    DatabaseExecutor executor, {
    required String table,
    required String column,
    required String prefix,
    required DateTime date,
  }) async {
    final deviceCode = await getActiveDeviceCode(executor);
    final yyyymmdd = formatIsoDate(date).replaceAll('-', '');
    final docPrefix = '$prefix-$deviceCode-$yyyymmdd-';
    final rows = await executor.rawQuery(
      'SELECT $column AS doc_no FROM $table WHERE $column LIKE ?',
      <Object?>['$docPrefix%'],
    );
    var maxSeq = 0;
    final regex = RegExp(
      '^${RegExp.escape(prefix)}-${RegExp.escape(deviceCode)}-$yyyymmdd-(\\d+)\$',
    );
    for (final row in rows) {
      final docNo = (row['doc_no'] as String?) ?? '';
      final match = regex.firstMatch(docNo);
      if (match != null) {
        final seq = int.tryParse(match.group(1)!) ?? 0;
        if (seq > maxSeq) maxSeq = seq;
      }
    }
    return '$docPrefix${(maxSeq + 1).toString().padLeft(4, '0')}';
  }

  Future<void> _applyRemoteAuditLog(
    Transaction txn, {
    required Map<String, Object?> auditMap,
  }) async {
    await txn.insert(
      'sync_audit_log',
      auditMap,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<SyncAuditLogEntry> _insertAuditLog(
    DatabaseExecutor executor, {
    required String waktuLog,
    required String deviceId,
    required String aksi,
    required String petugas,
    String? namaApoteker,
    String? nomorSipa,
    String? catatan,
    String? detailJson,
  }) async {
    final entry = SyncAuditLogEntry(
      id: _uuid.v4(),
      waktuLog: waktuLog,
      deviceId: deviceId,
      aksi: aksi,
      petugas: petugas,
      namaApoteker: _trimOrNull(namaApoteker),
      nomorSipa: _trimOrNull(nomorSipa),
      catatan: _trimOrNull(catatan),
      detailJson: detailJson,
    );
    await executor.insert('sync_audit_log', entry.toDbMap());
    return entry;
  }

  String _remoteCodeLabel(String deviceId) {
    final clean = deviceId.replaceAll('-', '');
    return clean.length > 8 ? clean.substring(0, 8) : clean;
  }

  String _extractRemoteDeviceCode(String hlc) {
    final parsed = HlcTimestamp.tryParse(hlc);
    return parsed?.nodeCode ?? 'B';
  }

  Map<String, Object?>? _asMap(Object? value) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) return value.cast<String, Object?>();
    return null;
  }

  List<Map<String, Object?>> _asMapList(Object? value) {
    if (value is! List) return const <Map<String, Object?>>[];
    return value
        .whereType<Map<Object?, Object?>>()
        .map((m) => m.cast<String, Object?>())
        .toList();
  }

  String? _trimOrNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Membandingkan dua timestamp ISO-8601 berdasarkan epoch UTC agar LWW
  /// konsisten lintas zona waktu (WIB/WITA/WIT atau campuran naive/Z).
  int _compareUtcIso(String a, String b) {
    final msA = _parseUtcEpochMs(a);
    final msB = _parseUtcEpochMs(b);
    if (msA != null && msB != null) {
      return msA.compareTo(msB);
    }
    return a.compareTo(b);
  }

  int? _parseUtcEpochMs(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) {
      return parsed.toUtc().millisecondsSinceEpoch;
    }
    return HlcClock.parseWaktuToEpochMs(trimmed, fallbackMs: 0);
  }

  Future<void> _recordPembelianLunasVsBatalConflict(
    Transaction txn, {
    required String pembelianId,
    required String nomorFaktur,
    required String localState,
    required String remoteAction,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    await _insertAuditLog(
      txn,
      waktuLog: formatWaktuMutasi(_clock()),
      deviceId: sourceDeviceId,
      aksi: 'konflik_pembelian_lunas_vs_batal',
      petugas: 'Sync',
      catatan:
          'Konflik offline faktur $nomorFaktur (lokal: $localState, remote: $remoteAction). Harap verifikasi keuangan & APJ.',
      detailJson: jsonEncode(<String, Object?>{
        'pembelian_id': pembelianId,
        'nomor_faktur': nomorFaktur,
        'local_state': localState,
        'remote_action': remoteAction,
      }),
    );
    final hasV7 = await hasV7Fase4Schema(txn);
    await _insertConflictTicket(
      txn,
      tipe: hasV7
          ? TipeKonflikSync.konflikPembelianLunasVsBatal
          : TipeKonflikSync.konflikStatusBatch,
      tingkat: TingkatKonflikSync.sedang,
      isObatTerkendali: false,
      entitasId: pembelianId,
      ringkasan:
          'Konflik offline pada faktur $nomorFaktur: satu perangkat melunasi sementara perangkat lain membatalkan faktur (lokal: $localState, remote: $remoteAction).',
      detail: <String, Object?>{
        'pembelian_id': pembelianId,
        'nomor_faktur': nomorFaktur,
        'local_state': localState,
        'remote_action': remoteAction,
      },
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
    );
  }

  // =========================================================================
  // HANDLER SINKRONISASI FASE 4 (v7): PENGGUNA, SHIFT, RESEP, KEUANGAN
  // =========================================================================

  Future<void> _applyRemotePenggunaUpserted(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final userMap = _asMap(payload['pengguna']);
    if (userMap == null) return;
    final uid = userMap['id'] as String?;
    if (uid == null) return;

    final sanitized = Map<String, Object?>.from(userMap)
      ..remove('pin_failed_count')
      ..remove('pin_locked_until')
      ..['synced_at'] = nowIso;

    final existing = await txn.query(
      'pengguna',
      columns: <String>['updated_at'],
      where: 'id = ?',
      whereArgs: <Object?>[uid],
      limit: 1,
    );
    if (existing.isEmpty) {
      await txn.insert(
        'pengguna',
        sanitized,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return;
    }
    final localUpd = existing.first['updated_at'] as String;
    final remoteUpd = (sanitized['updated_at'] as String?) ?? nowIso;
    if (_compareUtcIso(remoteUpd, localUpd) >= 0) {
      final upd = Map<String, Object?>.from(sanitized)..remove('id');
      await txn.update(
        'pengguna',
        upd,
        where: 'id = ?',
        whereArgs: <Object?>[uid],
      );
    }
  }

  Future<void> _applyRemoteAuditApotekRecorded(
    Transaction txn, SyncPullEvent event,
  ) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final payload = event.payload;
    final auditMap = _asMap(payload['audit_apotek']);
    if (auditMap == null) return;
    final periksaPutusan = auditPutusanSengketa(auditMap) &&
        await AppDatabase.readSchemaVersion(txn) >= versiOtorisasiSengketa;
    final auditBaru = periksaPutusan && (await txn.query(
      'audit_apotek', columns: ['id'], where: 'id = ?', whereArgs: [auditMap['id']],
    )).isEmpty;
    await txn.insert(
      'audit_apotek',
      auditMap,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (periksaPutusan && event.eventId.startsWith('init-')) {
      await terimaPutusanSnapshot(txn, audit: auditMap, eventId: event.eventId,
        pengirim: event.sourceDeviceId, bukti: payload[kBuktiPutusanSnapshot],
      );
    } else if (auditBaru && auditMap['source_device_id'] == event.sourceDeviceId) {
      await terimaPutusanApj(txn, auditMap);
    }
    final returId = returIdDariAuditLuarShift(auditMap);
    if (returId != null && await AppDatabase.readSchemaVersion(txn) >= 27) {
      await pulihkanPenandaDariAuditLuarShift(txn, returId: returId);
    }
  }

  Future<void> _applyRemoteShiftEvent(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final shiftMap = _asMap(payload['shift']);
    if (shiftMap == null) return;
    final sid = shiftMap['id'] as String?;
    if (sid == null) return;

    final incomingStatus = (shiftMap['status'] as String?) ?? 'buka';
    final incomingDevice =
        (shiftMap['source_device_id'] as String?) ?? sourceDeviceId;
    final incomingUserId = shiftMap['pengguna_id'] as String?;

    final existing = await txn.query(
      'shift_kasir',
      where: 'id = ?',
      whereArgs: <Object?>[sid],
      limit: 1,
    );

    if (existing.isEmpty) {
      final resolved = await _resolveUniqueHeaderDocs(
        txn,
        table: 'shift_kasir',
        header: shiftMap,
        columns: const <String>['nomor_shift'],
        remoteCode: remoteCode,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );

      // Deteksi shift ganda terbuka lintas perangkat (per pengguna atau perangkat).
      if (incomingStatus == 'buka') {
        final otherOpen = await txn.query(
          'shift_kasir',
          where: "status = 'buka' AND id != ? AND (pengguna_id = ? OR source_device_id = ?)",
          whereArgs: <Object?>[sid, incomingUserId, incomingDevice],
          limit: 1,
        );
        if (otherOpen.isNotEmpty) {
          final otherNo = otherOpen.first['nomor_shift'] as String;
          await _insertConflictTicket(
            txn,
            tipe: TipeKonflikSync.konflikShiftGanda,
            tingkat: TingkatKonflikSync.sedang,
            isObatTerkendali: false,
            entitasId: sid,
            ringkasan:
                'Shift terbuka ganda terdeteksi lintas perangkat (${resolved['nomor_shift']} vs $otherNo). Harap APJ menutup salah satu shift.',
            detail: <String, Object?>{
              'remote_shift_id': sid,
              'remote_nomor_shift': resolved['nomor_shift'],
              'local_shift_id': otherOpen.first['id'],
              'local_nomor_shift': otherNo,
            },
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
          // Jika indeks unik parsial per device akan bentrok, jangan macetkan sync.
          if (otherOpen.first['source_device_id'] == incomingDevice) {
            return;
          }
        }
      }

      await txn.insert(
        'shift_kasir',
        <String, Object?>{
          ...resolved,
          'source_device_id': incomingDevice,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return;
    }

    final localStatus = existing.first['status'] as String;
    if (localStatus == 'ditutup') {
      // Shift yang sudah ditutup bersifat final dan tidak boleh ditimpa.
      return;
    }
    if (incomingStatus == 'ditutup') {
      final upd = Map<String, Object?>.from(shiftMap)
        ..remove('id')
        ..remove('nomor_shift')
        ..['synced_at'] = nowIso;
      await txn.update(
        'shift_kasir',
        upd,
        where: 'id = ?',
        whereArgs: <Object?>[sid],
      );
    }
  }

  Future<void> _applyRemoteResepSynced(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final resepMap = _asMap(payload['resep']);
    if (resepMap == null) return;
    final rid = resepMap['id'] as String?;
    if (rid == null) return;

    final existing = await txn.query(
      'resep',
      where: 'id = ?',
      whereArgs: <Object?>[rid],
      limit: 1,
    );

    final items = _asMapList(payload['items']);
    final statusMasuk = resepMap['status'];
    if (!StatusResep.values.any((s) => s.dbValue == statusMasuk)) return;
    final tunda = statusMasuk == 'ditangguhkan';
    final draf = statusMasuk == 'draft' || tunda;
    final lokalTunda = existing.isNotEmpty && existing.single['status'] == 'ditangguhkan';
    final skriningUlang = statusMasuk == 'terskrin' && existing.isNotEmpty &&
        existing.single['status'] == 'terskrin';
    final aktif = existing.isNotEmpty &&
        !const {'diserahkan', 'dibatalkan'}.contains(existing.single['status']);
    void tahan() {
      if (aktif && (tunda || lokalTunda || skriningUlang)) throw _KonflikResep(rid);
    }
    if (aktif && await konflikResepAktif(txn, rid) != null) throw _KonflikResep(rid);
    final ids = items.map((item) => item['id']).toSet();
    if (items.isEmpty || items.length != (payload['items'] as List).length ||
        ids.length != items.length || items.any((i) => i['resep_id'] != rid)) {
      tahan();
      return;
    }
    if (!draf && (payload.containsKey('versi_draf') || payload.containsKey('dasar_draf'))) {
      tahan();
      return;
    }
    if (draf) {
      if (payload['versi_draf'] != versiDraf(resepMap, items) ||
          DateTime.tryParse(resepMap['updated_at']?.toString() ?? '') == null) {
        tahan();
        return;
      }
      for (final (i, item) in items.indexed) {
        if (item['id'] is! String || item['resep_id'] != rid ||
            item['urutan_baris'] != i + 1 || item['qty_disiapkan_dasar'] != 0 ||
            item['qty_diserahkan_dasar'] != 0 ||
            (item['qty_input'] as int? ?? 0) <= 0 ||
            (item['qty_dasar'] as int? ?? 0) <= 0) {
          tahan();
          return;
        }
      }
    }

    if (existing.isEmpty) {
      final resolved = await _resolveUniqueHeaderDocs(
        txn,
        table: 'resep',
        header: resepMap,
        columns: const <String>['nomor_resep'],
        remoteCode: remoteCode,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      await txn.insert(
        'resep',
        <String, Object?>{
          ...resolved,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } else {
      final local = existing.single;
      final status = local['status'];
      if (local['source_device_id'] != resepMap['source_device_id']) {
        if (aktif) throw _KonflikResep(rid);
        return;
      }
      if (status == 'diserahkan' || status == 'dibatalkan') return;
      final waktu = DateTime.tryParse(resepMap['updated_at']?.toString() ?? '');
      final lama = DateTime.tryParse(local['updated_at'] as String);
      if (waktu == null || lama == null) {
        tahan();
        return;
      }
      if (waktu.isBefore(lama) && !tunda) return;
      final sebelumnya = await txn.query('resep_item',
          where: 'resep_id = ?', whereArgs: [rid], orderBy: 'urutan_baris, id');
      final sama = items.length == sebelumnya.length &&
          sebelumnya.every((item) => ids.contains(item['id']));
      if (draf) {
        final versi = versiDraf(local, sebelumnya);
        if (versi == payload['versi_draf']) return;
        if ((status != 'draft' && !(tunda && lokalTunda)) || !waktu.isAfter(lama) ||
            local['nomor_resep'] != resepMap['nomor_resep'] ||
            payload['dasar_draf'] != versi ||
            sebelumnya.any((row) => row['qty_disiapkan_dasar'] != 0 ||
                row['qty_diserahkan_dasar'] != 0)) {
          tahan();
          return;
        }
        if (sama) {
          if (versiDraf(resepMap, sebelumnya) != payload['versi_draf']) {
            tahan();
            return;
          }
        } else {
          if (sebelumnya.any((row) => ids.contains(row['id']))) {
            tahan();
            return;
          }
          final riwayat = await txn.rawQuery('''
            SELECT 1 FROM racikan r JOIN resep_item i ON i.id = r.resep_item_id
            WHERE i.resep_id = ? LIMIT 1
          ''', [rid]);
          if (riwayat.isNotEmpty) {
            tahan();
            return;
          }
          await txn.delete('resep_item', where: 'resep_id = ?', whereArgs: [rid]);
        }
      } else if (!sama) {
        tahan();
        return;
      } else if (skriningUlang || (lokalTunda && statusMasuk == 'terskrin')) {
        final dasar = versiDraf(local, sebelumnya);
        final masuk = versiDraf(resepMap, items);
        if (masuk == dasar) return;
        if (payload['dasar_skrining'] != dasar ||
            (lokalTunda && resepMap['catatan'] != local['catatan']) ||
            versiDraf(resepMap, sebelumnya) != masuk) {
          throw _KonflikResep(rid);
        }
      }
      final upd = Map<String, Object?>.from(resepMap)
        ..remove('id')
        ..remove('nomor_resep')
        ..['synced_at'] = nowIso;
      await txn.update('resep', upd, where: 'id = ?', whereArgs: [rid]);
    }

    for (final itemMap in items) {
      final canonicalObatId = await _resolveCanonicalId(
        txn,
        'obat',
        itemMap['obat_id'] as String,
      );
      final canonicalSatId = await _resolveCanonicalId(
        txn,
        'satuan_obat',
        itemMap['satuan_id'] as String,
      );
      await txn.insert(
        'resep_item',
        <String, Object?>{
          ...itemMap,
          'obat_id': canonicalObatId,
          'satuan_id': canonicalSatId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    if (draf) {
      final tersimpan = await txn.query('resep_item',
          where: 'resep_id = ?', whereArgs: [rid], orderBy: 'urutan_baris, id');
      if (versiDraf(resepMap, tersimpan) != payload['versi_draf']) {
        throw const DomainValidationException('Isi draf resep tidak lengkap.');
      }
    }

    for (final komMap in _asMapList(payload['komunikasi_list'])) {
      await txn.insert(
        'resep_komunikasi',
        komMap,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _applyRemoteResepKomunikasi(
    Transaction txn, {
    required Map<String, Object?> payload,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final komMap = _asMap(payload['komunikasi']);
    if (komMap == null) return;
    await txn.insert(
      'resep_komunikasi',
      komMap,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> _applyRemoteRacikanRecorded(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    for (final bMap in _asMapList(payload['batches'])) {
      await _upsertRemoteBatch(
        txn,
        batchMap: bMap,
        validPemusnahanMap: const <String, bool>{},
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
    for (final mMap in _asMapList(payload['mutasi_list'])) {
      await _insertRemoteMutasi(
        txn,
        mMap,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    final racMap = _asMap(payload['racikan']);
    if (racMap != null) {
      await txn.insert(
        'racikan',
        <String, Object?>{
          ...racMap,
          'synced_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    for (final bahanMap in _asMapList(payload['bahan_list'])) {
      final canonicalObatId = await _resolveCanonicalId(
        txn,
        'obat',
        bahanMap['obat_id'] as String,
      );
      final canonicalBatchId = await _resolveCanonicalId(
        txn,
        'batch_obat',
        bahanMap['batch_id'] as String,
      );
      await txn.insert(
        'racikan_bahan',
        <String, Object?>{
          ...bahanMap,
          'obat_id': canonicalObatId,
          'batch_id': canonicalBatchId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _applyRemoteRacikanCancelled(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
    required Set<String> touchedBatchIds,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    for (final mMap in _asMapList(payload['mutasi_list'])) {
      await _insertRemoteMutasi(
        txn,
        mMap,
        nowIso: nowIso,
        touchedBatchIds: touchedBatchIds,
      );
    }
    final racId = payload['racikan_id'] as String?;
    if (racId != null) {
      await txn.update(
        'racikan',
        <String, Object?>{
          'status_racikan': 'dibatalkan',
          'updated_at': (payload['updated_at'] as String?) ?? nowIso,
          'synced_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[racId],
      );
    }
    final itemId = payload['resep_item_id'] as String?;
    if (itemId != null) {
      await txn.update(
        'resep_item',
        const <String, Object?>{'qty_disiapkan_dasar': 0},
        where: 'id = ?',
        whereArgs: <Object?>[itemId],
      );
    }
  }

  Future<void> _applyRemoteSalinanResepCreated(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final salMap = _asMap(payload['salinan_resep']);
    if (salMap == null) return;
    final sid = salMap['id'] as String?;
    if (sid == null) return;
    final existing = await txn.query(
      'salinan_resep',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[sid],
      limit: 1,
    );
    if (existing.isNotEmpty) return;

    final resolved = await _resolveUniqueHeaderDocs(
      txn,
      table: 'salinan_resep',
      header: salMap,
      columns: const <String>['nomor_salinan'],
      remoteCode: remoteCode,
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
    );
    await txn.insert(
      'salinan_resep',
      <String, Object?>{
        ...resolved,
        'synced_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> _applyRemoteUtangPbfPayment(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final payMap = _asMap(payload['pembayaran']);
    if (payMap == null) return;
    await txn.insert(
      'pembelian_pembayaran',
      <String, Object?>{
        ...payMap,
        'synced_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final pbId = payMap['pembelian_id'] as String?;
    if (pbId == null) return;
    final pbRows = await txn.query(
      'pembelian',
      columns: <String>['total_faktur', 'status_faktur', 'status_pembayaran'],
      where: 'id = ?',
      whereArgs: <Object?>[pbId],
      limit: 1,
    );
    if (pbRows.isEmpty) return;
    if (pbRows.first['status_faktur'] != StatusFaktur.diposting.dbValue) return;
    if (pbRows.first['status_pembayaran'] ==
        StatusPembayaranPembelian.lunas.dbValue) {
      return;
    }
    final totalFaktur = (pbRows.first['total_faktur'] as int?) ?? 0;
    final sumRows = await txn.rawQuery('''
      SELECT COALESCE(SUM(nominal), 0) AS s
      FROM pembelian_pembayaran
      WHERE pembelian_id = ?
        AND jenis_entri IN ('pembayaran', 'potongan_retur')
    ''', <Object?>[pbId]);
    final paidAndRetur = (sumRows.first['s'] as int?) ?? 0;
    if (paidAndRetur >= totalFaktur) {
      await txn.update(
        'pembelian',
        <String, Object?>{
          'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
          'tanggal_lunas':
              (payMap['tanggal'] as String?) ?? nowIso.substring(0, 10),
          'catatan_pelunasan': 'Lunas (tersinkronisasi)',
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[pbId],
      );
    }
  }

  Future<void> _applyRemotePiutangCreated(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String remoteCode,
    required String sourceDeviceId,
    required String nowIso,
    ({Set<String> originIds, Set<String> paymentIds})? link,
    Map<String, Object?>? dependentVoid,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final ptgMap = _asMap(payload['piutang']);
    if (ptgMap == null) return;
    final pid = ptgMap['id'] as String?;
    final transaksiId = ptgMap['transaksi_id'] as String?;
    if (pid == null || transaksiId == null) return;
    final canonicalId = await _resolveCanonicalId(txn, 'piutang', pid);
    final existing = await txn.query(
      'piutang',
      columns: <String>['transaksi_id'],
      where: 'id = ?',
      whereArgs: <Object?>[canonicalId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      if (existing.single['transaksi_id'] != transaksiId) {
        throw _PiutangRecoveryConflict(
          'ID Piutang sudah terhubung ke nota yang berbeda. Periksa Rekonsiliasi.',
          transaksiId: transaksiId,
          incomingId: pid,
          localId: canonicalId,
        );
      }
      return;
    }

    final replacements = await txn.rawQuery('''
      SELECT p.*, t.nomor_nota,
             EXISTS(SELECT 1 FROM piutang_pembayaran b WHERE b.piutang_id = p.id)
               AS punya_pembayaran
      FROM piutang p JOIN transaksi t ON t.id = p.transaksi_id
      WHERE p.transaksi_id = ?
    ''', <Object?>[transaksiId]);
    if (replacements.isNotEmpty) {
      final local = replacements.single;
      final localId = local['id'] as String;
      const evidence = [
        'nama_debitur', 'no_hp_debitur', 'alamat_debitur', 'total_piutang',
        'jatuh_tempo', 'retur_offset_awal',
      ];
      final conflicting = evidence.any((key) =>
          local[key] != (key == 'retur_offset_awal' ? ptgMap[key] ?? 0 : ptgMap[key]));
      var paymentsMatch = local['punya_pembayaran'] == 0;
      if (!conflicting && dependentVoid != null &&
          link != null && link.originIds.contains(localId)) {
        await _checkPiutangVoidPayments(txn, dependentVoid, localId);
      }
      if (!paymentsMatch && link != null && link.originIds.contains(localId)) {
        final payments = await txn.query(
          'piutang_pembayaran', columns: ['id'], where: 'piutang_id = ?',
          whereArgs: [localId],
        );
        paymentsMatch = payments.every((row) => link.paymentIds.contains(row['id']));
      }
      if (conflicting || !paymentsMatch) {
        throw _PiutangRecoveryConflict(
          'Piutang pengganti untuk nota ${local['nomor_nota']} '
          '$_piutangReplacementConflict. Periksa Rekonsiliasi.',
          transaksiId: transaksiId,
          incomingId: pid,
          localId: localId,
        );
      }
      await _saveAlias(txn, 'piutang', pid, localId, nowIso);
      return;
    }

    final resolved = await _resolveUniqueHeaderDocs(
      txn,
      table: 'piutang',
      header: ptgMap,
      columns: const <String>['nomor_piutang'],
      remoteCode: remoteCode,
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
    );
    await txn.insert(
      'piutang',
      <String, Object?>{
        ...resolved,
        'synced_at': nowIso,
      },
    );
    await _refreshRemotePiutangBalance(
      txn,
      piutangId: pid,
      sourceDeviceId: sourceDeviceId,
      nowIso: nowIso,
      snapshotBalance: resolved['sisa_piutang'] as int?,
    );
  }

  Future<void> _applyRemotePiutangPayment(
    Transaction txn, {
    required SyncPullEvent event,
    required String nowIso,
  }) async {
    if (!await hasV7Fase4Schema(txn)) return;
    final payMap = _asMap(event.payload['pembayaran']);
    if (payMap == null) return;
    final incomingId = payMap['piutang_id'] as String?;
    if (incomingId == null) return;
    final ptgId = await _resolveCanonicalId(txn, 'piutang', incomingId);
    await txn.insert(
      'piutang_pembayaran',
      <String, Object?>{
        ...payMap,
        'piutang_id': ptgId,
        'synced_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final changes = await txn.rawQuery('SELECT changes() AS inserted');
    if (changes.single['inserted'] != 0) {
      final cancelled = await txn.rawQuery('''
        SELECT p.transaksi_id, p.total_piutang + p.retur_offset_awal AS tagihan_awal,
               SUM(b.nominal) AS paid
        FROM piutang p JOIN piutang_pembayaran b ON b.piutang_id = p.id
        WHERE p.id = ? AND p.status = 'dibatalkan'
        GROUP BY p.id
      ''', [ptgId]);
      if (cancelled.isNotEmpty) {
        final transaksiId = cancelled.single['transaksi_id'] as String;
        final paid = cancelled.single['paid'] as int;
        final refund = (await _recordedPiutangVoidRefund(txn, transaksiId))?.nominal;
        final initialBill = cancelled.single['tagihan_awal'] as int;
        if (refund == null
            ? paid <= initialBill && !event.eventId.startsWith('init-')
            : refund < min(paid, initialBill)) {
          await _recordEventConflict(
            txn,
            event,
            _piutangRefundConflict(
              transaksiId: transaksiId,
              incomingId: incomingId,
              localId: ptgId,
              paid: paid,
              initialBill: initialBill,
              refund: refund,
            ),
            nowIso: nowIso,
            applied: true,
          );
        }
      }
    }
    await _refreshRemotePiutangBalance(
      txn,
      piutangId: ptgId,
      sourceDeviceId: event.sourceDeviceId,
      nowIso: nowIso,
    );
  }

  // Bukti dan jurnal bisa datang terbalik atau di halaman pull yang berbeda.
  Future<void> _selaraskanPembalikan(Transaction txn, String nowIso) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final nota = await txn.rawQuery('''
      SELECT p.id, p.nomor_piutang, p.transaksi_id, t.status_transaksi,
             p.total_piutang + p.retur_offset_awal AS tagihan,
             SUM(b.nominal) AS dibayar,
             COALESCE((SELECT SUM(r.nilai_potong_piutang) FROM retur_penjualan r
                       WHERE r.transaksi_id = p.transaksi_id), 0) AS potongan
      FROM piutang p JOIN transaksi t ON t.id = p.transaksi_id
      JOIN piutang_pembayaran b ON b.piutang_id = p.id
      WHERE t.metode_bayar = 'tempo'
      GROUP BY p.id HAVING dibayar > tagihan
    ''');
    for (final row in nota) {
      final bukti = await txn.rawQuery('''
        SELECT b.id, b.tanggal, b.metode, b.nominal, j.id AS jurnal
        FROM piutang_pembayaran b LEFT JOIN jurnal j
          ON j.kunci_idempoten = 'pelunasan_piutang:' || b.id || ':piutang'
          AND j.tipe_sumber = 'pelunasan_piutang' AND j.sumber_id = b.id
          AND j.total_kredit = b.nominal
        WHERE b.piutang_id = ? ORDER BY b.nominal DESC, b.id ASC
      ''', [row['id']]);
      if (bukti.any((b) => b['jurnal'] == null)) continue;
      final trxId = row['transaksi_id'] as String;
      final tagihan = row['tagihan'] as int;
      final dibayar = row['dibayar'] as int;
      var batas = tagihan;
      if (row['status_transaksi'] == StatusTransaksi.dibatalkan.dbValue) {
        final refund = await _recordedPiutangVoidRefund(txn, trxId);
        if (refund == null) continue;
        batas = max(tagihan, refund.nominal);
      } else {
        final retur = await bacaBuktiPengembalianRetur(txn, trxId);
        if (retur.saldoPerRetur.values.any((saldo) => saldo < 0)) continue;
        // Refund awal sudah terpisah dari potongan piutang saat retur.
        batas += max(0, retur.nominal - (row['potongan'] as int));
      }
      // Alokasikan kelebihan dari cicilan terkecil agar dua perangkat
      // membukukan porsi yang sama meski cicilan kecil tiba belakangan.
      var sisa = max(0, dibayar - batas);
      for (final bayar in bukti.reversed) {
        final bagian = min(sisa, bayar['nominal'] as int);
        sisa -= bagian;
        await _postingPembalikanKelebihanBayar(
          txn, bayar, bagian, row['nomor_piutang'] as String, nowIso,
        );
      }
    }
  }

  Future<void> _postingPembalikanKelebihanBayar(
    Transaction txn, Map<String, Object?> bayar, int target,
    String nomor, String nowIso,
  ) async {
    final paymentId = bayar['id'] as String;
    final lama = await txn.rawQuery('''
      SELECT j.id, SUM(b.debit - b.kredit) AS nominal
      FROM jurnal j JOIN jurnal_baris b ON b.jurnal_id = j.id
      JOIN akun a ON a.id = b.akun_id
      WHERE j.tipe_sumber = 'pembalikan_bayar' AND j.sumber_id = ? AND a.kode = ?
      GROUP BY j.id ORDER BY j.id
    ''', [paymentId, AkunKode.piutang]);
    final tercatat = lama.fold<int>(0, (n, j) => n + (j['nominal'] as int));
    final delta = target - tercatat;
    if (delta == 0) return;
    final repo = _jurnalRepository;
    if (repo == null) {
      throw const DomainValidationException('Mesin jurnal belum terhubung.');
    }
    final kunci = lama.isEmpty
        ? 'pembalikan_bayar:$paymentId:piutang'
        : 'pembalikan_bayar:$paymentId:selisih:${_uuid.v5(
            Namespace.url.value, jsonEncode([target, ...lama.map((j) => j['id'])]),
          )}';
    final tanggal = bayar['tanggal'] as String;
    final kas = bayar['metode'] == MetodeBayar.tunai.dbValue ? AkunKode.kas : AkunKode.bank;
    await repo.postInTxn(
      txn,
      tipeSumber: 'pembalikan_bayar',
      sumberId: paymentId,
      peran: 'piutang',
      tanggal: tanggal,
      tanggalKas: tanggal,
      baris: [
        JurnalBarisInput(kodeAkun: AkunKode.piutang,
            debit: max(0, delta), kredit: max(0, -delta)),
        JurnalBarisInput(kodeAkun: kas,
            debit: max(0, -delta), kredit: max(0, delta)),
      ],
      keterangan: 'Penyesuaian kelebihan bayar $nomor, selisih $delta',
      now: DateTime.parse(nowIso),
      kunciIdempoten: kunci,
      idJurnal: _uuid.v5(Namespace.url.value, lama.isEmpty ? 'pembalikan-$paymentId' : kunci),
    );
  }

  Future<String?> _resolvePiutangForReceipt(
    Transaction txn,
    String incomingId,
    String transaksiId,
  ) async {
    final canonicalId = await _resolveCanonicalId(txn, 'piutang', incomingId);
    final rows = await txn.query(
      'piutang',
      columns: ['id', 'transaksi_id'],
      where: 'id = ? OR transaksi_id = ?',
      whereArgs: [canonicalId, transaksiId],
    );
    if (rows.isEmpty) return null;
    if (rows.length == 1 &&
        rows.single['id'] == canonicalId &&
        rows.single['transaksi_id'] == transaksiId) {
      return canonicalId;
    }
    throw _PiutangRecoveryConflict(
      '$_piutangWithoutMatch Periksa Rekonsiliasi.',
      transaksiId: transaksiId,
      incomingId: incomingId,
      localId: rows.firstWhere(
        (row) => row['transaksi_id'] == transaksiId,
        orElse: () => rows.first,
      )['id'] as String,
    );
  }

  Future<int?> _refreshRemotePiutangBalance(
    Transaction txn, {
    required String piutangId,
    required String sourceDeviceId,
    required String nowIso,
    int? snapshotBalance,
    bool updateNota = true,
  }) async {
    final rows = await txn.rawQuery('''
      SELECT p.status, p.transaksi_id, t.nomor_nota,
             t.status_transaksi, t.metode_bayar, t.dibatalkan_pada,
             p.total_piutang + p.retur_offset_awal AS tagihan_awal,
             COALESCE((SELECT SUM(b.nominal) FROM piutang_pembayaran b
                       WHERE b.piutang_id = p.id), 0) AS pembayaran,
             COALESCE((SELECT SUM(r.nilai_potong_piutang) FROM retur_penjualan r
                       WHERE r.transaksi_id = p.transaksi_id), 0) AS potongan_retur
      FROM piutang p JOIN transaksi t ON t.id = p.transaksi_id
      WHERE p.id = ?
    ''', <Object?>[piutangId]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row['status'] == StatusPiutang.dibatalkan.dbValue) return null;

    final statusTrx = StatusTransaksi.fromDb(row['status_transaksi'] as String);
    final voided = statusTrx == StatusTransaksi.dibatalkan;
    final potonganRetur = row['potongan_retur'] as int;
    final tagihanAwal = row['tagihan_awal'] as int;
    final dibayar = row['pembayaran'] as int;
    final sisaMentah = tagihanAwal - dibayar - potonganRetur;
    final kelebihanCicilan = dibayar > tagihanAwal ? dibayar - tagihanAwal : 0;
    final selisihRetur = -sisaMentah - kelebihanCicilan;
    if (!voided && selisihRetur > 0) {
      await _recordReturPiutangConflict(
        txn,
        trxId: row['transaksi_id'] as String,
        nomorNota: row['nomor_nota'] as String,
        piutangId: piutangId,
        selisih: selisihRetur,
        selisihGabungan: -sisaMentah,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    }
    var sisa = sisaMentah > 0 ? sisaMentah : 0;
    // Snapshot pengirim bisa sudah memperhitungkan pembayaran yang belum ditarik.
    if (snapshotBalance != null && snapshotBalance < sisa) {
      sisa = snapshotBalance;
    }
    final statusPiutang = voided
        ? StatusPiutang.dibatalkan
        : sisa == 0 ? StatusPiutang.lunas : StatusPiutang.aktif;
    await txn.update(
      'piutang',
      <String, Object?>{
        'sisa_piutang': voided ? 0 : sisa,
        'status': statusPiutang.dbValue,
        if (voided) 'voided_at': row['dibatalkan_pada'],
        'updated_at': nowIso,
        'synced_at': nowIso,
      },
      where: 'id = ?',
      whereArgs: <Object?>[piutangId],
    );
    // Nota final dikunci oleh trigger SQLite.
    if (updateNota &&
        (statusTrx == StatusTransaksi.selesai ||
            statusTrx == StatusTransaksi.returSebagian)) {
      await txn.update(
        'transaksi',
        <String, Object?>{
          'sisa_piutang': sisa,
          'status_bayar': StatusBayar.hitung(
            statusTransaksi: statusTrx,
            metodeBayar: MetodeBayar.fromDb(row['metode_bayar'] as String),
            sisaPiutang: sisa,
          ).dbValue,
        },
        where: 'id = ?',
        whereArgs: <Object?>[row['transaksi_id']],
      );
    }
    return voided ? 0 : sisa;
  }

  Future<void> _detectTempoOverpayments() async {
    if (!await hasV7Fase4Schema(_db)) return;
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final adaJurnal = await hasV9AkuntansiSchema(txn);
      final adaKoreksiRetur = adaJurnal ? '''
        OR (t.status_transaksi IN ('retur_sebagian', 'retur_penuh') AND EXISTS (
          SELECT 1 FROM retur_penjualan r
          JOIN jurnal j ON j.kunci_idempoten = 'retur_penjualan:' || r.id || ':nilai'
          JOIN jurnal k ON k.jurnal_asal_id = j.id AND k.tipe_sumber = 'koreksi'
          WHERE r.transaksi_id = t.id
        ))
      ''' : '';
      final candidates = await txn.rawQuery('''
        SELECT p.id, t.id AS transaksi_id, t.nomor_nota, t.status_transaksi,
               p.total_piutang + p.retur_offset_awal AS tagihan_awal,
               COALESCE(SUM(b.nominal), 0) AS dibayar,
               COALESCE((SELECT SUM(r.nilai_potong_piutang) FROM retur_penjualan r
                         WHERE r.transaksi_id = t.id), 0) AS potongan_retur
        FROM piutang p JOIN transaksi t ON t.id = p.transaksi_id
        LEFT JOIN piutang_pembayaran b ON b.piutang_id = p.id
        WHERE t.metode_bayar = 'tempo'
        GROUP BY p.id
        HAVING dibayar > tagihan_awal
          OR (dibayar + potongan_retur > tagihan_awal
              AND t.status_transaksi IN ('retur_sebagian', 'retur_penuh'))
          $adaKoreksiRetur
      ''');
      final semua = await _pengembalianTempo(txn);
      final referensi = <Object?>{};
      final ganda = <Object?>{
        for (final r in semua) if (!referensi.add(r['referensi'])) r['referensi'],
      };
      for (final row in candidates) {
        final trxId = row['transaksi_id'] as String;
        final tagihanAwal = row['tagihan_awal'] as int;
        final dibayar = row['dibayar'] as int;
        final entitasId = '${SyncKonflik.kelebihanCicilanTempoPrefix}$trxId';
        final nomorNota = row['nomor_nota'] as String;
        final kelebihan = dibayar - tagihanAwal;
        if (kelebihan <= 0) {
          final selisihRetur = kelebihan + (row['potongan_retur'] as int);
          await _recordReturPiutangConflict(
            txn,
            trxId: trxId,
            nomorNota: nomorNota,
            piutangId: row['id'] as String,
            selisih: selisihRetur,
            selisihGabungan: selisihRetur,
            sourceDeviceId: (await getSyncStateInExecutor(txn))?.deviceId ?? 'lokal',
            nowIso: nowIso,
          );
          continue;
        }
        int? selisih = kelebihan;
        ({String jurnalId, int nominal})? refundVoid;
        BuktiPengembalianRetur? refundKoreksiRetur;
        var pembalikanTanpaBukti = 0;
        String? buktiReturLama;
        if (row['status_transaksi'] == StatusTransaksi.dibatalkan.dbValue) {
          refundVoid = await _recordedPiutangVoidRefund(txn, trxId);
          if (refundVoid == null) {
            selisih = null;
          } else if (refundVoid.nominal >= dibayar) {
            await _archiveTempoConflictHistory(txn, entitasId);
            continue;
          } else {
            selisih = min(kelebihan, dibayar - refundVoid.nominal);
          }
        } else {
          final potongan = row['potongan_retur'] as int;
          if (potongan > 0) {
            final gabungan = kelebihan + potongan;
            final bukti = await bacaBuktiPengembalianRetur(txn, trxId);
            if (bukti.jurnal.isNotEmpty) {
              await _archiveTempoConflictHistory(txn, 'retur-piutang:$trxId');
              pembalikanTanpaBukti = bukti.saldoPerRetur.values.fold<int>(
                0, (total, saldo) => saldo < 0 ? total - saldo : total,
              );
              if (pembalikanTanpaBukti == 0 && bukti.nominal == gabungan) {
                await _archiveTempoConflictHistory(txn, entitasId);
                continue;
              }
              selisih = gabungan - bukti.nominal;
              refundKoreksiRetur = bukti;
            } else {
              final refund = bukti.refundAwal;
              final legacy = await _legacyCombinedRefundTickets(
                txn, trxId, gabungan, refund,
              );
              if (legacy.isNotEmpty) {
                final bukti = await _legacyReturResolutionEvidence(txn, legacy.first);
                final open = legacy.where((ticket) =>
                    ticket['status'] == StatusKonflikSync.terbuka.dbValue &&
                    _decodeDetailJsonMap(ticket['detail_json'] as String?)
                        ['riwayat_saja'] != 1);
                final reviewed = legacy.any((ticket) =>
                    ticket['status'] == StatusKonflikSync.selesai.dbValue &&
                    bukti != null &&
                    _decodeDetailJsonMap(ticket['detail_json'] as String?)
                        ['bukti_gabungan'] == bukti);
                final openTicket = open.firstOrNull;
                final keep = !reviewed && openTicket != null
                    ? openTicket['id'] as String
                    : null;
                await _archiveTempoConflictHistory(txn, 'retur-piutang:$trxId',
                    currentId: keep);
                if (keep != null || reviewed) {
                  await _archiveTempoConflictHistory(txn, entitasId);
                  continue;
                }
                selisih = gabungan;
                buktiReturLama = bukti;
              }
            }
          }
        }
        final payments = await txn.query(
          'piutang_pembayaran',
          columns: ['id', 'nominal', 'tanggal', 'metode', 'nomor_referensi'],
          where: 'piutang_id = ?',
          whereArgs: [row['id']],
          orderBy: 'id',
        );
        final biasa = row['status_transaksi'] == StatusTransaksi.selesai.dbValue;
        final keluar = semua.where((r) => r['entitas'] == entitasId).toList()
          ..sort((a, b) => (a['referensi'] as String).compareTo(b['referensi'] as String));
        final tiketTerpakai = <Object?>{};
        var terverifikasi = 0;
        var tahan = false;
        final alokasi = <Object?, int>{};
        for (final r in keluar) {
          final asal = r['pembayaran_id'];
          final bayar = payments.where((p) => p['id'] == asal).firstOrNull;
          final n = r['nominal'];
          if (!tiketTerpakai.add(r['tiket']) || !biasa || r['transaksi_id'] != trxId || bayar == null ||
              n is! int || n <= 0 || ganda.contains(r['referensi']) ||
              (alokasi[asal] ?? 0) + n > (bayar['nominal'] as int) ||
              terverifikasi + n > kelebihan) {
            tahan = true;
            break;
          }
          alokasi[asal] = (alokasi[asal] ?? 0) + n;
          terverifikasi += n;
        }
        if (tahan) terverifikasi = 0;
        if (biasa) {
          selisih = kelebihan - terverifikasi;
          if (selisih == 0) {
            await _archiveTempoConflictHistory(txn, entitasId);
            continue;
          }
        }
        final jenisSelisih = pembalikanTanpaBukti > 0
            ? 'bukti_tidak_konsisten'
            : selisih != null && selisih < 0 ? 'kelebihan_refund' : null;
        if (refundKoreksiRetur != null && jenisSelisih == null &&
            await _hasResolvedV093ReturConflict(
              txn,
              trxId: trxId,
              entitasId: entitasId,
              selisih: selisih!,
              payments: payments,
            )) {
          await _archiveTempoConflictHistory(txn, entitasId);
          continue;
        }
        final buktiPemeriksaan = jenisSelisih == null
            ? null
            : _returResolutionFingerprint(
                trxId, payments, await _returResolutionRows(txn, trxId),
                jurnalKoreksi: refundKoreksiRetur!.jurnal,
              );
        final evidence = jsonEncode([
          entitasId,
          selisih,
          for (final payment in payments) [payment['id'], payment['nominal']],
          if (tahan) 'tahan',
          for (final r in keluar) r['referensi'],
          ?buktiReturLama,
          if (jenisSelisih != null)
            [jenisSelisih, pembalikanTanpaBukti, buktiPemeriksaan],
          if (refundKoreksiRetur != null)
            for (final jurnal in refundKoreksiRetur.jurnal)
              [jurnal['id'], jurnal['nominal']],
        ]);
        final id = sha256.convert(utf8.encode(evidence)).toString();
        final ringkasan = StringBuffer();
        if (pembalikanTanpaBukti > 0) {
          ringkasan.write(
            'Periksa bukti pengembalian nota $nomorNota. Nilai pembalikan '
            'melebihi pengembalian tercatat sebesar '
            '${formatRupiah(pembalikanTanpaBukti)}. ',
          );
        } else if (selisih == null) {
          ringkasan.write(
            'Pengembalian pembatalan nota $nomorNota belum dapat diverifikasi. ',
          );
        } else if (selisih < 0) {
          ringkasan.write(
            'Pengembalian pada nota $nomorNota melebihi sisa sebesar '
            '${formatRupiah(-selisih)}. ',
          );
        } else if (buktiReturLama != null || refundKoreksiRetur != null) {
          ringkasan.write(
            'Perlu verifikasi selisih cicilan dan retur '
            '${formatRupiah(selisih)} pada nota $nomorNota. ',
          );
        } else {
          ringkasan.write(
            'Kelebihan cicilan Tempo ${formatRupiah(selisih)} '
            'pada nota $nomorNota. ',
          );
        }
        if (biasa) {
          ringkasan.write('Total kelebihan ${formatRupiah(kelebihan)} · '
              'Terverifikasi ${formatRupiah(terverifikasi)} · '
              'Sisa ${formatRupiah(kelebihan - terverifikasi)}. ');
        }
        ringkasan.write('Total cicilan ${formatRupiah(dibayar)}. ');
        if (refundVoid != null) {
          ringkasan.write(
            'Pengembalian pembatalan tercatat ${formatRupiah(refundVoid.nominal)}. ',
          );
        }
        if (refundKoreksiRetur != null) {
          final bukti = refundKoreksiRetur.jurnal
              .map((jurnal) => '${jurnal['no_bukti'] ?? jurnal['id']} '
              '(${formatRupiah(jurnal['nominal'] as int)})')
              .join(', ');
          if (pembalikanTanpaBukti == 0) {
            ringkasan.write(
              'Koreksi pengembalian tercatat '
              '${formatRupiah(refundKoreksiRetur.nominal)}. ',
            );
          }
          ringkasan.write('Bukti jurnal: $bukti. ');
        }
        ringkasan.write(
          jenisSelisih == null
              ? 'Cocokkan bukti di Keuangan → Piutang Pelanggan.'
              : 'Cocokkan bukti pembayaran, retur, dan jurnal dengan APJ.',
        );
        for (final payment in payments) {
          final nominal = formatRupiah(payment['nominal'] as int);
          final metode = MetodeBayar.fromDb(payment['metode'] as String).label;
          final kode = PiutangPembayaran.kodeBuktiDariId(payment['id'] as String);
          final ref = payment['nomor_referensi'];
          ringkasan.write(
            '\n${payment['tanggal']} · $metode · $nominal · Bukti $kode'
            '${ref == null ? '' : ' · Ref. $ref'}',
          );
        }
        final temuan = SyncKonflik(
          id: id,
          tipeKonflik: TipeKonflikSync.jurnalBeracun,
          tingkat: TingkatKonflikSync.sedang,
          status: StatusKonflikSync.terbuka,
          entitasId: entitasId,
          ringkasan: tahan ? SyncKonflik.peringatanBukti : ringkasan.toString(),
          detailJson: jsonEncode({
            'transaksi_id': trxId,
            'nomor_nota': nomorNota,
            if (tahan) 'tahan_bukti': true,
            if (biasa) ...{
              'total_kelebihan': kelebihan,
              'terverifikasi': terverifikasi,
            },
            'tagihan_awal': tagihanAwal,
            'total_dibayar': dibayar,
            if (jenisSelisih == null) 'selisih_refund': selisih,
            'jenis_selisih': ?jenisSelisih,
            if (jenisSelisih == 'kelebihan_refund') 'kelebihan_refund': -selisih!,
            if (pembalikanTanpaBukti > 0)
              'pembalikan_tanpa_bukti': pembalikanTanpaBukti,
            'pembayaran': payments,
            'bukti_retur_lama': ?buktiReturLama,
            if (refundKoreksiRetur != null) ...{
              if (pembalikanTanpaBukti == 0)
                'refund_koreksi_retur': refundKoreksiRetur.nominal,
              'jurnal_koreksi_retur': refundKoreksiRetur.jurnal,
            },
            if (selisih == null) 'menunggu_bukti_refund': true,
            if (refundVoid != null) ...{
              'refund_tercatat': refundVoid.nominal,
              'jurnal_refund_id': refundVoid.jurnalId,
            },
          }),
          createdAt: nowIso,
        );
        // ID sama juga saat penanda selesai sudah tiba sebelum pembayaran.
        await txn.insert(
          'sync_konflik',
          temuan.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        await txn.update(
          'sync_konflik',
          {'ringkasan': temuan.ringkasan, 'detail_json': temuan.detailJson},
          where: "id = ? AND status = 'terbuka' AND (ringkasan != ? OR detail_json IS NOT ?)",
          whereArgs: [id, temuan.ringkasan, temuan.detailJson],
        );
        await _archiveTempoConflictHistory(txn, entitasId, currentId: id);
      }
    });
  }

  Future<void> _archiveTempoConflictHistory(
    Transaction txn,
    String entitasId, {
    String? currentId,
    bool onlyLegacyReturn = false,
    String? onlyJenisSelisih,
  }) async {
    // Simpan laporan lama tanpa menandainya selesai oleh petugas.
    final rows = await txn.query(
      'sync_konflik',
      columns: ['id', 'detail_json'],
      where: "status = 'terbuka' AND entitas_id = ? AND id IS NOT ?",
      whereArgs: [entitasId, currentId],
    );
    for (final row in rows) {
      final detail = _decodeDetailJsonMap(row['detail_json'] as String?);
      if (detail['riwayat_saja'] == 1 ||
          (onlyLegacyReturn && detail['cakupan'] != null) ||
          (onlyJenisSelisih != null && detail['jenis_selisih'] != onlyJenisSelisih)) {
        continue;
      }
      await txn.update(
        'sync_konflik', {'detail_json': jsonEncode({...detail, 'riwayat_saja': 1})},
        where: 'id = ?', whereArgs: [row['id']],
      );
    }
  }

  Future<void> _recordReturPiutangConflict(
    Transaction txn, {
    required String trxId,
    required String nomorNota,
    required String piutangId,
    required int selisih,
    required int selisihGabungan,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final entitasId = 'retur-piutang:$trxId';
    final koreksi = await bacaBuktiPengembalianRetur(txn, trxId);
    final refundAwal = koreksi.refundAwal;
    final gabungan = selisihGabungan > selisih;
    if (gabungan) {
      if (koreksi.nominal > 0) return;
      final legacy = await _legacyCombinedRefundTickets(
        txn, trxId, selisihGabungan, refundAwal,
      );
      if (legacy.isNotEmpty) return;
      await _archiveTempoConflictHistory(
        txn, entitasId, onlyLegacyReturn: true,
      );
    }
    final pembalikanTanpaBukti = gabungan ? 0 : koreksi.saldoPerRetur.values.fold<int>(
      0, (total, saldo) => saldo < 0 ? total - saldo : total,
    );
    final buktiTidakKonsisten = pembalikanTanpaBukti > 0;
    final refundTercatat = gabungan ? refundAwal : refundAwal + koreksi.nominal;
    // Potongan retur sudah mengecualikan pengembalian saat retur dicatat.
    final sisaRefund = selisih - (refundTercatat - refundAwal);
    if (!buktiTidakKonsisten && (selisih < 0 || sisaRefund == 0)) {
      await _archiveTempoConflictHistory(
        txn, entitasId,
        onlyJenisSelisih: selisih < 0 ? 'bukti_tidak_konsisten' : null,
      );
      return;
    }
    final payments = await txn.query(
      'piutang_pembayaran',
      columns: ['id', 'nominal'],
      where: 'piutang_id = ?',
      whereArgs: [piutangId],
      orderBy: 'id',
    );
    final returns = await _returResolutionRows(txn, trxId);
    final jurnalKoreksi = gabungan
        ? const <Map<String, Object?>>[]
        : koreksi.jurnal;
    final bukti = _returResolutionFingerprint(
      trxId, payments, returns, jurnalKoreksi: jurnalKoreksi,
    );
    final kelebihanRefund = !buktiTidakKonsisten && sisaRefund < 0;
    final jenisSelisih = buktiTidakKonsisten
        ? 'bukti_tidak_konsisten'
        : kelebihanRefund ? 'kelebihan_refund' : null;
    final ringkasan = StringBuffer();
    if (buktiTidakKonsisten) {
      ringkasan.write(
        'Periksa bukti pengembalian nota $nomorNota. Nilai pembalikan '
        'melebihi pengembalian tercatat sebesar '
        '${formatRupiah(pembalikanTanpaBukti)}. ',
      );
    } else if (kelebihanRefund) {
      ringkasan.write(
        'Pengembalian pada nota $nomorNota melebihi sisa sebesar '
        '${formatRupiah(-sisaRefund)}. Pengembalian dana tercatat '
        '${formatRupiah(refundTercatat)}. ',
      );
    } else {
      ringkasan.write(
        'Kelebihan pembayaran ${formatRupiah(sisaRefund)} setelah '
        'retur pada nota $nomorNota. Pengembalian dana tercatat '
        '${formatRupiah(refundTercatat)}. ',
      );
    }
    if (jurnalKoreksi.isNotEmpty) {
      final kodeBukti = jurnalKoreksi
          .map((jurnal) => '${jurnal['no_bukti'] ?? jurnal['id']} '
              '(${formatRupiah(jurnal['nominal'] as int)})')
          .join(', ');
      if (!buktiTidakKonsisten) {
        ringkasan.write(
          'Koreksi pengembalian tercatat ${formatRupiah(koreksi.nominal)}. ',
        );
      }
      ringkasan.write('Bukti jurnal: $kodeBukti. ');
    }
    ringkasan.write(
      jenisSelisih == null
          ? 'Cocokkan bukti pembayaran dan retur.'
          : 'Cocokkan bukti pembayaran, retur, dan jurnal dengan APJ.',
    );
    final detail = <String, Object?>{
      'transaksi_id': trxId,
      'nomor_nota': nomorNota,
      'piutang_lokal_id': piutangId,
      'jenis_selisih': ?jenisSelisih,
      if (kelebihanRefund) 'kelebihan_refund': -sisaRefund,
      if (buktiTidakKonsisten) 'pembalikan_tanpa_bukti': pembalikanTanpaBukti,
      if (jenisSelisih == null) 'selisih_refund': sisaRefund,
      if (!buktiTidakKonsisten) 'refund_tercatat': refundTercatat,
      'cakupan': 'retur',
      'bukti_retur': bukti,
      if (jurnalKoreksi.isNotEmpty) ...{
        if (!buktiTidakKonsisten) 'refund_koreksi_retur': koreksi.nominal,
        'jurnal_koreksi_retur': jurnalKoreksi,
      },
    };
    final ringkasanTiket = ringkasan.toString();
    const tipe = TipeKonflikSync.jurnalBeracun;
    final rows = await _returPiutangTickets(txn, trxId);
    bool cocokNominal(Map<String, Object?> stored) =>
        stored['jenis_selisih'] == jenisSelisih &&
        stored['selisih_refund'] == detail['selisih_refund'] &&
        stored['kelebihan_refund'] == detail['kelebihan_refund'] &&
        stored['pembalikan_tanpa_bukti'] == detail['pembalikan_tanpa_bukti'] &&
        stored['refund_tercatat'] == detail['refund_tercatat'];

    final selesai = rows.where((row) {
      final stored = _decodeDetailJsonMap(row['detail_json'] as String?);
      return row['status'] == StatusKonflikSync.selesai.dbValue &&
          stored['cakupan'] == 'retur' &&
          stored['transaksi_id'] == trxId &&
          cocokNominal(stored) &&
          stored['bukti_retur'] == bukti;
    }).firstOrNull;
    final existing = rows.where((row) {
      final ticket = SyncKonflik.fromDbMap(row);
      final stored = _decodeDetailJsonMap(ticket.detailJson);
      final scope = stored['cakupan'];
      return ticket.isTerbuka &&
          stored['transaksi_id'] == trxId &&
          (scope == 'retur' || (scope == null && !gabungan)) &&
          (ticket.menungguBuktiRetur ||
              (cocokNominal(stored) &&
                  (stored['bukti_retur'] == bukti ||
                      (jenisSelisih == null && stored['bukti_retur'] == null))));
    }).firstOrNull;
    await _archiveTempoConflictHistory(
      txn, entitasId, currentId: existing?['id'] as String?,
    );
    if (selesai != null) {
      if (existing != null) {
        await txn.update(
          'sync_konflik',
          {
            'ringkasan': ringkasanTiket,
            'detail_json': jsonEncode({
              ...detail,
              'tiket_penyelesaian_id': selesai['id'],
            }),
            for (final field in [
              'status', 'kategori_temuan', 'alasan_rekonsiliasi',
              'hasil_investigasi', 'nama_apoteker', 'nomor_sipa',
              'diselesaikan_pada', 'diselesaikan_oleh',
            ])
              field: selesai[field],
          },
          where: 'id = ?',
          whereArgs: [existing['id']],
        );
      }
      return;
    }
    if (existing == null) {
      await _insertConflictTicket(
        txn,
        tipe: tipe,
        tingkat: TingkatKonflikSync.sedang,
        isObatTerkendali: false,
        entitasId: entitasId,
        ringkasan: ringkasanTiket,
        detail: detail,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
    } else {
      final detailJson = jsonEncode(detail);
      await txn.update(
        'sync_konflik',
        {'ringkasan': ringkasanTiket, 'detail_json': detailJson},
        where: 'id = ? AND (ringkasan != ? OR detail_json IS NOT ?)',
        whereArgs: [existing['id'], ringkasanTiket, detailJson],
      );
    }
  }

  Future<List<Map<String, Object?>>> _returPiutangTickets(
    DatabaseExecutor db,
    String trxId,
  ) => db.query(
    'sync_konflik',
    where: "tipe_konflik = 'jurnal_beracun' AND entitas_id = ?",
    whereArgs: ['retur-piutang:$trxId'],
    orderBy: "CASE WHEN status = 'selesai' THEN 0 ELSE 1 END, created_at, id",
  );

  Future<({int nominal, List<Map<String, Object?>> jurnal})>
      _recordedRefundAdjustment(
    DatabaseExecutor db,
    List<String> journalIds,
  ) async {
    if (journalIds.isEmpty) {
      return (nominal: 0, jurnal: const <Map<String, Object?>>[]);
    }
    final placeholders = List.filled(journalIds.length, '?').join(', ');
    final rows = await db.rawQuery('''
      SELECT koreksi.id, koreksi.no_bukti, SUM(b.kredit - b.debit) AS nominal
      FROM jurnal koreksi
      JOIN jurnal_baris b ON b.jurnal_id = koreksi.id
      JOIN akun a ON a.id = b.akun_id
      WHERE koreksi.tipe_sumber = 'koreksi'
        AND koreksi.jurnal_asal_id IN ($placeholders) AND a.kode IN (?, ?, ?)
      GROUP BY koreksi.id
      HAVING SUM(b.kredit - b.debit) != 0
      ORDER BY koreksi.id
    ''', [...journalIds, AkunKode.kas, AkunKode.bank, AkunKode.saldoPelanggan]);
    final nominal = rows.fold<int>(0, (total, row) => total + (row['nominal'] as int));
    return (nominal: nominal, jurnal: rows);
  }

  Future<List<Map<String, Object?>>> _legacyCombinedRefundTickets(
    DatabaseExecutor db,
    String trxId,
    int selisih,
    int refund,
  ) async {
    final rows = await db.query(
      'sync_konflik',
      columns: ['id', 'status', 'entitas_id', 'tipe_konflik', 'detail_json'],
      where: "tipe_konflik = 'jurnal_beracun' AND entitas_id = ?",
      whereArgs: ['retur-piutang:$trxId'],
    );
    final matches = <Map<String, Object?>>[];
    for (final row in rows) {
      final detail = _decodeDetailJsonMap(row['detail_json'] as String?);
      // v0.9.2 menyimpan selisih gabungan pada tiket retur tanpa cakupan.
      if (detail['cakupan'] != null || detail['transaksi_id'] != trxId ||
          detail['selisih_refund'] != selisih || detail['refund_tercatat'] != refund) {
        continue;
      }
      final proof = detail['bukti_gabungan'];
      if (proof == null || proof == await _legacyReturResolutionEvidence(db, row)) {
        matches.add(row);
      }
    }
    return matches;
  }

  Future<String?> _matchLegacyReturResolution(
    Transaction txn,
    Map<String, Object?> ticket,
  ) async {
    final detail = _decodeDetailJsonMap(ticket['detail_json'] as String?);
    final proof = detail['bukti_gabungan'];
    if (ticket['status'] != StatusKonflikSync.selesai.dbValue ||
        proof is! String || proof != await _legacyReturResolutionEvidence(txn, ticket)) {
      return null;
    }
    final matches = await _legacyCombinedRefundTickets(
      txn, detail['transaksi_id'] as String,
      detail['selisih_refund'] as int, detail['refund_tercatat'] as int,
    );
    if (matches.length != 1 || matches.single['id'] == ticket['id'] ||
        matches.single['status'] != StatusKonflikSync.terbuka.dbValue) {
      return null;
    }
    return matches.single['id'] as String;
  }

  Future<String?> _legacyReturResolutionEvidence(
    DatabaseExecutor db,
    Map<String, Object?> ticket,
  ) async {
    final detail = _decodeDetailJsonMap(ticket['detail_json'] as String?);
    final trxId = detail['transaksi_id'];
    final selisih = detail['selisih_refund'];
    final refund = detail['refund_tercatat'];
    if (trxId is! String || selisih is! int || refund is! int ||
        detail['cakupan'] != null || ticket['entitas_id'] != 'retur-piutang:$trxId' ||
        ticket['tipe_konflik'] != TipeKonflikSync.jurnalBeracun.dbValue ||
        !await hasV7Fase4Schema(db)) {
      return null;
    }
    final rows = await db.rawQuery('''
      SELECT p.id, p.total_piutang + p.retur_offset_awal AS tagihan_awal
      FROM piutang p JOIN transaksi t ON t.id = p.transaksi_id
      WHERE p.transaksi_id = ? AND t.metode_bayar = 'tempo'
        AND t.status_transaksi IN ('retur_sebagian', 'retur_penuh')
    ''', [trxId]);
    if (rows.isEmpty) return null;
    final payments = await db.query(
      'piutang_pembayaran', columns: ['id', 'nominal'], where: 'piutang_id = ?',
      whereArgs: [rows.single['id']], orderBy: 'id',
    );
    final returns = await _returResolutionRows(db, trxId);
    final paid = payments.fold<int>(0, (total, row) => total + (row['nominal'] as int));
    final potongan = returns.fold<int>(
      0, (total, row) => total + ((row['nilai_potong_piutang'] as int?) ?? 0),
    );
    final totalRetur = returns.fold<int>(
      0, (total, row) => total + (row['total_nilai_retur'] as int),
    );
    final excess = paid - (rows.single['tagihan_awal'] as int);
    if (excess <= 0 || potongan <= 0 || excess + potongan != selisih ||
        totalRetur - potongan != refund) {
      return null;
    }
    return _returResolutionFingerprint(trxId, payments, returns);
  }

  Future<List<Map<String, Object?>>> _returResolutionRows(
    DatabaseExecutor db,
    String trxId,
  ) => db.query(
    'retur_penjualan',
    columns: ['id', 'nilai_potong_piutang', 'total_nilai_retur'],
    where: 'transaksi_id = ?',
    whereArgs: [trxId],
    orderBy: 'id',
  );

  String _returResolutionFingerprint(
    String trxId,
    List<Map<String, Object?>> payments,
    List<Map<String, Object?>> returns, {
    List<Map<String, Object?>> jurnalKoreksi = const [],
  }) {
    final buktiCicilan = [
      for (final payment in payments)
        {'id': payment['id'], 'nominal': payment['nominal']},
    ];
    return sha256.convert(utf8.encode(jsonEncode([
      trxId, buktiCicilan, returns,
      for (final jurnal in jurnalKoreksi) [jurnal['id'], jurnal['nominal']],
    ]))).toString();
  }

  Future<bool> _hasResolvedV093ReturConflict(
    Transaction txn, {
    required String trxId,
    required String entitasId,
    required int selisih,
    required List<Map<String, Object?>> payments,
  }) async {
    // v0.9.3 mengikat penanda ke cicilan, retur, dan sisa setelah koreksi.
    final returns = await _returResolutionRows(txn, trxId);
    final buktiRetur = _returResolutionFingerprint(trxId, payments, returns);
    final id = sha256.convert(utf8.encode(jsonEncode([
      entitasId,
      selisih,
      for (final payment in payments) [payment['id'], payment['nominal']],
      buktiRetur,
    ]))).toString();
    final rows = await txn.query(
      'sync_konflik',
      columns: ['id'],
      where: "id = ? AND entitas_id = ? AND tipe_konflik = ? AND status = 'selesai'",
      whereArgs: [id, entitasId, TipeKonflikSync.jurnalBeracun.dbValue],
    );
    return rows.isNotEmpty;
  }

  // ---------------------------------------------------------------------------
  // Fase 5: sync akuntansi (jurnal, saldo awal, draf manual, periode)
  // ---------------------------------------------------------------------------

  /// Jurnal append-only: perangkat penerima menulis kepala + baris persis
  /// seperti di perangkat asal (id dan kunci idempoten sama), tanpa menghitung
  /// ulang HPP/PPN. Jurnal yang tiba setelah periode ditutup tidak diposting;
  /// ditahan sebagai konflik `periode_tertutup`.
  Future<String> _applyRemoteJurnalPosted(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return 'applied';
    final j = _asMap(payload['jurnal']);
    if (j == null) return 'applied';
    final jurnalId = j['id'] as String?;
    final kunci = j['kunci_idempoten'] as String?;
    if (jurnalId == null || kunci == null) return 'applied';

    if (j['tipe_sumber'] == 'pembelian' || j['tipe_sumber'] == 'batal_faktur_pbf') {
      final id = j['sumber_id'] as String?;
      if (id == null) throw const DomainValidationException(_fakturBelumAda);
      if (await _fakturDitahan(txn, id)) throw const _DuplikatFaktur();
      final rows = await txn.query('pembelian', columns: ['status_faktur'],
          where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.single['status_faktur'] == StatusFaktur.draft.dbValue) {
        throw const DomainValidationException(_fakturBelumAda);
      }
    }

    final byId = await txn.query(
      'jurnal',
      where: 'id = ?',
      whereArgs: <Object?>[jurnalId],
      limit: 1,
    );
    if (byId.isNotEmpty) {
      // ID pengiriman baru dapat mengonfirmasi jurnal faktur lama tanpa referensi.
      // Pengulangan ID pengiriman sudah disaring oleh sync_applied_events.
      if (j['tipe_sumber'] == 'pembelian' && !payload.containsKey('faktur') &&
          byId.single['source_device_id'] == sourceDeviceId &&
          const ['kunci_idempoten', 'tipe_sumber', 'sumber_id', 'tanggal',
            'tanggal_kas', 'jurnal_asal_id', 'total_debit', 'total_kredit',
            'jumlah_baris', 'no_bukti', 'keterangan', 'waktu_posting',
            'dibuat_oleh', 'created_at'].every((key) => byId.single[key] == j[key])) {
        final lokal = await txn.query('jurnal_baris',
            where: 'jurnal_id = ?', whereArgs: [jurnalId]);
        final masuk = _asMapList(payload['baris']);
        final perId = {for (final baris in masuk) baris['id']: baris};
        if (lokal.length == j['jumlah_baris'] && perId.length == lokal.length &&
            masuk.length == lokal.length && lokal.every((baris) {
              final lain = perId[baris['id']];
              return lain != null && const ['jurnal_id', 'akun_id', 'debit',
                'kredit', 'memo', 'urutan'].every((key) => baris[key] == lain[key]);
            })) {
          return 'applied';
        }
      }
      return 'skipped_duplicate';
    }
    final byKunci = await txn.query(
      'jurnal',
      columns: <String>['id'],
      where: 'kunci_idempoten = ?',
      whereArgs: <Object?>[kunci],
      limit: 1,
    );
    if (byKunci.isNotEmpty) return 'skipped_duplicate';

    final tanggal = j['tanggal'] as String?;
    final tanggalKas = j['tanggal_kas'] as String?;
    final periodeKodeTertutup = await _periodeTertutupUntuk(
      txn,
      tanggal: tanggal,
      tanggalKas: tanggalKas,
    );
    if (periodeKodeTertutup != null) {
      await _catatKonflikPeriodeTertutup(
        txn,
        jurnalMap: j,
        peran: (payload['peran'] as String?) ?? 'koreksi',
        baris: _asMapList(payload['baris']),
        periodeKode: periodeKodeTertutup,
        sourceDeviceId: sourceDeviceId,
        nowIso: nowIso,
      );
      return 'applied';
    }

    await _wajibJurnalReferensiAda(txn, j['jurnal_asal_id'] as String?);
    final headMap = <String, Object?>{
      'id': jurnalId,
      'nomor_jurnal': j['nomor_jurnal'],
      'tanggal': tanggal,
      'tanggal_kas': tanggalKas,
      'waktu_posting': j['waktu_posting'],
      'tipe_sumber': j['tipe_sumber'],
      'sumber_id': j['sumber_id'],
      'kunci_idempoten': kunci,
      'jurnal_asal_id': j['jurnal_asal_id'],
      'keterangan': j['keterangan'],
      'no_bukti': j['no_bukti'],
      'jumlah_baris': j['jumlah_baris'],
      'total_debit': j['total_debit'],
      'total_kredit': j['total_kredit'],
      'dibuat_oleh': j['dibuat_oleh'],
      'source_device_id': sourceDeviceId,
      'synced_at': nowIso,
      'created_at': j['created_at'],
    };
    await txn.insert(
      'jurnal',
      headMap,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    // INSERT OR IGNORE bisa mengabaikan kepala bila nomor_jurnal bentrok
    // (mis. dua perangkat memakai device_code sama) atau CHECK tidak lolos.
    // Bug v0.6.3 #4: bentrok nomor tidak boleh membuat jurnal hilang senyap.
    // Coba nomor varian deterministik (<nomor>-S1..-S9); bila semuanya
    // terpakai, gagal eksplisit agar masalah terlihat, bukan diabaikan.
    var kepalaMasuk = await txn.query(
      'jurnal',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[jurnalId],
      limit: 1,
    );
    if (kepalaMasuk.isEmpty) {
      final nomorAsli = j['nomor_jurnal'] as String;
      for (var n = 1; n <= 9 && kepalaMasuk.isEmpty; n++) {
        final kandidat = '$nomorAsli-S$n';
        final terpakai = await txn.query(
          'jurnal',
          columns: <String>['id'],
          where: 'nomor_jurnal = ?',
          whereArgs: <Object?>[kandidat],
          limit: 1,
        );
        if (terpakai.isNotEmpty) continue;
        await txn.insert(
          'jurnal',
          <String, Object?>{...headMap, 'nomor_jurnal': kandidat},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        kepalaMasuk = await txn.query(
          'jurnal',
          columns: <String>['id'],
          where: 'id = ?',
          whereArgs: <Object?>[jurnalId],
          limit: 1,
        );
      }
    }
    if (kepalaMasuk.isEmpty) {
      final nomorAsli = (j['nomor_jurnal'] as String?) ?? '(tanpa nomor)';
      final nomorBentrok = await txn.query(
        'jurnal',
        columns: <String>['id'],
        where: 'nomor_jurnal = ?',
        whereArgs: <Object?>[nomorAsli],
        limit: 1,
      );
      String sebab;
      if (nomorBentrok.isNotEmpty) {
        sebab = 'nomor jurnal "$nomorAsli" sudah dipakai jurnal lokal lain '
            'dan semua varian -S1..-S9 juga terpakai';
      } else {
        // Cari sebab sesungguhnya (CHECK total tidak seimbang, jumlah_baris,
        // tipe_sumber versi lebih baru, tanggal invalid) lewat percobaan tulis
        // dalam SAVEPOINT supaya transaksi utama tetap utuh.
        sebab = 'ditolak CHECK basis data';
        await txn.execute('SAVEPOINT diagnosa_jurnal');
        try {
          await txn.insert(
            'jurnal',
            headMap,
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
          await txn.execute('RELEASE diagnosa_jurnal');
        } on DatabaseException catch (e) {
          await txn.execute('ROLLBACK TO diagnosa_jurnal');
          await txn.execute('RELEASE diagnosa_jurnal');
          sebab = e.toString();
        }
      }
      throw DomainValidationException(
        'Jurnal remote "$nomorAsli" gagal diterapkan: $sebab',
      );
    }
    for (final b in _asMapList(payload['baris'])) {
      if (b['id'] == null) continue;
      await txn.insert(
        'jurnal_baris',
        <String, Object?>{
          'id': b['id'],
          'jurnal_id': b['jurnal_id'] ?? jurnalId,
          'akun_id': b['akun_id'],
          'debit': b['debit'],
          'kredit': b['kredit'],
          'memo': b['memo'],
          'urutan': b['urutan'],
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    return 'applied';
  }

  /// Kode periode yang sudah `ditutup` untuk tanggal jurnal (atau tanggal
  /// kasnya), atau null bila aman diposting.
  Future<String?> _periodeTertutupUntuk(
    DatabaseExecutor txn, {
    required String? tanggal,
    required String? tanggalKas,
  }) async {
    for (final t in <String?>[tanggal, tanggalKas]) {
      if (t == null || t.length < 7) continue;
      final rows = await txn.query(
        'periode_akuntansi',
        columns: <String>['status'],
        where: 'kode = ?',
        whereArgs: <Object?>[t.substring(0, 7)],
        limit: 1,
      );
      if (rows.isNotEmpty && rows.first['status'] == 'ditutup') {
        return t.substring(0, 7);
      }
    }
    return null;
  }

  Future<void> _catatKonflikPeriodeTertutup(
    Transaction txn, {
    required Map<String, Object?> jurnalMap,
    required String peran,
    required List<Map<String, Object?>> baris,
    required String periodeKode,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    final jurnalId = jurnalMap['id'] as String?;
    final existing = jurnalId == null
        ? <Map<String, Object?>>[]
        : await txn.query(
            'sync_konflik',
            columns: <String>['id'],
            where: "tipe_konflik = 'periode_tertutup' AND entitas_id = ? "
                "AND status = 'terbuka'",
            whereArgs: <Object?>[jurnalId],
            limit: 1,
          );
    if (existing.isNotEmpty) return;
    await txn.insert(
      'sync_konflik',
      <String, Object?>{
        'id': _uuid.v4(),
        'tipe_konflik': 'periode_tertutup',
        'tingkat': 'sedang',
        'status': 'terbuka',
        'entitas_id': jurnalId,
        'ringkasan': 'Jurnal ${jurnalMap['nomor_jurnal']} untuk periode '
            '$periodeKode tiba setelah periode ditutup; menunggu periode '
            'tujuan dari APJ.',
        'detail_json': jsonEncode(<String, Object?>{
          'jurnal': jurnalMap,
          'peran': peran,
          'baris': baris,
          'periode_kode': periodeKode,
        }),
        'source_device_id': sourceDeviceId,
        'created_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> _applyRemoteSaldoAwalDifinalisasi(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final dibekukan =
        (payload['dibekukan_pada'] as String?) ?? nowIso;
    for (final b in _asMapList(payload['baris'])) {
      if (b['id'] == null || b['akun_id'] == null) continue;
      final rowsAkun = await txn.query(
        'saldo_awal_akun',
        columns: <String>['id', 'status', 'nominal'],
        where: 'akun_id = ?',
        whereArgs: <Object?>[b['akun_id']],
      );
      final remoteNominal = (b['nominal'] as int?) ?? 0;

      // Final lokal yang sudah beku (id berbeda) TIDAK PERNAH diubah, walau
      // finalisasi remote datang belakangan. Nominal berbeda => tolak
      // finalisasi remote sebagai konflik tercatat (idempoten per akun).
      // Nominal sama => frozen lokal dipertahankan apa adanya, event remote
      // diabaikan tanpa tiket. Jurnal saldo awal di kedua perangkat tetap
      // konsisten dengan baris final masing-masing.
      final frozenLain = rowsAkun.where(
        (r) =>
            r['id'] != b['id'] && (r['status'] as String) == 'final',
      ).toList();
      final frozenBedaNominal = frozenLain.any(
        (r) => ((r['nominal'] as int?) ?? 0) != remoteNominal,
      );
      if (frozenBedaNominal) {
        final existingTicket = await txn.query(
          'sync_konflik',
          columns: <String>['id'],
          where: "tipe_konflik = 'konflik_saldo_awal_nominal' "
              "AND entitas_id = ? AND status = 'terbuka'",
          whereArgs: <Object?>[b['akun_id']],
          limit: 1,
        );
        if (existingTicket.isEmpty) {
          final frozenNominal = frozenLain
              .map((r) => (r['nominal'] as int?) ?? 0)
              .toList();
          await _insertConflictTicket(
            txn,
            tipe: TipeKonflikSync.konflikSaldoAwalNominal,
            tingkat: TingkatKonflikSync.sedang,
            isObatTerkendali: false,
            entitasId: b['akun_id'] as String,
            ringkasan:
                'Finalisasi saldo awal remote (nominal $remoteNominal) tidak '
                'diterapkan karena sudah ada final beku lain '
                '(nominal $frozenNominal) untuk akun yang sama. Baris final '
                'lokal tidak diubah; samakan secara manual atau buat jurnal '
                'koreksi.',
            detail: <String, Object?>{
              'akun_id': b['akun_id'],
              'remote_nominal': remoteNominal,
              'frozen_nominal': frozenNominal,
              'remote_final_id': b['id'],
            },
            sourceDeviceId: sourceDeviceId,
            nowIso: nowIso,
          );
        }
        continue;
      }
      if (frozenLain.isNotEmpty) continue;

      final existing = await txn.query(
        'saldo_awal_akun',
        columns: <String>['id', 'status'],
        where: 'id = ?',
        whereArgs: <Object?>[b['id']],
        limit: 1,
      );
      // Bila baris final ber-id sama sudah ada, event ulang diabaikan
      // (final immutable, tidak boleh gagal). Selain itu finalisasi remote
      // diterima: draft lokal untuk akun sama dihapus lebih dulu, lalu final
      // remote diinsert.
      if (existing.isEmpty ||
          (existing.first['status'] as String) != 'final') {
        await txn.delete(
          'saldo_awal_akun',
          where: "akun_id = ? AND status = 'draft'",
          whereArgs: <Object?>[b['akun_id']],
        );
        await txn.insert(
          'saldo_awal_akun',
          <String, Object?>{
            'id': b['id'],
            'akun_id': b['akun_id'],
            'tanggal_bukti': b['tanggal_bukti'],
            'nominal': b['nominal'],
            'no_bukti': b['no_bukti'],
            'keterangan': b['keterangan'],
            'status': 'final',
            'dibekukan_pada': dibekukan,
            'nama_apoteker': b['nama_apoteker'],
            'nomor_sipa': b['nomor_sipa'],
            'created_at': b['created_at'] ?? nowIso,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
  }

  Future<void> _wajibJurnalReferensiAda(Transaction txn, String? id) async {
    if (id == null) return;
    final rows = await txn.query('jurnal', columns: ['id'], where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw const DomainValidationException(_jurnalWithoutReference);
  }

  Future<void> _applyRemoteJurnalManualDraf(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String sourceDeviceId,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final d = _asMap(payload['draf']);
    if (d == null || d['id'] == null) return;
    if (d['status'] == StatusJurnalManualDraf.menungguOtorisasi.value) {
      final rows = await txn.query(
        'jurnal_manual_draf', columns: ['status'], where: 'id = ?', whereArgs: [d['id']],
      );
      if (rows.isNotEmpty &&
          rows.single['status'] != StatusJurnalManualDraf.menungguOtorisasi.value) {
        return;
      }
    }
    await _wajibJurnalReferensiAda(txn, d['jurnal_asal_id'] as String?);
    await _wajibJurnalReferensiAda(txn, d['jurnal_id'] as String?);
    await txn.insert(
      'jurnal_manual_draf',
      <String, Object?>{
        'id': d['id'],
        'template': d['template'],
        'akun_debit_id': d['akun_debit_id'],
        'akun_kredit_id': d['akun_kredit_id'],
        'nominal': d['nominal'],
        'tanggal': d['tanggal'],
        'no_bukti': d['no_bukti'],
        'keterangan': d['keterangan'],
        'jurnal_asal_id': d['jurnal_asal_id'],
        'status': d['status'],
        'dibuat_oleh': d['dibuat_oleh'],
        'disetujui_oleh': d['disetujui_oleh'],
        'disetujui_pada': d['disetujui_pada'],
        'jurnal_id': d['jurnal_id'],
        'source_device_id': sourceDeviceId,
        'created_at': d['created_at'],
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _applyRemotePeriodeDibuka(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final per = _asMap(payload['periode']);
    if (per == null || per['id'] == null) return;
    await txn.insert(
      'periode_akuntansi',
      <String, Object?>{
        'id': per['id'],
        'kode': per['kode'],
        'tanggal_awal': per['tanggal_awal'],
        'tanggal_akhir': per['tanggal_akhir'],
        'status': per['status'] ?? 'terbuka',
        'diminta_tutup_pada': per['diminta_tutup_pada'],
        'ditutup_pada': per['ditutup_pada'],
        'ditutup_oleh': per['ditutup_oleh'],
        'created_at': per['created_at'] ?? nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> _applyRemotePeriodeDimintaTutup(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final periodeId = payload['periode_id'] as String?;
    if (periodeId == null) return;
    final existing = await txn.query(
      'periode_akuntansi',
      columns: <String>['id', 'status'],
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
      limit: 1,
    );
    if (existing.isEmpty) {
      // Periode belum dikenal lokal (mis. dibuat di perangkat lain tanpa
      // event; jaring: buat baris minim dari payload).
      final kode = payload['kode'] as String?;
      if (kode == null) return;
      await txn.insert(
        'periode_akuntansi',
        <String, Object?>{
          'id': periodeId,
          'kode': kode,
          'tanggal_awal': '$kode-01',
          'tanggal_akhir': _akhirBulanDariKode(kode),
          'status': 'menunggu_konfirmasi',
          'diminta_tutup_pada': payload['diminta_tutup_pada'],
          'created_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } else if ((existing.first['status'] as String?) == 'ditutup') {
      // Event lama dari perangkat offline: periode sudah ditutup final di
      // perangkat ini. Jangan turunkan status ke menunggu_konfirmasi dan
      // jangan sentuh ditutup_pada.
      return;
    } else {
      await txn.update(
        'periode_akuntansi',
        <String, Object?>{
          'status': 'menunggu_konfirmasi',
          'diminta_tutup_pada': payload['diminta_tutup_pada'],
        },
        where: 'id = ?',
        whereArgs: <Object?>[periodeId],
      );
    }
    if ((existing.isNotEmpty) &&
        (existing.first['status'] as String?) != 'ditutup') {
      // Bug v0.6.3 #3: konfirmasi dari putaran sebelumnya (sebelum
      // diminta_tutup_pada) tidak boleh dihitung di putaran baru.
      final dimintaPada = payload['diminta_tutup_pada'] as String?;
      await txn.delete(
        'periode_tutup_konfirmasi',
        where:
            'periode_id = ? AND (konfirmasi_pada IS NULL OR konfirmasi_pada < ?)',
        whereArgs: <Object?>[periodeId, dimintaPada],
      );
    }
    // Perangkat lokal juga punya baris konfirmasi menunggu sendiri.
    final localDevice = (await getSyncStateInExecutor(txn))?.deviceId;
    if (localDevice != null) {
      await txn.insert(
        'periode_tutup_konfirmasi',
        <String, Object?>{
          'periode_id': periodeId,
          'device_id': localDevice,
          'status': 'menunggu',
          'outbox_kosong': 0,
          'created_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> _applyRemotePeriodeKonfirmasi(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final k = _asMap(payload['konfirmasi']);
    if (k == null || k['periode_id'] == null || k['device_id'] == null) return;
    await txn.insert(
      'periode_tutup_konfirmasi',
      <String, Object?>{
        'periode_id': k['periode_id'],
        'device_id': k['device_id'],
        'status': k['status'],
        'outbox_kosong': k['outbox_kosong'],
        'konfirmasi_pada': k['konfirmasi_pada'],
        'created_at': k['created_at'] ?? nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _applyRemotePeriodeDitutup(
    Transaction txn, {
    required Map<String, Object?> payload,
    required String nowIso,
  }) async {
    if (!await hasV9AkuntansiSchema(txn)) return;
    final periodeId = payload['periode_id'] as String?;
    if (periodeId == null) return;
    await txn.update(
      'periode_akuntansi',
      <String, Object?>{
        'status': 'ditutup',
        'ditutup_pada': payload['ditutup_pada'],
        'ditutup_oleh': payload['ditutup_oleh'],
      },
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
    );
  }

  String _akhirBulanDariKode(String kode) {
    final tahun = int.parse(kode.substring(0, 4));
    final bulan = int.parse(kode.substring(5, 7));
    final next = bulan == 12
        ? DateTime(tahun + 1, 1, 1)
        : DateTime(tahun, bulan + 1, 1);
    final last = next.subtract(const Duration(days: 1));
    final b = last.month.toString().padLeft(2, '0');
    final d = last.day.toString().padLeft(2, '0');
    return '${last.year}-$b-$d';
  }

  /// Periode akuntansi berstatus terbuka, dipakai memilih periode tujuan
  /// saat me-repost jurnal telat dari konflik `periode_tertutup`.
  Future<List<({String id, String kode, String tanggalAkhir})>>
      listPeriodeTerbuka() async {
    final rows = await _db.query(
      'periode_akuntansi',
      columns: <String>['id', 'kode', 'tanggal_akhir'],
      where: 'status = ?',
      whereArgs: <Object?>['terbuka'],
      orderBy: 'kode ASC',
    );
    return <({String id, String kode, String tanggalAkhir})>[
      for (final row in rows)
        (
          id: row['id'] as String,
          kode: row['kode'] as String,
          tanggalAkhir: row['tanggal_akhir'] as String,
        ),
    ];
  }

  /// Resolusi konflik `periode_tertutup` (brief 6): APJ memilih periode
  /// tujuan yang masih terbuka, jurnal telat diposting ulang ke sana dengan
  /// kunci idempoten `koreksi:<jurnal_asal_id>:<periode_tujuan>`, lalu tiket
  /// konflik ditutup dengan catatan.
  Future<void> selesaikanKonflikPeriodeTertutup({
    required String konflikId,
    required String periodeTujuanId,
    required String alasanRekonsiliasi,
    required String aktorId,
  }) async {
    final cleanAlasan = alasanRekonsiliasi.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Catatan penyelesaian konflik wajib diisi.',
      );
    }
    final jurnalRepo = _jurnalRepository;
    if (jurnalRepo == null) {
      throw const DomainValidationException(
        'Mesin jurnal belum terhubung; konflik periode tertutup belum bisa '
        'diselesaikan pada sesi ini.',
      );
    }
    final now = _clock();
    final nowIso = now.toIso8601String();
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Tiket konflik tidak ditemukan.');
      }
      if ((rows.first['tipe_konflik'] as String) != 'periode_tertutup') {
        throw const DomainValidationException(
          'Tiket ini bukan konflik periode tertutup.',
        );
      }
      if ((rows.first['status'] as String) == 'selesai') {
        throw const DomainValidationException('Konflik sudah selesai.');
      }
      final tujuan = await txn.query(
        'periode_akuntansi',
        where: 'id = ?',
        whereArgs: <Object?>[periodeTujuanId],
        limit: 1,
      );
      if (tujuan.isEmpty) {
        throw const DomainValidationException('Periode tujuan tidak ditemukan.');
      }
      if ((tujuan.first['status'] as String) != 'terbuka') {
        throw DomainValidationException(
          'Periode ${tujuan.first['kode']} berstatus '
          '${tujuan.first['status']}; pilih periode terbuka.',
        );
      }
      final detailRaw = rows.first['detail_json'] as String?;
      if (detailRaw == null) {
        throw const DomainValidationException(
          'Detail konflik tidak tersedia.',
        );
      }
      final detail = jsonDecode(detailRaw) as Map<String, Object?>;
      final j = _asMap(detail['jurnal']);
      final barisList = _asMapList(detail['baris']);
      if (j == null || barisList.isEmpty) {
        throw const DomainValidationException(
          'Detail jurnal pada konflik tidak lengkap.',
        );
      }
      final tanggalAsal = j['tanggal'] as String? ?? nowIso.substring(0, 10);
      final tanggalKasAsal = j['tanggal_kas'] as String?;
      final jurnalAsalId = j['id'] as String?;
      // Jurnal asal umumnya tidak pernah ditulis lokal (ditahan sebagai
      // konflik), jadi FK jurnal_asal_id hanya boleh diisi bila barisnya
      // benar-benar ada di perangkat ini.
      final jurnalAsalAda = jurnalAsalId != null &&
          (await txn.query(
            'jurnal',
            columns: <String>['id'],
            where: 'id = ?',
            whereArgs: <Object?>[jurnalAsalId],
            limit: 1,
          ))
              .isNotEmpty;
      final kodeTujuan = tujuan.first['kode'] as String;
      final akhirTujuan = tujuan.first['tanggal_akhir'] as String;
      final hari = int.parse(tanggalAsal.substring(8, 10));
      final hariAkhir = int.parse(akhirTujuan.substring(8, 10));
      final hariFinal = hari > hariAkhir ? hariAkhir : hari;
      final tanggalTujuan =
          '$kodeTujuan-${hariFinal.toString().padLeft(2, '0')}';

      final barisInput = <JurnalBarisInput>[];
      for (final b in barisList) {
        final akunId = b['akun_id'] as String?;
        if (akunId == null) continue;
        final akunRows = await txn.query(
          'akun',
          columns: <String>['kode'],
          where: 'id = ?',
          whereArgs: <Object?>[akunId],
          limit: 1,
        );
        if (akunRows.isEmpty) continue;
        barisInput.add(
          JurnalBarisInput(
            kodeAkun: akunRows.first['kode'] as String,
            debit: (b['debit'] as int?) ?? 0,
            kredit: (b['kredit'] as int?) ?? 0,
            memo: b['memo'] as String?,
          ),
        );
      }
      if (barisInput.length < 2) {
        throw const DomainValidationException(
          'Baris jurnal pada konflik tidak cukup untuk diposting ulang.',
        );
      }
      await jurnalRepo.postInTxn(
        txn,
        tipeSumber: 'koreksi',
        sumberId: j['sumber_id'] as String?,
        peran: (detail['peran'] as String?) ?? 'koreksi',
        tanggal: tanggalTujuan,
        // Jurnal asal menyentuh kas/bank: repost koreksi memakai tanggal
        // kas periode tujuan agar koreksi arus kas ikut terbawa (pola
        // postReversalInTxn). Tanpa ini tanggal_kas hilang dan baris
        // Kas/Bank tidak masuk Arus Kas.
        tanggalKas: tanggalKasAsal != null ? tanggalTujuan : null,
        baris: barisInput,
        jurnalAsalId: jurnalAsalAda ? jurnalAsalId : null,
        keterangan:
            'Koreksi periode tertutup ${detail['periode_kode']}: $cleanAlasan',
        noBukti: j['no_bukti'] as String?,
        dibuatOleh: aktorId,
        now: now,
        kunciIdempoten: 'koreksi:${j['id']}:$kodeTujuan',
      );
      await txn.update(
        'sync_konflik',
        <String, Object?>{
          'status': 'selesai',
          'alasan_rekonsiliasi': cleanAlasan,
          'hasil_investigasi': 'Jurnal diposting ulang ke periode $kodeTujuan '
              '($tanggalTujuan).',
          'diselesaikan_oleh': aktorId,
          'diselesaikan_pada': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[konflikId],
      );
    });
  }
}
