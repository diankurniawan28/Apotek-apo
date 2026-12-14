import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/shift_kasir.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'pengguna_repository.dart';
import 'sync_db_helper.dart';

class ShiftRepository {
  ShiftRepository(
    this._appDb, {
    PenggunaRepository? penggunaRepository,
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _penggunaRepository = penggunaRepository,
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final PenggunaRepository? _penggunaRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<ShiftKasir?> getShiftAktif() => getShiftAktifInExecutor(_db);

  static Future<ShiftKasir?> getShiftAktifInExecutor(
    DatabaseExecutor executor,
  ) async {
    final state = await getSyncStateInExecutor(executor);
    final localDevice = state?.deviceId ?? 'local';
    final rows = await executor.query(
      'shift_kasir',
      where: "status = 'buka' AND source_device_id = ?",
      whereArgs: <Object?>[localDevice],
      orderBy: 'waktu_buka DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ShiftKasir.fromDbMap(rows.first);
  }

  Future<ShiftKasir?> getShiftById(String shiftId) async {
    final rows = await _db.query(
      'shift_kasir',
      where: 'id = ?',
      whereArgs: <Object?>[shiftId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ShiftKasir.fromDbMap(rows.first);
  }

  Future<List<ShiftKasir>> listShifts({int limit = 50}) async {
    final rows = await _db.query(
      'shift_kasir',
      orderBy: 'waktu_buka DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(ShiftKasir.fromDbMap).toList(growable: false);
  }

  Future<ShiftKasir> bukaShift({
    required String penggunaId,
    required int modalAwal,
    String? apotekerJagaId,
    String? pinVerifikasi,
    String? catatan,
  }) async {
    if (modalAwal < 0) {
      throw const DomainValidationException(
        'Modal awal shift tidak boleh negatif.',
      );
    }

    if (pinVerifikasi != null) {
      final repo = _penggunaRepository ??
          PenggunaRepository(_appDb, uuid: _uuid, clock: _clock);
      await repo.verifikasiPin(penggunaId: penggunaId, pin: pinVerifikasi);
    }

    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();
    final waktuBuka = formatWaktuMutasi(now);

    final createdId = await runWithDocNumberRetry<String>(
      docColumnName: 'nomor_shift',
      () async {
        final shiftId = _uuid.v4();
        await _db.transaction((txn) async {
          final user = await loadPenggunaInExecutor(txn, penggunaId);
          if (user == null) {
            throw const DomainValidationException(
              'Petugas kasir tidak ditemukan.',
            );
          }
          RbacEvaluator.assertAllowed(
            aktor: user,
            aksi: AksiRbac.bukaTutupShift,
            now: now,
            targetShiftOwnerId: user.id,
          );

          Pengguna? apotekerJaga;
          if (apotekerJagaId != null && apotekerJagaId.trim().isNotEmpty) {
            apotekerJaga = await loadPenggunaInExecutor(txn, apotekerJagaId);
            if (apotekerJaga == null ||
                !RbacEvaluator.isPharmacistAuthorizedForShift(
                  apotekerJaga,
                  now,
                )) {
              throw const DomainValidationException(
                'Apoteker jaga harus akun APJ atau Apoteker Pendamping aktif dengan SIPA yang berlaku.',
              );
            }
          }

          final state = await getSyncStateInExecutor(txn);
          final localDevice = state?.deviceId ?? 'local';
          final existingOpen = await txn.query(
            'shift_kasir',
            where: "status = 'buka' AND source_device_id = ?",
            whereArgs: <Object?>[localDevice],
            limit: 1,
          );
          if (existingOpen.isNotEmpty) {
            throw DomainValidationException(
              'Masih ada shift aktif (${existingOpen.first['nomor_shift']}) pada perangkat ini. Tutup shift tersebut sebelum membuka shift baru.',
            );
          }

          final nomorShift = await generateNextFase4DocNumber(
            txn,
            table: 'shift_kasir',
            column: 'nomor_shift',
            prefix: 'SFT',
            date: now,
          );

          final shift = ShiftKasir(
            id: shiftId,
            nomorShift: nomorShift,
            penggunaId: user.id,
            apotekerJagaId: apotekerJaga?.id,
            waktuBuka: waktuBuka,
            modalAwal: modalAwal,
            status: StatusShift.buka,
            catatan: catatan,
            createdAt: nowUtcIso,
            updatedAt: nowUtcIso,
            sourceDeviceId: localDevice,
          );

          await txn.insert('shift_kasir', shift.toDbMap());

          await insertAuditApotekInTxn(
            txn,
            now: now,
            aksi: 'buka_shift',
            entitas: 'shift_kasir',
            entitasId: shift.id,
            aktor: user,
            detail: <String, Object?>{
              'nomor_shift': shift.nomorShift,
              'modal_awal': modalAwal,
              'apoteker_jaga_id': apotekerJaga?.id,
            },
            uuid: _uuid,
          );

          if (await hasV5SyncSchema(txn)) {
            await enqueueOutboxEvent(
              txn,
              aggregateType: 'shift_kasir',
              aggregateId: shift.id,
              eventType: 'shift_opened',
              payload: <String, Object?>{'shift': shift.toDbMap()},
              now: now,
              uuid: _uuid,
            );
          }
        });
        return shiftId;
      },
    );

    return (await getShiftById(createdId))!;
  }

  Future<ShiftRingkasan> hitungRingkasanShift(String shiftId) async {
    return _hitungRingkasanInExecutor(_db, shiftId, _clock());
  }

  Future<ShiftRingkasan> _hitungRingkasanInExecutor(
    DatabaseExecutor executor,
    String shiftId,
    DateTime now,
  ) async {
    final shiftRows = await executor.query(
      'shift_kasir',
      where: 'id = ?',
      whereArgs: <Object?>[shiftId],
      limit: 1,
    );
    if (shiftRows.isEmpty) {
      throw const DomainValidationException('Shift kasir tidak ditemukan.');
    }
    final shift = ShiftKasir.fromDbMap(shiftRows.first);
    final owner = await loadPenggunaInExecutor(executor, shift.penggunaId);
    final apotekerJaga = shift.apotekerJagaId == null
        ? null
        : await loadPenggunaInExecutor(executor, shift.apotekerJagaId!);

    final trxRows = await executor.rawQuery('''
      SELECT
        COUNT(*) AS jumlah_trx,
        COALESCE(SUM(CASE WHEN status_transaksi != 'dibatalkan' AND metode_bayar = 'tunai' THEN total_bayar ELSE 0 END), 0) AS total_tunai,
        COALESCE(SUM(CASE WHEN status_transaksi != 'dibatalkan' AND metode_bayar NOT IN ('tunai', 'tempo') THEN total_bayar ELSE 0 END), 0) AS total_non_tunai,
        COALESCE(SUM(CASE WHEN status_transaksi = 'dibatalkan' THEN total_bayar ELSE 0 END), 0) AS total_void
      FROM transaksi
      WHERE shift_id = ?
    ''', <Object?>[shiftId]);

    final returRows = await executor.rawQuery('''
      SELECT
        COALESCE(SUM(r.total_nilai_retur), 0) AS total_retur
      FROM retur_penjualan r
      JOIN transaksi t ON t.id = r.transaksi_id
      WHERE t.shift_id = ?
        AND t.status_transaksi != 'dibatalkan'
    ''', <Object?>[shiftId]);

    final piutangRows = await executor.rawQuery('''
      SELECT
        COALESCE(SUM(nominal), 0) AS total_pelunasan,
        COALESCE(SUM(CASE WHEN metode = 'tunai' THEN nominal ELSE 0 END), 0) AS total_pelunasan_tunai
      FROM piutang_pembayaran
      WHERE shift_id = ?
    ''', <Object?>[shiftId]);

    final returTunai = await AppDatabase.hasShiftRefundSchema(executor)
        ? (await executor.rawQuery('''
            SELECT COALESCE(SUM(MAX(total_nilai_retur - nilai_potong_piutang, 0)), 0)
            FROM retur_penjualan
            WHERE shift_refund_id = ?
          ''', [shiftId])).single.values.single as int
        : 0;
    final setoranTunai = await _totalSetoranKonsinyasiTunai(executor, shiftId);
    final terkendaliRows = await executor.rawQuery('''
      SELECT 1
      FROM transaksi_item ti
      JOIN transaksi t ON t.id = ti.transaksi_id
      WHERE t.shift_id = ?
        AND (
          ti.golongan_obat_snapshot IN ('narkotika', 'psikotropika')
          OR ti.jenis_sp_snapshot IN ('narkotika', 'psikotropika', 'prekursor', 'oot')
        )
      LIMIT 1
    ''', <Object?>[shiftId]);

    final adaApoteker = owner != null &&
        RbacEvaluator.shiftHasAuthorizedPharmacist(
          shiftOwner: owner,
          apotekerJaga: apotekerJaga,
          now: now,
        );

    return ShiftRingkasan(
      shift: shift,
      namaKasir: owner?.nama ?? shift.penggunaId,
      peranKasir: owner?.peran ?? PeranPengguna.kasir,
      namaApotekerJaga: apotekerJaga?.nama,
      jumlahTransaksi: (trxRows.first['jumlah_trx'] as int?) ?? 0,
      totalTunai: (trxRows.first['total_tunai'] as int?) ?? 0,
      totalNonTunai: (trxRows.first['total_non_tunai'] as int?) ?? 0,
      totalRetur: (returRows.first['total_retur'] as int?) ?? 0,
      totalReturTunai: returTunai,
      totalVoid: (trxRows.first['total_void'] as int?) ?? 0,
      totalPelunasanPiutang:
          (piutangRows.first['total_pelunasan'] as int?) ?? 0,
      totalPelunasanPiutangTunai:
          (piutangRows.first['total_pelunasan_tunai'] as int?) ?? 0,
      totalSetoranKonsinyasiTunai: setoranTunai,
      adaTransaksiTerkendali: terkendaliRows.isNotEmpty,
      adaApotekerAktif: adaApoteker,
    );
  }

  Future<int> _totalSetoranKonsinyasiTunai(
    DatabaseExecutor executor,
    String shiftId,
  ) async {
    final version = await executor.rawQuery('PRAGMA user_version');
    if ((version.single.values.single as int) < 15) return 0;
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(nominal), 0) FROM konsinyasi_setoran '
      'WHERE shift_kasir_id = ?',
      [shiftId],
    );
    return rows.single.values.single as int;
  }

  Future<ShiftRingkasan> tutupShift({
    required String shiftId,
    required String aktorId,
    required int kasFisik,
    String? catatan,
    String? apjPenutupId,
  }) async {
    if (kasFisik < 0) {
      throw const DomainValidationException(
        'Nominal kas fisik tidak boleh negatif.',
      );
    }
    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();
    final waktuTutup = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final ringkasan = await _hitungRingkasanInExecutor(txn, shiftId, now);
      if (ringkasan.shift.status == StatusShift.ditutup) {
        throw DomainValidationException(
          'Shift ${ringkasan.shift.nomorShift} sudah ditutup sebelumnya dan tidak dapat ditutup ulang.',
        );
      }

      final aktor = await loadPenggunaInExecutor(txn, aktorId);
      if (aktor == null) {
        throw const DomainValidationException('Petugas penutup shift tidak ditemukan.');
      }
      RbacEvaluator.assertAllowed(
        aktor: aktor,
        aksi: AksiRbac.bukaTutupShift,
        now: now,
        targetShiftOwnerId: ringkasan.shift.penggunaId,
      );

      final selisihKas = kasFisik - ringkasan.ekspektasiKas;
      final cleanCatatan = (catatan ?? '').trim();
      if (selisihKas != 0 && cleanCatatan.isEmpty) {
        throw const DomainValidationException(
          'Catatan wajib diisi bila terdapat selisih kas saat tutup shift.',
        );
      }

      Pengguna? apjPenutup;
      if (apjPenutupId != null && apjPenutupId.trim().isNotEmpty) {
        apjPenutup = await loadPenggunaInExecutor(txn, apjPenutupId);
        if (apjPenutup == null) {
          throw const DomainValidationException(
            'Akun APJ penutup shift tidak ditemukan.',
          );
        }
        RbacEvaluator.assertAllowed(
          aktor: apjPenutup,
          aksi: AksiRbac.finalisasiSelisihAtauVoidTerkendali,
          now: now,
        );
      } else if (aktor.peran == PeranPengguna.apj) {
        apjPenutup = aktor;
      }

      if (selisihKas != 0 &&
          ringkasan.adaTransaksiTerkendali &&
          (apjPenutup == null || apjPenutup.peran != PeranPengguna.apj)) {
        throw const AuthorizationException(
          'Selisih kas pada shift yang memuat transaksi obat terkendali wajib diotorisasi oleh APJ (Apoteker Penanggung Jawab).',
        );
      }

      final closedShift = ShiftKasir(
        id: ringkasan.shift.id,
        nomorShift: ringkasan.shift.nomorShift,
        penggunaId: ringkasan.shift.penggunaId,
        apotekerJagaId: ringkasan.shift.apotekerJagaId,
        waktuBuka: ringkasan.shift.waktuBuka,
        modalAwal: ringkasan.shift.modalAwal,
        waktuTutup: waktuTutup,
        status: StatusShift.ditutup,
        totalTunai: ringkasan.totalTunai,
        totalNonTunai: ringkasan.totalNonTunai,
        totalRetur: ringkasan.totalRetur,
        totalVoid: ringkasan.totalVoid,
        totalPelunasanPiutang: ringkasan.totalPelunasanPiutang,
        kasFisik: kasFisik,
        selisihKas: selisihKas,
        catatan: cleanCatatan.isEmpty ? ringkasan.shift.catatan : cleanCatatan,
        apjPenutupId: apjPenutup?.id,
        createdAt: ringkasan.shift.createdAt,
        updatedAt: nowUtcIso,
        sourceDeviceId: ringkasan.shift.sourceDeviceId,
      );

      await txn.update(
        'shift_kasir',
        closedShift.toDbMap(),
        where: 'id = ?',
        whereArgs: <Object?>[shiftId],
      );

      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'tutup_shift',
        entitas: 'shift_kasir',
        entitasId: shiftId,
        aktor: apjPenutup ?? aktor,
        detail: <String, Object?>{
          'nomor_shift': closedShift.nomorShift,
          'ekspektasi_kas': ringkasan.ekspektasiKas,
          'kas_fisik': kasFisik,
          'selisih_kas': selisihKas,
          'ada_transaksi_terkendali': ringkasan.adaTransaksiTerkendali,
          'apj_penutup_id': apjPenutup?.id,
        },
        uuid: _uuid,
      );

      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'shift_kasir',
          aggregateId: shiftId,
          eventType: 'shift_closed',
          payload: <String, Object?>{'shift': closedShift.toDbMap()},
          now: now,
          uuid: _uuid,
        );
      }
    });

    return hitungRingkasanShift(shiftId);
  }
}
