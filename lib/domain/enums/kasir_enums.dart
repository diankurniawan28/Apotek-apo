enum StatusTransaksi {
  selesai('selesai', 'Selesai'),
  dibatalkan('dibatalkan', 'Dibatalkan'),
  returSebagian('retur_sebagian', 'Retur Sebagian'),
  returPenuh('retur_penuh', 'Retur Penuh');

  const StatusTransaksi(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusTransaksi fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusTransaksi tidak dikenal: $value'),
    );
  }
}

enum StatusBayar {
  belumLunas('belum_lunas', 'Belum Lunas'),
  lunas('lunas', 'Lunas'),
  voided('void', 'Void'),
  returSebagian('retur_sebagian', 'Retur Sebagian');

  const StatusBayar(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusBayar fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusBayar tidak dikenal: $value'),
    );
  }

  /// Turunan tunggal status bayar dari status transaksi dan sisa tagihan, agar
  /// perangkat lokal dan penerima sinkronisasi tidak pernah menulis nilai berbeda.
  static StatusBayar hitung({
    required StatusTransaksi statusTransaksi,
    required MetodeBayar metodeBayar,
    required int sisaPiutang,
  }) {
    if (statusTransaksi == StatusTransaksi.dibatalkan) return StatusBayar.voided;
    if (metodeBayar != MetodeBayar.tempo) return StatusBayar.lunas;
    if (sisaPiutang <= 0) return StatusBayar.lunas;
    if (statusTransaksi == StatusTransaksi.returSebagian) {
      return StatusBayar.returSebagian;
    }
    return StatusBayar.belumLunas;
  }
}

enum MetodeBayar {
  tunai('tunai', 'Tunai'),
  transfer('transfer', 'Transfer'),
  qris('qris', 'QRIS'),
  tempo('tempo', 'Tempo (Piutang)');

  const MetodeBayar(this.dbValue, this.label);

  final String dbValue;
  final String label;

  /// Metode penerimaan/pengembalian uang nyata; Tempo tidak termasuk karena
  /// Tempo berarti tagihan menjadi piutang, bukan uang diterima.
  static const List<MetodeBayar> metodeUangMasuk = <MetodeBayar>[
    tunai,
    transfer,
    qris,
  ];

  static MetodeBayar fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('MetodeBayar tidak dikenal: $value'),
    );
  }
}

enum KategoriKepatuhan {
  reguler('reguler', 'Reguler / Bebas', 0),
  owa('owa', 'Obat Wajib Apotek (OWA)', 1),
  prekursorOotBt('prekursor_oot_bt', 'Prekursor / OOT Bebas Terbatas', 2),
  kerasResep('keras_resep', 'Obat Keras (Wajib Resep)', 3),
  nppOotKeras('npp_oot_keras', 'NPP / OOT Keras (Resep Lengkap)', 4);

  const KategoriKepatuhan(this.dbValue, this.label, this.severity);

  final String dbValue;
  final String label;
  final int severity;

  static KategoriKepatuhan fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () =>
          throw ArgumentError('KategoriKepatuhan tidak dikenal: $value'),
    );
  }
}

enum BarcodeKind {
  gs1DataMatrixOr128,
  bpomQr,
  plain1dOrSku,
}

/// Tujuan pengembalian dana saat void transaksi Tempo yang sudah menerima
/// pembayaran piutang (brief 4.8): selisih piutang yang sudah dibayar
/// dikredit ke akun pilihan owner di layar void.
enum TujuanRefundVoid {
  kas('kas', 'Kas (uang kembali tunai)'),
  bank('bank', 'Transfer Bank'),
  saldoPelanggan('saldo_pelanggan', 'Saldo Pelanggan / Credit Note');

  const TujuanRefundVoid(this.dbValue, this.label);

  final String dbValue;
  final String label;
}
