import 'dart:convert';
import 'dart:math' show min;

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

typedef _BuktiReturTransisi = ({
  String shiftId,
  String returId,
  String nomorRetur,
  String nomorNota,
  int nominal,
  bool dibayar,
});

typedef _KeputusanSengketa = ({
  String id,
  String? shiftId,
  String? shiftBuktiSinkron,
  bool buktiLuarShift,
  Set<String> menggantikan,
});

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

  static const _aksiKonfirmasiRetur = 'konfirmasi_retur_tunai_transisi';
  static const _aksiPutusSengketa = 'putus_sengketa_retur_tunai';

  Future<List<ReturTunaiTransisi>> kandidatReturTunaiTransisi(String shiftId) =>
      _kandidatReturTunaiTransisi(_db, shiftId, _clock());

  Future<List<ReturTunaiTransisi>> _kandidatReturTunaiTransisi(
    DatabaseExecutor db,
    String shiftId,
    DateTime batasTutup,
  ) async {
    final versi = await AppDatabase.readSchemaVersion(db);
    if (versi < 24) return [];
    final konfirmasi = await _bacaKonfirmasiRetur(db);
    final sudahDipilih = {
      for (final item in konfirmasi)
        if (item.dibayar) item.returId,
    };
    final returDariSinkron = versi < 25 ? '' : '''
      UNION
      SELECT rs.id
      FROM shift_target s
      JOIN shift_retur_transisi_laci l ON l.shift_id = s.id
      CROSS JOIN retur_penjualan rs
      WHERE rs.synced_at IS NOT NULL
        AND rs.metode_refund = 'tunai' AND rs.shift_refund_id IS NULL
        AND rs.total_nilai_retur > rs.nilai_potong_piutang
        AND s.source_device_id = COALESCE(
          (SELECT device_id FROM sync_state WHERE id = 'default'), 'local')
        AND (rs.waktu_retur BETWEEN s.waktu_buka AND ?
          OR substr(rs.created_at, 1, 19) NOT GLOB '????-??-??T??:??:??'
          OR rs.created_at GLOB '*[Zz]'
          OR substr(rs.created_at, 11) GLOB '*[+-]*')
    ''';
    final saringLuarShift = versi < 26 ? '' : '''
        AND NOT EXISTS (
          SELECT 1 FROM retur_tunai_luar_shift l WHERE l.retur_id = r.id
        )
    ''';
    final waktuTutup = formatWaktuMutasi(batasTutup);
    final rows = await db.rawQuery('''
      WITH shift_target AS (
        SELECT id, waktu_buka, created_at, source_device_id
        FROM shift_kasir WHERE id = ? AND status = 'buka'
      ), kandidat AS (
        SELECT x.retur_id
        FROM shift_target s JOIN shift_retur_transisi x ON x.shift_id = s.id
        $returDariSinkron
      )
      SELECT r.id, r.nomor_retur, t.nomor_nota, r.waktu_retur,
        r.created_at AS waktu_catat_retur, s.created_at AS waktu_catat_buka,
        s.waktu_buka,
        r.total_nilai_retur - r.nilai_potong_piutang AS nominal
      FROM shift_target s
      CROSS JOIN kandidat k
      JOIN retur_penjualan r ON r.id = k.retur_id
      JOIN transaksi t ON t.id = r.transaksi_id
      WHERE r.metode_refund = 'tunai' AND r.shift_refund_id IS NULL
        AND r.total_nilai_retur > r.nilai_potong_piutang
        $saringLuarShift
      ORDER BY r.waktu_retur DESC, r.id
    ''', [shiftId, if (versi >= 25) waktuTutup]);
    final kandidat = <ReturTunaiTransisi>[];
    for (final row in rows) {
      final id = row['id'] as String;
      if (sudahDipilih.contains(id)) continue;
      final buka = DateTime.tryParse(row['waktu_catat_buka'] as String);
      final retur = DateTime.tryParse(row['waktu_catat_retur'] as String);
      if (buka == null || retur == null) continue;
      final waktuRetur = row['waktu_retur'] as String;
      if (_bandingWaktuRetur(retur, waktuRetur, buka, row['waktu_buka'] as String) < 0 ||
          _bandingWaktuRetur(retur, waktuRetur, batasTutup.toUtc(), waktuTutup) > 0) {
        continue;
      }
      kandidat.add((
        id: id,
        nomorRetur: row['nomor_retur'] as String,
        nomorNota: row['nomor_nota'] as String,
        waktuRetur: waktuRetur,
        nominal: row['nominal'] as int,
      ));
    }
    return kandidat;
  }

  static int _bandingWaktuRetur(
    DateTime retur,
    String waktuRetur,
    DateTime batas,
    String waktuBatas,
  ) {
    if (retur.isUtc && batas.isUtc) return retur.compareTo(batas);
    final urutanDetik = waktuRetur.compareTo(waktuBatas);
    if (urutanDetik != 0) return urutanDetik;
    // Jam lokal ditampilkan sampai detik dan pecahannya tersimpan di created_at.
    const satuDetik = Duration.microsecondsPerSecond;
    return (retur.microsecondsSinceEpoch % satuDetik)
        .compareTo(batas.microsecondsSinceEpoch % satuDetik);
  }

  static Future<List<_BuktiReturTransisi>> _bacaKonfirmasiRetur(
    DatabaseExecutor db,
  ) async {
    final rows = await db.query(
      'audit_apotek',
      columns: ['entitas_id', 'detail_json'],
      where: 'aksi = ? AND entitas = ?',
      whereArgs: [_aksiKonfirmasiRetur, 'shift_kasir'],
    );
    final hasil = <_BuktiReturTransisi>[];
    for (final row in rows) {
      final shiftId = row['entitas_id'];
      final raw = row['detail_json'];
      if (shiftId is! String || raw is! String) continue;
      try {
        final detail = jsonDecode(raw);
        if (detail is! Map || detail['bukti'] is! List) continue;
        for (final bukti in detail['bukti'] as List) {
          if (bukti case {
            'id': final String id,
            'nomor_retur': final String nomorRetur,
            'nomor_nota': final String nomorNota,
            'nominal': final int nominal,
            'dibayar_dari_laci': final bool dibayar,
          }) {
            hasil.add((
              shiftId: shiftId,
              returId: id,
              nomorRetur: nomorRetur,
              nomorNota: nomorNota,
              nominal: nominal,
              dibayar: dibayar,
            ));
          }
        }
      } on FormatException {
        continue;
      }
    }
    return hasil;
  }

  static Future<Map<String, List<_BuktiReturTransisi>>> _kelompokKonfirmasiRetur(
    DatabaseExecutor db,
  ) async {
    final kelompok = <String, List<_BuktiReturTransisi>>{};
    for (final item in await _bacaKonfirmasiRetur(db)) {
      (kelompok[item.returId] ??= []).add(item);
    }
    return kelompok;
  }

  static Future<Map<String, List<_KeputusanSengketa>>> _bacaKeputusanAktif(
    DatabaseExecutor db,
  ) async {
    final rows = await db.query(
      'audit_apotek',
      columns: ['id', 'entitas_id', 'detail_json'],
      where: 'aksi = ? AND entitas = ?',
      whereArgs: [_aksiPutusSengketa, 'retur_penjualan'],
    );
    final keputusan = <String, List<_KeputusanSengketa>>{};
    for (final row in rows) {
      final returId = row['entitas_id'];
      final raw = row['detail_json'];
      if (returId is! String) continue;
      final riwayat = keputusan.putIfAbsent(returId, () => []);
      if (raw is! String) continue;
      try {
        final detail = jsonDecode(raw);
        if (detail case {
          'shift_pembayar_id': final String? shiftId,
          'shift_bukti_sinkron_id': final String? shiftBuktiSinkron,
          'menggantikan': final List sebelumnya,
        } when shiftId != null || detail['bukti_luar_shift'] == true) {
          riwayat.add((
            id: row['id'] as String,
            shiftId: shiftId,
            shiftBuktiSinkron: shiftBuktiSinkron,
            buktiLuarShift: detail['bukti_luar_shift'] == true,
            menggantikan: sebelumnya.whereType<String>().toSet(),
          ));
        }
      } on FormatException {
        continue;
      }
    }
    return keputusan.map((returId, entries) {
      final digantikan = entries.expand((item) => item.menggantikan).toSet();
      return MapEntry(
        returId,
        entries.where((item) => !digantikan.contains(item.id)).toList(),
      );
    });
  }

  Future<List<SengketaReturTunaiTransisi>> sengketaReturTransisi() =>
      _sengketaReturTransisi(_db);

  static Future<List<SengketaReturTunaiTransisi>> _sengketaReturTransisi(
    DatabaseExecutor db,
  ) async {
    if (!await AppDatabase.hasShiftRefundSchema(db)) return [];
    return _sengketaRetur(db, await _kelompokKonfirmasiRetur(db));
  }

  static Future<List<SengketaReturTunaiTransisi>> _sengketaRetur(
    DatabaseExecutor db,
    Map<String, List<_BuktiReturTransisi>> konfirmasi,
  ) async {
    if (konfirmasi.isEmpty) return [];
    final keputusan = await _bacaKeputusanAktif(db);
    final adaPenandaLuarShift = await AppDatabase.readSchemaVersion(db) >= 26;
    final buktiLuarShiftSql = adaPenandaLuarShift
        ? 'EXISTS (SELECT 1 FROM retur_tunai_luar_shift WHERE retur_id = r.id)'
        : '0';
    final pembayaran = <String, Map<String, Object?>>{};
    final returIds = konfirmasi.keys.toList();
    // SQLite versi lama membatasi kueri hingga 999 parameter.
    const ukuranKelompok = 500;
    for (var mulai = 0; mulai < returIds.length; mulai += ukuranKelompok) {
      final ids = returIds.sublist(mulai, min(mulai + ukuranKelompok, returIds.length));
      final placeholders = List.filled(ids.length, '?').join(', ');
      final returTunai = await db.rawQuery('''
        SELECT r.id, r.shift_refund_id, r.total_nilai_retur - r.nilai_potong_piutang AS nominal,
          ($buktiLuarShiftSql) AS bukti_luar_shift
        FROM retur_penjualan r
        WHERE r.id IN ($placeholders)
          AND r.metode_refund = 'tunai' AND r.total_nilai_retur > r.nilai_potong_piutang
      ''', ids);
      for (final row in returTunai) {
        pembayaran[row['id'] as String] = row;
      }
    }
    final sengketa = <SengketaReturTunaiTransisi>[];
    for (final entry in konfirmasi.entries) {
      final shiftDiklaim = {
        for (final bukti in entry.value)
          if (bukti.dibayar) bukti.shiftId,
      };
      final dataPembayaran = pembayaran[entry.key];
      final shiftSinkron = dataPembayaran?['shift_refund_id'] as String?;
      final adaPenanda = dataPembayaran?['bukti_luar_shift'] == 1;
      final buktiLuarShift = shiftSinkron == null && adaPenanda;
      final terkait = <String>{
        if (shiftDiklaim.length > 1 || buktiLuarShift) ...shiftDiklaim,
        if (shiftSinkron != null)
          for (final bukti in entry.value)
            if (bukti.dibayar != (bukti.shiftId == shiftSinkron))
              ...[bukti.shiftId, shiftSinkron],
      };
      if (terkait.isEmpty) continue;

      final aktif = dataPembayaran == null
          ? const <_KeputusanSengketa>[]
          : keputusan[entry.key] ?? const <_KeputusanSengketa>[];
      final hasil = aktif.map((item) => item.shiftId).toSet();
      final butuhTinjauBuktiBaru = aktif.any((item) =>
          item.buktiLuarShift != buktiLuarShift ||
          (shiftSinkron != null && item.shiftId != shiftSinkron &&
              item.shiftBuktiSinkron != shiftSinkron));
      final perluKeputusan = hasil.length != 1 || butuhTinjauBuktiBaru;
      final retur = entry.value.first;
      final adaBuktiPembayaran =
          shiftSinkron != null || adaPenanda || keputusan.containsKey(entry.key);
      final nominalPembayaran = dataPembayaran?['nominal'] as int?;
      sengketa.add((
        returId: entry.key,
        nomorRetur: retur.nomorRetur,
        nomorNota: retur.nomorNota,
        nominal: adaBuktiPembayaran ? nominalPembayaran ?? retur.nominal : retur.nominal,
        shiftTerkait: terkait,
        shiftPembayar: perluKeputusan ? null : hasil.single,
        shiftBuktiSinkron: shiftSinkron,
        buktiLuarShift: buktiLuarShift,
        keputusanAktif: aktif.map((item) => item.id).toSet(),
        perluKeputusan: perluKeputusan,
      ));
    }
    return sengketa;
  }

  // Entri dengan shift null menahan alokasi, meskipun ada tautan pada retur.
  static Future<Map<String, ({String? shiftId, int nominal})>>
      alokasiReturTunaiTransisi(DatabaseExecutor db) async {
    final kelompok = await _kelompokKonfirmasiRetur(db);
    final alokasi = <String, ({String? shiftId, int nominal})>{};
    for (final entry in kelompok.entries) {
      final diklaim = entry.value.where((item) => item.dibayar);
      if (diklaim.isEmpty) continue;
      final bukti = diklaim.first;
      if (diklaim.every((item) => item.shiftId == bukti.shiftId)) {
        alokasi[entry.key] = (shiftId: bukti.shiftId, nominal: bukti.nominal);
      }
    }
    for (final sengketa in await _sengketaRetur(db, kelompok)) {
      alokasi[sengketa.returId] = (
        shiftId: sengketa.shiftPembayar,
        nominal: sengketa.nominal,
      );
    }
    return alokasi;
  }

  Future<void> putusSengketaReturTunai({
    required SengketaReturTunaiTransisi sengketa,
    required String? shiftPembayarId,
    required String aktorId,
    required String pin,
    required String alasan,
  }) async {
    final alasanBukti = alasan.trim();
    if (alasanBukti.isEmpty) {
      throw const DomainValidationException('Isi referensi dan alasan dari bukti kas keluar.');
    }
    final penggunaRepo = _penggunaRepository ?? PenggunaRepository(_appDb, clock: _clock);
    await penggunaRepo.verifikasiPin(penggunaId: aktorId, pin: pin);
    final now = _clock();
    await _db.transaction((txn) async {
      final aktor = await loadPenggunaInExecutor(txn, aktorId);
      if (aktor == null) {
        throw const DomainValidationException('Petugas pemeriksa tidak ditemukan.');
      }
      RbacEvaluator.assertAllowed(
        aktor: aktor,
        aksi: AksiRbac.putusSengketaReturTunai,
        now: now,
      );
      final konfirmasi = await _kelompokKonfirmasiRetur(txn);
      final kasus = await _sengketaRetur(txn, konfirmasi);
      final terkini = kasus.where((item) => item.returId == sengketa.returId).firstOrNull;
      if (terkini == null ||
          terkini.shiftBuktiSinkron != sengketa.shiftBuktiSinkron ||
          terkini.buktiLuarShift != sengketa.buktiLuarShift ||
          terkini.shiftTerkait.length != sengketa.shiftTerkait.length ||
          !terkini.shiftTerkait.containsAll(sengketa.shiftTerkait) ||
          terkini.keputusanAktif.length != sengketa.keputusanAktif.length ||
          !terkini.keputusanAktif.containsAll(sengketa.keputusanAktif)) {
        throw const DomainValidationException('Bukti sengketa berubah. Muat ulang sebelum memutuskan.');
      }
      if (shiftPembayarId == null ? !terkini.buktiLuarShift :
          !terkini.shiftTerkait.contains(shiftPembayarId)) {
        throw const DomainValidationException('Pilih alokasi dari bukti yang terkait dengan retur.');
      }
      final dataRetur = await txn.rawQuery('''
        SELECT r.nomor_retur, t.nomor_nota,
          r.total_nilai_retur - r.nilai_potong_piutang AS nominal
        FROM retur_penjualan r JOIN transaksi t ON t.id = r.transaksi_id
        WHERE r.id = ? AND r.metode_refund = 'tunai'
          AND r.total_nilai_retur > r.nilai_potong_piutang
      ''', [terkini.returId]);
      if (dataRetur.isEmpty) {
        throw const DomainValidationException('Bukti retur belum lengkap. Sinkronkan kembali.');
      }
      final nomorShift = <String, String>{};
      for (final shiftId in terkini.shiftTerkait) {
        final shifts = await txn.query('shift_kasir', where: 'id = ?', whereArgs: [shiftId]);
        if (shifts.isEmpty) {
          throw const DomainValidationException('Shift terkait belum lengkap. Sinkronkan kembali.');
        }
        final shift = ShiftKasir.fromDbMap(shifts.single);
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.bukaTutupShift,
          now: now,
          targetShiftOwnerId: shift.penggunaId,
        );
        nomorShift[shiftId] = shift.nomorShift;
      }
      final retur = dataRetur.single;
      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: _aksiPutusSengketa,
        entitas: 'retur_penjualan',
        entitasId: terkini.returId,
        aktor: aktor,
        detail: {
          'nomor_retur': retur['nomor_retur'],
          'nomor_nota': retur['nomor_nota'],
          'nominal': retur['nominal'],
          'shift_terkait': nomorShift,
          'shift_pembayar_id': shiftPembayarId,
          'shift_bukti_sinkron_id': terkini.shiftBuktiSinkron,
          if (terkini.buktiLuarShift) 'bukti_luar_shift': true,
          'menggantikan': terkini.keputusanAktif.toList(),
          'alasan': alasanBukti,
        },
        uuid: _uuid,
      );
    });
  }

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

    var returTunai = 0;
    if (await AppDatabase.hasShiftRefundSchema(executor)) {
      final alokasi = await alokasiReturTunaiTransisi(executor);
      final returLaci = await executor.rawQuery('''
        SELECT id, MAX(total_nilai_retur - nilai_potong_piutang, 0) AS nominal
        FROM retur_penjualan WHERE shift_refund_id = ?
      ''', [shiftId]);
      for (final row in returLaci) {
        if (!alokasi.containsKey(row['id'])) returTunai += row['nominal'] as int;
      }
      for (final item in alokasi.values) {
        if (item.shiftId == shiftId) returTunai += item.nominal;
      }
    }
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
    KonfirmasiReturTunaiTransisi? konfirmasiRetur,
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

      final sengketa = await _sengketaReturTransisi(txn);
      if (sengketa.any((item) =>
          item.perluKeputusan && item.shiftTerkait.contains(shiftId))) {
        throw const DomainValidationException(
          'Selesaikan sengketa retur tunai di menu Shift sebelum menutup shift ini.',
        );
      }

      final kandidat = await _kandidatReturTunaiTransisi(txn, shiftId, now);
      final kandidatIds = kandidat.map((item) => item.id).toSet();
      final dipilih = konfirmasiRetur?.dibayarDariLaci ?? const <String>{};
      final alasan = konfirmasiRetur?.alasan.trim() ?? '';
      if (kandidat.isNotEmpty || konfirmasiRetur != null) {
        if (konfirmasiRetur == null || alasan.isEmpty ||
            kandidatIds.length != konfirmasiRetur.ditinjau.length ||
            !kandidatIds.containsAll(konfirmasiRetur.ditinjau) ||
            !kandidatIds.containsAll(dipilih)) {
          throw const DomainValidationException(
            'Periksa bukti retur tunai lama dan isi alasan sebelum menutup shift. '
            'Buka ulang dialog jika daftar bukti berubah.',
          );
        }
      }
      final returTransisi = kandidat
          .where((item) => dipilih.contains(item.id))
          .fold(0, (total, item) => total + item.nominal);
      final ekspektasiKas = ringkasan.ekspektasiKas - returTransisi;
      final selisihKas = kasFisik - ekspektasiKas;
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

      if (kandidat.isNotEmpty) {
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: _aksiKonfirmasiRetur,
          entitas: 'shift_kasir',
          entitasId: shiftId,
          aktor: aktor,
          detail: {
            'alasan': alasan,
            'nominal_dari_laci': returTransisi,
            'bukti': [
              for (final item in kandidat)
                {
                  'id': item.id,
                  'nomor_retur': item.nomorRetur,
                  'nomor_nota': item.nomorNota,
                  'nominal': item.nominal,
                  'dibayar_dari_laci': dipilih.contains(item.id),
                },
            ],
          },
          uuid: _uuid,
        );
      }
      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'tutup_shift',
        entitas: 'shift_kasir',
        entitasId: shiftId,
        aktor: apjPenutup ?? aktor,
        detail: <String, Object?>{
          'nomor_shift': closedShift.nomorShift,
          'ekspektasi_kas': ekspektasiKas,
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
