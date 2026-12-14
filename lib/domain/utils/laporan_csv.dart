import '../models/laporan.dart';

/// CSV laporan Fase 5 sesuai RFC 4180. Fungsi murni (tanpa I/O) agar mudah
/// diuji. [withBom] menambahkan BOM UTF-8 untuk Microsoft Excel.
String _quote(Object? value) {
  final text = value?.toString() ?? '';
  if (text.contains(',') || text.contains('"') || text.contains('\n')) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

String _csv(List<List<Object?>> rows, {bool withBom = true}) {
  final buffer = StringBuffer();
  if (withBom) buffer.write('\uFEFF');
  for (final row in rows) {
    buffer.writeln(row.map(_quote).join(','));
  }
  return buffer.toString();
}

String buildLabaRugiCsv(LaporanLabaRugi laporan, {bool withBom = true}) {
  return _csv(<List<Object?>>[
    <Object?>['Laba Rugi', laporan.tanggalAwal, laporan.tanggalAkhir],
    <Object?>['Baris', 'Nilai (Rp)', 'Akun'],
    for (final b in laporan.baris)
      <Object?>[b.label, b.nilai, b.akunKode.join(' ')],
  ], withBom: withBom);
}

String buildArusKasCsv(LaporanArusKas laporan, {bool withBom = true}) {
  return _csv(<List<Object?>>[
    <Object?>['Arus Kas', laporan.tanggalAwal, laporan.tanggalAkhir],
    <Object?>['Kategori', 'Arah', 'Kas (Rp)', 'Bank (Rp)', 'Total (Rp)'],
    <Object?>['Saldo awal', '', laporan.saldoAwalKas, laporan.saldoAwalBank,
      laporan.saldoAwalTotal],
    for (final b in laporan.baris)
      <Object?>[
        b.kategori,
        b.masuk ? 'Masuk' : 'Keluar',
        b.kas,
        b.bank,
        b.total,
      ],
    <Object?>['Saldo akhir', '', laporan.saldoAkhirKas, laporan.saldoAkhirBank,
      laporan.saldoAkhirTotal],
    if (laporan.setoranBankDitahan > 0)
      <Object?>['Setoran konsinyasi menunggu rekonsiliasi (di luar saldo)',
        '', 0, laporan.setoranBankDitahan, laporan.setoranBankDitahan],
  ], withBom: withBom);
}

String buildNeracaCsv(LaporanNeraca laporan, {bool withBom = true}) {
  return _csv(<List<Object?>>[
    <Object?>['Neraca', laporan.tanggal],
    <Object?>['Kelompok', 'Kode', 'Nama', 'Saldo (Rp)'],
    for (final b in laporan.aset)
      <Object?>['Aset', b.kode, b.nama, b.saldo],
    for (final b in laporan.kewajiban)
      <Object?>['Kewajiban', b.kode, b.nama, b.saldo],
    for (final b in laporan.ekuitas)
      <Object?>['Ekuitas', b.kode, b.nama, b.saldo],
    <Object?>['Total aset', '', '', laporan.totalAset],
    <Object?>['Total kewajiban', '', '', laporan.totalKewajiban],
    <Object?>['Total ekuitas', '', '', laporan.totalEkuitas],
    <Object?>['Selisih neraca', '', '', laporan.selisih],
  ], withBom: withBom);
}
