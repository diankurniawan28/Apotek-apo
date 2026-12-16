String kodePermintaanSwamedikasi(String id) => id.split('-').first;

enum StatusSwamedikasi {
  permintaan('Permintaan baru'),
  draf('Draf layanan'),
  diserahkan('Diserahkan'),
  tidakDiserahkan('Tidak diserahkan'),
  dirujuk('Dirujuk');

  const StatusSwamedikasi(this.label);

  final String label;

  bool get selesai =>
      this != StatusSwamedikasi.permintaan && this != StatusSwamedikasi.draf;
}

class CatatanSwamedikasi {
  const CatatanSwamedikasi({
    required this.keluhan,
    required this.durasi,
    this.informasi = '',
  });

  final String keluhan;
  final String durasi;
  final String informasi;
}

class LayananSwamedikasi {
  LayananSwamedikasi.fromDb(Map<String, Object?> row)
      : id = row['id'] as String,
        kodeTampil = (row['kode_tampil'] as String?) ??
            kodePermintaanSwamedikasi(row['id'] as String),
        status = StatusSwamedikasi.values.byName(row['status'] as String),
        revisi = row['revisi'] as int,
        waktuBuka = row['waktu_buka'] as String,
        pembukaId = row['pembuka_id'] as String,
        petugasDrafId = row['petugas_draf_id'] as String?,
        waktuPutusan = row['waktu_putusan'] as String?,
        apotekerId = row['apoteker_id'] as String?,
        catatan = CatatanSwamedikasi(
          keluhan: (row['keluhan'] as String?) ?? '',
          durasi: (row['durasi'] as String?) ?? '',
          informasi: (row['informasi'] as String?) ?? '',
        ),
        kondisiRujukan = row['kondisi_rujukan'] as String?,
        edukasi = row['edukasi'] as String?,
        alasan = row['alasan'] as String?,
        transaksiId = row['transaksi_id'] as String?;

  final String id;
  final String kodeTampil;
  final StatusSwamedikasi status;
  final int revisi;
  final String waktuBuka;
  final String pembukaId;
  final String? petugasDrafId;
  final String? waktuPutusan;
  final String? apotekerId;
  final CatatanSwamedikasi catatan;
  final String? kondisiRujukan;
  final String? edukasi;
  final String? alasan;
  final String? transaksiId;

  bool get perluRujukan => kondisiRujukan != null;
}
