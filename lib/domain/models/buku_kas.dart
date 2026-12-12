import 'akun_kas.dart';

/// Satu baris buku kas: satu jurnal_baris pada akun yang dipetakan akun kas.
/// `saldo` adalah saldo berjalan (running balance) hasil penjumlahan
/// berurutan `debit - kredit`, bukan angka tersimpan.
class BukuKasBaris {
  const BukuKasBaris({
    required this.jurnalId,
    required this.nomorJurnal,
    required this.tanggal,
    required this.debit,
    required this.kredit,
    required this.saldo,
    this.noBukti,
    this.keterangan,
    this.tipeSumber,
  });

  final String jurnalId;
  final String nomorJurnal;
  final String tanggal;
  final String? noBukti;
  final String? keterangan;
  final String? tipeSumber;
  final int debit;
  final int kredit;
  final int saldo;
}

/// Rekap buku kas satu akun kas untuk rentang tanggal.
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
