import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/rak.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'obat_repository.dart';
import 'sync_db_helper.dart';

/// Master rak penyimpanan obat. Menggantikan teks bebas `obat.lokasi_rak`
/// yang lama. Pengelolaan dibatasi APJ.
class RakRepository {
  RakRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<Rak>> listRak({bool hanyaAktif = false}) async {
    final rows = await _db.query(
      'rak',
      where: hanyaAktif ? 'is_aktif = 1' : null,
      orderBy: 'is_aktif DESC, nama COLLATE NOCASE ASC',
    );
    return rows.map(Rak.fromDbMap).toList(growable: false);
  }

  Future<Rak?> getRakById(String id) async {
    final rows = await _db.query(
      'rak',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Rak.fromDbMap(rows.first);
  }

  Future<String> generateNextKode() async {
    final deviceCode = await getActiveDeviceCode(_db);
    final prefix = 'RAK-$deviceCode-';
    final rows = await _db.rawQuery(
      'SELECT kode FROM rak WHERE kode LIKE ?',
      <Object?>['$prefix%'],
    );
    final regex = RegExp('^RAK-${RegExp.escape(deviceCode)}-(\\d+)\$');
    var maxNum = 0;
    for (final row in rows) {
      final code = (row['kode'] as String?) ?? '';
      final match = regex.firstMatch(code.trim());
      if (match != null) {
        final value = int.tryParse(match.group(1)!) ?? 0;
        if (value > maxNum) maxNum = value;
      }
    }
    return '$prefix${(maxNum + 1).toString().padLeft(4, '0')}';
  }

  /// Obat NPP yang raknya kosong atau bukan lemari terkunci. Dipakai layar
  /// Master Rak sebagai daftar kerja "obat perlu dirapikan" (v0.7.1).
  Future<List<ObatPerluDirapikan>> listObatPerluDirapikan() async {
    final rows = await _db.rawQuery('''
      SELECT o.*, r.nama AS rak_nama
      FROM obat o
      LEFT JOIN rak r ON r.id = o.rak_id
      WHERE o.is_aktif = 1
        AND o.golongan_obat IN ('psikotropika', 'narkotika')
        AND (o.rak_id IS NULL OR COALESCE(r.is_lemari_terkunci, 0) = 0)
      ORDER BY o.nama_obat ASC, o.id ASC
    ''');
    return <ObatPerluDirapikan>[
      for (final row in rows)
        ObatPerluDirapikan(
          obat: Obat.fromDbMap(row),
          namaRak: row['rak_nama'] as String?,
          alasan: row['rak_id'] == null
              ? 'Belum ditentukan raknya'
              : 'Rak ${(row['rak_nama'] as String?) ?? '-'} bukan lemari terkunci',
        ),
    ];
  }

  Future<Rak> saveRak(Rak rak, {String? aktorId}) async {
    await _wajibApj(aktorId);
    final kode = rak.kode.trim();
    final nama = rak.nama.trim();
    if (kode.isEmpty) {
      throw const DomainValidationException('Kode rak wajib diisi.');
    }
    if (nama.isEmpty) {
      throw const DomainValidationException('Nama rak wajib diisi.');
    }
    final nowIso = _clock().toUtc().toIso8601String();
    final saved = Rak(
      id: rak.id.trim().isEmpty ? _uuid.v4() : rak.id,
      kode: kode,
      nama: nama,
      zonaSuhu: rak.zonaSuhu,
      isLemariTerkunci: rak.isLemariTerkunci,
      isAktif: rak.isAktif,
      createdAt: rak.createdAt,
      updatedAt: nowIso,
    );
    try {
      await _db.transaction((txn) async {
        final existing = await txn.query(
          'rak',
          columns: <String>['id'],
          where: 'id = ?',
          whereArgs: <Object?>[saved.id],
          limit: 1,
        );
        final map = saved.toDbMap();
        if (existing.isEmpty) {
          await txn.insert('rak', map);
        } else {
          map.remove('created_at');
          await txn.update(
            'rak',
            map,
            where: 'id = ?',
            whereArgs: <Object?>[saved.id],
          );
          // Sinkronkan teks lama agar filter opname/FEFO tetap konsisten.
          await txn.update(
            'obat',
            <String, Object?>{'lokasi_rak': saved.nama},
            where: 'rak_id = ?',
            whereArgs: <Object?>[saved.id],
          );
        }
        await _enqueueOutbox(txn, saved.id);
      });
    } on DatabaseException catch (e) {
      if (e.toString().contains('rak.kode')) {
        throw DomainValidationException('Kode rak "$kode" sudah digunakan.');
      }
      rethrow;
    }
    return (await getRakById(saved.id))!;
  }

  Future<void> arsipkanRak(String id, {String? aktorId}) async {
    await _wajibApj(aktorId);
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final updated = await txn.update(
        'rak',
        <String, Object?>{'is_aktif': 0, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      if (updated == 0) {
        throw const DomainValidationException('Rak tidak ditemukan.');
      }
      await _enqueueOutbox(txn, id);
    });
  }

  Future<void> aktifkanKembaliRak(String id, {String? aktorId}) async {
    await _wajibApj(aktorId);
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final updated = await txn.update(
        'rak',
        <String, Object?>{'is_aktif': 1, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      if (updated == 0) {
        throw const DomainValidationException('Rak tidak ditemukan.');
      }
      await _enqueueOutbox(txn, id);
    });
  }

  /// Peta `obat_id -> nama rak` untuk ditampilkan di daftar FEFO kasir.
  /// Fallback ke teks `lokasi_rak` lama bila `rak_id` belum terisi.
  Future<Map<String, String>> petaRakPerObat() async {
    final rows = await _db.rawQuery('''
      SELECT o.id AS obat_id,
             COALESCE(NULLIF(trim(r.nama), ''), NULLIF(trim(o.lokasi_rak), ''))
               AS rak_nama
      FROM obat o
      LEFT JOIN rak r ON r.id = o.rak_id
      WHERE o.is_aktif = 1
    ''');
    final result = <String, String>{};
    for (final row in rows) {
      final nama = row['rak_nama'] as String?;
      if (nama != null && nama.isNotEmpty) {
        result[row['obat_id'] as String] = nama;
      }
    }
    return result;
  }

  Future<void> _enqueueOutbox(DatabaseExecutor txn, String id) async {
    if (!await hasV5SyncSchema(txn)) return;
    final rows = await txn.query(
      'rak',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'rak',
      aggregateId: id,
      eventType: 'rak_upserted',
      payload: <String, Object?>{'rak': Map<String, Object?>.from(rows.first)},
      now: _clock(),
      uuid: _uuid,
    );
  }

  Future<void> _wajibApj(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Master rak hanya dapat diubah oleh APJ.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: AksiRbac.kelolaRak);
  }
}
