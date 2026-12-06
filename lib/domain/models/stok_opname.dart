import '../enums/farmasi_enums.dart';
import '../enums/opname_enums.dart';

class StokOpname {
  const StokOpname({
    required this.id,
    required this.nomorBa,
    required this.modeOpname,
    required this.cakupanLabel,
    required this.tanggalMulai,
    this.tanggalFinalisasi,
    this.statusOpname = StatusOpname.draft,
    this.petugas = 'Owner',
    this.namaApoteker,
    this.nomorSipa,
    this.adaSelisihTerkendali = false,
    this.totalItemDihitung = 0,
    this.totalItemSelisih = 0,
    this.totalNilaiSelisihMasuk = 0,
    this.totalNilaiSelisihKeluar = 0,
    this.catatanBeritaAcara,
    this.sourceDeviceId,
    this.syncedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String nomorBa;
  final ModeOpname modeOpname;
  final String cakupanLabel;
  final String tanggalMulai;
  final String? tanggalFinalisasi;
  final StatusOpname statusOpname;
  final String petugas;
  final String? namaApoteker;
  final String? nomorSipa;
  final bool adaSelisihTerkendali;
  final int totalItemDihitung;
  final int totalItemSelisih;
  final int totalNilaiSelisihMasuk;
  final int totalNilaiSelisihKeluar;
  final String? catatanBeritaAcara;
  final String? sourceDeviceId;
  final String? syncedAt;
  final String createdAt;
  final String updatedAt;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'nomor_ba': nomorBa.trim(),
      'mode_opname': modeOpname.dbValue,
      'cakupan_label': cakupanLabel.trim(),
      'tanggal_mulai': tanggalMulai,
      'tanggal_finalisasi': _trimOrNull(tanggalFinalisasi),
      'status_opname': statusOpname.dbValue,
      'petugas': petugas.trim().isEmpty ? 'Owner' : petugas.trim(),
      'nama_apoteker': _trimOrNull(namaApoteker),
      'nomor_sipa': _trimOrNull(nomorSipa),
      'ada_selisih_terkendali': adaSelisihTerkendali ? 1 : 0,
      'total_item_dihitung': totalItemDihitung,
      'total_item_selisih': totalItemSelisih,
      'total_nilai_selisih_masuk': totalNilaiSelisihMasuk,
      'total_nilai_selisih_keluar': totalNilaiSelisihKeluar,
      'catatan_berita_acara': _trimOrNull(catatanBeritaAcara),
      if (includeV5) 'source_device_id': _trimOrNull(sourceDeviceId),
      if (includeV5) 'synced_at': _trimOrNull(syncedAt),
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory StokOpname.fromDbMap(Map<String, Object?> map) {
    return StokOpname(
      id: map['id'] as String,
      nomorBa: map['nomor_ba'] as String,
      modeOpname: ModeOpname.fromDb(map['mode_opname'] as String),
      cakupanLabel: map['cakupan_label'] as String,
      tanggalMulai: map['tanggal_mulai'] as String,
      tanggalFinalisasi: map['tanggal_finalisasi'] as String?,
      statusOpname: StatusOpname.fromDb(map['status_opname'] as String),
      petugas: map['petugas'] as String,
      namaApoteker: map['nama_apoteker'] as String?,
      nomorSipa: map['nomor_sipa'] as String?,
      adaSelisihTerkendali: (map['ada_selisih_terkendali'] as int) == 1,
      totalItemDihitung: map['total_item_dihitung'] as int,
      totalItemSelisih: map['total_item_selisih'] as int,
      totalNilaiSelisihMasuk: map['total_nilai_selisih_masuk'] as int,
      totalNilaiSelisihKeluar: map['total_nilai_selisih_keluar'] as int,
      catatanBeritaAcara: map['catatan_berita_acara'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }
}

class StokOpnameItem {
  const StokOpnameItem({
    required this.id,
    required this.stokOpnameId,
    required this.obatId,
    this.batchId,
    this.isBatchTemuan = false,
    this.isCekKarantina = false,
    required this.namaObatSnapshot,
    required this.golonganObatSnapshot,
    required this.jenisSpSnapshot,
    this.lokasiRakSnapshot,
    required this.satuanDasarSnapshot,
    required this.nomorBatchSnapshot,
    required this.tanggalEdSnapshot,
    this.hppSatuanDasar = 0,
    required this.stokSistemAwal,
    this.stokSistemFinal,
    this.qtyFisikLayak = 0,
    this.qtyFisikRusakEd = 0,
    this.selisihQty = 0,
    this.nilaiSelisih = 0,
    this.alasanSelisih,
    this.hasilInvestigasi,
    this.mutasiOpnameId,
    this.mutasiKarantinaId,
    this.urutanBaris = 0,
  });

  final String id;
  final String stokOpnameId;
  final String obatId;
  final String? batchId;
  final bool isBatchTemuan;
  final bool isCekKarantina;
  final String namaObatSnapshot;
  final GolonganObat golonganObatSnapshot;
  final JenisSp jenisSpSnapshot;
  final String? lokasiRakSnapshot;
  final String satuanDasarSnapshot;
  final String nomorBatchSnapshot;
  final String tanggalEdSnapshot;
  final int hppSatuanDasar;
  final int stokSistemAwal;
  final int? stokSistemFinal;
  final int qtyFisikLayak;
  final int qtyFisikRusakEd;
  final int selisihQty;
  final int nilaiSelisih;
  final String? alasanSelisih;
  final String? hasilInvestigasi;
  final String? mutasiOpnameId;
  final String? mutasiKarantinaId;
  final int urutanBaris;

  int get totalFisik => qtyFisikLayak + qtyFisikRusakEd;

  bool get isTerkendali =>
      golonganObatSnapshot.isNpp ||
      jenisSpSnapshot == JenisSp.narkotika ||
      jenisSpSnapshot == JenisSp.psikotropika ||
      jenisSpSnapshot == JenisSp.oot ||
      jenisSpSnapshot == JenisSp.prekursor;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'stok_opname_id': stokOpnameId,
      'obat_id': obatId,
      'batch_id': _trimOrNull(batchId),
      'is_batch_temuan': isBatchTemuan ? 1 : 0,
      'is_cek_karantina': isCekKarantina ? 1 : 0,
      'nama_obat_snapshot': namaObatSnapshot,
      'golongan_obat_snapshot': golonganObatSnapshot.dbValue,
      'jenis_sp_snapshot': jenisSpSnapshot.dbValue,
      'lokasi_rak_snapshot': _trimOrNull(lokasiRakSnapshot),
      'satuan_dasar_snapshot': satuanDasarSnapshot,
      'nomor_batch_snapshot': nomorBatchSnapshot.trim(),
      'tanggal_ed_snapshot': tanggalEdSnapshot,
      'hpp_satuan_dasar': hppSatuanDasar,
      'stok_sistem_awal': stokSistemAwal,
      'stok_sistem_final': stokSistemFinal,
      'qty_fisik_layak': qtyFisikLayak,
      'qty_fisik_rusak_ed': qtyFisikRusakEd,
      'selisih_qty': selisihQty,
      'nilai_selisih': nilaiSelisih,
      'alasan_selisih': _trimOrNull(alasanSelisih),
      'hasil_investigasi': _trimOrNull(hasilInvestigasi),
      'mutasi_opname_id': _trimOrNull(mutasiOpnameId),
      'mutasi_karantina_id': _trimOrNull(mutasiKarantinaId),
      if (includeV5) 'urutan_baris': urutanBaris,
    };
  }

  factory StokOpnameItem.fromDbMap(Map<String, Object?> map) {
    return StokOpnameItem(
      id: map['id'] as String,
      stokOpnameId: map['stok_opname_id'] as String,
      obatId: map['obat_id'] as String,
      batchId: map['batch_id'] as String?,
      isBatchTemuan: (map['is_batch_temuan'] as int) == 1,
      isCekKarantina: (map['is_cek_karantina'] as int) == 1,
      namaObatSnapshot: map['nama_obat_snapshot'] as String,
      golonganObatSnapshot: GolonganObat.fromDb(
        map['golongan_obat_snapshot'] as String,
      ),
      jenisSpSnapshot: JenisSp.fromDb(map['jenis_sp_snapshot'] as String),
      lokasiRakSnapshot: map['lokasi_rak_snapshot'] as String?,
      satuanDasarSnapshot: map['satuan_dasar_snapshot'] as String,
      nomorBatchSnapshot: map['nomor_batch_snapshot'] as String,
      tanggalEdSnapshot: map['tanggal_ed_snapshot'] as String,
      hppSatuanDasar: map['hpp_satuan_dasar'] as int,
      stokSistemAwal: map['stok_sistem_awal'] as int,
      stokSistemFinal: map['stok_sistem_final'] as int?,
      qtyFisikLayak: map['qty_fisik_layak'] as int,
      qtyFisikRusakEd: map['qty_fisik_rusak_ed'] as int,
      selisihQty: map['selisih_qty'] as int,
      nilaiSelisih: map['nilai_selisih'] as int,
      alasanSelisih: map['alasan_selisih'] as String?,
      hasilInvestigasi: map['hasil_investigasi'] as String?,
      mutasiOpnameId: map['mutasi_opname_id'] as String?,
      mutasiKarantinaId: map['mutasi_karantina_id'] as String?,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
    );
  }
}

class StokOpnameDetail {
  const StokOpnameDetail({
    required this.opname,
    required this.items,
  });

  final StokOpname opname;
  final List<StokOpnameItem> items;
}

class StokOpnameSummary {
  const StokOpnameSummary({
    required this.opname,
    required this.jumlahBaris,
  });

  final StokOpname opname;
  final int jumlahBaris;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
