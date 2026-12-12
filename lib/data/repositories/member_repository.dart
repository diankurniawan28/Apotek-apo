import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/member.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'sync_db_helper.dart';

/// Member dan poin. Saldo poin selalu SUM mutasi; tidak ada kolom saldo.
/// Earn idempoten per transaksi, redeem tidak boleh melebihi saldo.
class MemberRepository {
  MemberRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<MemberDenganSaldo>> listMember({
    String? cari,
    bool hanyaAktif = true,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (hanyaAktif) where.add('m.aktif = 1');
    if (cari != null && cari.trim().isNotEmpty) {
      where.add('(m.nama LIKE ? OR m.telepon LIKE ?)');
      final q = '%${cari.trim()}%';
      args.addAll(<Object?>[q, q]);
    }
    final rows = await _db.rawQuery(
      '''
      SELECT m.*, COALESCE((
        SELECT SUM(CASE WHEN mp.tipe = 'redeem' THEN -mp.poin ELSE mp.poin END)
        FROM member_poin_mutasi mp
        WHERE mp.member_id = m.id
      ), 0) AS saldo_poin
      FROM member m
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY m.nama COLLATE NOCASE ASC
      ''',
      args,
    );
    return rows
        .map(
          (row) => MemberDenganSaldo(
            member: Member.fromDbMap(row),
            saldoPoin: (row['saldo_poin'] as int?) ?? 0,
          ),
        )
        .toList(growable: false);
  }

  Future<Member?> getMember(String id) async {
    final rows = await _db.query(
      'member',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Member.fromDbMap(rows.first);
  }

  Future<List<MemberPoinMutasi>> listMutasi(String memberId) async {
    final rows = await _db.query(
      'member_poin_mutasi',
      where: 'member_id = ?',
      whereArgs: <Object?>[memberId],
      orderBy: 'waktu DESC, id ASC',
    );
    return rows.map(MemberPoinMutasi.fromDbMap).toList(growable: false);
  }

  /// Saldo = SUM mutasi, dihitung saat dibaca.
  Future<int> saldoPoin(String memberId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(
        CASE WHEN tipe = 'redeem' THEN -poin ELSE poin END
      ), 0) AS saldo
      FROM member_poin_mutasi
      WHERE member_id = ?
      ''',
      <Object?>[memberId],
    );
    return rows.isEmpty ? 0 : (rows.first['saldo'] as int?) ?? 0;
  }

  Future<Member> simpanMember({
    String? id,
    required String nama,
    String? telepon,
    String? tanggalDaftar,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaMemberPoin);
    final cleanNama = nama.trim();
    if (cleanNama.isEmpty) {
      throw const DomainValidationException('Nama member wajib diisi.');
    }
    final teleponBersih = telepon?.trim();
    if (teleponBersih != null &&
        teleponBersih.isNotEmpty &&
        teleponBersih.replaceAll(RegExp(r'[^0-9+]'), '').length < 8) {
      throw const DomainValidationException(
        'Nomor telepon member terlalu pendek.',
      );
    }
    final existing = id == null ? null : await getMember(id);
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final state = await getSyncStateInExecutor(_db);
    final tgl = (tanggalDaftar ?? '').trim().isNotEmpty
        ? tanggalDaftar!.trim()
        : nowIso.substring(0, 10);
    final member = Member(
      id: existing?.id ?? _uuid.v4(),
      nama: cleanNama,
      telepon: teleponBersih,
      tanggalDaftar: existing?.tanggalDaftar ?? tgl,
      aktif: existing?.aktif ?? true,
      createdAt: existing?.createdAt ?? nowIso,
      updatedAt: nowIso,
      sourceDeviceId: state?.deviceId ?? 'local',
    );
    await _db.transaction((txn) async {
      final map = member.toDbMap();
      if (existing == null) {
        await txn.insert('member', map);
      } else {
        map.remove('created_at');
        await txn.update(
          'member',
          map,
          where: 'id = ?',
          whereArgs: <Object?>[member.id],
        );
      }
      await _enqueueMemberOutbox(txn, member.id);
    });
    return (await getMember(member.id))!;
  }

  Future<void> nonaktifkanMember({
    required String memberId,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaMemberPoin);
    final now = _clock();
    await _db.transaction((txn) async {
      final updated = await txn.update(
        'member',
        <String, Object?>{
          'aktif': 0,
          'updated_at': now.toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[memberId],
      );
      if (updated == 0) {
        throw const DomainValidationException('Member tidak ditemukan.');
      }
      await _enqueueMemberOutbox(txn, memberId);
    });
  }

  /// Earn poin, idempoten per transaksi: menekan dua kali atau menerima
  /// event sync ganda tidak menambah poin lagi.
  Future<MemberPoinMutasi> catatEarn({
    required String memberId,
    required int poin,
    required String rujukanTransaksiId,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaMemberPoin);
    if (poin <= 0) {
      throw const DomainValidationException('Poin earn harus lebih dari 0.');
    }
    final rujukan = rujukanTransaksiId.trim();
    if (rujukan.isEmpty) {
      throw const DomainValidationException(
        'Rujukan transaksi wajib diisi untuk poin earn.',
      );
    }
    final existing = await _cariEarnByRujukan(rujukan);
    if (existing != null) return existing;
    try {
      return await _catatMutasi(
        memberId: memberId,
        tipe: TipePoinMutasi.earn,
        poin: poin,
        rujukanTransaksiId: rujukan,
        alasan: null,
        aktorId: aktorId,
      );
    } on DatabaseException catch (e) {
      if (e.toString().contains('UNIQUE')) {
        final ulang = await _cariEarnByRujukan(rujukan);
        if (ulang != null) return ulang;
      }
      rethrow;
    }
  }

  /// Tukar poin. Ditolak bila melebihi saldo saat ini. Alasan wajib.
  Future<MemberPoinMutasi> redeem({
    required String memberId,
    required int poin,
    required String alasan,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.kelolaMemberPoin);
    if (poin <= 0) {
      throw const DomainValidationException('Poin redeem harus lebih dari 0.');
    }
    final alasanBersih = alasan.trim();
    if (alasanBersih.isEmpty) {
      throw const DomainValidationException('Alasan redeem wajib diisi.');
    }
    final saldo = await saldoPoin(memberId);
    if (poin > saldo) {
      throw DomainValidationException(
        'Redeem ditolak: poin diminta $poin melebihi saldo $saldo.',
      );
    }
    return _catatMutasi(
      memberId: memberId,
      tipe: TipePoinMutasi.redeem,
      poin: poin,
      alasan: alasanBersih,
      aktorId: aktorId,
    );
  }

  /// Koreksi poin oleh APJ dengan alasan wajib. Koreksi menambah poin;
  /// koreksi turun dilakukan lewat redeem beralasan.
  Future<MemberPoinMutasi> koreksi({
    required String memberId,
    required int poin,
    required String alasan,
    required String aktorId,
  }) async {
    await _wajibAktor(aktorId, AksiRbac.koreksiPoinMember);
    if (poin <= 0) {
      throw const DomainValidationException('Poin koreksi harus lebih dari 0.');
    }
    final alasanBersih = alasan.trim();
    if (alasanBersih.isEmpty) {
      throw const DomainValidationException('Alasan koreksi wajib diisi.');
    }
    return _catatMutasi(
      memberId: memberId,
      tipe: TipePoinMutasi.koreksi,
      poin: poin,
      alasan: alasanBersih,
      aktorId: aktorId,
    );
  }

  Future<MemberPoinMutasi> _catatMutasi({
    required String memberId,
    required TipePoinMutasi tipe,
    required int poin,
    String? rujukanTransaksiId,
    String? alasan,
    required String aktorId,
  }) async {
    if (await getMember(memberId) == null) {
      throw const DomainValidationException('Member tidak ditemukan.');
    }
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final state = await getSyncStateInExecutor(_db);
    final mutasi = MemberPoinMutasi(
      id: _uuid.v4(),
      memberId: memberId,
      tipe: tipe,
      poin: poin,
      rujukanTransaksiId: rujukanTransaksiId,
      alasan: alasan,
      dibuatOleh: aktorId,
      waktu: nowIso,
      createdAt: nowIso,
      sourceDeviceId: state?.deviceId ?? 'local',
    );
    await _db.transaction((txn) async {
      await txn.insert('member_poin_mutasi', mutasi.toDbMap());
      await enqueueOutboxEvent(
        txn,
        aggregateType: 'member_poin_mutasi',
        aggregateId: mutasi.id,
        eventType: 'member_poin_recorded',
        payload: <String, Object?>{'mutasi': mutasi.toDbMap()},
        now: now,
        uuid: _uuid,
      );
    });
    return mutasi;
  }

  Future<MemberPoinMutasi?> _cariEarnByRujukan(String rujukan) async {
    final rows = await _db.query(
      'member_poin_mutasi',
      where: "tipe = 'earn' AND rujukan_transaksi_id = ?",
      whereArgs: <Object?>[rujukan],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MemberPoinMutasi.fromDbMap(rows.first);
  }

  Future<void> _enqueueMemberOutbox(DatabaseExecutor txn, String id) async {
    if (!await hasV5SyncSchema(txn)) return;
    final rows = await txn.query(
      'member',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'member',
      aggregateId: id,
      eventType: 'member_upserted',
      payload: <String, Object?>{
        'member': Map<String, Object?>.from(rows.first),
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
        'Pilih petugas yang sedang login sebelum mengubah member/poin.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: aksi, now: _clock());
    return aktor;
  }
}
