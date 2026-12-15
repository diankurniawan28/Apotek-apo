import 'package:sqflite/sqflite.dart';

import '../../domain/models/pengguna.dart';
import 'sync_db_helper.dart';

const _aksiLuarShift = 'retur_tunai_dicatat_luar_shift';
const _awalanBuktiLuarShift = 'retur-luar-shift:';

Future<void> simpanAuditReturLuarShift(
  DatabaseExecutor db,
  String returId,
  DateTime now,
) async {
  final id = '$_awalanBuktiLuarShift$returId';
  final rows = await db.rawQuery('''
    SELECT r.waktu_retur, r.created_at, r.source_device_id
    FROM retur_tunai_luar_shift l
    JOIN retur_penjualan r ON r.id = l.retur_id
    WHERE l.retur_id = ? AND r.shift_refund_id IS NULL
      AND NOT EXISTS (SELECT 1 FROM audit_apotek WHERE id = ?)
  ''', [returId, id]);
  if (rows.isEmpty) return;
  final row = rows.single;
  final audit = AuditApotekEntry(
    id: id,
    waktu: row['waktu_retur'] as String,
    aktorPeran: 'sistem',
    aksi: _aksiLuarShift,
    entitas: 'retur_penjualan',
    entitasId: returId,
    createdAt: row['created_at'] as String,
    sourceDeviceId: row['source_device_id'] as String?,
  ).toDbMap();
  await db.insert('audit_apotek', audit);
  await enqueueOutboxEvent(
    db,
    aggregateType: 'audit_apotek',
    aggregateId: id,
    eventType: 'audit_apotek_recorded',
    payload: {'audit_apotek': audit},
    now: now,
    eventIdOverride: id,
  );
}

String? returIdDariAuditLuarShift(Map<String, Object?> audit) {
  final id = audit['entitas_id'];
  return id is String &&
          audit['aksi'] == _aksiLuarShift &&
          audit['entitas'] == 'retur_penjualan' &&
          audit['aktor_peran'] == 'sistem' &&
          audit['id'] == '$_awalanBuktiLuarShift$id'
      ? id
      : null;
}

Future<void> pulihkanPenandaDariAuditLuarShift(
  DatabaseExecutor db, {
  String? returId,
}) async {
  await db.rawInsert('''
    INSERT OR IGNORE INTO retur_tunai_luar_shift(retur_id)
    SELECT r.id FROM retur_penjualan r
    JOIN audit_apotek a ON a.id = ? || r.id AND a.entitas_id = r.id
    WHERE a.aksi = ? AND a.entitas = 'retur_penjualan' AND a.aktor_peran = 'sistem'
      AND r.metode_refund = 'tunai' AND r.shift_refund_id IS NULL
      ${returId == null ? '' : 'AND r.id = ?'}
  ''', [_awalanBuktiLuarShift, _aksiLuarShift, if (returId != null) returId]);
}
