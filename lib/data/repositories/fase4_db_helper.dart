import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/pengguna.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import 'sync_db_helper.dart';

Future<bool> hasActivePenggunaInExecutor(DatabaseExecutor executor) async {
  if (!await hasV7Fase4Schema(executor)) return false;
  final rows = await executor.rawQuery(
    'SELECT COUNT(*) AS cnt FROM pengguna WHERE is_aktif = 1',
  );
  return ((rows.first['cnt'] as int?) ?? 0) > 0;
}

Future<Pengguna?> loadPenggunaInExecutor(
  DatabaseExecutor executor,
  String penggunaId,
) async {
  if (!await hasV7Fase4Schema(executor)) return null;
  final rows = await executor.query(
    'pengguna',
    where: 'id = ?',
    whereArgs: <Object?>[penggunaId],
    limit: 1,
  );
  if (rows.isEmpty) return null;
  return Pengguna.fromDbMap(rows.first);
}

Future<String> generateNextFase4DocNumber(
  Transaction txn, {
  required String table,
  required String column,
  required String prefix,
  required DateTime date,
}) async {
  final deviceCode = await getActiveDeviceCode(txn);
  final datePart =
      '${date.year.toString().padLeft(4, '0')}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}';
  final scopedPrefix = '$prefix-$deviceCode-$datePart-';
  final rows = await txn.query(
    table,
    columns: <String>[column],
    where: '$column LIKE ?',
    whereArgs: <Object?>['$scopedPrefix%'],
  );
  var maxSeq = 0;
  for (final row in rows) {
    final val = (row[column] as String?) ?? '';
    final tail = val.split('-').last;
    final parsed = int.tryParse(tail) ?? 0;
    if (parsed > maxSeq) maxSeq = parsed;
  }
  return '$scopedPrefix${(maxSeq + 1).toString().padLeft(4, '0')}';
}

Future<T> runWithDocNumberRetry<T>(
  Future<T> Function() action, {
  required String docColumnName,
  int maxAttempts = 3,
}) async {
  for (var attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      return await action();
    } on DatabaseException catch (e) {
      final msg = e.toString().toLowerCase();
      final isUniqueCollision = e.isUniqueConstraintError() &&
          (msg.contains(docColumnName.toLowerCase()) ||
              msg.contains('unique constraint failed'));
      final isBusyLock =
          msg.contains('database is locked') || msg.contains('sqlite_busy');
      if ((!isUniqueCollision && !isBusyLock) || attempt == maxAttempts) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 25 * attempt));
    }
  }
  throw StateError('Gagal menghasilkan nomor dokumen unik ($docColumnName).');
}

Future<AuditApotekEntry?> insertAuditApotekInTxn(
  Transaction txn, {
  required DateTime now,
  required String aksi,
  required String entitas,
  String? entitasId,
  Pengguna? aktor,
  String? aktorPeranFallback,
  Map<String, Object?>? detail,
  Uuid? uuid,
  bool enqueueOutbox = true,
}) async {
  if (!await hasV7Fase4Schema(txn)) return null;
  final gen = uuid ?? const Uuid();
  final state = await getSyncStateInExecutor(txn);
  final entry = AuditApotekEntry(
    id: gen.v4(),
    waktu: formatWaktuMutasi(now),
    aktorId: aktor?.id,
    aktorNama: aktor?.nama,
    aktorPeran: aktor?.peran.dbValue ?? (aktorPeranFallback ?? 'sistem'),
    aksi: aksi,
    entitas: entitas,
    entitasId: entitasId,
    detailJson: detail == null ? null : jsonEncode(detail),
    createdAt: now.toUtc().toIso8601String(),
    sourceDeviceId: state?.deviceId ?? 'local',
  );
  await txn.insert('audit_apotek', entry.toDbMap());
  if (enqueueOutbox && await hasV5SyncSchema(txn)) {
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'audit_apotek',
      aggregateId: entry.id,
      eventType: 'audit_apotek_recorded',
      payload: <String, Object?>{'audit_apotek': entry.toDbMap()},
      now: now,
      uuid: gen,
    );
  }
  return entry;
}

String formatIsoDateOnly(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime parseStrictIsoDate(String raw, {required String fieldLabel}) {
  final trimmed = raw.trim();
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
  if (match == null) {
    throw FormatException('$fieldLabel wajib berformat YYYY-MM-DD.');
  }
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) {
    throw FormatException('$fieldLabel tidak valid ($trimmed).');
  }
  return dt;
}
