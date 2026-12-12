import '../models/buku_kas.dart';

/// CSV Buku Kas sesuai RFC 4180, memakai baris data yang sama persis dengan
/// yang tampil di layar (sumber tunggal: [BukuKasRekap.baris]).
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

String buildBukuKasCsv(BukuKasRekap rekap, {bool withBom = true}) {
  return _csv(<List<Object?>>[
    <Object?>[
      'Buku Kas',
      rekap.akunKas.nama,
      rekap.akunKas.akunKode ?? '',
      rekap.tanggalAwal,
      rekap.tanggalAkhir,
    ],
    <Object?>['Saldo awal', rekap.saldoAwal],
    <Object?>[
      'Tanggal',
      'Nomor Jurnal',
      'No Bukti',
      'Keterangan',
      'Debit',
      'Kredit',
      'Saldo',
    ],
    for (final b in rekap.baris)
      <Object?>[
        b.tanggal,
        b.nomorJurnal,
        b.noBukti ?? '',
        b.keterangan ?? '',
        b.debit,
        b.kredit,
        b.saldo,
      ],
    <Object?>['TOTAL', '', '', '', rekap.totalDebit, rekap.totalKredit,
      rekap.saldoAkhir],
  ], withBom: withBom);
}
