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

String _labelTanggalKas(BukuKasBaris b) =>
    b.isTanggalKasFallback ? '${b.tanggal} (tanggal jurnal, data lama)' : b.tanggal;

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
      'Tanggal Kas',
      'Tanggal Jurnal',
      'Nomor Jurnal',
      'Shift',
      'Petugas',
      'No Bukti',
      'Nomor Bukti Sumber',
      'Keterangan',
      'Debit',
      'Kredit',
      'Saldo',
    ],
    for (final b in rekap.baris)
      <Object?>[
        _labelTanggalKas(b),
        b.tanggalJurnal,
        b.nomorJurnal,
        b.shiftId ?? '',
        b.namaPetugas ?? '',
        b.noBukti ?? '',
        b.nomorBuktiSumber ?? '',
        b.keterangan ?? '',
        b.debit,
        b.kredit,
        b.saldo,
      ],
    <Object?>[
      'TOTAL',
      '',
      '',
      '',
      '',
      '',
      '',
      '',
      rekap.totalDebit,
      rekap.totalKredit,
      rekap.saldoAkhir,
    ],
  ], withBom: withBom);
}

/// CSV laporan serah terima kas per shift: saldo awal, masuk, keluar, saldo
/// akhir, kas fisik, selisih, dan tanda tangan (nama petugas + penutup).
String buildBukuKasShiftCsv(BukuKasShiftRekap rekap, {bool withBom = true}) {
  return _csv(<List<Object?>>[
    <Object?>[
      'Serah Terima Kas per Shift',
      rekap.akunKas.nama,
      rekap.akunKas.akunKode ?? '',
      rekap.tanggalAwal,
      rekap.tanggalAkhir,
    ],
    <Object?>['Saldo awal', rekap.saldoAwal],
    <Object?>[
      'Nomor Shift',
      'Petugas',
      'Waktu Buka',
      'Waktu Tutup',
      'Saldo Awal',
      'Total Masuk',
      'Total Keluar',
      'Saldo Akhir',
      'Kas Fisik',
      'Selisih',
      'Penutup (tanda tangan)',
    ],
    for (final b in rekap.baris)
      <Object?>[
        b.isLuarShift ? 'LUAR SHIFT' : b.nomorShift,
        b.namaPetugas ?? '',
        b.waktuBuka ?? '',
        b.waktuTutup ?? '',
        b.saldoAwal,
        b.totalMasuk,
        b.totalKeluar,
        b.saldoAkhir,
        b.kasFisik ?? '',
        b.selisihKas ?? '',
        b.namaPenutup ?? '',
      ],
    <Object?>[
      'TOTAL',
      '',
      '',
      '',
      '',
      rekap.totalMasuk,
      rekap.totalKeluar,
      rekap.saldoAkhir,
      '',
      '',
      '',
    ],
  ], withBom: withBom);
}
