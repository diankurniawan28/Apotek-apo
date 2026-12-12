import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/analitik.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/usul_belanja_calculator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'obat_repository.dart';

/// Usul belanja berbasis pemakaian (rumus Ibnu Sina):
/// (rata-rata pemakaian harian x lead time) + safety stock
/// - (stok layak jual + on order), dengan stok minimal sebagai lantai.
class UsulBelanjaRepository {
  UsulBelanjaRepository(
    this._appDb, {
    ObatRepository? obatRepository,
    DateTime Function()? clock,
  })  : _obat = obatRepository ?? ObatRepository(_appDb),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final ObatRepository _obat;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<RekapUsulBelanja> susun({
    DateTime? hariIni,
    int periodeHari = 30,
    String? aktorId,
  }) async {
    if (periodeHari <= 0) {
      throw const DomainValidationException('Periode acuan harus lebih dari 0 hari.');
    }
    await _wajibBolehLihat(aktorId);
    final today = hariIni ?? _clock();
    final tanggal = _tanggalIso(today);
    final mulai = _tanggalIso(today.subtract(Duration(days: periodeHari - 1)));

    final pemakaian = await _pemakaianPerObat(mulai, tanggal);
    final onOrder = await _onOrderPerObat();

    final hasil = await _obat.listObatSummaries(
      hariIni: today,
      includeArchived: false,
    );
    final items = <UsulBelanjaItem>[];
    for (final summary in hasil.items) {
      final obat = summary.obat;
      if (!obat.isAktif || !obat.statusDijual) continue;
      final satuanDasar = summary.satuanList.firstWhere(
        (s) => s.isSatuanDasar,
        orElse: () => throw DomainValidationException(
          'Obat "${obat.namaObat}" tidak memiliki satuan dasar.',
        ),
      );
      final pemakaianPeriode = pemakaian[obat.id] ?? 0;
      final leadTime = obat.leadTimeHari ?? kLeadTimeDefaultHari;
      final safety = obat.safetyStock ?? kSafetyStockDefault;
      final tersediaOnOrder = onOrder[obat.id] ?? 0;
      final usul = hitungUsulBelanja(
        pemakaianPeriode: pemakaianPeriode,
        periodeHari: periodeHari,
        leadTimeHari: leadTime,
        safetyStock: safety,
        stokLayakJual: summary.totalStokLayakJual,
        onOrder: tersediaOnOrder,
        stokMinimal: obat.stokMinimal,
      );
      if (usul <= 0) continue;
      items.add(
        UsulBelanjaItem(
          obat: obat,
          satuanDasar: satuanDasar,
          pemakaianPeriode: pemakaianPeriode,
          pemakaianHarianPermil:
              pemakaianPeriode * 1000 ~/ periodeHari,
          leadTimeHari: leadTime,
          safetyStock: safety,
          stokLayakJual: summary.totalStokLayakJual,
          onOrder: tersediaOnOrder,
          stokMinimal: obat.stokMinimal,
          usul: usul,
        ),
      );
    }
    items.sort((a, b) {
      final byName =
          a.obat.namaObat.toLowerCase().compareTo(b.obat.namaObat.toLowerCase());
      if (byName != 0) return byName;
      return a.obat.id.compareTo(b.obat.id);
    });
    return RekapUsulBelanja(
      periodeHari: periodeHari,
      hariIni: tanggal,
      items: List<UsulBelanjaItem>.unmodifiable(items),
    );
  }

  Future<Map<String, int>> _pemakaianPerObat(
    String mulai,
    String sampai,
  ) async {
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
      <Object?>[mulai, sampai],
    );
    return <String, int>{
      for (final row in rows)
        row['obat_id'] as String: (row['qty'] as int?) ?? 0,
    };
  }

  Future<Map<String, int>> _onOrderPerObat() async {
    final rows = await _db.rawQuery(
      '''
      SELECT spi.obat_id,
             SUM(spi.qty_pesan_dasar - spi.qty_diterima_dasar) AS qty
      FROM surat_pesanan_item spi
      JOIN surat_pesanan sp ON sp.id = spi.surat_pesanan_id
      WHERE sp.status_sp IN ('draft', 'dikirim', 'parsial')
      GROUP BY spi.obat_id
      ''',
    );
    return <String, int>{
      for (final row in rows)
        if (((row['qty'] as int?) ?? 0) > 0)
          row['obat_id'] as String: (row['qty'] as int?) ?? 0,
    };
  }

  Future<void> _wajibBolehLihat(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Usul belanja hanya dapat dibuka oleh tenaga kefarmasian. '
        'Pilih pengguna terlebih dahulu.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException('Petugas otorisasi tidak ditemukan.');
    }
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: AksiRbac.siapkanEtiketStokEntri,
      now: _clock(),
    );
  }

  String _tanggalIso(DateTime d) {
    String dua(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${dua(d.month)}-${dua(d.day)}';
  }
}
