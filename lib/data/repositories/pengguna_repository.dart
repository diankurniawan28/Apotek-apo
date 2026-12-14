import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/pin_hasher.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'sync_db_helper.dart';

class PenggunaRepository {
  PenggunaRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
    Random? random,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now,
        _random = random;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;
  final Random? _random;

  Database get _db => _appDb.db;

  static const int maxPinFailedAttempts = 5;
  static const Duration pinLockoutDuration = Duration(minutes: 5);

  Future<List<Pengguna>> listPengguna({bool hanyaAktif = false}) async {
    final rows = await _db.query(
      'pengguna',
      where: hanyaAktif ? 'is_aktif = 1' : null,
      orderBy: 'is_aktif DESC, nama COLLATE NOCASE ASC',
    );
    return rows.map(Pengguna.fromDbMap).toList(growable: false);
  }

  Future<Pengguna?> getPenggunaById(String id) async {
    return loadPenggunaInExecutor(_db, id);
  }

  Future<Pengguna> buatPengguna({
    required String nama,
    required PeranPengguna peran,
    required String pin,
    String? nomorSipa,
    String? sipaKadaluarsa,
    bool delegasiTerimaNpp = false,
    String? aktorId,
    int? pinIterationsOverride,
  }) async {
    final cleanNama = nama.trim();
    if (cleanNama.isEmpty) {
      throw const DomainValidationException('Nama pengguna wajib diisi.');
    }
    if (peran == PeranPengguna.apj && (nomorSipa ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Nomor SIPA wajib diisi untuk peran APJ / Apoteker.',
      );
    }
    if ((sipaKadaluarsa ?? '').trim().isNotEmpty) {
      try {
        parseStrictIsoDate(
          sipaKadaluarsa!,
          fieldLabel: 'Masa berlaku SIPA',
        );
      } on FormatException catch (e) {
        throw DomainValidationException(e.message);
      }
    }

    final hashRecord = PinHasher.hashPin(
      pin,
      iterations: pinIterationsOverride ?? PinHasher.defaultIterations,
      random: _random,
    );
    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();
    final newId = _uuid.v4();

    await _db.transaction((txn) async {
      Pengguna? aktor;
      if (aktorId != null) {
        aktor = await loadPenggunaInExecutor(txn, aktorId);
        if (aktor == null) {
          throw const DomainValidationException(
            'Pengguna pembuat akun tidak ditemukan.',
          );
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.finalisasiSelisihAtauVoidTerkendali,
          now: now,
        );
      }
      final state = await getSyncStateInExecutor(txn);
      final user = Pengguna(
        id: newId,
        nama: cleanNama,
        peran: peran,
        pinHash: hashRecord.hashHex,
        pinSalt: hashRecord.saltHex,
        pinIterations: hashRecord.iterations,
        nomorSipa: nomorSipa,
        sipaKadaluarsa: sipaKadaluarsa,
        delegasiTerimaNpp:
            peran == PeranPengguna.apotekerPendamping && delegasiTerimaNpp,
        isAktif: true,
        createdAt: nowUtcIso,
        updatedAt: nowUtcIso,
        sourceDeviceId: state?.deviceId ?? 'local',
      );
      await txn.insert('pengguna', user.toDbMap());

      final auditEntry = await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'pengguna_dibuat',
        entitas: 'pengguna',
        entitasId: user.id,
        aktor: aktor ?? user,
        detail: <String, Object?>{
          'nama': user.nama,
          'peran': user.peran.dbValue,
          'nomor_sipa': user.nomorSipa,
          'delegasi_terima_npp': user.delegasiTerimaNpp,
        },
        uuid: _uuid,
        enqueueOutbox: false,
      );

      if (await hasV5SyncSchema(txn)) {
        // Event pengguna wajib mendahului audit-nya agar perangkat penerima
        // memuat baris pengguna sebelum audit yang merujuk aktor tersebut.
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pengguna',
          aggregateId: user.id,
          eventType: 'pengguna_upserted',
          payload: <String, Object?>{'pengguna': user.toDbMap(forSync: true)},
          now: now,
          uuid: _uuid,
        );
        if (auditEntry != null) {
          await enqueueOutboxEvent(
            txn,
            aggregateType: 'audit_apotek',
            aggregateId: auditEntry.id,
            eventType: 'audit_apotek_recorded',
            payload: <String, Object?>{'audit_apotek': auditEntry.toDbMap()},
            now: now,
            uuid: _uuid,
          );
        }
      }
    });

    return (await getPenggunaById(newId))!;
  }

  Future<Pengguna> ubahPengguna({
    required String penggunaId,
    String? nama,
    PeranPengguna? peran,
    String? nomorSipa,
    bool clearNomorSipa = false,
    String? sipaKadaluarsa,
    bool clearSipaKadaluarsa = false,
    bool? delegasiTerimaNpp,
    bool? isAktif,
    String? pinBaru,
    String? aktorId,
  }) async {
    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();
    PinHashRecord? newHash;
    if (pinBaru != null && pinBaru.isNotEmpty) {
      newHash = PinHasher.hashPin(pinBaru, random: _random);
    }
    if (!clearSipaKadaluarsa && (sipaKadaluarsa ?? '').trim().isNotEmpty) {
      try {
        parseStrictIsoDate(
          sipaKadaluarsa!,
          fieldLabel: 'Masa berlaku SIPA',
        );
      } on FormatException catch (e) {
        throw DomainValidationException(e.message);
      }
    }

    await _db.transaction((txn) async {
      final existing = await loadPenggunaInExecutor(txn, penggunaId);
      if (existing == null) {
        throw const DomainValidationException('Pengguna tidak ditemukan.');
      }
      Pengguna? aktor;
      if (aktorId != null) {
        aktor = await loadPenggunaInExecutor(txn, aktorId);
        if (aktor == null) {
          throw const DomainValidationException('Aktor otorisasi tidak ditemukan.');
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.finalisasiSelisihAtauVoidTerkendali,
          now: now,
        );
      }

      final nextNama = (nama ?? existing.nama).trim();
      if (nextNama.isEmpty) {
        throw const DomainValidationException('Nama pengguna wajib diisi.');
      }
      final nextPeran = peran ?? existing.peran;
      final nextSipa = clearNomorSipa ? null : (nomorSipa ?? existing.nomorSipa);
      if (nextPeran == PeranPengguna.apj && (nextSipa ?? '').trim().isEmpty) {
        throw const DomainValidationException(
          'Nomor SIPA wajib diisi untuk peran APJ / Apoteker.',
        );
      }

      final updated = existing.copyWith(
        nama: nextNama,
        peran: nextPeran,
        pinHash: newHash?.hashHex,
        pinSalt: newHash?.saltHex,
        pinIterations: newHash?.iterations,
        nomorSipa: nextSipa,
        clearNomorSipa: clearNomorSipa,
        sipaKadaluarsa: sipaKadaluarsa,
        clearSipaKadaluarsa: clearSipaKadaluarsa,
        delegasiTerimaNpp: nextPeran == PeranPengguna.apotekerPendamping
            ? (delegasiTerimaNpp ?? existing.delegasiTerimaNpp)
            : false,
        isAktif: isAktif ?? existing.isAktif,
        pinFailedCount: newHash != null ? 0 : existing.pinFailedCount,
        clearPinLockedUntil: newHash != null,
        updatedAt: nowUtcIso,
      );

      await txn.update(
        'pengguna',
        updated.toDbMap(),
        where: 'id = ?',
        whereArgs: <Object?>[penggunaId],
      );

      if (existing.peran != updated.peran) {
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: 'perubahan_peran_pengguna',
          entitas: 'pengguna',
          entitasId: updated.id,
          aktor: aktor,
          detail: <String, Object?>{
            'nama': updated.nama,
            'peran_lama': existing.peran.dbValue,
            'peran_baru': updated.peran.dbValue,
          },
          uuid: _uuid,
        );
      } else {
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: existing.isAktif != updated.isAktif
              ? (updated.isAktif
                  ? 'aktivasi_pengguna'
                  : 'nonaktifkan_pengguna')
              : 'ubah_pengguna',
          entitas: 'pengguna',
          entitasId: updated.id,
          aktor: aktor,
          detail: <String, Object?>{
            'nama': updated.nama,
            'is_aktif': updated.isAktif,
            'pin_diubah': newHash != null,
          },
          uuid: _uuid,
        );
      }

      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pengguna',
          aggregateId: updated.id,
          eventType: 'pengguna_upserted',
          payload: <String, Object?>{'pengguna': updated.toDbMap(forSync: true)},
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getPenggunaById(penggunaId))!;
  }

  Future<AksesLaporan> verifikasiAksesLaporan({
    required String penggunaId,
    required String pin,
  }) async {
    final pengguna = await verifikasiPin(penggunaId: penggunaId, pin: pin);
    return AksesLaporan._(_db, pengguna.id, pengguna.pinHash);
  }

  /// Memverifikasi PIN 6 digit pengguna dengan kunci lokal 5 menit setelah 5 kali salah.
  /// Kunci hanya berlaku per pengguna (tidak mengunci seluruh aplikasi).
  Future<Pengguna> verifikasiPin({
    required String penggunaId,
    required String pin,
  }) async {
    final now = _clock();
    final nowUtc = now.toUtc();
    final user = await getPenggunaById(penggunaId);
    if (user == null) {
      throw const DomainValidationException('Pengguna tidak ditemukan.');
    }
    if (!user.isAktif) {
      throw DomainValidationException(
        'Akun ${user.nama} sedang nonaktif. Hubungi APJ untuk aktivasi.',
      );
    }

    if (user.pinLockedUntil != null) {
      final lockedUntil = DateTime.tryParse(user.pinLockedUntil!)?.toUtc();
      if (lockedUntil != null && lockedUntil.isAfter(nowUtc)) {
        final remainingSec = lockedUntil.difference(nowUtc).inSeconds;
        final remainingMin = (remainingSec / 60).ceil().clamp(1, 5);
        throw DomainValidationException(
          'PIN akun ${user.nama} terkunci sementara setelah $maxPinFailedAttempts kali salah. Coba lagi dalam $remainingMin menit.',
        );
      }
    }

    final ok = PinHasher.verifyPin(
      pin: pin,
      expectedHashHex: user.pinHash,
      saltHex: user.pinSalt,
      iterations: user.pinIterations,
    );

    if (!ok) {
      final lockedExpired = user.pinLockedUntil != null &&
          (DateTime.tryParse(user.pinLockedUntil!)?.toUtc().isBefore(nowUtc) ??
              true);
      final nextCount = lockedExpired ? 1 : (user.pinFailedCount + 1);
      final lockedUntilIso = nextCount >= maxPinFailedAttempts
          ? nowUtc.add(pinLockoutDuration).toIso8601String()
          : null;
      await _db.update(
        'pengguna',
        <String, Object?>{
          'pin_failed_count': nextCount,
          'pin_locked_until': lockedUntilIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[penggunaId],
      );
      if (lockedUntilIso != null) {
        throw DomainValidationException(
          'PIN salah $maxPinFailedAttempts kali. Akun ${user.nama} dikunci selama 5 menit.',
        );
      }
      final sisa = maxPinFailedAttempts - nextCount;
      throw DomainValidationException(
        'PIN salah untuk ${user.nama}. Sisa percobaan sebelum kunci 5 menit: $sisa kali.',
      );
    }

    if (user.pinFailedCount != 0 || user.pinLockedUntil != null) {
      await _db.update(
        'pengguna',
        const <String, Object?>{
          'pin_failed_count': 0,
          'pin_locked_until': null,
        },
        where: 'id = ?',
        whereArgs: <Object?>[penggunaId],
      );
    }
    return (await getPenggunaById(penggunaId))!;
  }

  Future<List<AuditApotekEntry>> listAuditLogs({int limit = 100}) async {
    final rows = await _db.query(
      'audit_apotek',
      orderBy: 'waktu DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(AuditApotekEntry.fromDbMap).toList(growable: false);
  }
}

class AksesLaporan {
  const AksesLaporan._(this._db, this._penggunaId, this._pinHash);

  final Database _db;
  final String _penggunaId;
  final String _pinHash;

  Future<void> wajibBerwenang(Database db, AksiRbac aksi) async {
    await aktorBerwenang(db, aksi);
  }

  Future<Pengguna> aktorBerwenang(
    Database db, AksiRbac aksi, {DatabaseExecutor? executor}
  ) async {
    final pengguna =
        identical(db, _db)
            ? await loadPenggunaInExecutor(executor ?? db, _penggunaId)
            : null;
    if (pengguna == null || pengguna.pinHash != _pinHash) {
      throw const AuthorizationException('Verifikasi ulang PIN petugas.');
    }
    RbacEvaluator.assertAllowed(aktor: pengguna, aksi: aksi);
    return pengguna;
  }
}
