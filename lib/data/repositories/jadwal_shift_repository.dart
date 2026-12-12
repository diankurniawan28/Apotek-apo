import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/jadwal_kerja.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'sync_db_helper.dart';

/// Jadwal kerja petugas. Satu petugas satu shift per hari; shift yang sama
/// tidak boleh diisi dua orang dengan peran yang sama. Jadwal final hanya
/// berubah lewat revisi berjejak.
class JadwalShiftRepository {
  JadwalShiftRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<JadwalShift>> listJadwal({
    String? tanggalAwal,
    String? tanggalAkhir,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (tanggalAwal != null) {
      where.add('tanggal >= ?');
      args.add(tanggalAwal);
    }
    if (tanggalAkhir != null) {
      where.add('tanggal <= ?');
      args.add(tanggalAkhir);
    }
    final rows = await _db.query(
      'jadwal_shift',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'tanggal ASC, shift_id ASC, petugas_id ASC',
    );
    return rows.map(JadwalShift.fromDbMap).toList(growable: false);
  }

  Future<JadwalShift?> getJadwal(String id) async {
    final rows = await _db.query(
      'jadwal_shift',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return JadwalShift.fromDbMap(rows.first);
  }

  Future<List<RevisiJadwalShift>> listRevisi(String jadwalId) async {
    final rows = await _db.query(
      'jadwal_shift_revisi',
      where: 'jadwal_id = ?',
      whereArgs: <Object?>[jadwalId],
      orderBy: 'waktu ASC, id ASC',
    );
    return rows.map(RevisiJadwalShift.fromDbMap).toList(growable: false);
  }

  /// Simpan draf jadwal. Bila baris sudah final, perubahan harus lewat
  /// [revisiJadwal] agar ada jejak.
  Future<JadwalShift> simpanJadwal({
    String? id,
    required String tanggal,
    required String shiftId,
    required String petugasId,
    required String aktorId,
    String? catatan,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaJadwal);
    final tgl = _validTanggal(tanggal);
    final shift = shiftId.trim();
    final petugas = petugasId.trim();
    if (shift.isEmpty || petugas.isEmpty) {
      throw const DomainValidationException(
        'Shift dan petugas jadwal wajib dipilih.',
      );
    }
    final existingById = id == null ? null : await getJadwal(id);
    if (existingById != null && existingById.status == StatusJadwalShift.finalJadwal) {
      throw const DomainValidationException(
        'Jadwal ini sudah final. Perubahan harus lewat revisi berjejak.',
      );
    }
    await _pastikanTidakBentrok(
      tanggal: tgl,
      shiftId: shift,
      petugasId: petugas,
      excludeId: id,
    );
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final state = await getSyncStateInExecutor(_db);
    final jadwal = JadwalShift(
      id: (id == null || id.trim().isEmpty) ? _uuid.v4() : id,
      tanggal: tgl,
      shiftId: shift,
      petugasId: petugas,
      status: StatusJadwalShift.draf,
      dibuatOleh: aktorId,
      catatan: catatan,
      createdAt: existingById?.createdAt ?? nowIso,
      updatedAt: nowIso,
      sourceDeviceId: state?.deviceId ?? 'local',
    );
    await _db.transaction((txn) async {
      final map = jadwal.toDbMap();
      if (existingById == null) {
        await txn.insert('jadwal_shift', map);
      } else {
        map.remove('created_at');
        await txn.update(
          'jadwal_shift',
          map,
          where: 'id = ?',
          whereArgs: <Object?>[jadwal.id],
        );
      }
      await _enqueueOutbox(txn, jadwal.id);
    });
    return (await getJadwal(jadwal.id))!;
  }

  /// Setujui jadwal draf menjadi final. Hanya APJ.
  Future<JadwalShift> setujuiJadwal({
    required String jadwalId,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.setujuiJadwal);
    final existing = await getJadwal(jadwalId);
    if (existing == null) {
      throw const DomainValidationException('Jadwal tidak ditemukan.');
    }
    if (existing.status == StatusJadwalShift.finalJadwal) {
      return existing;
    }
    final now = _clock();
    await _db.transaction((txn) async {
      await txn.update(
        'jadwal_shift',
        <String, Object?>{
          'status': StatusJadwalShift.finalJadwal.dbValue,
          'disetujui_oleh': aktorId,
          'updated_at': now.toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[jadwalId],
      );
      await _catatRevisi(
        txn,
        jadwal: existing,
        statusSesudah: StatusJadwalShift.finalJadwal,
        catatan: 'Disetujui final',
        aktorId: aktorId,
      );
      await _enqueueOutbox(txn, jadwalId);
    });
    return (await getJadwal(jadwalId))!;
  }

  /// Revisi jadwal yang sudah final: menyimpan riwayat lebih dulu, baru
  /// memperbarui baris. Riwayat tidak pernah ditimpa.
  Future<JadwalShift> revisiJadwal({
    required String jadwalId,
    required String aktorId,
    String? shiftId,
    String? petugasId,
    String? catatan,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaJadwal);
    final existing = await getJadwal(jadwalId);
    if (existing == null) {
      throw const DomainValidationException('Jadwal tidak ditemukan.');
    }
    if (existing.status != StatusJadwalShift.finalJadwal) {
      throw const DomainValidationException(
        'Hanya jadwal final yang direvisi lewat jalur ini. '
        'Jadwal draf ubah langsung lewat simpan.',
      );
    }
    final alasan = catatan?.trim() ?? '';
    if (alasan.isEmpty) {
      throw const DomainValidationException(
        'Alasan revisi jadwal final wajib diisi.',
      );
    }
    final shiftBaru = (shiftId ?? existing.shiftId).trim();
    final petugasBaru = (petugasId ?? existing.petugasId).trim();
    await _pastikanTidakBentrok(
      tanggal: existing.tanggal,
      shiftId: shiftBaru,
      petugasId: petugasBaru,
      excludeId: existing.id,
    );
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    await _db.transaction((txn) async {
      await _catatRevisi(
        txn,
        jadwal: existing,
        statusSesudah: StatusJadwalShift.finalJadwal,
        catatan: alasan,
        aktorId: aktorId,
        shiftSesudah: shiftBaru,
        petugasSesudah: petugasBaru,
      );
      await txn.update(
        'jadwal_shift',
        <String, Object?>{
          'shift_id': shiftBaru,
          'petugas_id': petugasBaru,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[existing.id],
      );
      await _enqueueOutbox(txn, existing.id);
    });
    return (await getJadwal(existing.id))!;
  }

  /// Salin jadwal minggu sebelumnya ke minggu tujuan (`tanggalAwal` Senin).
  /// Baris yang bentrok dilewati, bukan menimpa.
  Future<int> salinMingguLalu({
    required String tanggalAwal,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaJadwal);
    final tujuan = DateTime.parse(_validTanggal(tanggalAwal));
    final sumberAwal = tujuan.subtract(const Duration(days: 7));
    final sumberAkhir = sumberAwal.add(const Duration(days: 6));
    final rows = await _db.query(
      'jadwal_shift',
      where: 'tanggal >= ? AND tanggal <= ?',
      whereArgs: <Object?>[
        _fmt(sumberAwal),
        _fmt(sumberAkhir),
      ],
    );
    var disalin = 0;
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final state = await getSyncStateInExecutor(_db);
    for (final row in rows) {
      final asal = JadwalShift.fromDbMap(row);
      final tglAsal = DateTime.parse(asal.tanggal);
      final selisih = tglAsal.difference(sumberAwal).inDays;
      final tglBaru = _fmt(sumberAwal.add(Duration(days: selisih + 7)));
      final sudahAda = await _db.query(
        'jadwal_shift',
        where: 'tanggal = ? AND petugas_id = ?',
        whereArgs: <Object?>[tglBaru, asal.petugasId],
        limit: 1,
      );
      if (sudahAda.isNotEmpty) continue;
      final bentrok = await _cekBentrokPeran(
        tanggal: tglBaru,
        shiftId: asal.shiftId,
        petugasId: asal.petugasId,
        excludeId: null,
      );
      if (bentrok) continue;
      final baru = JadwalShift(
        id: _uuid.v4(),
        tanggal: tglBaru,
        shiftId: asal.shiftId,
        petugasId: asal.petugasId,
        status: StatusJadwalShift.draf,
        dibuatOleh: aktorId,
        catatan: 'Salinan minggu sebelumnya',
        createdAt: nowIso,
        updatedAt: nowIso,
        sourceDeviceId: state?.deviceId ?? 'local',
      );
      await _db.transaction((txn) async {
        await txn.insert('jadwal_shift', baru.toDbMap());
        await _enqueueOutbox(txn, baru.id);
      });
      disalin++;
    }
    return disalin;
  }

  /// Laporan jadwal vs absensi pada rentang tanggal: baris jadwal yang tidak
  /// punya absensi masuk ditandai `adaAbsensiMasuk = false`.
  Future<List<JadwalVsAbsensi>> laporanJadwalVsAbsensi({
    required String tanggalAwal,
    required String tanggalAkhir,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT j.*, COALESCE(p.nama, j.petugas_id) AS nama_petugas,
             a.jam_masuk, a.jam_pulang
      FROM jadwal_shift j
      LEFT JOIN pengguna p ON p.id = j.petugas_id
      LEFT JOIN absensi a
        ON a.petugas_id = j.petugas_id
       AND a.tanggal = j.tanggal
       AND a.shift_id = j.shift_id
      WHERE j.tanggal >= ? AND j.tanggal <= ?
      ORDER BY j.tanggal ASC, j.shift_id ASC, nama_petugas ASC
      ''',
      <Object?>[tanggalAwal, tanggalAkhir],
    );
    return rows.map((row) {
      final jamMasuk = row['jam_masuk'] as String?;
      return JadwalVsAbsensi(
        jadwal: JadwalShift.fromDbMap(row),
        namaPetugas: (row['nama_petugas'] as String?) ?? '-',
        adaAbsensiMasuk: (jamMasuk ?? '').isNotEmpty,
        jamMasuk: jamMasuk,
        jamPulang: row['jam_pulang'] as String?,
      );
    }).toList(growable: false);
  }

  Future<void> _pastikanTidakBentrok({
    required String tanggal,
    required String shiftId,
    required String petugasId,
    String? excludeId,
  }) async {
    final rows = await _db.query(
      'jadwal_shift',
      where: 'tanggal = ? AND petugas_id = ?'
          '${excludeId == null ? '' : ' AND id != ?'}',
      whereArgs: <Object?>[
        tanggal,
        petugasId,
        if (excludeId != null) excludeId,
      ],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      throw const DomainValidationException(
        'Bentrok jadwal: petugas ini sudah punya shift pada tanggal tersebut. '
        'Satu petugas hanya boleh satu shift per hari.',
      );
    }
    if (await _cekBentrokPeran(
      tanggal: tanggal,
      shiftId: shiftId,
      petugasId: petugasId,
      excludeId: excludeId,
    )) {
      throw const DomainValidationException(
        'Bentrok jadwal: shift yang sama sudah diisi petugas lain dengan '
        'peran yang sama pada tanggal tersebut.',
      );
    }
  }

  Future<bool> _cekBentrokPeran({
    required String tanggal,
    required String shiftId,
    required String petugasId,
    String? excludeId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT 1
      FROM jadwal_shift j
      JOIN pengguna p ON p.id = j.petugas_id
      JOIN pengguna baru ON baru.id = ?
      WHERE j.tanggal = ?
        AND j.shift_id = ?
        AND j.petugas_id != ?
        AND p.peran = baru.peran
        ${excludeId == null ? '' : 'AND j.id != ?'}
      LIMIT 1
      ''',
      <Object?>[
        petugasId,
        tanggal,
        shiftId,
        petugasId,
        if (excludeId != null) excludeId,
      ],
    );
    return rows.isNotEmpty;
  }

  Future<void> _catatRevisi(
    DatabaseExecutor txn, {
    required JadwalShift jadwal,
    required StatusJadwalShift statusSesudah,
    required String catatan,
    required String aktorId,
    String? shiftSesudah,
    String? petugasSesudah,
  }) async {
    final now = _clock();
    final state = await getSyncStateInExecutor(txn);
    final revisi = RevisiJadwalShift(
      id: _uuid.v4(),
      jadwalId: jadwal.id,
      tanggal: jadwal.tanggal,
      shiftId: shiftSesudah ?? jadwal.shiftId,
      petugasId: petugasSesudah ?? jadwal.petugasId,
      statusSebelum: jadwal.status.dbValue,
      statusSesudah: statusSesudah.dbValue,
      catatan: catatan,
      diubahOleh: aktorId,
      waktu: now.toUtc().toIso8601String(),
      sourceDeviceId: state?.deviceId ?? 'local',
    );
    await txn.insert('jadwal_shift_revisi', revisi.toDbMap());
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'jadwal_shift_revisi',
      aggregateId: revisi.id,
      eventType: 'jadwal_shift_revisi_recorded',
      payload: <String, Object?>{'revisi': revisi.toDbMap()},
      now: now,
      uuid: _uuid,
    );
  }

  Future<void> _enqueueOutbox(DatabaseExecutor txn, String id) async {
    if (!await hasV5SyncSchema(txn)) return;
    final rows = await txn.query(
      'jadwal_shift',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'jadwal_shift',
      aggregateId: id,
      eventType: 'jadwal_shift_upserted',
      payload: <String, Object?>{
        'jadwal': Map<String, Object?>.from(rows.first),
      },
      now: _clock(),
      uuid: _uuid,
    );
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
        'Pilih petugas yang sedang login sebelum mengubah jadwal.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: aksi, now: _clock());
    return aktor;
  }

  String _validTanggal(String raw) {
    final value = raw.trim();
    if (value.length != 10 || DateTime.tryParse(value) == null) {
      throw const DomainValidationException(
        'Tanggal jadwal harus format YYYY-MM-DD.',
      );
    }
    return value;
  }

  String _fmt(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }
}
