enum PeranPengguna {
  apj('apj', 'APJ / Apoteker'),
  apotekerPendamping('apoteker_pendamping', 'Apoteker Pendamping'),
  ttk('ttk', 'TTK / TVF'),
  kasir('kasir', 'Kasir');

  const PeranPengguna(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get isApoteker => this == apj || this == apotekerPendamping;

  bool get isTenagaKefarmasian =>
      this == apj || this == apotekerPendamping || this == ttk;

  static PeranPengguna fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('PeranPengguna tidak dikenal: $value'),
    );
  }
}

enum AksiRbac {
  skriningDanSerahObatKeras(
    'Skrining resep & penyerahan obat keras/NPP/psikotropika/OOT keras',
    'APJ atau Apoteker Pendamping ber-SIPA aktif',
  ),
  tandaTanganSp(
    'Menandatangani Surat Pesanan reguler/terkendali',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  terimaNpp(
    'Menerima Narkotika/Psikotropika/Prekursor',
    'APJ atau Apoteker Pendamping dengan delegasi tertulis dan SIPA aktif',
  ),
  salinanResepDanIter(
    'Membuat Salinan Resep / Iter',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  siapkanEtiketStokEntri(
    'Menyiapkan obat, meracik, etiket, stok, dan entri data kefarmasian',
    'APJ, Apoteker Pendamping, atau TTK/TVF',
  ),
  jualObtBebasDanBayar(
    'Penjualan OBT/obat bebas & pembayaran kasir',
    'APJ, Apoteker Pendamping, TTK/TVF, atau Kasir',
  ),
  bukaSwamedikasi(
    'Membuka permintaan Swamedikasi',
    'Semua peran',
  ),
  bacaDanSiapkanSwamedikasi(
    'Membaca dan menyiapkan draf Swamedikasi',
    'APJ, Apoteker Pendamping, atau TTK/TVF',
  ),
  putusSwamedikasi(
    'Memutus layanan Swamedikasi',
    'APJ atau Apoteker Pendamping',
  ),
  finalisasiSelisihAtauVoidTerkendali(
    'Finalisasi selisih stok terkendali / void transaksi terkendali',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  bukaTutupShift(
    'Buka/tutup shift kasir',
    'Semua peran (Kasir hanya untuk shift miliknya sendiri)',
  ),
  putusSengketaReturTunai(
    'Memutus sengketa retur tunai',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  buatPiutang(
    'Membuat piutang pasien dari transaksi bermetode Tempo',
    'APJ atau Apoteker Pendamping',
  ),
  bacaLaporanKeuangan(
    'Membuka laporan keuangan',
    'APJ atau Apoteker Pendamping',
  ),
  bacaUsulBelanja(
    'Membuka Usul Belanja',
    'APJ, Apoteker Pendamping, atau TTK/TVF',
  ),
  registerNpp(
    'Membuka & mengekspor Register NPP (obat terkendali)',
    'APJ atau Apoteker Pendamping',
  ),
  kelolaAkunKas(
    'Mengelola master akun kas (kas kecil, kas tokoh, QRIS, rekening bank)',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  kelolaRak(
    'Mengelola master rak penyimpanan obat',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  bacaBukuKas(
    'Membuka dan mengekspor buku kas',
    'APJ atau Apoteker Pendamping',
  ),
  bacaSerahTerimaShift(
    'Membuka laporan serah terima kas per shift',
    'APJ, Apoteker Pendamping, atau Kasir untuk shift miliknya sendiri',
  ),
  absenSendiri(
    'Mencatat absensi masuk/pulang',
    'Semua peran (Kasir hanya untuk dirinya sendiri)',
  ),
  koreksiAbsensi(
    'Mengoreksi absensi petugas',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  kelolaJadwal(
    'Menyusun dan merevisi jadwal kerja',
    'APJ atau Apoteker Pendamping',
  ),
  setujuiJadwal(
    'Menyetujui jadwal kerja menjadi final',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  kelolaTargetPenjualan(
    'Menetapkan target penjualan kasir/toko',
    'APJ (Apoteker Penanggung Jawab)',
  ),
  kelolaMemberPoin(
    'Mendaftarkan member dan mencatat poin earn/redeem',
    'APJ, Apoteker Pendamping, TTK, atau Kasir',
  ),
  koreksiPoinMember(
    'Mengoreksi saldo poin member',
    'APJ (Apoteker Penanggung Jawab)',
  );

  const AksiRbac(this.label, this.pihakBerwenang);

  final String label;
  final String pihakBerwenang;
}

enum StatusShift {
  buka('buka', 'Buka'),
  ditutup('ditutup', 'Ditutup');

  const StatusShift(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusShift fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('StatusShift tidak dikenal: $value'),
    );
  }
}

enum JenisResep {
  biasa('biasa', 'Resep Biasa'),
  racikan('racikan', 'Resep Racikan');

  const JenisResep(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static JenisResep fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('JenisResep tidak dikenal: $value'),
    );
  }
}

enum StatusResep {
  draft('draft', 'Draft'),
  terskrin('terskrin', 'Terskrin'),
  ditangguhkan('ditangguhkan', 'Ditangguhkan'),
  diserahkan('diserahkan', 'Diserahkan'),
  dibatalkan('dibatalkan', 'Dibatalkan');

  const StatusResep(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusResep fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('StatusResep tidak dikenal: $value'),
    );
  }
}

enum GolonganArsipResep {
  reguler('reguler', 'Reguler / Obat Keras', 0),
  prekursor('prekursor', 'Prekursor', 1),
  psikotropika('psikotropika', 'Psikotropika', 2),
  narkotika('narkotika', 'Narkotika', 3);

  const GolonganArsipResep(this.dbValue, this.label, this.priority);

  final String dbValue;
  final String label;
  final int priority;

  static GolonganArsipResep fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('GolonganArsipResep tidak dikenal: $value'),
    );
  }
}

enum StatusSkrining {
  belum('belum', 'Belum Diskrining'),
  sesuai('sesuai', 'Sesuai'),
  tidakSesuai('tidak_sesuai', 'Tidak Sesuai'),
  tidakBerlaku('tidak_berlaku', 'Tidak Berlaku');

  const StatusSkrining(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusSkrining fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('StatusSkrining tidak dikenal: $value'),
    );
  }
}

enum KanalKomunikasiDokter {
  telepon('telepon', 'Telepon'),
  wa('wa', 'WhatsApp'),
  langsung('langsung', 'Langsung'),
  lain('lain', 'Lainnya');

  const KanalKomunikasiDokter(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static KanalKomunikasiDokter fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('KanalKomunikasiDokter tidak dikenal: $value'),
    );
  }
}

enum BentukRacikan {
  puyer('puyer', 'Puyer / Pulveres'),
  kapsul('kapsul', 'Kapsul'),
  salep('salep', 'Salep'),
  krim('krim', 'Krim'),
  sirup('sirup', 'Sirup / Larutan'),
  tetes('tetes', 'Tetes'),
  lain('lain', 'Lainnya (Non-Steril)'),
  steril('steril', 'Sediaan Steril (Diblokir)');

  const BentukRacikan(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get isTopikalDefault => this == salep || this == krim;

  bool get isCair => this == sirup || this == tetes;

  static List<BentukRacikan> get selectableValues =>
      values.where((b) => b != steril).toList(growable: false);

  static BentukRacikan fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('BentukRacikan tidak dikenal: $value'),
    );
  }
}

enum SubtipeCairanRacikan {
  airTanpaPengawet('air_tanpa_pengawet', 'Larutan Air Tanpa Pengawet'),
  airBerpengawet('air_berpengawet', 'Larutan Air Berpengawet'),
  nonAir('non_air', 'Larutan Non-Air'),
  suspensi('suspensi', 'Suspensi (Kocok Dahulu)'),
  emulsi('emulsi', 'Emulsi (Kocok Dahulu)');

  const SubtipeCairanRacikan(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get requiresKocokDahulu => this == suspensi || this == emulsi;

  static SubtipeCairanRacikan fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('SubtipeCairanRacikan tidak dikenal: $value'),
    );
  }
}

enum WarnaEtiket {
  putih('putih', 'Putih (Obat Dalam / Oral)'),
  biru('biru', 'Biru (Obat Luar / Suntik)');

  const WarnaEtiket(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static WarnaEtiket fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('WarnaEtiket tidak dikenal: $value'),
    );
  }
}

enum JenisSalinanResep {
  salinan('salinan', 'Salinan Resep'),
  iter('iter', 'Iter / Pengulangan');

  const JenisSalinanResep(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static JenisSalinanResep fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('JenisSalinanResep tidak dikenal: $value'),
    );
  }
}

enum StatusPenyerahanSalinan {
  det('det', 'det (Sudah Diserahkan)'),
  detur('detur', 'detur (Diserahkan)'),
  nedet('nedet', 'nedet (Belum Diserahkan)'),
  nedetur('nedetur', 'nedetur (Belum Diserahkan)');

  const StatusPenyerahanSalinan(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusPenyerahanSalinan fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('StatusPenyerahanSalinan tidak dikenal: $value'),
    );
  }
}

enum JenisEntriUtangPbf {
  pembayaran('pembayaran', 'Pembayaran Cicilan'),
  potonganRetur('potongan_retur', 'Potongan Retur PBF'),
  penyesuaianBatal('penyesuaian_batal', 'Penyesuaian / Pembatalan');

  const JenisEntriUtangPbf(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static JenisEntriUtangPbf fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('JenisEntriUtangPbf tidak dikenal: $value'),
    );
  }
}

enum StatusPiutang {
  aktif('aktif', 'Aktif'),
  lunas('lunas', 'Lunas'),
  dibatalkan('dibatalkan', 'Dibatalkan');

  const StatusPiutang(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusPiutang fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('StatusPiutang tidak dikenal: $value'),
    );
  }
}

enum AgingBucketUtang {
  belumJatuhTempo('Belum Jatuh Tempo'),
  hari0Sampai30('0-30 Hari'),
  hari31Sampai60('31-60 Hari'),
  hari61Sampai90('61-90 Hari'),
  lebihDari90Hari('>90 Hari');

  const AgingBucketUtang(this.label);

  final String label;
}

/// Kategori golongan pada Register NPP (obat terkendali).
/// `prekursor` diturunkan dari jenis SP karena golongan master prekursor adalah
/// obat keras, bukan golongan tersendiri.
enum RegisterNppKategori {
  semua('semua', 'Semua NPP'),
  narkotika('narkotika', 'Narkotika'),
  psikotropika('psikotropika', 'Psikotropika'),
  prekursor('prekursor', 'Prekursor');

  const RegisterNppKategori(this.dbValue, this.label);

  final String dbValue;
  final String label;
}
