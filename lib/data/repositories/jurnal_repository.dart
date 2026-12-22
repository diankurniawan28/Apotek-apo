import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/domain_exceptions.dart';
import '../db/app_database.dart';
import 'sync_db_helper.dart';

/// Kode akun bawaan (COA seed v9). Dipakai mesin posting untuk memetakan
/// kejadian bisnis ke baris jurnal tanpa hardcode id UUID.
abstract final class AkunKode {
  static const kas = '1-1000';
  static const bank = '1-1100';
  static const piutang = '1-1200';
  static const persediaan = '1-1300';
  static const ppnMasukan = '1-1400';
  static const asetTetap = '1-1500';
  static const utangPbf = '2-1000';
  static const ppnKeluaran = '2-1100';
  static const utangLain = '2-1200';
  static const saldoPelanggan = '2-1300';
  static const utangKonsinyasi = '2-1400';
  static const modalPemilik = '3-1000';
  static const prive = '3-1100';
  static const saldoAwalLabaDitahan = '3-2000';
  static const penjualanObat = '4-1000';
  static const tuslahEmbalase = '4-1100';
  static const returPenjualan = '4-1200';
  static const diskonPenjualan = '4-1300';
  static const pembulatanPenjualan = '4-1400';
  static const hppPenjualan = '5-1000';
  static const bebanGaji = '6-1000';
  static const bebanSewa = '6-1100';
  static const bebanListrikAir = '6-1200';
  static const bebanOperasionalLain = '6-1300';
  static const bebanPemakaianInternal = '6-1400';
  static const pendapatanLain = '7-1000';
  static const selisihLebihOpname = '7-1100';
  static const bebanLain = '8-1000';
  static const selisihKurangOpname = '8-1100';
  static const bebanSusutPemusnahan = '8-1200';
  static const bebanPajakAdministrasi = '8-1300';
}

/// Skema akuntansi v9 tersedia bila tabel `jurnal` sudah ada; dipakai untuk
/// menjaga kompatibilitas database legacy (pra-v9) yang masih dipakai uji.
Future<bool> hasV9AkuntansiSchema(DatabaseExecutor executor) async {
  final rows = await executor.rawQuery(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'jurnal' LIMIT 1",
  );
  return rows.isNotEmpty;
}

Future<String> tabelJurnalEfektif(DatabaseExecutor executor) async =>
    ((await executor.rawQuery('PRAGMA user_version')).single.values.single as int) >= 16
        ? 'jurnal_efektif'
        : 'jurnal';

/// Satu baris jurnal yang akan diposting; tepat satu sisi harus > 0.
class JurnalBarisInput {
  const JurnalBarisInput({
    required this.kodeAkun,
    int? debit,
    int? kredit,
    this.memo,
  })  : debit = debit ?? 0,
        kredit = kredit ?? 0;

  final String kodeAkun;
  final int debit;
  final int kredit;
  final String? memo;
}

/// Mesin posting jurnal (Fase 5). Semua jurnal ditulis append-only dengan
/// kunci idempoten `<tipe_sumber>:<sumber_id>:<peran>` sehingga event yang
/// sama yang diterapkan dua kali (lokal maupun sync) tidak membuat jurnal
/// ganda. Jumlah baris dijaga trigger `trg_jurnal_baris_max_rows` dan
/// dihitung ulang di sini sebelum transaksi selesai.
class JurnalRepository {
  JurnalRepository(
    AppDatabase appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final Uuid _uuid;
  final DateTime Function() _clock;

  /// Posting satu jurnal di dalam transaksi pemanggil. Mengembalikan id
  /// jurnal (yang baru, atau yang sudah ada bila kunci idempoten sama).
  Future<String> postInTxn(
    DatabaseExecutor txn, {
    required String tipeSumber,
    required String? sumberId,
    required String peran,
    required String tanggal,
    String? tanggalKas,
    required List<JurnalBarisInput> baris,
    String? keterangan,
    String? noBukti,
    String? dibuatOleh,
    String? jurnalAsalId,
    DateTime? now,
    String? kunciIdempoten,
    String? idJurnal,
  }) async {
    final kunciFinal = kunciIdempoten ?? '$tipeSumber:${sumberId ?? '-'}:$peran';

    final existing = await txn.query(
      'jurnal',
      columns: <String>['id'],
      where: 'kunci_idempoten = ?',
      whereArgs: <Object?>[kunciFinal],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return existing.first['id'] as String;
    }

    final effectiveNow = now ?? _clock();
    final nowIso = effectiveNow.toIso8601String();

    // Baris bernilai 0 tidak punya muatan ekonomi dan ditolak CHECK tabel.
    final barisAktif = baris
        .where((b) => b.debit > 0 || b.kredit > 0)
        .toList(growable: false);
    if (barisAktif.length < 2) {
      throw const DomainValidationException(
        'Jurnal wajib memiliki minimal 2 baris bernilai.',
      );
    }

    var totalDebit = 0;
    var totalKredit = 0;
    for (final b in barisAktif) {
      totalDebit += b.debit;
      totalKredit += b.kredit;
    }
    if (totalDebit != totalKredit) {
      throw DomainValidationException(
        'Jurnal tidak seimbang: debit $totalDebit vs kredit $totalKredit.',
      );
    }

    final akunIds = await _resolveAkunIds(txn, barisAktif);

    final deviceCode = await _deviceCodeInExecutor(txn);
    final periode =
        '${tanggal.substring(0, 4)}-${tanggal.substring(5, 7)}';
    final nomorJurnal = await _generateNomorJurnal(txn, periode, deviceCode);

    await _wajibPeriodeTerbuka(txn, tanggal);
    if (tanggalKas != null && tanggalKas != tanggal) {
      await _wajibPeriodeTerbuka(txn, tanggalKas);
    }

    final jurnalId = idJurnal ?? _uuid.v4();
    await _pastikanPeriode(txn, tanggal, nowIso);
    await txn.insert('jurnal', <String, Object?>{
      'id': jurnalId,
      'nomor_jurnal': nomorJurnal,
      'tanggal': tanggal,
      'tanggal_kas': tanggalKas,
      'waktu_posting': nowIso,
      'tipe_sumber': tipeSumber,
      'sumber_id': sumberId,
      'kunci_idempoten': kunciFinal,
      'jurnal_asal_id': jurnalAsalId,
      'keterangan': keterangan,
      'no_bukti': noBukti,
      'jumlah_baris': barisAktif.length,
      'total_debit': totalDebit,
      'total_kredit': totalKredit,
      'dibuat_oleh': dibuatOleh,
      'created_at': nowIso,
    });

    final barisIds = <String>[];
    for (var i = 0; i < barisAktif.length; i++) {
      final b = barisAktif[i];
      final barisId = idJurnal == null
          ? _uuid.v4()
          : _uuid.v5(Namespace.url.value, 'jurnal-baris-$jurnalId-${i + 1}');
      barisIds.add(barisId);
      await txn.insert('jurnal_baris', <String, Object?>{
        'id': barisId,
        'jurnal_id': jurnalId,
        'akun_id': akunIds[b.kodeAkun],
        'debit': b.debit,
        'kredit': b.kredit,
        'memo': b.memo,
        'urutan': i + 1,
      });
    }

    // Atomisitas: hitung ulang jumlah baris nyata; bila tidak sama dengan
    // kepala, batalkan seluruh transaksi (throw melempar rollback pemanggil).
    final recount = await txn.rawQuery(
      'SELECT COUNT(*) AS c FROM jurnal_baris WHERE jurnal_id = ?',
      <Object?>[jurnalId],
    );
    if (((recount.first['c'] as int?) ?? 0) != barisAktif.length) {
      throw const DomainValidationException(
        'Jumlah baris jurnal tidak sama dengan kepala; transaksi dibatalkan.',
      );
    }

    // Jurnal ikut sync append-only. Baris disertakan utuh supaya perangkat
    // penerima menulis angka yang sama tanpa menghitung ulang HPP/PPN.
    if (await hasV5SyncSchema(txn)) {
      // Jurnal bisa tiba sebelum paket stok faktur.
      final faktur = tipeSumber == 'pembelian' || tipeSumber == 'batal_faktur_pbf'
          ? await txn.query('pembelian', columns: ['supplier_id', 'nomor_faktur', 'tanggal_faktur'],
              where: 'id = ?', whereArgs: [sumberId])
          : null;
      await enqueueOutboxEvent(
        txn,
        aggregateType: 'jurnal',
        aggregateId: jurnalId,
        eventType: 'jurnal_posted',
        payload: <String, Object?>{
          if (faktur != null && faktur.isNotEmpty) 'faktur': faktur.single,
          'jurnal': <String, Object?>{
            'id': jurnalId,
            'nomor_jurnal': nomorJurnal,
            'tanggal': tanggal,
            'tanggal_kas': tanggalKas,
            'waktu_posting': nowIso,
            'tipe_sumber': tipeSumber,
            'sumber_id': sumberId,
            'kunci_idempoten': kunciFinal,
            'jurnal_asal_id': jurnalAsalId,
            'keterangan': keterangan,
            'no_bukti': noBukti,
            'jumlah_baris': barisAktif.length,
            'total_debit': totalDebit,
            'total_kredit': totalKredit,
            'dibuat_oleh': dibuatOleh,
            'created_at': nowIso,
          },
          'peran': peran,
          'baris': <Map<String, Object?>>[
            for (var i = 0; i < barisAktif.length; i++)
              <String, Object?>{
                'id': barisIds[i],
                'jurnal_id': jurnalId,
                'akun_id': akunIds[barisAktif[i].kodeAkun],
                'debit': barisAktif[i].debit,
                'kredit': barisAktif[i].kredit,
                'memo': barisAktif[i].memo,
                'urutan': i + 1,
              },
          ],
        },
        now: effectiveNow,
        uuid: _uuid,
      );
    }

    return jurnalId;
  }

  /// Posting jurnal pembalikan dari jurnal sumber yang sudah ada: seluruh
  /// baris sumber dibaca lalu debit/kreditnya ditukar. Dipakai untuk void
  /// penjualan dan pembatalan faktur pembelian agar kebalikannya pasti
  /// identik dengan jurnal asal (kebijakan brief Bagian 4.6).
  Future<String?> postReversalInTxn(
    DatabaseExecutor txn, {
    required String tipeSumberSumber,
    required String sumberId,
    required String peranSumber,
    required String tipeSumberBalik,
    required String sumberIdBalik,
    required String peranBalik,
    required String tanggal,
    String? tanggalKas,
    String? keterangan,
    String? dibuatOleh,
    String? noBukti,
    DateTime? now,
    bool tautkanJurnalAsal = false,
    String? jurnalSumberPenggantiId,
  }) async {
    final kunciSumber = '$tipeSumberSumber:$sumberId:$peranSumber';
    final sumberRows = await txn.query(
      'jurnal',
      columns: ['id', 'tanggal_kas'],
      where: jurnalSumberPenggantiId == null
          ? 'kunci_idempoten = ?'
          : 'id = ? AND sumber_id = ?',
      whereArgs: jurnalSumberPenggantiId == null
          ? [kunciSumber]
          : [jurnalSumberPenggantiId, sumberId],
      limit: 1,
    );
    if (sumberRows.isEmpty) return null;
    final jurnalSumberId = sumberRows.first['id'] as String;
    final tanggalKasSumber = sumberRows.first['tanggal_kas'] as String?;

    final barisRows = await txn.rawQuery(
      'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit, b.memo AS memo '
      'FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id '
      'WHERE b.jurnal_id = ? ORDER BY b.urutan',
      <Object?>[jurnalSumberId],
    );
    final barisBalik = <JurnalBarisInput>[
      for (final row in barisRows)
        JurnalBarisInput(
          kodeAkun: row['kode'] as String,
          debit: (row['kredit'] as int?) ?? 0,
          kredit: (row['debit'] as int?) ?? 0,
          memo: row['memo'] as String?,
        ),
    ];
    if (barisBalik.isEmpty) return null;

    return postInTxn(
      txn,
      tipeSumber: tipeSumberBalik,
      sumberId: sumberIdBalik,
      jurnalAsalId: tautkanJurnalAsal ? jurnalSumberId : null,
      peran: peranBalik,
      tanggal: tanggal,
      // Jurnal asal yang menyentuh kas/bank dibalik pada tanggal pembalikan,
      // karena arus kasnya terjadi hari ini, bukan tanggal dokumen asal.
      tanggalKas: tanggalKas ?? (tanggalKasSumber != null ? tanggal : null),
      baris: barisBalik,
      keterangan: keterangan,
      noBukti: noBukti,
      dibuatOleh: dibuatOleh,
      now: now,
    );
  }

  /// Void penjualan Tempo yang sudah menerima pembayaran piutang (brief 4.8):
  /// sisi penjualan dibalik penuh, tetapi Piutang hanya dikredit sebesar
  /// `sisaPiutang`; selisihnya dikredit ke akun refund pilihan owner
  /// (Kas/Bank/Saldo Pelanggan). Kunci idempoten sama dengan pembalikan
  /// biasa: `void_penjualan:<sumberId>:pendapatan`.
  Future<String?> postVoidPendapatanSetelahBayarInTxn(
    DatabaseExecutor txn, {
    required String sumberId,
    required String tanggal,
    required int sisaPiutang,
    required String kodeAkunRefund,
    String? keterangan,
    String? dibuatOleh,
    DateTime? now,
  }) async {
    final kunciSumber = 'penjualan:$sumberId:pendapatan';
    final sumberRows = await txn.rawQuery(
      'SELECT id FROM jurnal WHERE kunci_idempoten = ? LIMIT 1',
      <Object?>[kunciSumber],
    );
    if (sumberRows.isEmpty) return null;
    final jurnalSumberId = sumberRows.first['id'] as String;

    final barisRows = await txn.rawQuery(
      'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit, b.memo AS memo '
      'FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id '
      'WHERE b.jurnal_id = ? ORDER BY b.urutan',
      <Object?>[jurnalSumberId],
    );
    if (barisRows.isEmpty) return null;

    final barisBalik = <JurnalBarisInput>[];
    var piutangDebit = 0;
    for (final row in barisRows) {
      final kode = row['kode'] as String;
      final debit = (row['debit'] as int?) ?? 0;
      final kredit = (row['kredit'] as int?) ?? 0;
      if (kode == AkunKode.piutang && debit > 0) {
        piutangDebit += debit;
        continue;
      }
      barisBalik.add(
        JurnalBarisInput(
          kodeAkun: kode,
          debit: kredit,
          kredit: debit,
          memo: row['memo'] as String?,
        ),
      );
    }
    if (piutangDebit == 0) return null;
    if (sisaPiutang < 0 || sisaPiutang > piutangDebit) {
      throw DomainValidationException(
        'Sisa piutang $sisaPiutang tidak valid terhadap jurnal piutang '
        '$piutangDebit.',
      );
    }
    final refund = piutangDebit - sisaPiutang;
    final refundKeKasBank =
        refund > 0 &&
        (kodeAkunRefund == AkunKode.kas || kodeAkunRefund == AkunKode.bank);
    if (sisaPiutang > 0) {
      barisBalik.add(
        JurnalBarisInput(
          kodeAkun: AkunKode.piutang,
          kredit: sisaPiutang,
          memo: 'Sisa piutang dibatalkan',
        ),
      );
    }
    if (refund > 0) {
      barisBalik.add(
        JurnalBarisInput(
          kodeAkun: kodeAkunRefund,
          kredit: refund,
          memo: 'Refund pembayaran piutang',
        ),
      );
    }
    return postInTxn(
      txn,
      tipeSumber: 'void_penjualan',
      sumberId: sumberId,
      peran: 'pendapatan',
      tanggal: tanggal,
      // Refund ke Kas/Bank adalah arus kas pada hari void. Tanpa
      // tanggalKas, baris Kas/Bank kredit tidak masuk Arus Kas (brief 4.8).
      tanggalKas: refundKeKasBank ? tanggal : null,
      baris: barisBalik,
      keterangan: keterangan,
      dibuatOleh: dibuatOleh,
      now: now,
    );
  }

  Future<Map<String, String>> _resolveAkunIds(
    DatabaseExecutor txn,
    List<JurnalBarisInput> baris,
  ) async {
    final kodes = baris.map((b) => b.kodeAkun).toSet().toList();
    final placeholders = List.filled(kodes.length, '?').join(', ');
    final rows = await txn.rawQuery(
      'SELECT id, kode FROM akun WHERE kode IN ($placeholders)',
      kodes,
    );
    final byKode = <String, String>{
      for (final row in rows) row['kode'] as String: row['id'] as String,
    };
    for (final kode in kodes) {
      if (!byKode.containsKey(kode)) {
        throw DomainValidationException(
          'Akun dengan kode $kode tidak ditemukan di bagan akun.',
        );
      }
    }
    return byKode;
  }

  /// Periode akuntansi dibuat otomatis saat jurnal pertama di bulan itu
  /// (brief Bagian 6). `INSERT OR IGNORE` agar retry idempoten.
  Future<void> _pastikanPeriode(
    DatabaseExecutor txn,
    String tanggal,
    String nowIso,
  ) async {
    final kode = tanggal.substring(0, 7);
    final tahun = int.parse(kode.substring(0, 4));
    final bulan = int.parse(kode.substring(5, 7));
    final next = bulan == 12
        ? DateTime(tahun + 1, 1, 1)
        : DateTime(tahun, bulan + 1, 1);
    final last = next.subtract(const Duration(days: 1));
    final b = last.month.toString().padLeft(2, '0');
    final d = last.day.toString().padLeft(2, '0');
    await txn.insert(
      'periode_akuntansi',
      <String, Object?>{
        'id': _uuid.v4(),
        'kode': kode,
        'tanggal_awal': '$kode-01',
        'tanggal_akhir': '${last.year}-$b-$d',
        'status': 'terbuka',
        'created_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// Periode tertutup tidak menerima jurnal baru (brief 4.10). Periode yang
  /// belum ada dibiarkan; postInTxn membuatnya otomatis sebagai terbuka.
  Future<void> _wajibPeriodeTerbuka(
    DatabaseExecutor txn,
    String tanggal,
  ) async {
    if (tanggal.length < 7) return;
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

  Future<String> _deviceCodeInExecutor(DatabaseExecutor txn) async {
    final rows = await txn.query(
      'sync_state',
      columns: <String>['device_code'],
      where: 'id = ?',
      whereArgs: <Object?>['default'],
      limit: 1,
    );
    if (rows.isEmpty) return 'A';
    return (rows.first['device_code'] as String?) ?? 'A';
  }

  /// Nomor tampil `JU-YYYY-MM-<kode_perangkat>-<urutan>`; urutan dihitung
  /// per perangkat per bulan. UNIQUE nomor_jurnal dijaga retry.
  Future<String> _generateNomorJurnal(
    DatabaseExecutor txn,
    String periode,
    String deviceCode,
  ) async {
    final prefix = 'JU-$periode-$deviceCode-';
    final countRows = await txn.rawQuery(
      'SELECT COUNT(*) AS c FROM jurnal WHERE nomor_jurnal LIKE ?',
      <Object?>['$prefix%'],
    );
    var urutan = ((countRows.first['c'] as int?) ?? 0) + 1;
    while (true) {
      final candidate = '$prefix${urutan.toString().padLeft(3, '0')}';
      final exists = await txn.query(
        'jurnal',
        columns: <String>['id'],
        where: 'nomor_jurnal = ?',
        whereArgs: <Object?>[candidate],
        limit: 1,
      );
      if (exists.isEmpty) return candidate;
      urutan++;
    }
  }
}
