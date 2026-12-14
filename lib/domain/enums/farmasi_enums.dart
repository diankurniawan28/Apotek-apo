enum GolonganObat {
  bebas('bebas', 'Obat Bebas', 'Bebas'),
  bebasTerbatas('bebas_terbatas', 'Obat Bebas Terbatas', 'Bebas Terbatas'),
  keras('keras', 'Obat Keras', 'Keras'),
  psikotropika('psikotropika', 'Psikotropika', 'Psikotropika'),
  narkotika('narkotika', 'Narkotika', 'Narkotika'),
  jamu('jamu', 'Jamu', 'Jamu'),
  oht('oht', 'OHT (Herbal Terstandar)', 'OHT'),
  fitofarmaka('fitofarmaka', 'Fitofarmaka', 'Fitofarmaka'),
  suplemenKesehatan('suplemen_kesehatan', 'Suplemen Kesehatan', 'Suplemen'),
  alkesBmhp('alkes_bmhp', 'Alkes / BMHP', 'Alkes/BMHP'),
  kosmetikPkrt('kosmetik_pkrt', 'Kosmetik / PKRT', 'Kosmetik/PKRT'),
  lainnya('lainnya', 'Lainnya', 'Lainnya');

  const GolonganObat(this.dbValue, this.label, this.shortLabel);

  final String dbValue;
  final String label;
  final String shortLabel;

  bool get isNpp => this == psikotropika || this == narkotika;

  bool get defaultWajibResep => this == keras || isNpp;

  JenisSp get defaultJenisSp {
    switch (this) {
      case GolonganObat.narkotika:
        return JenisSp.narkotika;
      case GolonganObat.psikotropika:
        return JenisSp.psikotropika;
      default:
        return JenisSp.reguler;
    }
  }

  static GolonganObat fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('GolonganObat tidak dikenal: $value'),
    );
  }
}

enum JenisSp {
  reguler('reguler', 'Reguler (Biasa)'),
  prekursor('prekursor', 'Prekursor'),
  oot('oot', 'OOT (Obat-Obat Tertentu)'),
  psikotropika('psikotropika', 'Psikotropika'),
  narkotika('narkotika', 'Narkotika');

  const JenisSp(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static JenisSp fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('JenisSp tidak dikenal: $value'),
    );
  }
}

enum KondisiSuhu {
  suhuRuang('suhu_ruang', 'Suhu Ruang (< 25/30 C)', 'Suhu Ruang'),
  sejuk('sejuk', 'Sejuk (8-15 C)', 'Sejuk 8-15 C'),
  dinginKulkas('dingin_kulkas', 'Dingin Kulkas (2-8 C)', 'Kulkas 2-8 C'),
  beku(
    'beku',
    'Beku (-25 s.d. -15 °C, sesuai label produk)',
    'Beku -25..-15 C',
  );

  const KondisiSuhu(this.dbValue, this.label, this.shortLabel);

  final String dbValue;
  final String label;
  final String shortLabel;

  static KondisiSuhu fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('KondisiSuhu tidak dikenal: $value'),
    );
  }
}

enum StatusReturPbf {
  bebas('bebas', 'Bebas Retur'),
  tidakBisa('tidak_bisa', 'Tidak Bisa Diretur'),
  batasHari('batas_hari', 'Batas Hari Sebelum ED');

  const StatusReturPbf(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusReturPbf fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusReturPbf tidak dikenal: $value'),
    );
  }
}

enum StatusBatch {
  aktif('aktif', 'Aktif'),
  karantinaLot('karantina_lot', 'Karantina Lot'),
  recall('recall', 'Recall / Ditarik'),
  dimusnahkanLot('dimusnahkan_lot', 'Dimusnahkan (Lot)');

  const StatusBatch(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get isBlockedForActiveUse => this != StatusBatch.aktif;

  bool get allowsCustomerReturnToKarantina => this != StatusBatch.dimusnahkanLot;

  static StatusBatch fromDb(String value) {
    switch (value) {
      case 'aktif':
        return StatusBatch.aktif;
      case 'karantina_lot':
      case 'karantina':
        return StatusBatch.karantinaLot;
      case 'recall':
        return StatusBatch.recall;
      case 'dimusnahkan_lot':
      case 'dimusnahkan':
        return StatusBatch.dimusnahkanLot;
      default:
        throw ArgumentError('StatusBatch tidak dikenal: $value');
    }
  }
}

enum JenisMutasi {
  saldoAwal('saldo_awal', 'Saldo Awal'),
  pembelianPbf('pembelian_pbf', 'Pembelian PBF'),
  titipanMasuk('titipan_masuk', 'Terima Titipan'),
  titipanKembali('titipan_kembali', 'Kembalikan Titipan'),
  penyesuaianOpnameMasuk('penyesuaian_opname_masuk', 'Penyesuaian Opname Masuk'),
  batalTransaksiMasuk('batal_transaksi_masuk', 'Batal Transaksi Masuk'),
  penjualanDispensing('penjualan_dispensing', 'Penjualan / Dispensing'),
  pemakaianRacikan('pemakaian_racikan', 'Pemakaian Racikan'),
  pembatalanRacikan('pembatalan_racikan', 'Pembatalan Racikan'),
  returPbf('retur_pbf', 'Retur ke PBF'),
  penyesuaianOpnameKeluar(
    'penyesuaian_opname_keluar',
    'Penyesuaian Opname Keluar',
  ),
  penarikanRecall('penarikan_recall', 'Penarikan / Recall'),
  karantinaMasuk('karantina_masuk', 'Pindah ke Karantina'),
  pemakaianInternal('pemakaian_internal', 'Pemakaian Internal'),
  returPelangganKarantina(
    'retur_pelanggan_karantina',
    'Retur Pelanggan (Karantina)',
  ),
  pemusnahan('pemusnahan', 'Pemusnahan (BAP)');

  const JenisMutasi(this.dbValue, this.label);

  final String dbValue;
  final String label;


  bool get isStokMasukAktif =>
      this == saldoAwal ||
      this == pembelianPbf ||
      this == penyesuaianOpnameMasuk ||
      this == batalTransaksiMasuk ||
      this == pembatalanRacikan;

  bool get isManualStokMasukAllowed => this == saldoAwal;

  bool get isFefoDispensing =>
      this == penjualanDispensing ||
      this == pemakaianRacikan ||
      this == pemakaianInternal;

  bool get isManualFefoAllowed =>
      this == pemakaianRacikan || this == pemakaianInternal;

  bool get isKeluarAktifNonFefo =>
      this == returPbf ||
      this == penyesuaianOpnameKeluar ||
      this == penarikanRecall;

  bool get isManualBatchSpesifikAllowed =>
      this == karantinaMasuk ||
      this == returPbf ||
      this == penarikanRecall ||
      this == pemusnahan;

  static JenisMutasi fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('JenisMutasi tidak dikenal: $value'),
    );
  }
}

enum StatusEdBatch {
  edBlokirJual('ED / Blokir Jual'),
  kritis('Kritis <=30 hr'),
  waspada('Waspada <=90 hr'),
  praReturPbf('Pra-Retur PBF'),
  aman('Aman');

  const StatusEdBatch(this.label);

  final String label;
}

enum AlertFilter {
  stokMenipis,
  edKritisAtauLewat,
  waspadaEd,
  praReturPbf,
}

const List<String> kSatuanDasarStandar = <String>[
  'Tablet',
  'Kapsul',
  'Kaplet',
  'Botol',
  'Tube',
  'Pot',
  'Flakon',
  'Pen',
  'Ampul',
  'Vial',
  'Respule',
  'Inhaler',
  'Suppositoria',
  'Sachet',
  'Pcs',
  'Gram',
  'mL',
];

const List<String> kBentukSediaanStandar = <String>[
  'Tablet',
  'Kapsul',
  'Kaplet',
  'Sirup',
  'Suspensi',
  'Drops',
  'Salep',
  'Krim',
  'Gel',
  'Tetes Mata',
  'Tetes Telinga',
  'Injeksi',
  'Pen Injeksi',
  'Inhaler',
  'Suppositoria',
  'Serbuk',
  'Alkes / BMHP',
  'Lainnya',
];

/// Perlakuan penarikan / recall wajib dipilih saat input (brief Bagian 4.6):
/// menentukan sisi debit jurnal penarikan (Utang PBF, Kas, atau Beban Susut).
enum PerlakuanRecall {
  digantiPbf('diganti_pbf', 'Diganti PBF'),
  tunai('tunai', 'Diganti Tunai'),
  tanpaGanti('tanpa_ganti', 'Tanpa Ganti (Susut)');

  const PerlakuanRecall(this.dbValue, this.label);

  final String dbValue;
  final String label;
}

