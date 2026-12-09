import '../../data/repositories/register_npp_repository.dart';

/// Membangun CSV Register NPP sesuai RFC 4180 memuat seluruh unsur
/// Pasal 86 ayat (2) Permenkes 5/2023.
///
/// Saldo dipisah per lokasi (aktif layak guna vs karantina) agar rekonsiliasi
/// lokasi tetap bisa dilakukan tanpa mengubah total penguasaan. Mutasi
/// pemindahan ke karantina tetap tercatat dengan jenis mutasi dan qty tiap
/// kolom (bukan efek net 0).
///
/// Fungsi murni (tanpa I/O) agar mudah diuji. [withBom] menambahkan BOM UTF-8
/// supaya Microsoft Excel membaca aksen dan karakter non-ASCII dengan benar.
String buildRegisterNppCsv(
  RegisterNppResult result, {
  bool withBom = true,
}) {
  final buffer = StringBuffer();
  if (withBom) buffer.write('\uFEFF');

  const headers = <String>[
    'No',
    'Tanggal',
    'Jenis Mutasi',
    'Nama Obat',
    'Bentuk Sediaan',
    'Kekuatan',
    'Golongan',
    'Nomor Batch',
    'Tanggal ED',
    'Arah Mutasi',
    'Jumlah Aktif',
    'Jumlah Karantina',
    'Nomor Dokumen',
    'Nomor Resep',
    'Tujuan Penyerahan',
    'Identitas Pasien',
    'Petugas',
    'Saldo Aktif',
    'Saldo Karantina',
    'Saldo Total',
  ];
  buffer.writeln(headers.map(_quote).join(','));

  for (var i = 0; i < result.rows.length; i++) {
    final row = result.rows[i];
    final fields = <String>[
      '${i + 1}',
      row.tanggalMutasi,
      row.jenisMutasiLabel,
      row.namaObat,
      row.bentukSediaan ?? '',
      row.kekuatan ?? '',
      row.golonganLabel,
      row.nomorBatch,
      row.tanggalEd,
      row.isPindahLokasiStok
          ? 'Pindah Lokasi'
          : (row.masuk ? 'Masuk' : 'Keluar'),
      '${row.efekAktif}',
      '${row.efekKarantina}',
      row.nomorDokumen ?? '',
      row.nomorResep ?? '',
      row.tujuanPenyerahan ?? '',
      row.pasien ?? '',
      row.petugas,
      '${row.saldoAktifSetelah}',
      '${row.saldoKarantinaSetelah}',
      '${row.saldoSetelah}',
    ];
    buffer.writeln(fields.map(_quote).join(','));
  }

  return buffer.toString();
}

String _quote(String value) {
  final needsQuote = value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r');
  if (!needsQuote) return value;
  return '"${value.replaceAll('"', '""')}"';
}
