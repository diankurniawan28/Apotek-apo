enum JenisPemasok {
  pbfResmi('pbf_resmi', 'PBF Resmi / Cabang', 'PBF Resmi'),
  pbfNarkotika(
    'pbf_narkotika',
    'PBF Izin Khusus Narkotika',
    'PBF Narkotika',
  ),
  distributorAlkes(
    'distributor_alkes',
    'Distributor Alkes / PKRT',
    'Distributor Alkes',
  ),
  nonPbfLainnya('non_pbf_lainnya', 'Non-PBF Lainnya', 'Non-PBF');

  const JenisPemasok(this.dbValue, this.label, this.shortLabel);

  final String dbValue;
  final String label;
  final String shortLabel;

  bool get isPbf => this == pbfResmi || this == pbfNarkotika;

  static JenisPemasok fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('JenisPemasok tidak dikenal: $value'),
    );
  }
}

enum StatusSp {
  draft('draft', 'Draft'),
  dikirim('dikirim', 'Dikirim'),
  parsial('parsial', 'Parsial'),
  selesai('selesai', 'Selesai'),
  dibatalkan('dibatalkan', 'Dibatalkan');

  const StatusSp(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get canReceiveFaktur => this == dikirim || this == parsial;

  static StatusSp fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusSp tidak dikenal: $value'),
    );
  }
}

enum MetodePembayaranPembelian {
  tunai('tunai', 'Tunai'),
  tempo('tempo', 'Tempo (Kredit)');

  const MetodePembayaranPembelian(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static MetodePembayaranPembelian fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError(
        'MetodePembayaranPembelian tidak dikenal: $value',
      ),
    );
  }
}

enum StatusPembayaranPembelian {
  lunas('lunas', 'Lunas'),
  belumLunas('belum_lunas', 'Belum Lunas');

  const StatusPembayaranPembelian(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusPembayaranPembelian fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError(
        'StatusPembayaranPembelian tidak dikenal: $value',
      ),
    );
  }
}

enum StatusFaktur {
  draft('draft', 'Draft'),
  diposting('diposting', 'Diposting'),
  dibatalkan('dibatalkan', 'Dibatalkan');

  const StatusFaktur(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusFaktur fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusFaktur tidak dikenal: $value'),
    );
  }
}

enum KondisiCoolbox {
  baik('baik', 'Baik (Dingin Terjaga)'),
  bermasalah('bermasalah', 'Bermasalah (Ice Pack Cair / Suhu Naik)');

  const KondisiCoolbox(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static KondisiCoolbox fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('KondisiCoolbox tidak dikenal: $value'),
    );
  }
}

enum StatusVvm {
  a('A', 'A (Kondisi Baik)'),
  b('B', 'B (Gunakan Segera)'),
  c('C', 'C (Tolak - Paparan Panas)'),
  d('D', 'D (Tolak - Rusak)');

  const StatusVvm(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get isRejected => this == c || this == d;

  static StatusVvm fromDb(String value) {
    return values.firstWhere(
      (item) => item.dbValue == value,
      orElse: () => throw ArgumentError('StatusVvm tidak dikenal: $value'),
    );
  }
}
