/// Enum akuntansi Fase 5: saldo awal dan jurnal manual bertemplate.
enum StatusSaldoAwal {
  draft('draft', 'Draft'),
  final_('final', 'Final');

  const StatusSaldoAwal(this.value, this.label);

  final String value;
  final String label;

  static StatusSaldoAwal fromDb(String value) {
    return values.firstWhere(
      (e) => e.value == value,
      orElse: () =>
          throw ArgumentError('StatusSaldoAwal tidak dikenal: $value'),
    );
  }
}

enum StatusJurnalManualDraf {
  menungguOtorisasi('menunggu_otorisasi', 'Menunggu Otorisasi'),
  disetujui('disetujui', 'Disetujui'),
  ditolak('ditolak', 'Ditolak');

  const StatusJurnalManualDraf(this.value, this.label);

  final String value;
  final String label;

  static StatusJurnalManualDraf fromDb(String value) {
    return values.firstWhere(
      (e) => e.value == value,
      orElse: () =>
          throw ArgumentError('StatusJurnalManualDraf tidak dikenal: $value'),
    );
  }
}

enum TemplateJurnalManual {
  beban('beban', 'Beban', 'beban'),
  modal('modal', 'Setoran Modal', 'modal'),
  prive('prive', 'Prive', 'prive'),
  asetTetap('aset_tetap', 'Beli Aset Tetap', 'aset_tetap'),
  koreksi('koreksi', 'Koreksi Jurnal', 'koreksi');

  const TemplateJurnalManual(this.dbValue, this.label, this.tipeSumberJurnal);

  final String dbValue;
  final String label;

  /// Nilai kolom `tipe_sumber` di tabel `jurnal` (CHECK schema v9).
  final String tipeSumberJurnal;

  static TemplateJurnalManual fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('TemplateJurnalManual tidak dikenal: $value'),
    );
  }
}
