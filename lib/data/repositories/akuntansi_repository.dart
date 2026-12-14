import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/akuntansi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/akuntansi.dart';
import '../../domain/models/domain_exceptions.dart';
import '../db/app_database.dart';
import 'jurnal_repository.dart';
import 'retur_tempo_refund.dart';
import 'sync_db_helper.dart';

typedef PeringatanKoreksiReturTempo = ({
  String nomorNota,
  int kelebihan,
  int pembalikanTanpaBukti,
});

/// Akuntansi Fase 5: saldo awal per akun (draft -> final) dan jurnal manual
/// bertemplate dengan otorisasi kedua APJ. Semua operasi divalidasi RBAC di
/// sini supaya UI tidak bisa mem-bypass; periode yang sudah ditutup menolak
/// jurnal baru.
class AkuntansiRepository {
  AkuntansiRepository(
    AppDatabase appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _appDb = appDb,
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now,
        _jurnalRepo = JurnalRepository(appDb, uuid: uuid ?? const Uuid(),
            clock: clock ?? DateTime.now);

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;
  final JurnalRepository _jurnalRepo;

  Database get _db => _appDb.db;

  // ---------------------------------------------------------------------------
  // Bagan akun
  // ---------------------------------------------------------------------------

  Future<List<Akun>> listAkun({bool hanyaAktif = true}) async {
    final rows = await _db.query(
      'akun',
      where: hanyaAktif ? 'is_aktif = 1' : null,
      orderBy: 'kode',
    );
    return rows.map(Akun.fromDb).toList();
  }

  // ---------------------------------------------------------------------------
  // Saldo awal
  // ---------------------------------------------------------------------------

  Future<List<SaldoAwalAkun>> listSaldoAwal() async {
    final rows = await _db.query('saldo_awal_akun', orderBy: 'created_at');
    return rows.map(SaldoAwalAkun.fromDb).toList();
  }

  /// Simpan (atau perbarui) satu baris saldo awal draft. Baris final tidak
  /// bisa disentuh lagi; koreksi hanya lewat jurnal koreksi.
  Future<SaldoAwalAkun> simpanSaldoAwalDraft({
    required String akunId,
    required String tanggalBukti,
    required int nominal,
    required String noBukti,
    String? keterangan,
    required String aktorId,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'mengisi saldo awal');
    final cleanTanggal = tanggalBukti.trim();
    final cleanNoBukti = noBukti.trim();
    if (cleanTanggal.length != 10) {
      throw const DomainValidationException(
        'Tanggal bukti saldo awal wajib format YYYY-MM-DD.',
      );
    }
    if (nominal < 0) {
      throw const DomainValidationException(
        'Nominal saldo awal tidak boleh negatif.',
      );
    }
    if (cleanNoBukti.isEmpty) {
      throw const DomainValidationException(
        'Nomor bukti saldo awal wajib diisi (berita acara, rekening koran, '
        'atau daftar aset).',
      );
    }
    final nowIso = _clock().toIso8601String();

    return _db.transaction((txn) async {
      final akun = await _akunAktifById(txn, akunId);
      if (akun.kode == AkunKode.saldoAwalLabaDitahan) {
        throw const DomainValidationException(
          'Akun 3-2000 (Saldo Awal / Laba Ditahan) adalah penyeimbang '
          'otomatis dan tidak diisi manual.',
        );
      }
      await _wajibPeriodeTerbuka(txn, cleanTanggal);

      final existing = await txn.query(
        'saldo_awal_akun',
        where: 'akun_id = ?',
        whereArgs: <Object?>[akunId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final lama = SaldoAwalAkun.fromDb(existing.first);
        if (lama.status == StatusSaldoAwal.final_) {
          throw const DomainValidationException(
            'Saldo awal akun ini sudah final dan dibekukan; koreksi hanya '
            'lewat jurnal koreksi di periode terbuka.',
          );
        }
        await txn.update(
          'saldo_awal_akun',
          <String, Object?>{
            'tanggal_bukti': cleanTanggal,
            'nominal': nominal,
            'no_bukti': cleanNoBukti,
            'keterangan': keterangan?.trim(),
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: <Object?>[lama.id],
        );
        return SaldoAwalAkun(
          id: lama.id,
          akunId: akunId,
          tanggalBukti: cleanTanggal,
          nominal: nominal,
          noBukti: cleanNoBukti,
          keterangan: keterangan?.trim(),
          status: StatusSaldoAwal.draft,
          createdAt: lama.createdAt,
          updatedAt: nowIso,
        );
      }

      // Bug v0.6.3 #5: id baris saldo awal baru deterministik per akun
      // ('sa-<akun_id>') sehingga dua perangkat yang memfinalisasi sendiri
      // menghasilkan baris dengan id sama; sync jadi idempoten dan saldo
      // awal sama di kedua perangkat. Baris lama (UUID) tetap dipakai.
      final id = 'sa-$akunId';
      await txn.insert('saldo_awal_akun', <String, Object?>{
        'id': id,
        'akun_id': akunId,
        'tanggal_bukti': cleanTanggal,
        'nominal': nominal,
        'no_bukti': cleanNoBukti,
        'keterangan': keterangan?.trim(),
        'status': StatusSaldoAwal.draft.value,
        'created_at': nowIso,
        'updated_at': nowIso,
      });
      return SaldoAwalAkun(
        id: id,
        akunId: akunId,
        tanggalBukti: cleanTanggal,
        nominal: nominal,
        noBukti: cleanNoBukti,
        keterangan: keterangan?.trim(),
        status: StatusSaldoAwal.draft,
        createdAt: nowIso,
        updatedAt: nowIso,
      );
    });
  }

  Future<void> hapusSaldoAwalDraft({
    required String akunId,
    required String aktorId,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'menghapus saldo awal');
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'saldo_awal_akun',
        where: 'akun_id = ?',
        whereArgs: <Object?>[akunId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final baris = SaldoAwalAkun.fromDb(rows.first);
      if (baris.status == StatusSaldoAwal.final_) {
        throw const DomainValidationException(
          'Saldo awal final tidak dapat dihapus.',
        );
      }
      await txn.delete(
        'saldo_awal_akun',
        where: 'id = ?',
        whereArgs: <Object?>[baris.id],
      );
    });
  }

  /// Pratinjau berjalan untuk layar Saldo Awal: sisi debit/kredit tiap akun
  /// mengikuti saldo normal, total berjalan, dan status seimbang.
  Future<PratinjauSaldoAwal> pratinjauSaldoAwal() async {
    final rows = await _db.rawQuery(
      'SELECT sa.akun_id AS akun_id, a.kode AS kode, a.nama AS nama, '
      'a.saldo_normal AS saldo_normal, sa.nominal AS nominal '
      'FROM saldo_awal_akun sa JOIN akun a ON a.id = sa.akun_id '
      'ORDER BY a.kode',
    );
    var totalDebit = 0;
    var totalKredit = 0;
    final baris = <PratinjauSaldoAwalBaris>[];
    for (final row in rows) {
      final nominal = (row['nominal'] as int?) ?? 0;
      final isDebit = (row['saldo_normal'] as String) == 'debit';
      if (isDebit) {
        totalDebit += nominal;
      } else {
        totalKredit += nominal;
      }
      baris.add(
        PratinjauSaldoAwalBaris(
          akunId: row['akun_id'] as String,
          kode: row['kode'] as String,
          nama: row['nama'] as String,
          debit: isDebit ? nominal : 0,
          kredit: isDebit ? 0 : nominal,
        ),
      );
    }
    return PratinjauSaldoAwal(
      baris: baris,
      totalDebit: totalDebit,
      totalKredit: totalKredit,
      seimbang: totalDebit == totalKredit,
    );
  }

  /// Bekukan saldo awal: validasi seimbang dan bukti lengkap, posting jurnal
  /// `saldo_awal` per akun (penyeimbang 3-2000), lalu bekukan baris dalam
  /// satu transaksi. Setelah ini trigger menolak UPDATE/DELETE.
  Future<int> finalisasiSaldoAwal({
    required String aktorId,
    required PeranPengguna aktorPeran,
    String? namaApoteker,
    String? nomorSipa,
  }) async {
    _wajibApj(aktorPeran, 'membekukan saldo awal');
    final nowIso = _clock().toIso8601String();
    var apjNama = (namaApoteker ?? '').trim();
    var apjSipa = (nomorSipa ?? '').trim();
    if (apjNama.isEmpty || apjSipa.isEmpty) {
      final aktorRows = await _db.query(
        'pengguna',
        columns: <String>['nama', 'nomor_sipa'],
        where: 'id = ?',
        whereArgs: <Object?>[aktorId],
        limit: 1,
      );
      if (aktorRows.isNotEmpty) {
        if (apjNama.isEmpty) {
          apjNama = ((aktorRows.first['nama'] as String?) ?? '').trim();
        }
        if (apjSipa.isEmpty) {
          apjSipa = ((aktorRows.first['nomor_sipa'] as String?) ?? '').trim();
        }
      }
    }
    if (apjNama.isEmpty || apjSipa.isEmpty) {
      throw const DomainValidationException(
        'Nama apoteker dan nomor SIPA wajib terisi saat finalisasi saldo awal.',
      );
    }

    return _db.transaction((txn) async {
      final rows = await txn.query(
        'saldo_awal_akun',
        where: "status = 'draft'",
        orderBy: 'created_at',
      );
      if (rows.isEmpty) {
        throw const DomainValidationException(
          'Belum ada baris saldo awal draft untuk dibekukan.',
        );
      }
      final baris = rows.map(SaldoAwalAkun.fromDb).toList();
      final akunByBaris = <String, Akun>{};
      var totalDebit = 0;
      var totalKredit = 0;
      for (final b in baris) {
        final akun = await _akunAktifById(txn, b.akunId);
        akunByBaris[b.id] = akun;
        if (b.nominal <= 0) {
          throw DomainValidationException(
            'Nominal saldo awal ${akun.nama} harus lebih dari 0.',
          );
        }
        if (b.noBukti.trim().isEmpty) {
          throw DomainValidationException(
            'Nomor bukti saldo awal ${akun.nama} wajib diisi.',
          );
        }
        await _wajibPeriodeTerbuka(txn, b.tanggalBukti);
        if (akun.saldoNormal == 'debit') {
          totalDebit += b.nominal;
        } else {
          totalKredit += b.nominal;
        }
      }
      if (totalDebit != totalKredit) {
        throw DomainValidationException(
          'Saldo awal tidak seimbang: total debit $totalDebit vs total '
          'kredit $totalKredit. Perbaiki draft sebelum final.',
        );
      }

      var jumlahBekukan = 0;
      for (final b in baris) {
        final akun = akunByBaris[b.id]!;
        final isDebit = akun.saldoNormal == 'debit';
        await _jurnalPostFromAkunId(
          txn,
          tipeSumber: 'saldo_awal',
          sumberId: b.akunId,
          peran: 'saldo_awal',
          tanggal: b.tanggalBukti,
          tanggalKas: (akun.kode == AkunKode.kas || akun.kode == AkunKode.bank)
              ? b.tanggalBukti
              : null,
          // Baris debit selalu lebih dulu agar urutan jurnal konsisten
          // untuk akun debit-normal maupun kredit-normal.
          baris: isDebit
              ? <JurnalBarisInput>[
                  JurnalBarisInput(
                    kodeAkun: akun.kode,
                    debit: b.nominal,
                    memo: 'Saldo awal ${akun.nama}',
                  ),
                  JurnalBarisInput(
                    kodeAkun: AkunKode.saldoAwalLabaDitahan,
                    kredit: b.nominal,
                    memo: 'Penyeimbang saldo awal ${akun.nama}',
                  ),
                ]
              : <JurnalBarisInput>[
                  JurnalBarisInput(
                    kodeAkun: AkunKode.saldoAwalLabaDitahan,
                    debit: b.nominal,
                    memo: 'Penyeimbang saldo awal ${akun.nama}',
                  ),
                  JurnalBarisInput(
                    kodeAkun: akun.kode,
                    kredit: b.nominal,
                    memo: 'Saldo awal ${akun.nama}',
                  ),
                ],
          noBukti: b.noBukti,
          keterangan: b.keterangan,
          dibuatOleh: aktorId,
          nowIso: nowIso,
          kunciIdempoten: 'saldo_awal:${b.akunId}',
        );
        await txn.update(
          'saldo_awal_akun',
          <String, Object?>{
            'status': StatusSaldoAwal.final_.value,
            'dibekukan_pada': nowIso,
            'nama_apoteker': apjNama,
            'nomor_sipa': apjSipa,
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: <Object?>[b.id],
        );
        jumlahBekukan++;
      }

      // Saldo awal ikut sync: baris final dibekukan di perangkat lain juga.
      if (await hasV5SyncSchema(txn)) {
        final finalRows = await txn.query(
          'saldo_awal_akun',
          where: "status = 'final'",
          orderBy: 'created_at',
        );
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'saldo_awal',
          aggregateId: 'final',
          eventType: 'saldo_awal_difinalisasi',
          payload: <String, Object?>{
            'baris': finalRows,
            'dibekukan_pada': nowIso,
          },
          now: _clock(),
          uuid: _uuid,
        );
      }
      return jumlahBekukan;
    });
  }

  // ---------------------------------------------------------------------------
  // Jurnal manual bertemplate
  // ---------------------------------------------------------------------------

  Future<List<JurnalManualDraf>> listJurnalManualDraf({
    StatusJurnalManualDraf? status,
  }) async {
    final rows = await _db.query(
      'jurnal_manual_draf',
      where: status != null ? 'status = ?' : null,
      whereArgs: status != null ? <Object?>[status.value] : null,
      orderBy: 'created_at DESC',
    );
    return rows.map(JurnalManualDraf.fromDb).toList();
  }

  Future<JurnalManualDraf> buatJurnalManualDraf({
    required TemplateJurnalManual template,
    required String akunDebitId,
    required String akunKreditId,
    required int nominal,
    required String tanggal,
    String? noBukti,
    String? keterangan,
    String? jurnalAsalId,
    required String dibuatOleh,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'membuat jurnal manual');
    final cleanTanggal = tanggal.trim();
    final cleanNoBukti = noBukti?.trim();
    final cleanKeterangan = keterangan?.trim();
    final cleanDibuatOleh = dibuatOleh.trim();
    if (cleanDibuatOleh.isEmpty) {
      throw const DomainValidationException(
        'Pembuat jurnal manual wajib tercatat.',
      );
    }
    if (nominal <= 0) {
      throw const DomainValidationException(
        'Nominal jurnal manual harus lebih dari 0.',
      );
    }
    if (cleanTanggal.length != 10) {
      throw const DomainValidationException(
        'Tanggal jurnal manual wajib format YYYY-MM-DD.',
      );
    }
    if (template == TemplateJurnalManual.koreksi) {
      if (jurnalAsalId == null || jurnalAsalId.trim().isEmpty) {
        throw const DomainValidationException(
          'Jurnal koreksi wajib merujuk jurnal asal (jurnal_asal_id).',
        );
      }
      if (cleanNoBukti == null || cleanNoBukti.isEmpty) {
        throw const DomainValidationException(
          'Jurnal koreksi wajib nomor bukti.',
        );
      }
      if (cleanKeterangan == null || cleanKeterangan.isEmpty) {
        throw const DomainValidationException(
          'Jurnal koreksi wajib keterangan alasan koreksi.',
        );
      }
    } else if (jurnalAsalId != null) {
      throw const DomainValidationException(
        'Hanya template koreksi yang boleh merujuk jurnal asal.',
      );
    }

    final nowIso = _clock().toIso8601String();
    final id = _uuid.v4();
    await _db.transaction((txn) async {
      if (akunDebitId == akunKreditId) {
        throw const DomainValidationException(
          'Akun debit dan kredit jurnal manual wajib berbeda.',
        );
      }
      final akunDebit = await _akunAktifById(txn, akunDebitId);
      final akunKredit = await _akunAktifById(txn, akunKreditId);
      await _wajibPeriodeTerbuka(txn, cleanTanggal);
      if (jurnalAsalId != null) {
        final asal = await txn.query(
          'jurnal',
          columns: <String>['id'],
          where: 'id = ?',
          whereArgs: <Object?>[jurnalAsalId],
          limit: 1,
        );
        if (asal.isEmpty) {
          throw const DomainValidationException(
            'Jurnal asal koreksi tidak ditemukan.',
          );
        }
      }
      await txn.insert('jurnal_manual_draf', <String, Object?>{
        'id': id,
        'template': template.dbValue,
        'akun_debit_id': akunDebit.id,
        'akun_kredit_id': akunKredit.id,
        'nominal': nominal,
        'tanggal': cleanTanggal,
        'no_bukti': (cleanNoBukti == null || cleanNoBukti.isEmpty)
            ? null
            : cleanNoBukti,
        'keterangan': (cleanKeterangan == null || cleanKeterangan.isEmpty)
            ? null
            : cleanKeterangan,
        'jurnal_asal_id': jurnalAsalId,
        'status': StatusJurnalManualDraf.menungguOtorisasi.value,
        'dibuat_oleh': cleanDibuatOleh,
        'created_at': nowIso,
      });
      await _enqueueDrafEvent(txn, drafId: id, nowIso: nowIso);
    });

    final saved = await _db.query(
      'jurnal_manual_draf',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return JurnalManualDraf.fromDb(saved.first);
  }

  Future<PeringatanKoreksiReturTempo?> peringatanKoreksiReturTempo(
    JurnalManualDraf draf,
  ) => _db.transaction((txn) async {
    if (draf.jurnalAsalId == null) return null;
    final debit = await _akunAktifById(txn, draf.akunDebitId);
    final kredit = await _akunAktifById(txn, draf.akunKreditId);
    return _peringatanKoreksiReturTempo(txn, draf, debit.kode, kredit.kode);
  });

  Future<PeringatanKoreksiReturTempo?> _peringatanKoreksiReturTempo(
    DatabaseExecutor db,
    JurnalManualDraf draf,
    String kodeDebit,
    String kodeKredit,
  ) async {
    if (draf.template != TemplateJurnalManual.koreksi) return null;
    final perubahan =
        (akunPengembalianRetur.contains(kodeKredit) ? draf.nominal : 0) -
        (akunPengembalianRetur.contains(kodeDebit) ? draf.nominal : 0);
    if (perubahan == 0) return null;

    final rows = await db.rawQuery('''
      WITH RECURSIVE asal(id, kunci_idempoten, tipe_sumber, jurnal_asal_id) AS (
        SELECT id, kunci_idempoten, tipe_sumber, jurnal_asal_id
        FROM jurnal WHERE id = ?
        UNION
        SELECT induk.id, induk.kunci_idempoten, induk.tipe_sumber, induk.jurnal_asal_id
        FROM asal anak JOIN jurnal induk ON induk.id = anak.jurnal_asal_id
        WHERE anak.tipe_sumber = 'koreksi'
      )
      SELECT r.id AS retur_id, t.id AS transaksi_id, t.nomor_nota,
             p.total_piutang + p.retur_offset_awal AS tagihan_awal,
             COALESCE((SELECT SUM(b.nominal) FROM piutang_pembayaran b
                       WHERE b.piutang_id = p.id), 0) AS pembayaran,
             COALESCE((SELECT SUM(r2.nilai_potong_piutang) FROM retur_penjualan r2
                       WHERE r2.transaksi_id = t.id), 0) AS potongan_retur
      FROM asal j
      JOIN retur_penjualan r ON j.kunci_idempoten = 'retur_penjualan:' || r.id || ':nilai'
      JOIN transaksi t ON t.id = r.transaksi_id
      JOIN piutang p ON p.transaksi_id = t.id
      WHERE j.tipe_sumber = 'retur_penjualan' AND t.metode_bayar = 'tempo'
        AND t.status_transaksi IN ('retur_sebagian', 'retur_penuh')
    ''', [draf.jurnalAsalId]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    final bukti = await bacaBuktiPengembalianRetur(db, row['transaksi_id'] as String);
    final saldoPerRetur = bukti.saldoPerRetur;
    final returId = row['retur_id'] as String;
    saldoPerRetur[returId] = saldoPerRetur[returId]! + perubahan;
    final pembalikanTanpaBukti = saldoPerRetur.values.fold<int>(
      0, (total, saldo) => saldo < 0 ? total - saldo : total,
    );
    final nomorNota = row['nomor_nota'] as String;
    if (pembalikanTanpaBukti > 0) {
      return (nomorNota: nomorNota, kelebihan: 0,
          pembalikanTanpaBukti: pembalikanTanpaBukti);
    }
    final pembayaran = row['pembayaran'] as int;
    final tagihanAwal = row['tagihan_awal'] as int;
    final potongan = row['potongan_retur'] as int;
    final selisih = pembayaran + potongan - tagihanAwal;
    if (selisih < 0 || (pembayaran > tagihanAwal && potongan <= 0)) return null;
    final kelebihan = bukti.nominal + perubahan - selisih;
    return kelebihan > 0
        ? (nomorNota: nomorNota, kelebihan: kelebihan, pembalikanTanpaBukti: 0)
        : null;
  }

  /// Otorisasi kedua: posting jurnal manual setelah disetujui APJ kedua yang
  /// berbeda dari pembuat. Idempoten lewat kunci `<tipe_sumber>:<draf_id>`.
  Future<String> setujuiJurnalManualDraf({
    required String drafId,
    required String disetujuiOleh,
    required PeranPengguna aktorPeran,
    PeringatanKoreksiReturTempo? peringatanTerbaca,
  }) async {
    _wajibApj(aktorPeran, 'menyetujui jurnal manual');
    final cleanPenyetuju = disetujuiOleh.trim();
    if (cleanPenyetuju.isEmpty) {
      throw const DomainValidationException(
        'Penyetuju jurnal manual wajib tercatat.',
      );
    }
    final nowIso = _clock().toIso8601String();

    return _db.transaction((txn) async {
      final rows = await txn.query(
        'jurnal_manual_draf',
        where: 'id = ?',
        whereArgs: <Object?>[drafId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Draf jurnal tidak ditemukan.');
      }
      final draf = JurnalManualDraf.fromDb(rows.first);
      if (draf.status != StatusJurnalManualDraf.menungguOtorisasi) {
        throw const DomainValidationException(
          'Draf jurnal sudah diputus dan tidak dapat diproses lagi.',
        );
      }
      if (draf.dibuatOleh != null && draf.dibuatOleh == cleanPenyetuju) {
        throw const AuthorizationException(
          'Pembuat jurnal manual tidak dapat menyetujui jurnalnya sendiri.',
        );
      }
      await _wajibPeriodeTerbuka(txn, draf.tanggal);

      final akunDebit = await _akunAktifById(txn, draf.akunDebitId);
      final akunKredit = await _akunAktifById(txn, draf.akunKreditId);
      final peringatan = await _peringatanKoreksiReturTempo(
        txn, draf, akunDebit.kode, akunKredit.kode,
      );
      if (peringatan != peringatanTerbaca) {
        throw const DomainValidationException(
          'Periksa peringatan bukti retur terbaru sebelum menyetujui jurnal.',
        );
      }
      final sentuhKas = akunDebit.kode == AkunKode.kas ||
          akunDebit.kode == AkunKode.bank ||
          akunKredit.kode == AkunKode.kas ||
          akunKredit.kode == AkunKode.bank;
      final jurnalId = await _jurnalPostFromAkunId(
        txn,
        tipeSumber: draf.template.tipeSumberJurnal,
        sumberId: draf.id,
        peran: 'manual',
        tanggal: draf.tanggal,
        tanggalKas: sentuhKas ? draf.tanggal : null,
        baris: <JurnalBarisInput>[
          JurnalBarisInput(
            kodeAkun: akunDebit.kode,
            debit: draf.nominal,
            memo: draf.keterangan ?? draf.template.label,
          ),
          JurnalBarisInput(
            kodeAkun: akunKredit.kode,
            kredit: draf.nominal,
            memo: draf.keterangan ?? draf.template.label,
          ),
        ],
        noBukti: draf.noBukti,
        keterangan: draf.keterangan,
        dibuatOleh: draf.dibuatOleh,
        jurnalAsalId: draf.jurnalAsalId,
        nowIso: nowIso,
        kunciIdempoten: '${draf.template.tipeSumberJurnal}:$drafId',
      );
      await txn.update(
        'jurnal_manual_draf',
        <String, Object?>{
          'status': StatusJurnalManualDraf.disetujui.value,
          'disetujui_oleh': cleanPenyetuju,
          'disetujui_pada': nowIso,
          'jurnal_id': jurnalId,
        },
        where: 'id = ?',
        whereArgs: <Object?>[drafId],
      );
      await _enqueueDrafEvent(txn, drafId: drafId, nowIso: nowIso);
      return jurnalId;
    });
  }

  Future<void> tolakJurnalManualDraf({
    required String drafId,
    required String alasan,
    required String disetujuiOleh,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'menolak jurnal manual');
    final cleanAlasan = alasan.trim();
    final cleanPenyetuju = disetujuiOleh.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Penolakan jurnal manual wajib disertai alasan.',
      );
    }
    if (cleanPenyetuju.isEmpty) {
      throw const DomainValidationException(
        'Penyetuju jurnal manual wajib tercatat.',
      );
    }
    final nowIso = _clock().toIso8601String();

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'jurnal_manual_draf',
        where: 'id = ?',
        whereArgs: <Object?>[drafId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Draf jurnal tidak ditemukan.');
      }
      final draf = JurnalManualDraf.fromDb(rows.first);
      if (draf.status != StatusJurnalManualDraf.menungguOtorisasi) {
        throw const DomainValidationException(
          'Draf jurnal sudah diputus dan tidak dapat diproses lagi.',
        );
      }
      if (draf.dibuatOleh != null && draf.dibuatOleh == cleanPenyetuju) {
        throw const AuthorizationException(
          'Pembuat jurnal manual tidak dapat menolak jurnalnya sendiri.',
        );
      }
      // Keterangan diperbarui selagi masih menunggu otorisasi (masih boleh
      // diedit) supaya alasan penolakan tercatat sebelum draf beku.
      await txn.update(
        'jurnal_manual_draf',
        <String, Object?>{
          'keterangan': '${draf.keterangan ?? ''}\nDitolak: $cleanAlasan'
              .trim(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[drafId],
      );
      await txn.update(
        'jurnal_manual_draf',
        <String, Object?>{
          'status': StatusJurnalManualDraf.ditolak.value,
          'disetujui_oleh': cleanPenyetuju,
          'disetujui_pada': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[drafId],
      );
      await _enqueueDrafEvent(txn, drafId: drafId, nowIso: nowIso);
    });
  }

  /// Draf jurnal manual ikut sync agar status otorisasi terlihat di
  /// perangkat lain. Jurnal postingnya sendiri disinkirkan lewat event
  /// `jurnal_posted` dari mesin posting.
  Future<void> _enqueueDrafEvent(
    DatabaseExecutor txn, {
    required String drafId,
    required String nowIso,
  }) async {
    if (!await hasV5SyncSchema(txn)) return;
    final rows = await txn.query(
      'jurnal_manual_draf',
      where: 'id = ?',
      whereArgs: <Object?>[drafId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'jurnal_manual_draf',
      aggregateId: drafId,
      eventType: 'jurnal_manual_draf_upserted',
      payload: <String, Object?>{'draf': rows.first},
      now: _clock(),
      uuid: _uuid,
    );
  }

  // ---------------------------------------------------------------------------
  // Helper
  // ---------------------------------------------------------------------------

  /// Jurnal koreksi resmi untuk saldo awal yang sudah final. Baris final
  /// tidak pernah diubah: selisih nilai lama vs baru diposting sebagai
  /// jurnal `koreksi` yang seimbang, lengkap dengan alasan dan petugas.
  /// Neraca otomatis ikut berubah karena saldo diturunkan dari jurnal.
  Future<KoreksiSaldoAwalResult> buatJurnalKoreksiSaldoAwal({
    required String akunId,
    required int nominalBaru,
    required String alasan,
    required String aktorId,
    required PeranPengguna aktorPeran,
    String? tanggal,
    String? noBukti,
  }) async {
    _wajibApj(aktorPeran, 'membuat jurnal koreksi saldo awal');
    final cleanAlasan = alasan.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Alasan koreksi saldo awal wajib diisi.',
      );
    }
    if (nominalBaru < 0) {
      throw const DomainValidationException(
        'Nominal koreksi saldo awal tidak boleh negatif.',
      );
    }
    final now = _clock();
    final nowIso = now.toIso8601String();
    final tanggalJurnal = (tanggal == null || tanggal.trim().isEmpty)
        ? nowIso.substring(0, 10)
        : tanggal.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(tanggalJurnal)) {
      throw const DomainValidationException(
        'Tanggal koreksi harus berformat YYYY-MM-DD.',
      );
    }

    return _db.transaction((txn) async {
      final rows = await txn.query(
        'saldo_awal_akun',
        where: "akun_id = ? AND status = 'final'",
        orderBy: 'dibekukan_pada DESC, created_at DESC',
        limit: 1,
        whereArgs: <Object?>[akunId],
      );
      if (rows.isEmpty) {
        throw const DomainValidationException(
          'Saldo awal final untuk akun ini belum ada. Koreksi hanya berlaku '
          'setelah saldo awal dibekukan.',
        );
      }
      final lama = SaldoAwalAkun.fromDb(rows.first);
      final delta = nominalBaru - lama.nominal;
      if (delta == 0) {
        throw const DomainValidationException(
          'Nominal baru sama dengan nilai final; tidak ada koreksi.',
        );
      }
      final akun = await _akunAktifById(txn, akunId);
      final isDebit = akun.saldoNormal == 'debit';
      final naik = delta > 0;
      final nominal = delta.abs();
      final baris = <JurnalBarisInput>[
        JurnalBarisInput(
          kodeAkun: akun.kode,
          debit: isDebit == naik ? nominal : 0,
          kredit: isDebit == naik ? 0 : nominal,
          memo: 'Koreksi saldo awal ${akun.nama}',
        ),
        JurnalBarisInput(
          kodeAkun: AkunKode.saldoAwalLabaDitahan,
          debit: isDebit == naik ? 0 : nominal,
          kredit: isDebit == naik ? nominal : 0,
          memo: 'Penyeimbang koreksi saldo awal ${akun.nama}',
        ),
      ];
      final jurnalId = await _jurnalPostFromAkunId(
        txn,
        tipeSumber: 'koreksi',
        sumberId: akunId,
        peran: 'koreksi_saldo_awal',
        tanggal: tanggalJurnal,
        tanggalKas: (akun.kode == AkunKode.kas || akun.kode == AkunKode.bank)
            ? tanggalJurnal
            : null,
        baris: baris,
        noBukti: (noBukti == null || noBukti.trim().isEmpty)
            ? null
            : noBukti.trim(),
        keterangan:
            'Koreksi saldo awal ${akun.nama}: nilai lama ${lama.nominal} -> '
            'nilai baru $nominalBaru. Alasan: $cleanAlasan',
        dibuatOleh: aktorId,
        nowIso: nowIso,
        kunciIdempoten: 'koreksi_saldo_awal:$akunId:$nowIso',
      );
      return KoreksiSaldoAwalResult(
        jurnalId: jurnalId,
        akunId: akunId,
        saldoAwalId: lama.id,
        nilaiLama: lama.nominal,
        nilaiBaru: nominalBaru,
        selisih: delta,
        tanggal: tanggalJurnal,
        alasan: cleanAlasan,
        dibuatOleh: aktorId,
      );
    });
  }

  void _wajibApj(PeranPengguna peran, String aksi) {
    if (peran != PeranPengguna.apj) {
      throw AuthorizationException('Hanya APJ yang dapat $aksi.');
    }
  }

  Future<void> _wajibPeriodeTerbuka(
    DatabaseExecutor txn,
    String tanggal,
  ) async {
    final kode = tanggal.substring(0, 7);
    final rows = await txn.query(
      'periode_akuntansi',
      columns: <String>['status'],
      where: 'kode = ?',
      whereArgs: <Object?>[kode],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final status = rows.first['status'] as String;
    if (status != 'terbuka') {
      throw DomainValidationException(
        'Periode $kode berstatus $status; jurnal baru tidak dapat diposting. '
        'Koreksi hanya pada periode terbuka.',
      );
    }
  }

  Future<Akun> _akunAktifById(DatabaseExecutor txn, String akunId) async {
    final rows = await txn.query(
      'akun',
      where: 'id = ?',
      whereArgs: <Object?>[akunId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw DomainValidationException('Akun dengan id $akunId tidak ditemukan.');
    }
    final akun = Akun.fromDb(rows.first);
    if (!akun.isAktif) {
      throw DomainValidationException('Akun ${akun.kode} tidak aktif.');
    }
    return akun;
  }

  Future<String> _jurnalPostFromAkunId(
    DatabaseExecutor txn, {
    required String tipeSumber,
    required String sumberId,
    required String peran,
    required String tanggal,
    String? tanggalKas,
    required List<JurnalBarisInput> baris,
    String? noBukti,
    String? keterangan,
    String? dibuatOleh,
    String? jurnalAsalId,
    required String nowIso,
    String? kunciIdempoten,
  }) async {
    return _jurnalRepo.postInTxn(
      txn,
      tipeSumber: tipeSumber,
      sumberId: sumberId,
      peran: peran,
      tanggal: tanggal,
      tanggalKas: tanggalKas,
      baris: baris,
      noBukti: noBukti,
      keterangan: keterangan,
      dibuatOleh: dibuatOleh,
      jurnalAsalId: jurnalAsalId,
      kunciIdempoten: kunciIdempoten,
      now: DateTime.parse(nowIso),
    );
  }
}
