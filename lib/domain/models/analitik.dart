import 'obat.dart';

/// Model analitik v0.9.0 (Paket C tahap 1). Semua nominal Rupiah adalah
/// integer, semua persentase disimpan dalam permil (0..1000) supaya tidak
/// memakai floating point dan hasilnya deterministik.
class RingkasanPembelian {
  const RingkasanPembelian({
    required this.tanggalAwal,
    required this.tanggalAkhir,
    required this.totalNilai,
    required this.totalQty,
    required this.jumlahNota,
    required this.jumlahSupplier,
  });

  final String tanggalAwal;
  final String tanggalAkhir;
  final int totalNilai;
  final int totalQty;
  final int jumlahNota;
  final int jumlahSupplier;

  int get hargaRataRataPerUnit => totalQty == 0 ? 0 : totalNilai ~/ totalQty;
}

class ParetoEntri {
  const ParetoEntri({
    required this.kunci,
    required this.label,
    required this.nilai,
    this.qty = 0,
  });

  final String kunci;
  final String label;
  final int nilai;
  final int qty;
}

class BarisPareto {
  const BarisPareto({
    required this.kunci,
    required this.label,
    required this.nilai,
    required this.qty,
    required this.persenPermil,
    required this.kumulatifPermil,
    required this.dalamKelompok80,
  });

  final String kunci;
  final String label;
  final int nilai;
  final int qty;

  /// Porsi baris ini terhadap total nilai, dalam permil.
  final int persenPermil;

  /// Porsi kumulatif sampai baris ini, dalam permil.
  final int kumulatifPermil;

  /// True untuk baris yang membentuk 80% nilai teratas (baris pertama yang
  /// melewati 800 permil tetap masuk kelompok ini).
  final bool dalamKelompok80;
}

class TrenPembelianBulanan {
  const TrenPembelianBulanan({
    required this.bulan,
    required this.nilai,
    required this.qty,
  });

  /// Format `YYYY-MM`.
  final String bulan;
  final int nilai;
  final int qty;

  int get hargaRataRataPerUnit => qty == 0 ? 0 : nilai ~/ qty;
}

class AnalitikPembelian {
  const AnalitikPembelian({
    required this.ringkasan,
    required this.paretoObat,
    required this.paretoSupplier,
    required this.trenBulanan,
  });

  final RingkasanPembelian ringkasan;
  final List<BarisPareto> paretoObat;
  final List<BarisPareto> paretoSupplier;
  final List<TrenPembelianBulanan> trenBulanan;
}

/// Satu baris usul belanja berbasis pemakaian. Semua angka ditampilkan apa
/// adanya supaya apoteker dapat menilai dasar perhitungannya.
class UsulBelanjaItem {
  const UsulBelanjaItem({
    required this.obat,
    required this.satuanDasar,
    required this.pemakaianPeriode,
    required this.pemakaianHarianPermil,
    required this.leadTimeHari,
    required this.safetyStock,
    required this.stokLayakJual,
    required this.onOrder,
    required this.stokMinimal,
    required this.usul,
  });

  final Obat obat;
  final SatuanObat satuanDasar;

  /// Qty terjual (satuan dasar) pada periode acuan.
  final int pemakaianPeriode;

  /// Rata-rata pemakaian per hari dalam permil satuan dasar.
  final int pemakaianHarianPermil;
  final int leadTimeHari;
  final int safetyStock;
  final int stokLayakJual;
  final int onOrder;
  final int stokMinimal;

  /// Qty usul dalam satuan dasar, selalu >= 0.
  final int usul;

  int get tersedia => stokLayakJual + onOrder;
}

class RekapUsulBelanja {
  const RekapUsulBelanja({
    required this.periodeHari,
    required this.hariIni,
    required this.items,
  });

  final int periodeHari;
  final String hariIni;
  final List<UsulBelanjaItem> items;

  int get totalItem => items.length;
  int get totalUsul => items.fold<int>(0, (acc, item) => acc + item.usul);
}

class TrenKpiBulanan {
  const TrenKpiBulanan({
    required this.bulan,
    required this.penjualan,
    required this.marginKotor,
  });

  /// Format `YYYY-MM`.
  final String bulan;
  final int penjualan;
  final int marginKotor;
}

class KpiRingkasan {
  const KpiRingkasan({
    required this.tanggal,
    required this.periodeBulan,
    required this.penjualanHariIni,
    required this.penjualanBulan,
    required this.marginKotorBulan,
    required this.jumlahNotaBulan,
    required this.rataRataNotaBulan,
    required this.jumlahFastMoving,
    required this.jumlahSlowMoving,
    required this.nilaiStok,
    required this.batchEd30,
    required this.batchEd60,
    required this.batchEd90,
    required this.tren,
  });

  final String tanggal;

  /// Format `YYYY-MM`.
  final String periodeBulan;
  final int penjualanHariIni;
  final int penjualanBulan;
  final int marginKotorBulan;
  final int jumlahNotaBulan;
  final int rataRataNotaBulan;
  final int jumlahFastMoving;
  final int jumlahSlowMoving;
  final int nilaiStok;
  final int batchEd30;
  final int batchEd60;
  final int batchEd90;
  final List<TrenKpiBulanan> tren;
}
