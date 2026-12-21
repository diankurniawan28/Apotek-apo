import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/sync_models.dart';
import '../../domain/utils/hlc_clock.dart';

String versiDraf(Map<String, Object?> resep, List<Map<String, Object?>> items) {
  Map<String, Object?> urut(Map<String, Object?> row) => {
    for (final k in row.keys.toList()..sort())
      if (k != 'synced_at') k: row[k],
  };
  final data = [urut(resep), for (final item in items) urut(item)];
  return sha256.convert(utf8.encode(jsonEncode(data))).toString();
}

Future<Map<String, Object?>?> konflikResepAktif(DatabaseExecutor db, String id) async {
  final rows = await db.query('sync_konflik',
      where: "id LIKE 'rsp:%' AND entitas_id = ? AND status = 'terbuka'",
      whereArgs: [id]);
  return rows.isEmpty ? null : rows.single;
}

Future<String> versiResepLokal(DatabaseExecutor db, Map<String, Object?> row) async =>
    versiDraf(row, await db.query('resep_item',
        where: 'resep_id = ?', whereArgs: [row['id']], orderBy: 'urutan_baris, id'));

const List<String> kBatchHoldConflictTypes = <String>[
  'stok_negatif_gabungan',
  'konflik_batch_identik',
  'duplikat_faktur_pbf',
  'konflik_status_batch',
  'konflik_over_retur',
];

bool isObatTerkendali({
  required GolonganObat golonganObat,
  required JenisSp jenisSp,
}) {
  return golonganObat.isNpp ||
      jenisSp == JenisSp.narkotika ||
      jenisSp == JenisSp.psikotropika ||
      jenisSp == JenisSp.oot ||
      jenisSp == JenisSp.prekursor;
}

Future<bool> hasV5SyncSchema(DatabaseExecutor executor) async {
  final rows = await executor.rawQuery(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'sync_state' LIMIT 1",
  );
  return rows.isNotEmpty;
}

Future<bool> hasV7Fase4Schema(DatabaseExecutor executor) async {
  final rows = await executor.rawQuery(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pengguna' LIMIT 1",
  );
  return rows.isNotEmpty;
}

Future<SyncState?> getSyncStateInExecutor(DatabaseExecutor executor) async {
  if (!await hasV5SyncSchema(executor)) return null;
  final rows = await executor.query(
    'sync_state',
    where: 'id = ?',
    whereArgs: const <Object?>['default'],
    limit: 1,
  );
  if (rows.isEmpty) return null;
  return SyncState.fromDbMap(rows.first);
}

Future<String> getActiveDeviceCode(DatabaseExecutor executor) async {
  final state = await getSyncStateInExecutor(executor);
  if (state == null) return 'A';
  return HlcClock.sanitizeDeviceCode(state.deviceCode);
}

Future<({String deviceId, String deviceCode, String hlc})?> allocateNextHlc(
  DatabaseExecutor executor, {
  required DateTime now,
}) async {
  final state = await getSyncStateInExecutor(executor);
  if (state == null) return null;
  final code = HlcClock.sanitizeDeviceCode(state.deviceCode);
  final stepped = HlcClock.nextLocal(
    lastMs: state.hlcLastMs,
    lastCounter: state.hlcCounter,
    nowMs: now.toUtc().millisecondsSinceEpoch,
    deviceCode: code,
  );
  await executor.rawUpdate(
    'UPDATE sync_state SET hlc_last_ms = ?, hlc_counter = ?, updated_at = ? WHERE id = ?',
    <Object?>[
      stepped.lastMs,
      stepped.lastCounter,
      now.toIso8601String(),
      'default',
    ],
  );
  return (
    deviceId: state.deviceId,
    deviceCode: code,
    hlc: stepped.hlc,
  );
}

Future<String?> enqueueOutboxEvent(
  DatabaseExecutor executor, {
  required String aggregateType,
  required String aggregateId,
  required String eventType,
  required Map<String, Object?> payload,
  required DateTime now,
  String? eventIdOverride,
  String? hlcOverride,
  Uuid? uuid,
}) async {
  if (!await hasV5SyncSchema(executor)) return null;
  final state = await getSyncStateInExecutor(executor);
  if (state == null) return null;
  var wirePayload = payload;
  final (piutangId, _) = piutangSyncReference(eventType, payload);
  if (piutangId != null) {
    final aliases = await executor.rawQuery('''
      SELECT a.alias_id FROM sync_id_alias a
      JOIN piutang p ON p.id = a.canonical_id
      WHERE a.entity_type = 'piutang' AND p.id = ? AND p.source_device_id = ?
      ORDER BY a.alias_id
    ''', [piutangId, state.deviceId]);
    if (aliases.isNotEmpty) {
      final payments = await executor.query(
        'piutang_pembayaran', columns: ['id'], where: 'piutang_id = ?',
        whereArgs: [piutangId], orderBy: 'id',
      );
      // Perangkat asal perlu mengetahui tagihan dan pembayaran yang sudah dicocokkan.
      wirePayload = {
        ...payload,
        'piutang_kaitan': {
          'asal_ids': aliases.map((row) => row['alias_id']).toList(),
          'pembayaran_ids': payments.map((row) => row['id']).toList(),
        },
      };
    }
  }

  late final String hlc;
  if (hlcOverride != null && hlcOverride.trim().isNotEmpty) {
    hlc = hlcOverride.trim();
  } else {
    final allocated = await allocateNextHlc(executor, now: now);
    hlc = allocated!.hlc;
  }

  final eventId = eventIdOverride ?? (uuid ?? const Uuid()).v4();
  await executor.insert(
    'sync_outbox',
    <String, Object?>{
      'event_id': eventId,
      'aggregate_type': aggregateType,
      'aggregate_id': aggregateId,
      'event_type': eventType,
      'hlc_timestamp': hlc,
      'source_device_id': state.deviceId,
      'payload_json': jsonEncode(wirePayload),
      'created_at': now.toIso8601String(),
    },
    conflictAlgorithm: ConflictAlgorithm.ignore,
  );
  return eventId;
}

(String?, String?) piutangSyncReference(
  String eventType,
  Map<String, Object?> payload,
) {
  final (details, idKey, receipt) = switch (eventType) {
    'piutang_payment_recorded' => (payload['pembayaran'], 'piutang_id', null),
    'transaksi_voided' => (payload['piutang_void'], 'id', payload['transaksi_id']),
    'retur_penjualan_created' => (
      payload['piutang_update'], 'id',
      payload['retur'] is Map ? (payload['retur'] as Map)['transaksi_id'] : null,
    ),
    _ => (null, 'id', null),
  };
  final id = details is Map ? details[idKey] : null;
  return (id is String ? id : null, receipt is String ? receipt : null);
}

Future<Set<String>> getHeldBatchIds(
  DatabaseExecutor executor, {
  String? obatId,
}) async {
  if (!await hasV5SyncSchema(executor)) return const <String>{};
  final placeholders =
      List<String>.filled(kBatchHoldConflictTypes.length, '?').join(',');
  final whereClauses = <String>[
    "status = 'terbuka'",
    'batch_id IS NOT NULL',
    'tipe_konflik IN ($placeholders)',
  ];
  final args = <Object?>[...kBatchHoldConflictTypes];
  if (obatId != null) {
    whereClauses.add('obat_id = ?');
    args.add(obatId);
  }
  final rows = await executor.rawQuery(
    'SELECT DISTINCT batch_id FROM sync_konflik WHERE ${whereClauses.join(' AND ')}',
    args,
  );
  return rows.map((r) => r['batch_id'] as String).toSet();
}

Future<void> assertCompanionAllowedForControlledObat(
  DatabaseExecutor executor, {
  required Obat obat,
  required String actionLabel,
}) async {
  if (!isObatTerkendali(
    golonganObat: obat.golonganObat,
    jenisSp: obat.jenisSp,
  )) {
    return;
  }
  final state = await getSyncStateInExecutor(executor);
  if (state != null && state.isCompanionRestricted) {
    throw DomainValidationException(
      '$actionLabel "${obat.namaObat}" (NPP/OOT/Prekursor) dikunci pada Perangkat Pendamping. Proses di Perangkat Utama atau buka kunci sementara dengan otorisasi APJ di Pengaturan -> Sinkronisasi 2 Perangkat.',
    );
  }
}

Future<void> assertCompanionAllowedForControlledSp(
  DatabaseExecutor executor, {
  required JenisSp jenisSp,
}) async {
  if (jenisSp == JenisSp.reguler) return;
  final state = await getSyncStateInExecutor(executor);
  if (state != null && state.isCompanionRestricted) {
    throw DomainValidationException(
      'Penerbitan Surat Pesanan ${jenisSp.label} dikunci pada Perangkat Pendamping agar terpusat di Perangkat Utama (Single-Issuer SP). Gunakan Perangkat Utama atau buka kunci dengan otorisasi APJ.',
    );
  }
}

Future<void> assertCompanionAllowedForSoFinalisasi(
  DatabaseExecutor executor,
) async {
  final state = await getSyncStateInExecutor(executor);
  if (state != null && state.isCompanionRestricted) {
    throw const DomainValidationException(
      'Finalisasi Berita Acara Stok Opname dikunci pada Perangkat Pendamping agar tidak menimbulkan penyesuaian stok ganda saat offline. Lakukan finalisasi di Perangkat Utama atau buka kunci dengan otorisasi APJ.',
    );
  }
}
