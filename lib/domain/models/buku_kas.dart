import 'akun_kas.dart';

/// Satu baris buku kas: satu `jurnal_baris` pada akun yang dipetakan akun
/// kas. Tanggal yang dipakai adalah `tanggal_kas` (tanggal uang bergerak);
/// `tanggal` jurnal hanya kolom audit. `saldo` adalah saldo berjalan hasil
/// penjumlahan berurutan `debit - kredit`, bukan angka tersimpan.
class BukuKasBaris {
  const BukuKasBaris({
    required this.jurnalId,
    required this.nomorJurnal,
    required this.tanggal,
    required this.tanggalJurnal,
    required this.debit,
    required this.kredit,
    required this.saldo,
    this.isTanggalKasFallback = false,
    this.noBukti,
    this.nomorBuktiSumber,
    this.keterangan,
    this.tipeSumber,
    this.shiftId,
    this.namaPetugas,
  });

  final String jurnalId;
  final String nomorJurnal;

  /// Tanggal kas efektif: `jurnal.tanggal_kas`, atau `tanggal` jurnal bila
  /// data lama belum punya `tanggal_kas` (lihat [isTanggalKasFallback]).
  final String tanggal;
  final String tanggalJurnal;
  final bool isTanggalKasFallback;
  final String? noBukti;
  final String? nomorBuktiSumber;
  final String? keterangan;
  final String? tipeSumber;
  final String? shiftId;
  final String? namaPetugas;
  final int debit;
  final int kredit;
  final int saldo;
}

/// Rekap buku kas satu akun kas untuk rentang tanggal kas.
/// `saldoAkhir = saldoAwal + totalDebit - totalKredit`.
class BukuKasRekap {
  const BukuKasRekap({
    required this.akunKas,
    required this.tanggalAwal,
    required this.tanggalAkhir,
    required this.saldoAwal,
    required this.totalDebit,
    required this.totalKredit,
    required this.baris,
  });

  final AkunKas akunKas;
  final String tanggalAwal;
  final String tanggalAkhir;
  final int saldoAwal;
  final int totalDebit;
  final int totalKredit;
  final List<BukuKasBaris> baris;

  int get saldoAkhir => saldoAwal + totalDebit - totalKredit;
}

/// Satu baris laporan serah terima kas per shift. Angka diturunkan dari
/// jurnal kas yang shift ID-nya menempel pada transaksi sumber; tidak ada
/// tabel saldo baru.
class BukuKasShiftBaris {
  const BukuKasShiftBaris({
    required this.nomorShift,
    required this.saldoAwal,
    required this.totalMasuk,
    required this.totalKeluar,
    required this.saldoAkhir,
    required this.jumlahTransaksi,
    this.shiftId,
    this.namaPetugas,
    this.waktuBuka,
    this.waktuTutup,
    this.kasFisik,
    this.selisihKas,
    this.namaPenutup,
    this.isLuarShift = false,
  });

  final String? shiftId;
  final String nomorShift;
  final String? namaPetugas;
  final String? waktuBuka;
  final String? waktuTutup;
  final int saldoAwal;
  final int totalMasuk;
  final int totalKeluar;
  final int saldoAkhir;
  final int jumlahTransaksi;
  final int? kasFisik;
  final int? selisihKas;
  final String? namaPenutup;

  /// Baris jurnal kas yang tidak menempel pada shift mana pun.
  final bool isLuarShift;
}

/// Rekap serah terima kas satu akun untuk rentang tanggal kas. Jumlah seluruh
/// baris shift sama dengan total buku kas harian di rentang yang sama.
class BukuKasShiftRekap {
  const BukuKasShiftRekap({
    required this.akunKas,
    required this.tanggalAwal,
    required this.tanggalAkhir,
    required this.saldoAwal,
    required this.baris,
  });

  final AkunKas akunKas;
  final String tanggalAwal;
  final String tanggalAkhir;
  final int saldoAwal;
  final List<BukuKasShiftBaris> baris;

  int get totalMasuk =>
      baris.fold(0, (sum, b) => sum + b.totalMasuk);
  int get totalKeluar =>
      baris.fold(0, (sum, b) => sum + b.totalKeluar);
  int get saldoAkhir => saldoAwal + totalMasuk - totalKeluar;
}
