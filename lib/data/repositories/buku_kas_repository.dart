import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/akun_kas.dart';
import '../../domain/models/buku_kas.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'jurnal_repository.dart';
import 'shift_repository.dart';

/// Buku kas. Saldo TIDAK disimpan di tabel sendiri: saldo berjalan adalah
/// penjumlahan `debit - kredit` dari `jurnal_baris` pada akun yang dipetakan
/// `akun_kas`. Dengan begitu buku kas selalu cocok dengan jurnal dan neraca.
///
/// Dasar tanggal adalah `jurnal.tanggal_kas` (tanggal uang bergerak), bukan
/// `tanggal` jurnal. Baris lama yang `tanggal_kas`-nya NULL memakai `tanggal`
/// sebagai fallback dan ditandai di model lewat [BukuKasBaris
/// .isTanggalKasFallback].
class BukuKasRepository {
  BukuKasRepository(this._appDb);

  final AppDatabase _appDb;

  Database get _db => _appDb.db;

  static const String _tanggalKasSql =
      'COALESCE(j.tanggal_kas, j.tanggal)';

  Future<List<AkunKas>> listAkunKas() async {
    final rows = await _db.rawQuery('''
      SELECT akun_kas.*, akun.kode AS akun_kode, akun.nama AS akun_nama
      FROM akun_kas
      JOIN akun ON akun.id = akun_kas.akun_id
      WHERE akun_kas.is_aktif = 1
      ORDER BY akun_kas.is_default DESC, akun_kas.nama COLLATE NOCASE ASC
    ''');
    return rows.map(AkunKas.fromDbMap).toList(growable: false);
  }

  Future<AkunKas?> _loadAkunKas(String akunKasId) async {
    final rows = await _db.rawQuery('''
      SELECT akun_kas.*, akun.kode AS akun_kode, akun.nama AS akun_nama
      FROM akun_kas
      JOIN akun ON akun.id = akun_kas.akun_id
      WHERE akun_kas.id = ?
      LIMIT 1
    ''', <Object?>[akunKasId]);
    if (rows.isEmpty) return null;
    return AkunKas.fromDbMap(rows.first);
  }

  /// Saldo kumulatif akun kas sampai `sampaiTanggal` (inklusif, dasar
  /// `tanggal_kas`). Bila null, seluruh jurnal dihitung.
  Future<int> saldoSampai(
    String akunKasId, {
    String? sampaiTanggal,
  }) async {
    final jurnal = await tabelJurnalEfektif(_db);
    final akun = await _loadAkunKas(akunKasId);
    if (akun == null) {
      throw const DomainValidationException('Akun kas tidak ditemukan.');
    }
    final whereTanggal =
        sampaiTanggal == null ? '' : 'AND $_tanggalKasSql <= ?';
    final args = <Object?>[akun.akunId];
    if (sampaiTanggal != null) args.add(sampaiTanggal);
    final rows = await _db.rawQuery('''
      SELECT COALESCE(SUM(jb.debit - jb.kredit), 0) AS saldo
      FROM jurnal_baris jb
      JOIN $jurnal j ON j.id = jb.jurnal_id
      WHERE jb.akun_id = ?
      $whereTanggal
    ''', args);
    return (rows.first['saldo'] as int?) ?? 0;
  }

  /// Buku kas untuk rentang tanggal kas. `saldoAwal` = saldo sebelum
  /// `tanggalAwal`, tiap baris memuat saldo berjalan. RBAC: hanya APJ dan
  /// Apoteker Pendamping (kasir/TTK ditolak) bila ditekan di lapisan data.
  Future<BukuKasRekap> bukuKas({
    required String akunKasId,
    required String tanggalAwal,
    required String tanggalAkhir,
    String? aktorId,
  }) async {
    await _wajibBolehBaca(aktorId);
    final akun = await _loadAkunKas(akunKasId);
    if (akun == null) {
      throw const DomainValidationException('Akun kas tidak ditemukan.');
    }
    final awal = _validTanggal(tanggalAwal, 'Tanggal awal');
    final akhir = _validTanggal(tanggalAkhir, 'Tanggal akhir');
    if (awal.compareTo(akhir) > 0) {
      throw const DomainValidationException(
        'Tanggal awal tidak boleh setelah tanggal akhir.',
      );
    }
    final saldoAwal = await _saldoSebelum(akun.akunId, awal);
    final rows = await _queryBarisKas(
      akunId: akun.akunId,
      tanggalAwal: awal,
      tanggalAkhir: akhir,
    );

    var running = saldoAwal;
    var totalDebit = 0;
    var totalKredit = 0;
    final baris = <BukuKasBaris>[];
    for (final row in rows) {
      final debit = (row['debit'] as int?) ?? 0;
      final kredit = (row['kredit'] as int?) ?? 0;
      totalDebit += debit;
      totalKredit += kredit;
      running += debit - kredit;
      baris.add(
        BukuKasBaris(
          jurnalId: row['jurnal_id'] as String,
          nomorJurnal: row['nomor_jurnal'] as String,
          tanggal: row['tanggal_kas'] as String,
          tanggalJurnal: row['tanggal_jurnal'] as String,
          isTanggalKasFallback: row['tanggal_kas_asli'] == null,
          noBukti: row['no_bukti'] as String?,
          nomorBuktiSumber: row['nomor_bukti_sumber'] as String?,
          keterangan: row['keterangan'] as String?,
          tipeSumber: row['tipe_sumber'] as String?,
          shiftId: row['shift_id'] as String?,
          namaPetugas: row['nama_petugas'] as String?,
          debit: debit,
          kredit: kredit,
          saldo: running,
        ),
      );
    }
    return BukuKasRekap(
      akunKas: akun,
      tanggalAwal: awal,
      tanggalAkhir: akhir,
      saldoAwal: saldoAwal,
      totalDebit: totalDebit,
      totalKredit: totalKredit,
      baris: List<BukuKasBaris>.unmodifiable(baris),
    );
  }

  /// Laporan serah terima kas per shift untuk rentang tanggal kas. Angka per
  /// shift membaca jurnal kas dari penjualan dan pengembalian yang tertaut
  /// ke laci. RBAC: APJ dan Apoteker Pendamping melihat
  /// semua shift, Kasir hanya shift miliknya sendiri, TTK ditolak.
  Future<BukuKasShiftRekap> bukuKasShift({
    required String akunKasId,
    required String tanggalAwal,
    required String tanggalAkhir,
    String? aktorId,
  }) async {
    final aktor = await _wajibBolehBacaShift(aktorId);
    final akun = await _loadAkunKas(akunKasId);
    if (akun == null) {
      throw const DomainValidationException('Akun kas tidak ditemukan.');
    }
    final awal = _validTanggal(tanggalAwal, 'Tanggal awal');
    final akhir = _validTanggal(tanggalAkhir, 'Tanggal akhir');
    if (awal.compareTo(akhir) > 0) {
      throw const DomainValidationException(
        'Tanggal awal tidak boleh setelah tanggal akhir.',
      );
    }
    final saldoAwal = await _saldoSebelum(akun.akunId, awal);
    final rows = await _queryBarisKas(
      akunId: akun.akunId,
      tanggalAwal: awal,
      tanggalAkhir: akhir,
    );

    final shiftInfo = await _loadShiftInfo();

    var running = saldoAwal;
    final baris = <BukuKasShiftBaris>[];
    String? currentShiftId;
    var segAwal = saldoAwal;
    var segMasuk = 0;
    var segKeluar = 0;
    var segJumlah = 0;

    void flushSegment() {
      final info = currentShiftId == null ? null : shiftInfo[currentShiftId];
      baris.add(
        BukuKasShiftBaris(
          shiftId: currentShiftId,
          nomorShift: info?.nomorShift ?? 'LUAR SHIFT',
          namaPetugas: info?.namaPetugas,
          waktuBuka: info?.waktuBuka,
          waktuTutup: info?.waktuTutup,
          saldoAwal: segAwal,
          totalMasuk: segMasuk,
          totalKeluar: segKeluar,
          saldoAkhir: segAwal + segMasuk - segKeluar,
          jumlahTransaksi: segJumlah,
          kasFisik: info?.kasFisik,
          selisihKas: info?.selisihKas,
          namaPenutup: info?.namaPenutup,
          isLuarShift: currentShiftId == null,
        ),
      );
    }

    for (final row in rows) {
      final shiftId = row['shift_id'] as String?;
      final debit = (row['debit'] as int?) ?? 0;
      final kredit = (row['kredit'] as int?) ?? 0;
      if (segJumlah > 0 && shiftId != currentShiftId) {
        flushSegment();
        segAwal = running;
        segMasuk = 0;
        segKeluar = 0;
        segJumlah = 0;
      }
      currentShiftId = shiftId;
      segMasuk += debit;
      segKeluar += kredit;
      segJumlah += 1;
      running += debit - kredit;
    }
    if (segJumlah > 0) flushSegment();

    var hasil = baris;
    var saldoAwalLaporan = saldoAwal;
    if (aktor != null && aktor.peran == PeranPengguna.kasir) {
      hasil = baris
          .where(
            (b) =>
                !b.isLuarShift &&
                b.shiftId != null &&
                shiftInfo[b.shiftId!]?.penggunaId == aktor.id,
          )
          .toList(growable: false);
      if (hasil.isNotEmpty) saldoAwalLaporan = hasil.first.saldoAwal;
    } else if (aktor != null && aktor.peran == PeranPengguna.ttk) {
      throw const AuthorizationException(
        'TTK tidak dapat membuka laporan serah terima kas.',
      );
    }
    return BukuKasShiftRekap(
      akunKas: akun,
      tanggalAwal: awal,
      tanggalAkhir: akhir,
      saldoAwal: saldoAwalLaporan,
      baris: List<BukuKasShiftBaris>.unmodifiable(hasil),
    );
  }

  Future<List<Map<String, Object?>>> _queryBarisKas({
    required String akunId,
    required String tanggalAwal,
    required String tanggalAkhir,
  }) => _db.transaction((txn) async {
    final jurnal = await tabelJurnalEfektif(txn);
    final adaSkemaRetur = await AppDatabase.hasShiftRefundSchema(txn);
    final shiftRefund = adaSkemaRetur ? 'r.shift_refund_id' : 'NULL';
    final rows = await txn.rawQuery('''
      SELECT j.id AS jurnal_id,
             j.nomor_jurnal,
             j.tanggal AS tanggal_jurnal,
             j.tanggal_kas AS tanggal_kas_asli,
             $_tanggalKasSql AS tanggal_kas,
             j.no_bukti,
             j.keterangan,
             j.tipe_sumber,
             r.id AS retur_id,
             jb.debit,
             jb.kredit,
             COALESCE(t.shift_id, $shiftRefund) AS shift_id,
             COALESCE(t.nomor_nota, nota_retur.nomor_nota) AS nomor_bukti_sumber,
             COALESCE(pg.nama, t.nama_kasir) AS nama_petugas
      FROM jurnal_baris jb
      JOIN $jurnal j ON j.id = jb.jurnal_id
      LEFT JOIN transaksi t
        ON t.id = j.sumber_id AND j.tipe_sumber = 'penjualan'
      LEFT JOIN retur_penjualan r
        ON r.id = j.sumber_id AND j.tipe_sumber = 'retur_penjualan'
      LEFT JOIN transaksi nota_retur ON nota_retur.id = r.transaksi_id
      LEFT JOIN pengguna pg ON pg.id = t.petugas_id
      WHERE jb.akun_id = ?
        AND $_tanggalKasSql >= ?
        AND $_tanggalKasSql <= ?
      ORDER BY $_tanggalKasSql ASC,
               j.created_at ASC,
               j.nomor_jurnal ASC,
               jb.id ASC
    ''', <Object?>[akunId, tanggalAwal, tanggalAkhir]);
    if (!adaSkemaRetur || !rows.any((row) => row['retur_id'] != null)) {
      return rows;
    }
    final alokasi = await ShiftRepository.alokasiReturTunaiTransisi(txn);
    return [
      for (final row in rows)
        if (alokasi[row['retur_id']] case final efektif?)
          {...row, 'shift_id': efektif.shiftId}
        else
          row,
    ];
  }, exclusive: false);

  Future<Map<String, _ShiftInfo>> _loadShiftInfo() async {
    final rows = await _db.rawQuery('''
      SELECT s.id, s.nomor_shift, s.pengguna_id, s.waktu_buka, s.waktu_tutup,
             s.kas_fisik, s.selisih_kas,
             p.nama AS nama_petugas,
             ap.nama AS nama_penutup
      FROM shift_kasir s
      LEFT JOIN pengguna p ON p.id = s.pengguna_id
      LEFT JOIN pengguna ap ON ap.id = s.apj_penutup_id
    ''');
    final map = <String, _ShiftInfo>{};
    for (final row in rows) {
      final id = row['id'] as String;
      map[id] = _ShiftInfo(
        penggunaId: row['pengguna_id'] as String?,
        nomorShift: row['nomor_shift'] as String,
        namaPetugas: row['nama_petugas'] as String?,
        waktuBuka: row['waktu_buka'] as String?,
        waktuTutup: row['waktu_tutup'] as String?,
        kasFisik: row['kas_fisik'] as int?,
        selisihKas: row['selisih_kas'] as int?,
        namaPenutup: row['nama_penutup'] as String?,
      );
    }
    return map;
  }

  Future<int> _saldoSebelum(String akunId, String tanggalAwal) async {
    final jurnal = await tabelJurnalEfektif(_db);
    final rows = await _db.rawQuery('''
      SELECT COALESCE(SUM(jb.debit - jb.kredit), 0) AS saldo
      FROM jurnal_baris jb
      JOIN $jurnal j ON j.id = jb.jurnal_id
      WHERE jb.akun_id = ? AND $_tanggalKasSql < ?
    ''', <Object?>[akunId, tanggalAwal]);
    return (rows.first['saldo'] as int?) ?? 0;
  }

  String _validTanggal(String value, String label) {
    final v = value.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
      throw DomainValidationException('$label harus berformat YYYY-MM-DD.');
    }
    return v;
  }

  Future<Pengguna?> _loadAktor(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return null;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Buku kas hanya dapat dibuka oleh apoteker atau kasir yang sah. '
        'Pilih pengguna terlebih dahulu.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    return aktor;
  }

  Future<void> _wajibBolehBaca(String? aktorId) async {
    final aktor = await _loadAktor(aktorId);
    if (aktor == null) return;
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: AksiRbac.bacaBukuKas);
  }

  Future<Pengguna?> _wajibBolehBacaShift(String? aktorId) async {
    final aktor = await _loadAktor(aktorId);
    if (aktor == null) return null;
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: AksiRbac.bacaSerahTerimaShift,
    );
    return aktor;
  }
}

class _ShiftInfo {
  const _ShiftInfo({
    required this.nomorShift,
    this.penggunaId,
    this.namaPetugas,
    this.waktuBuka,
    this.waktuTutup,
    this.kasFisik,
    this.selisihKas,
    this.namaPenutup,
  });

  final String? penggunaId;
  final String nomorShift;
  final String? namaPetugas;
  final String? waktuBuka;
  final String? waktuTutup;
  final int? kasFisik;
  final int? selisihKas;
  final String? namaPenutup;
}
