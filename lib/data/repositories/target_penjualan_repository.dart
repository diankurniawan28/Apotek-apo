import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/target_penjualan.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'sync_db_helper.dart';

/// Target penjualan per periode. Realisasi tidak pernah disimpan; selalu
/// dihitung dari transaksi sah periode tersebut dikurangi retur.
class TargetPenjualanRepository {
  TargetPenjualanRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<TargetPenjualan>> listTarget(String periode) async {
    final rows = await _db.query(
      'target_penjualan',
      where: 'periode = ?',
      whereArgs: <Object?>[periode],
      orderBy: "sasaran ASC, petugas_id ASC",
    );
    return rows.map(TargetPenjualan.fromDbMap).toList(growable: false);
  }

  /// Tetapkan target toko (`petugasId` null) atau target petugas.
  /// Hanya APJ. Nilai 0 menghapus target agar tidak ada baris kosong.
  Future<void> setTarget({
    required String periode,
    required SasaranTargetPenjualan sasaran,
    required String aktorId,
    required int nominal,
    String? petugasId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaTargetPenjualan);
    final per = _validPeriode(periode);
    if (nominal < 0) {
      throw const DomainValidationException('Target tidak boleh negatif.');
    }
    if (sasaran == SasaranTargetPenjualan.petugas &&
        (petugasId ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Target petugas wajib memilih petugas.',
      );
    }
    if (sasaran == SasaranTargetPenjualan.toko &&
        (petugasId ?? '').trim().isNotEmpty) {
      throw const DomainValidationException(
        'Target toko tidak boleh memakai petugas.',
      );
    }
    final pid =
        sasaran == SasaranTargetPenjualan.petugas ? petugasId!.trim() : null;
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final state = await getSyncStateInExecutor(_db);
    final existing = await _db.query(
      'target_penjualan',
      where: 'periode = ? AND sasaran = ? AND COALESCE(petugas_id, \'\') = ?',
      whereArgs: <Object?>[per, sasaran.dbValue, pid ?? ''],
      limit: 1,
    );
    if (nominal == 0) {
      if (existing.isNotEmpty) {
        final id = existing.first['id'] as String;
        await _db.transaction((txn) async {
          await txn.delete(
            'target_penjualan',
            where: 'id = ?',
            whereArgs: <Object?>[id],
          );
          await enqueueOutboxEvent(
            txn,
            aggregateType: 'target_penjualan',
            aggregateId: id,
            eventType: 'target_penjualan_deleted',
            payload: <String, Object?>{'id': id, 'periode': per},
            now: now,
            uuid: _uuid,
          );
        });
      }
      return;
    }
    final target = TargetPenjualan(
      id: existing.isEmpty ? _uuid.v4() : existing.first['id'] as String,
      periode: per,
      sasaran: sasaran,
      petugasId: pid,
      nominal: nominal,
      dibuatOleh: aktorId,
      createdAt: existing.isEmpty
          ? nowIso
          : (existing.first['created_at'] as String?) ?? nowIso,
      updatedAt: nowIso,
      sourceDeviceId: state?.deviceId ?? 'local',
    );
    await _db.transaction((txn) async {
      final map = target.toDbMap();
      if (existing.isEmpty) {
        await txn.insert('target_penjualan', map);
      } else {
        map.remove('created_at');
        await txn.update(
          'target_penjualan',
          map,
          where: 'id = ?',
          whereArgs: <Object?>[target.id],
        );
      }
      await enqueueOutboxEvent(
        txn,
        aggregateType: 'target_penjualan',
        aggregateId: target.id,
        eventType: 'target_penjualan_upserted',
        payload: <String, Object?>{'target': target.toDbMap()},
        now: now,
        uuid: _uuid,
      );
    });
  }

  /// Realisasi satu target, dihitung langsung dari transaksi.
  Future<RealisasiTarget> hitungRealisasi(TargetPenjualan target) async {
    final total = await _sumPenjualan(
      periode: target.periode,
      petugasId: target.sasaran == SasaranTargetPenjualan.petugas
          ? target.petugasId
          : null,
    );
    return RealisasiTarget(target: target, realisasi: total);
  }

  /// Semua target periode itu beserta realisasinya.
  Future<List<RealisasiTarget>> listRealisasi(String periode) async {
    final targets = await listTarget(periode);
    final result = <RealisasiTarget>[];
    for (final t in targets) {
      result.add(await hitungRealisasi(t));
    }
    return result;
  }

  /// Total realisasi toko periode itu (untuk tampilan ringkas).
  Future<int> totalRealisasiToko(String periode) async {
    return _sumPenjualan(periode: periode, petugasId: null);
  }

  Future<int> _sumPenjualan({
    required String periode,
    String? petugasId,
  }) async {
    final args = <Object?>[periode];
    var filterPetugas = '';
    if (petugasId != null && petugasId.trim().isNotEmpty) {
      filterPetugas = ' AND t.petugas_id = ?';
      args.add(petugasId.trim());
    }
    final rows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(
        t.total_bayar - COALESCE((
          SELECT SUM(r.total_nilai_retur)
          FROM retur_penjualan r
          WHERE r.transaksi_id = t.id
        ), 0)
      ), 0) AS total
      FROM transaksi t
      WHERE substr(t.waktu_transaksi, 1, 7) = ?
        AND t.status_transaksi IN ('selesai', 'retur_sebagian', 'retur_penuh')
        AND t.status_bayar != 'void'
        $filterPetugas
      ''',
      args,
    );
    final total = rows.isEmpty ? 0 : (rows.first['total'] as int?) ?? 0;
    return total < 0 ? 0 : total;
  }

  Future<Pengguna> _wajibAktor(String? aktorId, AksiRbac aksi) async {
    if (!await hasActivePenggunaInExecutor(_db)) {
      return Pengguna(
        id: aktorId ?? 'sistem',
        nama: 'Sistem',
        peran: PeranPengguna.apj,
        pinHash: '',
        pinSalt: '',
        pinIterations: 0,
        createdAt: _clock().toUtc().toIso8601String(),
        updatedAt: _clock().toUtc().toIso8601String(),
      );
    }
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Pilih petugas yang sedang login sebelum mengatur target.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: aksi, now: _clock());
    return aktor;
  }

  String _validPeriode(String raw) {
    final value = raw.trim();
    final match = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(value);
    if (match == null) {
      throw const DomainValidationException(
        'Periode target harus format YYYY-MM.',
      );
    }
    final bulan = int.parse(match.group(2)!);
    if (bulan < 1 || bulan > 12) {
      throw const DomainValidationException('Bulan periode tidak valid.');
    }
    return value;
  }
}
