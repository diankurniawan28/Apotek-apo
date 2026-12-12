import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/akun_kas.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'sync_db_helper.dart';

/// Master akun kas (kas kecil, kas tokoh, QRIS, rekening bank). Tiap akun kas
/// hanya memetakan satu akun COA; saldo tidak disimpan di sini, melainkan
/// dihitung dari `jurnal_baris`. Pengelolaan dibatasi APJ.
class AkunKasRepository {
  AkunKasRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<AkunKas>> listAkunKas({bool hanyaAktif = false}) async {
    final rows = await _db.rawQuery('''
      SELECT akun_kas.*, akun.kode AS akun_kode, akun.nama AS akun_nama
      FROM akun_kas
      JOIN akun ON akun.id = akun_kas.akun_id
      ${hanyaAktif ? 'WHERE akun_kas.is_aktif = 1' : ''}
      ORDER BY akun_kas.is_default DESC, akun_kas.nama COLLATE NOCASE ASC
    ''');
    return rows.map(AkunKas.fromDbMap).toList(growable: false);
  }

  Future<AkunKas?> getAkunKasById(String id) async {
    final rows = await _db.rawQuery('''
      SELECT akun_kas.*, akun.kode AS akun_kode, akun.nama AS akun_nama
      FROM akun_kas
      JOIN akun ON akun.id = akun_kas.akun_id
      WHERE akun_kas.id = ?
      LIMIT 1
    ''', <Object?>[id]);
    if (rows.isEmpty) return null;
    return AkunKas.fromDbMap(rows.first);
  }

  Future<AkunKas?> getAkunKasDefault() async {
    final rows = await _db.rawQuery('''
      SELECT akun_kas.*, akun.kode AS akun_kode, akun.nama AS akun_nama
      FROM akun_kas
      JOIN akun ON akun.id = akun_kas.akun_id
      WHERE akun_kas.is_default = 1
      LIMIT 1
    ''');
    if (rows.isNotEmpty) return AkunKas.fromDbMap(rows.first);
    final all = await listAkunKas(hanyaAktif: true);
    return all.isEmpty ? null : all.first;
  }

  Future<String> generateNextKode() async {
    final deviceCode = await getActiveDeviceCode(_db);
    final prefix = 'AK-$deviceCode-';
    final rows = await _db.rawQuery(
      'SELECT kode FROM akun_kas WHERE kode LIKE ?',
      <Object?>['$prefix%'],
    );
    final regex = RegExp('^AK-${RegExp.escape(deviceCode)}-(\\d+)\$');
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

  /// Menyimpan akun kas baru/ubahan. `isDefault` baru menonaktifkan default
  /// lama dalam transaksi yang sama sehingga unique partial index aman.
  Future<AkunKas> saveAkunKas(
    AkunKas akunKas, {
    String? aktorId,
  }) async {
    await _wajibApj(aktorId, AksiRbac.kelolaAkunKas);
    final kode = akunKas.kode.trim();
    final nama = akunKas.nama.trim();
    if (kode.isEmpty) {
      throw const DomainValidationException('Kode akun kas wajib diisi.');
    }
    if (nama.isEmpty) {
      throw const DomainValidationException('Nama akun kas wajib diisi.');
    }
    final nowIso = _clock().toUtc().toIso8601String();
    final saved = AkunKas(
      id: akunKas.id.trim().isEmpty ? _uuid.v4() : akunKas.id,
      akunId: akunKas.akunId,
      kode: kode,
      nama: nama,
      jenis: akunKas.jenis,
      isDefault: akunKas.isDefault,
      isAktif: akunKas.isAktif,
      createdAt: akunKas.createdAt,
      updatedAt: nowIso,
    );
    try {
      await _db.transaction((txn) async {
        final existing = await txn.query(
          'akun_kas',
          columns: <String>['id'],
          where: 'id = ?',
          whereArgs: <Object?>[saved.id],
          limit: 1,
        );
        if (saved.isDefault) {
          await txn.update(
            'akun_kas',
            <String, Object?>{'is_default': 0},
            where: 'is_default = 1 AND id != ?',
            whereArgs: <Object?>[saved.id],
          );
        }
        final map = saved.toDbMap();
        if (existing.isEmpty) {
          await txn.insert('akun_kas', map);
        } else {
          map.remove('created_at');
          await txn.update(
            'akun_kas',
            map,
            where: 'id = ?',
            whereArgs: <Object?>[saved.id],
          );
        }
        await _enqueueOutbox(txn, saved.id);
      });
    } on DatabaseException catch (e) {
      final msg = e.toString();
      if (msg.contains('akun_kas.kode')) {
        throw DomainValidationException(
          'Kode akun kas "$kode" sudah digunakan.',
        );
      }
      rethrow;
    }
    return (await getAkunKasById(saved.id))!;
  }

  Future<void> arsipkanAkunKas(String id, {String? aktorId}) async {
    await _wajibApj(aktorId, AksiRbac.kelolaAkunKas);
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final updated = await txn.update(
        'akun_kas',
        <String, Object?>{'is_aktif': 0, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      if (updated == 0) {
        throw const DomainValidationException('Akun kas tidak ditemukan.');
      }
      await _enqueueOutbox(txn, id);
    });
  }

  Future<void> aktifkanKembaliAkunKas(String id, {String? aktorId}) async {
    await _wajibApj(aktorId, AksiRbac.kelolaAkunKas);
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final updated = await txn.update(
        'akun_kas',
        <String, Object?>{'is_aktif': 1, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      if (updated == 0) {
        throw const DomainValidationException('Akun kas tidak ditemukan.');
      }
      await _enqueueOutbox(txn, id);
    });
  }

  /// Daftar akun COA aset yang dapat dipetakan (Kas, Bank dan QRIS, dst).
  Future<List<Map<String, Object?>>> listAkunCoaAset() async {
    return _db.query(
      'akun',
      columns: <String>['id', 'kode', 'nama'],
      where: "tipe = 'aset' AND is_aktif = 1",
      orderBy: 'kode ASC',
    );
  }

  Future<void> _enqueueOutbox(DatabaseExecutor txn, String id) async {
    if (!await hasV5SyncSchema(txn)) return;
    final rows = await txn.query(
      'akun_kas',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'akun_kas',
      aggregateId: id,
      eventType: 'akun_kas_upserted',
      payload: <String, Object?>{
        'akun_kas': Map<String, Object?>.from(rows.first),
      },
      now: _clock(),
      uuid: _uuid,
    );
  }

  Future<void> _wajibApj(String? aktorId, AksiRbac aksi) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Master akun kas hanya dapat diubah oleh APJ.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: aksi);
  }
}
