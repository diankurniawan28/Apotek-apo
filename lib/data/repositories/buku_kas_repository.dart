import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/akun_kas.dart';
import '../../domain/models/buku_kas.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';

/// Buku kas. Saldo TIDAK disimpan di tabel sendiri: saldo berjalan adalah
/// penjumlahan `debit - kredit` dari `jurnal_baris` pada akun yang dipetakan
/// `akun_kas`. Dengan begitu buku kas selalu cocok dengan jurnal dan neraca.
class BukuKasRepository {
  BukuKasRepository(
    this._appDb, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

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

  /// Saldo kumulatif akun kas sampai `sampaiTanggal` (inklusif). Bila null,
  /// seluruh jurnal dihitung.
  Future<int> saldoSampai(
    String akunKasId, {
    String? sampaiTanggal,
  }) async {
    final akun = await _loadAkunKas(akunKasId);
    if (akun == null) {
      throw const DomainValidationException('Akun kas tidak ditemukan.');
    }
    final whereTanggal =
        sampaiTanggal == null ? '' : 'AND j.tanggal <= ?';
    final args = <Object?>[
      akun.akunId,
      if (sampaiTanggal != null) sampaiTanggal,
    ];
    final rows = await _db.rawQuery('''
      SELECT COALESCE(SUM(jb.debit - jb.kredit), 0) AS saldo
      FROM jurnal_baris jb
      JOIN jurnal j ON j.id = jb.jurnal_id
      WHERE jb.akun_id = ?
      $whereTanggal
    ''', args);
    return (rows.first['saldo'] as int?) ?? 0;
  }

  /// Buku kas untuk rentang tanggal. `saldoAwal` = saldo sebelum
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
    final rows = await _db.rawQuery('''
      SELECT j.id AS jurnal_id, j.nomor_jurnal, j.tanggal, j.no_bukti,
             j.keterangan, j.tipe_sumber, jb.debit, jb.kredit
      FROM jurnal_baris jb
      JOIN jurnal j ON j.id = jb.jurnal_id
      WHERE jb.akun_id = ? AND j.tanggal >= ? AND j.tanggal <= ?
      ORDER BY j.tanggal ASC, j.created_at ASC, j.nomor_jurnal ASC, jb.id ASC
    ''', <Object?>[akun.akunId, awal, akhir]);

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
          tanggal: row['tanggal'] as String,
          noBukti: row['no_bukti'] as String?,
          keterangan: row['keterangan'] as String?,
          tipeSumber: row['tipe_sumber'] as String?,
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

  Future<int> _saldoSebelum(String akunId, String tanggalAwal) async {
    final rows = await _db.rawQuery('''
      SELECT COALESCE(SUM(jb.debit - jb.kredit), 0) AS saldo
      FROM jurnal_baris jb
      JOIN jurnal j ON j.id = jb.jurnal_id
      WHERE jb.akun_id = ? AND j.tanggal < ?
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

  Future<void> _wajibBolehBaca(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Buku kas hanya dapat dibuka oleh APJ atau Apoteker Pendamping. '
        'Pilih pengguna apoteker terlebih dahulu.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(aktor: aktor, aksi: AksiRbac.bacaBukuKas);
  }
}
