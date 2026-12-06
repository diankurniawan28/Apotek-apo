enum ModeOpname {
  penuh('penuh', 'SO Penuh', 'Seluruh obat & batch aktif'),
  parsialNpp(
    'parsial_npp',
    'SO Bulanan NPP',
    'Narkotika & Psikotropika (wajib min. 1x/bulan)',
  ),
  parsialOotPrekursor(
    'parsial_oot_prekursor',
    'SO OOT & Prekursor',
    'Seluruh item ber-SP OOT & Prekursor',
  ),
  parsialRak('parsial_rak', 'SO Per Rak', 'Filter berdasarkan lokasi rak'),
  parsialPilih('parsial_pilih', 'SO Pilih Obat', 'Pilih daftar obat tertentu'),
  cekKarantina(
    'cek_karantina',
    'Cek Fisik Karantina',
    'Verifikasi fisik stok karantina (tidak ubah stok aktif)',
  );

  const ModeOpname(this.dbValue, this.label, this.description);

  final String dbValue;
  final String label;
  final String description;

  static ModeOpname fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('ModeOpname tidak dikenal: $value'),
    );
  }
}

enum StatusOpname {
  draft('draft', 'Draft'),
  finalized('final', 'Final'),
  dibatalkan('dibatalkan', 'Dibatalkan');

  const StatusOpname(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusOpname fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusOpname tidak dikenal: $value'),
    );
  }
}
