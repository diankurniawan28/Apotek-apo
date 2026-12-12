import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/analitik.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/pareto_utils.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';

/// Analitik pembelian (Pareto obat/supplier, ringkasan periode, tren harga).
/// Semua angka dihitung langsung dari `pembelian` dan `pembelian_item` yang
/// berstatus diposting; tidak ada tabel ringkasan baru.
class AnalitikPembelianRepository {
  AnalitikPembelianRepository(this._appDb);

  final AppDatabase _appDb;

  Database get _db => _appDb.db;

  Future<AnalitikPembelian> hitung({
    required String tanggalAwal,
    required String tanggalAkhir,
    String? aktorId,
  }) async {
    await _wajibBolehLihat(aktorId);
    final pihak = await _db.rawQuery(
      '''
      SELECT p.id, p.supplier_id, s.nama_supplier, p.total_faktur
      FROM pembelian p
      JOIN supplier s ON s.id = p.supplier_id
      WHERE p.status_faktur = 'diposting'
        AND p.tanggal_terima >= ? AND p.tanggal_terima <= ?
      ''',
      <Object?>[tanggalAwal, tanggalAkhir],
    );

    var totalNilai = 0;
    var jumlahNota = 0;
    final supplierAkum = <String, ParetoEntri>{};
    for (final row in pihak) {
      final nilai = (row['total_faktur'] as int?) ?? 0;
      totalNilai += nilai;
      jumlahNota++;
      final supplierId = row['supplier_id'] as String;
      final lama = supplierAkum[supplierId];
      supplierAkum[supplierId] = ParetoEntri(
        kunci: supplierId,
        label: (row['nama_supplier'] as String?) ?? supplierId,
        nilai: (lama?.nilai ?? 0) + nilai,
      );
    }

    final itemRows = await _db.rawQuery(
      '''
      SELECT
        pi.obat_id,
        MAX(pi.nama_obat_snapshot) AS label,
        SUM(pi.qty_total_dasar) AS qty,
        SUM(pi.total_biaya_item) AS nilai
      FROM pembelian_item pi
      JOIN pembelian p ON p.id = pi.pembelian_id
      WHERE p.status_faktur = 'diposting'
        AND p.tanggal_terima >= ? AND p.tanggal_terima <= ?
      GROUP BY pi.obat_id
      ''',
      <Object?>[tanggalAwal, tanggalAkhir],
    );

    var totalQty = 0;
    final obatEntri = <ParetoEntri>[];
    for (final row in itemRows) {
      final qty = (row['qty'] as int?) ?? 0;
      totalQty += qty;
      obatEntri.add(
        ParetoEntri(
          kunci: row['obat_id'] as String,
          label: (row['label'] as String?) ?? row['obat_id'] as String,
          nilai: (row['nilai'] as int?) ?? 0,
          qty: qty,
        ),
      );
    }

    final trenRows = await _db.rawQuery(
      '''
      SELECT
        substr(p.tanggal_terima, 1, 7) AS bulan,
        SUM(p.total_faktur) AS nilai
      FROM pembelian p
      WHERE p.status_faktur = 'diposting'
        AND p.tanggal_terima >= ? AND p.tanggal_terima <= ?
      GROUP BY bulan
      ORDER BY bulan ASC
      ''',
      <Object?>[tanggalAwal, tanggalAkhir],
    );
    final trenQtyRows = await _db.rawQuery(
      '''
      SELECT
        substr(p.tanggal_terima, 1, 7) AS bulan,
        SUM(pi.qty_total_dasar) AS qty
      FROM pembelian_item pi
      JOIN pembelian p ON p.id = pi.pembelian_id
      WHERE p.status_faktur = 'diposting'
        AND p.tanggal_terima >= ? AND p.tanggal_terima <= ?
      GROUP BY bulan
      ''',
      <Object?>[tanggalAwal, tanggalAkhir],
    );
    final qtyPerBulan = <String, int>{
      for (final row in trenQtyRows)
        row['bulan'] as String: (row['qty'] as int?) ?? 0,
    };

    return AnalitikPembelian(
      ringkasan: RingkasanPembelian(
        tanggalAwal: tanggalAwal,
        tanggalAkhir: tanggalAkhir,
        totalNilai: totalNilai,
        totalQty: totalQty,
        jumlahNota: jumlahNota,
        jumlahSupplier: supplierAkum.length,
      ),
      paretoObat: hitungPareto(obatEntri),
      paretoSupplier: hitungPareto(supplierAkum.values.toList()),
      trenBulanan: List<TrenPembelianBulanan>.unmodifiable(
        trenRows.map(
          (row) => TrenPembelianBulanan(
            bulan: row['bulan'] as String,
            nilai: (row['nilai'] as int?) ?? 0,
            qty: qtyPerBulan[row['bulan'] as String] ?? 0,
          ),
        ),
      ),
    );
  }

  Future<void> _wajibBolehLihat(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Analitik pembelian hanya dapat dibuka oleh APJ atau Apoteker '
        'Pendamping. Pilih pengguna apoteker terlebih dahulu.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: AksiRbac.bacaLaporanKeuangan,
    );
  }
}
