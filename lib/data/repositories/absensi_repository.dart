import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/absensi.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'sync_db_helper.dart';

/// Absensi petugas per tanggal dan shift. Satu baris per
/// (petugas, tanggal, shift); koreksi hanya oleh APJ dengan alasan wajib.
class AbsensiRepository {
  AbsensiRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<Absensi>> listAbsensi({
    String? bulan,
    String? petugasId,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (bulan != null && bulan.trim().isNotEmpty) {
      where.add('tanggal LIKE ?');
      args.add('${bulan.trim()}-%');
    }
    if (petugasId != null && petugasId.trim().isNotEmpty) {
      where.add('petugas_id = ?');
      args.add(petugasId.trim());
    }
    final rows = await _db.query(
      'absensi',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'tanggal DESC, shift_id ASC, jam_masuk ASC',
    );
    return rows.map(Absensi.fromDbMap).toList(growable: false);
  }

  Future<Absensi?> getAbsensi({
    required String petugasId,
    required String tanggal,
    required String shiftId,
  }) async {
    final rows = await _db.query(
      'absensi',
      where: 'petugas_id = ? AND tanggal = ? AND shift_id = ?',
      whereArgs: <Object?>[petugasId, tanggal, shiftId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Absensi.fromDbMap(rows.first);
  }

  /// Catat jam masuk. Tanggal masa depan ditolak dan absen dobel ditolak.
  Future<Absensi> catatMasuk({
    required String petugasId,
    required String tanggal,
    required String shiftId,
    required String aktorId,
    String? jamMasuk,
    String? catatan,
  }) async {
    await _wajibAktor(
      aktorId,
      AksiRbac.absenSendiri,
      targetPetugasId: petugasId,
    );
    final tgl = _validTanggal(tanggal);
    final shift = shiftId.trim();
    if (shift.isEmpty) {
      throw const DomainValidationException('Shift wajib dipilih.');
    }
    final now = _clock();
    final isoMasuk = (jamMasuk?.trim().isNotEmpty ?? false)
        ? _validJam(jamMasuk!.trim(), 'Jam masuk')
        : now.toUtc().toIso8601String();
    final existing = await getAbsensi(
      petugasId: petugasId,
      tanggal: tgl,
      shiftId: shift,
    );
    if (existing != null) {
      throw const DomainValidationException(
        'Absensi untuk petugas, tanggal, dan shift ini sudah ada. '
        'Gunakan koreksi bila perlu diperbaiki.',
      );
    }
    final stateDevice = await getSyncStateInExecutor(_db);
    final absensi = Absensi(
      id: _uuid.v4(),
      petugasId: petugasId,
      tanggal: tgl,
      shiftId: shift,
      jamMasuk: isoMasuk,
      catatan: catatan,
      deviceId: stateDevice?.deviceId ?? 'local',
      createdAt: now.toUtc().toIso8601String(),
      updatedAt: now.toUtc().toIso8601String(),
      sourceDeviceId: stateDevice?.deviceId ?? 'local',
    );
    try {
      await _db.transaction((txn) async {
        await txn.insert('absensi', absensi.toDbMap());
        await _enqueueOutbox(txn, absensi.id);
      });
    } on DatabaseException catch (e) {
      if (e.toString().contains('UNIQUE')) {
        throw const DomainValidationException(
          'Absensi ganda ditolak: petugas ini sudah absen pada tanggal '
          'dan shift yang sama.',
        );
      }
      rethrow;
    }
    return (await _getById(absensi.id))!;
  }

  /// Catat jam pulang. Tidak boleh lebih awal dari jam masuk.
  Future<Absensi> catatPulang({
    required String petugasId,
    required String tanggal,
    required String shiftId,
    required String aktorId,
    String? jamPulang,
  }) async {
    await _wajibAktor(
      aktorId,
      AksiRbac.absenSendiri,
      targetPetugasId: petugasId,
    );
    final existing = await getAbsensi(
      petugasId: petugasId,
      tanggal: _validTanggal(tanggal),
      shiftId: shiftId.trim(),
    );
    if (existing == null) {
      throw const DomainValidationException(
        'Belum ada absensi masuk untuk petugas, tanggal, dan shift ini.',
      );
    }
    if (existing.sudahPulang) {
      throw const DomainValidationException(
        'Jam pulang sudah tercatat. Perubahan hanya lewat koreksi APJ.',
      );
    }
    final now = _clock();
    final isoPulang = (jamPulang?.trim().isNotEmpty ?? false)
        ? _validJam(jamPulang!.trim(), 'Jam pulang')
        : now.toUtc().toIso8601String();
    final masuk = DateTime.tryParse(existing.jamMasuk ?? '');
    final pulang = DateTime.tryParse(isoPulang);
    if (masuk == null || pulang == null) {
      throw const DomainValidationException(
        'Jam masuk/pulang tidak dapat dibaca sebagai waktu yang sah.',
      );
    }
    if (pulang.isBefore(masuk)) {
      throw const DomainValidationException(
        'Jam pulang tidak boleh lebih awal dari jam masuk.',
      );
    }
    final updated = Absensi(
      id: existing.id,
      petugasId: existing.petugasId,
      tanggal: existing.tanggal,
      shiftId: existing.shiftId,
      jamMasuk: existing.jamMasuk,
      jamPulang: isoPulang,
      catatan: existing.catatan,
      koreksiOleh: existing.koreksiOleh,
      alasanKoreksi: existing.alasanKoreksi,
      deviceId: existing.deviceId,
      createdAt: existing.createdAt,
      updatedAt: now.toUtc().toIso8601String(),
      sourceDeviceId: existing.sourceDeviceId,
      syncedAt: existing.syncedAt,
    );
    await _db.transaction((txn) async {
      await txn.update(
        'absensi',
        updated.toDbMap(),
        where: 'id = ?',
        whereArgs: <Object?>[updated.id],
      );
      await _enqueueOutbox(txn, updated.id);
    });
    return (await _getById(updated.id))!;
  }

  /// Koreksi absensi: hanya APJ, alasan wajib, jejak koreksi disimpan.
  Future<Absensi> koreksiAbsensi({
    required String absensiId,
    required String aktorId,
    required String alasan,
    String? jamMasuk,
    String? jamPulang,
    String? catatan,
  }) async {
    final aktor = await _wajibAktor(aktorId, AksiRbac.koreksiAbsensi);
    final alasanBersih = alasan.trim();
    if (alasanBersih.isEmpty) {
      throw const DomainValidationException(
        'Alasan koreksi absensi wajib diisi.',
      );
    }
    final existing = await _getById(absensiId);
    if (existing == null) {
      throw const DomainValidationException('Baris absensi tidak ditemukan.');
    }
    final masukBersih = (jamMasuk ?? existing.jamMasuk ?? '').trim();
    final pulangBersih = (jamPulang ?? existing.jamPulang ?? '').trim();
    if (masukBersih.isEmpty && pulangBersih.isEmpty) {
      throw const DomainValidationException(
        'Isi minimal jam masuk atau jam pulang pada koreksi.',
      );
    }
    final masuk = masukBersih.isEmpty
        ? null
        : DateTime.tryParse(_validJam(masukBersih, 'Jam masuk'));
    final pulang = pulangBersih.isEmpty
        ? null
        : DateTime.tryParse(_validJam(pulangBersih, 'Jam pulang'));
    if (masuk != null && pulang != null && pulang.isBefore(masuk)) {
      throw const DomainValidationException(
        'Jam pulang tidak boleh lebih awal dari jam masuk.',
      );
    }
    final now = _clock();
    final updated = Absensi(
      id: existing.id,
      petugasId: existing.petugasId,
      tanggal: existing.tanggal,
      shiftId: existing.shiftId,
      jamMasuk: masukBersih.isEmpty ? null : masukBersih,
      jamPulang: pulangBersih.isEmpty ? null : pulangBersih,
      catatan: catatan ?? existing.catatan,
      koreksiOleh: aktor.id,
      alasanKoreksi: alasanBersih,
      deviceId: existing.deviceId,
      createdAt: existing.createdAt,
      updatedAt: now.toUtc().toIso8601String(),
      sourceDeviceId: existing.sourceDeviceId,
      syncedAt: existing.syncedAt,
    );
    await _db.transaction((txn) async {
      await txn.update(
        'absensi',
        updated.toDbMap(),
        where: 'id = ?',
        whereArgs: <Object?>[updated.id],
      );
      await _enqueueOutbox(txn, updated.id);
    });
    return (await _getById(updated.id))!;
  }

  /// Rekap bulanan (format `YYYY-MM`) dari daftar absensi, bukan angka
  /// tersimpan. Menit kerja dihitung dari selisih jam.
  Future<List<RekapAbsensi>> rekapBulanan(String bulan) async {
    final rows = await _db.rawQuery(
      '''
      SELECT a.petugas_id,
             COALESCE(p.nama, a.petugas_id) AS nama,
             COUNT(*) AS jumlah_hari,
             SUM(
               CASE
                 WHEN a.jam_masuk IS NOT NULL AND a.jam_pulang IS NOT NULL
                 THEN CAST(
                   (julianday(a.jam_pulang) - julianday(a.jam_masuk)) * 24 * 60
                   AS INTEGER
                 )
                 ELSE 0
               END
             ) AS total_menit,
             SUM(
               CASE
                 WHEN a.jam_masuk IS NOT NULL
                  AND substr(a.jam_masuk, 12, 2) > '08'
                 THEN 1 ELSE 0
               END
             ) AS terlambat
      FROM absensi a
      LEFT JOIN pengguna p ON p.id = a.petugas_id
      WHERE a.tanggal LIKE ?
      GROUP BY a.petugas_id, p.nama
      ORDER BY nama COLLATE NOCASE ASC
      ''',
      <Object?>['${bulan.trim()}-%'],
    );
    return rows
        .map(
          (row) => RekapAbsensi(
            petugasId: row['petugas_id'] as String,
            namaPetugas: (row['nama'] as String?) ?? '-',
            jumlahHari: (row['jumlah_hari'] as int?) ?? 0,
            totalMenit: (row['total_menit'] as int?) ?? 0,
            jumlahTerlambatMasuk: (row['terlambat'] as int?) ?? 0,
          ),
        )
        .toList(growable: false);
  }

  /// CSV rekap absensi bulanan. Angka menit tetap integer.
  Future<String> eksporCsvBulanan(String bulan) async {
    final rekap = await rekapBulanan(bulan);
    final buffer = StringBuffer(
      'Bulan,Petugas,Hari Hadir,Total Menit,Total Jam,Terlambat Masuk\n',
    );
    for (final r in rekap) {
      final jam = r.totalMenit ~/ 60;
      final menit = r.totalMenit % 60;
      buffer.writeln(
        '$bulan,"${_csv(r.namaPetugas)}",${r.jumlahHari},'
        '${r.totalMenit},$jam jam $menit menit,'
        '${r.jumlahTerlambatMasuk}',
      );
    }
    return buffer.toString();
  }

  Future<Absensi?> _getById(String id) async {
    final rows = await _db.query(
      'absensi',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Absensi.fromDbMap(rows.first);
  }

  Future<void> _enqueueOutbox(DatabaseExecutor txn, String id) async {
    if (!await hasV5SyncSchema(txn)) return;
    final rows = await txn.query(
      'absensi',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'absensi',
      aggregateId: id,
      eventType: 'absensi_upserted',
      payload: <String, Object?>{
        'absensi': Map<String, Object?>.from(rows.first),
      },
      now: _clock(),
      uuid: _uuid,
    );
  }

  Future<Pengguna> _wajibAktor(
    String? aktorId,
    AksiRbac aksi, {
    String? targetPetugasId,
  }) async {
    if (!await hasActivePenggunaInExecutor(_db)) {
      return Pengguna(
        id: aktorId ?? 'sistem',
        nama: 'Sistem',
        peran: PeranPengguna.apj,
        pinHash: '',
        pinSalt: '',
        pinIterations: 0,
        isAktif: true,
        createdAt: _clock().toUtc().toIso8601String(),
        updatedAt: _clock().toUtc().toIso8601String(),
      );
    }
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Pilih petugas yang sedang login sebelum mencatat absensi.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: aksi,
      targetPetugasId: targetPetugasId,
      now: _clock(),
    );
    return aktor;
  }

  String _validTanggal(String raw) {
    final value = raw.trim();
    final parsed = DateTime.tryParse(value);
    if (parsed == null || value.length != 10) {
      throw const DomainValidationException(
        'Tanggal absensi harus format YYYY-MM-DD.',
      );
    }
    final now = _clock();
    final hariIni = DateTime(now.year, now.month, now.day);
    if (parsed.isAfter(hariIni)) {
      throw const DomainValidationException(
        'Tanggal absensi tidak boleh di masa depan.',
      );
    }
    return value;
  }

  String _validJam(String raw, String label) {
    if (DateTime.tryParse(raw) == null) {
      throw DomainValidationException('$label bukan waktu ISO yang sah.');
    }
    return raw;
  }

  String _csv(String value) => value.replaceAll('"', '""');
}
