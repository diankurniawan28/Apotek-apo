/// Model laporan Fase 5: Laba Rugi, Arus Kas, Neraca, diagnostik subledger,
/// dan label Parsial. Semua nominal integer Rupiah.
library;

class BarisLabaRugi {
  const BarisLabaRugi({
    required this.label,
    required this.nilai,
    required this.penanda,
    required this.akunKode,
    this.tanggalMulaiDrilldown,
  });

  final String label;
  final int nilai;

  /// Baris total (penjualan neto, laba kotor, dst) ditampilkan tebal.
  final bool penanda;

  /// Akun yang menyusun baris; dipakai drilldown ke daftar jurnal.
  final List<String> akunKode;

  final String? tanggalMulaiDrilldown;
}

class LaporanLabaRugi {
  const LaporanLabaRugi({
    required this.tanggalAwal,
    required this.tanggalAkhir,
    required this.baris,
  });

  final String tanggalAwal;
  final String tanggalAkhir;
  final List<BarisLabaRugi> baris;

  int get labaBersih {
    for (final b in baris) {
      if (b.label == 'Laba bersih') return b.nilai;
    }
    return 0;
  }
}

class BarisArusKas {
  const BarisArusKas({
    required this.kategori,
    required this.masuk,
    required this.kas,
    required this.bank,
  });

  /// operasi, investasi, pendanaan.
  final String kategori;

  /// true = arus masuk (debit kas/bank), false = arus keluar.
  final bool masuk;
  final int kas;
  final int bank;

  int get total => kas + bank;
}

class LaporanArusKas {
  const LaporanArusKas({
    required this.tanggalAwal,
    required this.tanggalAkhir,
    required this.baris,
    required this.saldoAwalKas,
    required this.saldoAwalBank,
    required this.saldoAkhirKas,
    required this.saldoAkhirBank,
    this.setoranBankDitahan = 0,
  });

  final String tanggalAwal;
  final String tanggalAkhir;
  final List<BarisArusKas> baris;
  final int saldoAwalKas;
  final int saldoAwalBank;
  final int saldoAkhirKas;
  final int saldoAkhirBank;
  final int setoranBankDitahan;

  int get saldoAwalTotal => saldoAwalKas + saldoAwalBank;
  int get saldoAkhirTotal => saldoAkhirKas + saldoAkhirBank;

  int get arusBersihKas => saldoAkhirKas - saldoAwalKas;
  int get arusBersihBank => saldoAkhirBank - saldoAwalBank;
  int get arusBersihTotal => arusBersihKas + arusBersihBank;
}

class BarisNeraca {
  const BarisNeraca({
    required this.kode,
    required this.nama,
    required this.saldo,
  });

  final String kode;
  final String nama;
  final int saldo;
}

class LaporanNeraca {
  const LaporanNeraca({
    required this.tanggal,
    required this.aset,
    required this.kewajiban,
    required this.ekuitas,
    required this.totalAset,
    required this.totalKewajiban,
    required this.totalEkuitas,
    required this.labaBerjalan,
    required this.tanggalMulaiPembukuan,
  });

  final String tanggal;
  final List<BarisNeraca> aset;
  final List<BarisNeraca> kewajiban;
  final List<BarisNeraca> ekuitas;
  final int totalAset;
  final int totalKewajiban;
  final int totalEkuitas;

  /// Akumulasi laba rugi sejak tanggal mulai pembukuan sampai tanggal
  /// laporan (belum dipindah ke laba ditahan; brief Bagian 4.9).
  final int labaBerjalan;

  /// Tanggal bukti saldo awal final terlama; null bila saldo awal belum final.
  final String? tanggalMulaiPembukuan;

  int get selisih => totalAset - (totalKewajiban + totalEkuitas);
}

class DiagnostikBaris {
  const DiagnostikBaris({
    required this.nama,
    required this.nilaiJurnal,
    required this.nilaiSubledger,
    required this.selisih,
    required this.dalamAmbang,
    this.detail,
  });

  final String nama;

  /// Saldo menurut jurnal (akun 1-1300 / 1-1200 / 2-1000).
  final int nilaiJurnal;

  /// Saldo menurut sumber detail (batch, piutang, pembelian).
  final int nilaiSubledger;

  final int selisih;
  final bool dalamAmbang;

  /// Keterangan tambahan, mis. pecahan layak jual vs karantina.
  final String? detail;
}

class DiagnostikSubledger {
  const DiagnostikSubledger({
    required this.tanggal,
    required this.ambangMaterialitas,
    required this.baris,
    required this.batchTanpaBiaya,
  });

  final String tanggal;
  final int ambangMaterialitas;
  final List<DiagnostikBaris> baris;

  /// Batch bersaldo tapi tanpa biaya: jumlah baris, qty, dan nilai hilang.
  final BatchTanpaBiaya batchTanpaBiaya;

  bool get perluRekonsiliasi =>
      baris.any((b) => !b.dalamAmbang) ||
      batchTanpaBiaya.nilaiHilang > ambangMaterialitas;
}

class BatchTanpaBiaya {
  const BatchTanpaBiaya({
    required this.jumlahBatch,
    required this.totalQty,
    required this.nilaiHilang,
  });

  final int jumlahBatch;
  final int totalQty;
  final int nilaiHilang;
}

class LabelLaporan {
  const LabelLaporan({
    required this.parsial,
    required this.alasan,
    required this.perluRekonsiliasiSubledger,
    required this.jumlahBarisTidakKonsisten,
  });

  final bool parsial;
  final List<String> alasan;
  final bool perluRekonsiliasiSubledger;

  /// Jumlah jurnal dengan `jumlah_baris` != baris nyata (bug; perbaiki dulu).
  final int jumlahBarisTidakKonsisten;
}

class BarisDrilldownJurnal {
  const BarisDrilldownJurnal({
    required this.jurnalId,
    required this.nomorJurnal,
    required this.tanggal,
    required this.tipeSumber,
    required this.kodeAkun,
    required this.namaAkun,
    required this.debit,
    required this.kredit,
    required this.memo,
    required this.noBukti,
  });

  final String jurnalId;
  final String nomorJurnal;
  final String tanggal;
  final String tipeSumber;
  final String kodeAkun;
  final String namaAkun;
  final int debit;
  final int kredit;
  final String? memo;
  final String? noBukti;
}
