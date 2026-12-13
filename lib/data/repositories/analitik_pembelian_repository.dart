import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/analitik.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/pareto_utils.dart';
import '../../domain/utils/pembelian_calculator.dart';
import '../db/app_database.dart';
import 'pengguna_repository.dart';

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
    required AksesLaporan akses,
  }) async {
    await akses.wajibBerwenang(_db, AksiRbac.bacaLaporanKeuangan);
    if (tanggalAwal.compareTo(tanggalAkhir) > 0) {
      throw const DomainValidationException(
        'Tanggal awal harus sebelum atau sama dengan tanggal akhir.',
      );
    }
    final rows = await _db.rawQuery('''
      SELECT p.id AS faktur_id, p.supplier_id, s.nama_supplier,
        p.total_faktur, substr(p.tanggal_terima, 1, 7) AS bulan,
        pi.obat_id, pi.nama_obat_snapshot, pi.qty_total_dasar, pi.total_biaya_item
      FROM pembelian p
      JOIN supplier s ON s.id = p.supplier_id
      LEFT JOIN pembelian_item pi ON pi.pembelian_id = p.id
      WHERE p.status_faktur = 'diposting' AND p.tanggal_terima BETWEEN ? AND ?
      ORDER BY p.tanggal_terima, p.id, pi.urutan_baris, pi.id
    ''', <Object?>[tanggalAwal, tanggalAkhir]);
    final faktur = <String, List<Map<String, Object?>>>{};
    for (final row in rows) {
      faktur.putIfAbsent(row['faktur_id'] as String, () => []).add(row);
    }

    var totalNilai = 0;
    var totalQty = 0;
    final supplierAkum = <String, ParetoEntri>{};
    final obatAkum = <String, ParetoEntri>{};
    final tren = <String, TrenPembelianBulanan>{};
    for (final items in faktur.values) {
      final header = items.first;
      final nilai = header['total_faktur'] as int;
      final supplierId = header['supplier_id'] as String;
      totalNilai += nilai;
      supplierAkum[supplierId] = ParetoEntri(
        kunci: supplierId,
        label: header['nama_supplier'] as String,
        nilai: (supplierAkum[supplierId]?.nilai ?? 0) + nilai,
      );

      final biaya = [
        for (final item in items) (item['total_biaya_item'] as int?) ?? 0,
      ];
      final biayaSebelumDiskon = biaya.fold(0, (total, nilai) => total + nilai);
      final nilaiBersih = biayaSebelumDiskon >= nilai
          ? _biayaSetelahDiskon(biaya, biayaSebelumDiskon - nilai)
          : alokasiProporsionalRupiah(
              nilai,
              biayaSebelumDiskon == 0
                  ? [for (final item in items) (item['qty_total_dasar'] as int?) ?? 1]
                  : biaya,
            );

      var qtyFaktur = 0;
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final obatId = item['obat_id'] as String? ?? '';
        final qty = item['qty_total_dasar'] as int? ?? 0;
        qtyFaktur += qty;
        final lama = obatAkum[obatId];
        obatAkum[obatId] = ParetoEntri(
          kunci: obatId,
          label: item['nama_obat_snapshot'] as String? ?? 'Tanpa rincian obat',
          nilai: (lama?.nilai ?? 0) + nilaiBersih[i],
          qty: (lama?.qty ?? 0) + qty,
        );
      }
      totalQty += qtyFaktur;
      final bulan = header['bulan'] as String;
      final sebelumnya = tren[bulan];
      tren[bulan] = TrenPembelianBulanan(
        bulan: bulan,
        nilai: (sebelumnya?.nilai ?? 0) + nilai,
        qty: (sebelumnya?.qty ?? 0) + qtyFaktur,
      );
    }

    return AnalitikPembelian(
      ringkasan: RingkasanPembelian(
        tanggalAwal: tanggalAwal,
        tanggalAkhir: tanggalAkhir,
        totalNilai: totalNilai,
        totalQty: totalQty,
        jumlahNota: faktur.length,
        jumlahSupplier: supplierAkum.length,
      ),
      paretoObat: hitungPareto(obatAkum.values.toList()),
      paretoSupplier: hitungPareto(supplierAkum.values.toList()),
      trenBulanan: List<TrenPembelianBulanan>.unmodifiable(tren.values),
    );
  }

  List<int> _biayaSetelahDiskon(List<int> biaya, int diskon) {
    final shares = alokasiProporsionalRupiah(diskon, biaya);
    return [for (var i = 0; i < biaya.length; i++) biaya[i] - shares[i]];
  }
}
