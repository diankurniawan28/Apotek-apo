import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/analitik.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';

/// KPI dashboard v0.9.0: semua angka dihitung on the fly dari jurnal,
/// transaksi, dan saldo batch. Tidak ada snapshot tersimpan. Rumus
/// penjualan dan margin mengikuti Laba Rugi (akun 4-* dan 5-1000) supaya
/// angkanya sama untuk periode yang sama.
class KpiRepository {
  KpiRepository(this._appDb, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<KpiRingkasan> ringkasan({String? aktorId}) async {
    await _wajibBolehLihat(aktorId);
    final now = _clock();
    final today = _tanggalIso(now);
    final awalBulan = _tanggalIso(DateTime(now.year, now.month, 1));
    final periode = today.substring(0, 7);

    final hariIni = await _penjualanDanMargin(today, today);
    final bulan = await _penjualanDanMargin(awalBulan, today);
    final jumlahNota = await _jumlahNota(periode);
    final pergerakan = await _pergerakanObat(today);
    final nilaiStok = await _nilaiStok();
    final ed = await _hitungBatchEd(today);
    final tren = await _tren12Bulan(now);

    return KpiRingkasan(
      tanggal: today,
      periodeBulan: periode,
      penjualanHariIni: hariIni.penjualan,
      penjualanBulan: bulan.penjualan,
      marginKotorBulan: bulan.margin,
      jumlahNotaBulan: jumlahNota,
      rataRataNotaBulan: jumlahNota == 0 ? 0 : bulan.penjualan ~/ jumlahNota,
      jumlahFastMoving: pergerakan.fast,
      jumlahSlowMoving: pergerakan.slow,
      nilaiStok: nilaiStok,
      batchEd30: ed.hingga30,
      batchEd60: ed.hingga60,
      batchEd90: ed.hingga90,
      tren: tren,
    );
  }

  Future<_PenjualanMargin> _penjualanDanMargin(
    String tanggalAwal,
    String tanggalAkhir,
  ) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        COALESCE(SUM(CASE WHEN a.kode LIKE '4-%' THEN b.kredit - b.debit ELSE 0 END), 0) AS penjualan,
        COALESCE(SUM(CASE WHEN a.kode = '5-1000' THEN b.debit - b.kredit ELSE 0 END), 0) AS hpp
      FROM jurnal j
      JOIN jurnal_baris b ON b.jurnal_id = j.id
      JOIN akun a ON a.id = b.akun_id
      WHERE j.tanggal >= ? AND j.tanggal <= ?
      ''',
      <Object?>[tanggalAwal, tanggalAkhir],
    );
    final row = rows.isEmpty ? const <String, Object?>{} : rows.first;
    final penjualan = (row['penjualan'] as int?) ?? 0;
    final hpp = (row['hpp'] as int?) ?? 0;
    return _PenjualanMargin(penjualan: penjualan, margin: penjualan - hpp);
  }

  Future<int> _jumlahNota(String periode) async {
    final rows = await _db.rawQuery(
      '''
      SELECT COUNT(*) AS jumlah
      FROM transaksi t
      WHERE substr(t.waktu_transaksi, 1, 7) = ?
        AND t.status_transaksi IN ('selesai', 'retur_sebagian', 'retur_penuh')
        AND t.status_bayar != 'void'
      ''',
      <Object?>[periode],
    );
    return rows.isEmpty ? 0 : (rows.first['jumlah'] as int?) ?? 0;
  }

  /// Fast moving: terjual >= 30 satuan dasar dalam 30 hari (rata-rata >= 1/hari).
  /// Slow moving: terjual 1..4 satuan dasar dalam 30 hari.
  Future<_PergerakanObat> _pergerakanObat(String today) async {
    final mulai = _tanggalIso(
      DateTime.parse(today).subtract(const Duration(days: 29)),
    );
    final rows = await _db.rawQuery(
      '''
      SELECT ti.obat_id, SUM(ti.qty_dasar) AS qty
      FROM transaksi_item ti
      JOIN transaksi t ON t.id = ti.transaksi_id
      WHERE t.status_transaksi IN ('selesai', 'retur_sebagian', 'retur_penuh')
        AND t.status_bayar != 'void'
        AND substr(t.waktu_transaksi, 1, 10) >= ?
        AND substr(t.waktu_transaksi, 1, 10) <= ?
      GROUP BY ti.obat_id
      ''',
      <Object?>[mulai, today],
    );
    var fast = 0;
    var slow = 0;
    for (final row in rows) {
      final qty = (row['qty'] as int?) ?? 0;
      if (qty >= 30) {
        fast++;
      } else if (qty >= 1 && qty <= 4) {
        slow++;
      }
    }
    return _PergerakanObat(fast: fast, slow: slow);
  }

  Future<int> _nilaiStok() async {
    final rows = await _db.rawQuery(
      '''
      SELECT COALESCE(SUM(x.saldo * b.harga_beli_satuan_dasar), 0) AS nilai
      FROM (
        SELECT batch_id, SUM(efek_stok_aktif) AS saldo
        FROM mutasi_stok
        GROUP BY batch_id
        HAVING saldo > 0
      ) x
      JOIN batch_obat b ON b.id = x.batch_id
      ''',
    );
    return rows.isEmpty ? 0 : (rows.first['nilai'] as int?) ?? 0;
  }

  Future<_BatchEd> _hitungBatchEd(String today) async {
    final rows = await _db.rawQuery(
      '''
      SELECT b.tanggal_ed, COALESCE(SUM(m.efek_stok_aktif), 0) AS saldo
      FROM batch_obat b
      LEFT JOIN mutasi_stok m ON m.batch_id = b.id
      WHERE b.status_batch = 'aktif'
      GROUP BY b.id
      HAVING saldo > 0
      ''',
    );
    final hariIni = DateTime.parse(today);
    var hingga30 = 0;
    var hingga60 = 0;
    var hingga90 = 0;
    for (final row in rows) {
      final ed = DateTime.tryParse(row['tanggal_ed'] as String? ?? '');
      if (ed == null) continue;
      final sisa = ed.difference(hariIni).inDays;
      if (sisa <= 90) hingga90++;
      if (sisa <= 60) hingga60++;
      if (sisa <= 30) hingga30++;
    }
    return _BatchEd(hingga30: hingga30, hingga60: hingga60, hingga90: hingga90);
  }

  Future<List<TrenKpiBulanan>> _tren12Bulan(DateTime now) async {
    final awal = DateTime(now.year, now.month - 11, 1);
    final akhir = DateTime(now.year, now.month + 1, 0);
    final rows = await _db.rawQuery(
      '''
      SELECT
        substr(j.tanggal, 1, 7) AS bulan,
        COALESCE(SUM(CASE WHEN a.kode LIKE '4-%' THEN b.kredit - b.debit ELSE 0 END), 0) AS penjualan,
        COALESCE(SUM(CASE WHEN a.kode = '5-1000' THEN b.debit - b.kredit ELSE 0 END), 0) AS hpp
      FROM jurnal j
      JOIN jurnal_baris b ON b.jurnal_id = j.id
      JOIN akun a ON a.id = b.akun_id
      WHERE j.tanggal >= ? AND j.tanggal <= ?
      GROUP BY bulan
      ''',
      <Object?>[_tanggalIso(awal), _tanggalIso(akhir)],
    );
    final perBulan = <String, _PenjualanMargin>{
      for (final row in rows)
        row['bulan'] as String: _PenjualanMargin(
          penjualan: (row['penjualan'] as int?) ?? 0,
          margin:
              ((row['penjualan'] as int?) ?? 0) - ((row['hpp'] as int?) ?? 0),
        ),
    };
    final hasil = <TrenKpiBulanan>[];
    for (var i = 11; i >= 0; i--) {
      final bulanDate = DateTime(now.year, now.month - i, 1);
      final kunci = _tanggalIso(bulanDate).substring(0, 7);
      final nilai = perBulan[kunci] ?? const _PenjualanMargin();
      hasil.add(
        TrenKpiBulanan(
          bulan: kunci,
          penjualan: nilai.penjualan,
          marginKotor: nilai.margin,
        ),
      );
    }
    return List<TrenKpiBulanan>.unmodifiable(hasil);
  }

  Future<void> _wajibBolehLihat(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Dashboard KPI hanya dapat dibuka oleh APJ atau Apoteker Pendamping. '
        'Pilih pengguna apoteker terlebih dahulu.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: AksiRbac.bacaLaporanKeuangan,
      now: _clock(),
    );
  }

  String _tanggalIso(DateTime d) {
    String dua(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${dua(d.month)}-${dua(d.day)}';
  }
}

class _PenjualanMargin {
  const _PenjualanMargin({this.penjualan = 0, this.margin = 0});

  final int penjualan;
  final int margin;
}

class _PergerakanObat {
  const _PergerakanObat({required this.fast, required this.slow});

  final int fast;
  final int slow;
}

class _BatchEd {
  const _BatchEd({
    required this.hingga30,
    required this.hingga60,
    required this.hingga90,
  });

  final int hingga30;
  final int hingga60;
  final int hingga90;
}
