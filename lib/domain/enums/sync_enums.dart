enum DeviceRole {
  utama('utama', 'Perangkat Utama'),
  pendamping('pendamping', 'Perangkat Pendamping');

  const DeviceRole(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static DeviceRole fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('DeviceRole tidak dikenal: $value'),
    );
  }
}

enum SyncStatus {
  belumPernah('belum_pernah', 'Belum Pernah Sync'),
  sukses('sukses', 'Sukses'),
  peringatanKonflik('peringatan_konflik', 'Ada Konflik Rekonsiliasi'),
  gagal('gagal', 'Gagal');

  const SyncStatus(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static SyncStatus fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('SyncStatus tidak dikenal: $value'),
    );
  }
}

enum TipeKonflikSync {
  stokNegatifGabungan('stok_negatif_gabungan', 'Saldo Gabungan Negatif'),
  konflikBatchIdentik('konflik_batch_identik', 'Batch Sama Harga Berbeda'),
  duplikatFakturPbf('duplikat_faktur_pbf', 'Duplikat Nomor Faktur PBF'),
  konflikAtributObat('konflik_atribut_obat', 'Merge Konservatif Obat'),
  konflikBarcode('konflik_barcode', 'Bentrok Barcode'),
  konflikKodeUnik('konflik_kode_unik', 'Bentrok SKU / Kode Supplier'),
  konflikStatusBatch('konflik_status_batch', 'Status Batch Ditahan'),
  konflikShiftGanda('konflik_shift_ganda', 'Shift Ganda Lintas Perangkat'),
  konflikPembelianLunasVsBatal(
    'konflik_pembelian_lunas_vs_batal',
    'Faktur PBF Lunas vs Batal',
  ),
  konflikOverRetur('konflik_over_retur', 'Over-Retur Offline Lintas Perangkat'),
  periodeTertutup('periode_tertutup', 'Jurnal Periode Tertutup'),
  konflikSaldoAwalNominal(
    'konflik_saldo_awal_nominal',
    'Saldo Awal Beda Nominal Lintas Perangkat',
  ),
  jurnalBeracun('jurnal_beracun', 'Data Sinkronisasi Perlu Diperiksa');

  const TipeKonflikSync(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get holdsBatch =>
      this == stokNegatifGabungan ||
      this == konflikBatchIdentik ||
      this == duplikatFakturPbf ||
      this == konflikStatusBatch ||
      this == konflikOverRetur;

  bool get requiresStockReconciliation =>
      this == stokNegatifGabungan ||
      this == konflikBatchIdentik ||
      this == duplikatFakturPbf ||
      this == konflikStatusBatch ||
      this == konflikOverRetur;

  static TipeKonflikSync fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('TipeKonflikSync tidak dikenal: $value'),
    );
  }
}

enum TingkatKonflikSync {
  sedang('sedang', 'Perlu Cek APJ'),
  kritisTerkendali('kritis_terkendali', 'Kritis Obat Terkendali');

  const TingkatKonflikSync(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static TingkatKonflikSync fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('TingkatKonflikSync tidak dikenal: $value'),
    );
  }
}

enum StatusKonflikSync {
  terbuka('terbuka', 'Terbuka'),
  selesai('selesai', 'Selesai');

  const StatusKonflikSync(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusKonflikSync fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('StatusKonflikSync tidak dikenal: $value'),
    );
  }
}

enum KategoriTemuanSync {
  selisihAdministratifSync(
    'selisih_administratif_sync',
    'Selisih Administratif Sync',
  ),
  kehilanganFisikTerkonfirmasi(
    'kehilangan_fisik_terkonfirmasi',
    'Kehilangan Fisik Terkonfirmasi',
  ),
  resolusiAtribut('resolusi_atribut', 'Resolusi Atribut / Dokumen');

  const KategoriTemuanSync(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static KategoriTemuanSync fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('KategoriTemuanSync tidak dikenal: $value'),
    );
  }
}
