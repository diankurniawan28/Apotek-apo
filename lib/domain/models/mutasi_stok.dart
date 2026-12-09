import '../enums/farmasi_enums.dart';

class MutasiStok {
  const MutasiStok({
    required this.id,
    required this.waktuMutasi,
    required this.obatId,
    required this.batchId,
    required this.nomorBatchSnapshot,
    required this.tanggalEdSnapshot,
    required this.jenisMutasi,
    required this.qtyMasuk,
    required this.qtyKeluar,
    required this.efekStokAktif,
    required this.efekStokKarantina,
    required this.satuanInput,
    required this.qtyInput,
    required this.faktorKonversiInput,
    required this.hargaSatuanDasar,
    required this.saldoAkhirBatch,
    required this.saldoAkhirObat,
    this.jenisRef,
    this.noDokumenRef,
    this.sumberAtauTujuan,
    this.petugas = 'Owner',
    this.catatan,
    this.namaObatSnapshot,
    this.bentukSediaanSnapshot,
    this.kekuatanSnapshot,
    this.golonganObatSnapshot,
    this.jenisSpSnapshot,
    this.nomorResepSnapshot,
    this.pasienSnapshot,
    this.sourceDeviceId,
    this.hlcTimestamp,
    this.syncedAt,
  });

  final String id;
  final String waktuMutasi;
  final String obatId;
  final String batchId;
  final String nomorBatchSnapshot;
  final String tanggalEdSnapshot;
  final JenisMutasi jenisMutasi;
  final int qtyMasuk;
  final int qtyKeluar;
  final int efekStokAktif;
  final int efekStokKarantina;
  final String satuanInput;
  final int qtyInput;
  final int faktorKonversiInput;
  final int hargaSatuanDasar;
  final int saldoAkhirBatch;
  final int saldoAkhirObat;
  final String? jenisRef;
  final String? noDokumenRef;
  final String? sumberAtauTujuan;
  final String petugas;
  final String? catatan;
  final String? namaObatSnapshot;
  final String? bentukSediaanSnapshot;
  final String? kekuatanSnapshot;
  final String? golonganObatSnapshot;
  final String? jenisSpSnapshot;
  final String? nomorResepSnapshot;
  final String? pasienSnapshot;
  final String? sourceDeviceId;
  final String? hlcTimestamp;
  final String? syncedAt;

  Map<String, Object?> toDbMap({
    bool includeV5 = true,
    bool includeV8 = false,
  }) {
    return <String, Object?>{
      'id': id,
      'waktu_mutasi': waktuMutasi,
      'obat_id': obatId,
      'batch_id': batchId,
      'nomor_batch_snapshot': nomorBatchSnapshot,
      'tanggal_ed_snapshot': tanggalEdSnapshot,
      'jenis_mutasi': jenisMutasi.dbValue,
      'qty_masuk': qtyMasuk,
      'qty_keluar': qtyKeluar,
      'efek_stok_aktif': efekStokAktif,
      'efek_stok_karantina': efekStokKarantina,
      'satuan_input': satuanInput,
      'qty_input': qtyInput,
      'faktor_konversi_input': faktorKonversiInput,
      'harga_satuan_dasar': hargaSatuanDasar,
      'saldo_akhir_batch': saldoAkhirBatch,
      'saldo_akhir_obat': saldoAkhirObat,
      'jenis_ref': _trimOrNull(jenisRef),
      'no_dokumen_ref': _trimOrNull(noDokumenRef),
      'sumber_atau_tujuan': _trimOrNull(sumberAtauTujuan),
      'petugas': petugas.trim().isEmpty ? 'Owner' : petugas.trim(),
      'catatan': _trimOrNull(catatan),
      if (includeV8) ...<String, Object?>{
        'nama_obat_snapshot': _trimOrNull(namaObatSnapshot),
        'bentuk_sediaan_snapshot': _trimOrNull(bentukSediaanSnapshot),
        'kekuatan_snapshot': _trimOrNull(kekuatanSnapshot),
        'golongan_obat_snapshot': _trimOrNull(golonganObatSnapshot),
        'jenis_sp_snapshot': _trimOrNull(jenisSpSnapshot),
        'nomor_resep_snapshot': _trimOrNull(nomorResepSnapshot),
        'pasien_snapshot': _trimOrNull(pasienSnapshot),
      },
      if (includeV5) 'source_device_id': _trimOrNull(sourceDeviceId),
      if (includeV5) 'hlc_timestamp': _trimOrNull(hlcTimestamp),
      if (includeV5) 'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory MutasiStok.fromDbMap(Map<String, Object?> map) {
    return MutasiStok(
      id: map['id'] as String,
      waktuMutasi: map['waktu_mutasi'] as String,
      obatId: map['obat_id'] as String,
      batchId: map['batch_id'] as String,
      nomorBatchSnapshot: map['nomor_batch_snapshot'] as String,
      tanggalEdSnapshot: map['tanggal_ed_snapshot'] as String,
      jenisMutasi: JenisMutasi.fromDb(map['jenis_mutasi'] as String),
      qtyMasuk: map['qty_masuk'] as int,
      qtyKeluar: map['qty_keluar'] as int,
      efekStokAktif: map['efek_stok_aktif'] as int,
      efekStokKarantina: map['efek_stok_karantina'] as int,
      satuanInput: map['satuan_input'] as String,
      qtyInput: map['qty_input'] as int,
      faktorKonversiInput: map['faktor_konversi_input'] as int,
      hargaSatuanDasar: map['harga_satuan_dasar'] as int,
      saldoAkhirBatch: map['saldo_akhir_batch'] as int,
      saldoAkhirObat: map['saldo_akhir_obat'] as int,
      jenisRef: map['jenis_ref'] as String?,
      noDokumenRef: map['no_dokumen_ref'] as String?,
      sumberAtauTujuan: map['sumber_atau_tujuan'] as String?,
      petugas: map['petugas'] as String,
      catatan: map['catatan'] as String?,
      namaObatSnapshot: map['nama_obat_snapshot'] as String?,
      bentukSediaanSnapshot: map['bentuk_sediaan_snapshot'] as String?,
      kekuatanSnapshot: map['kekuatan_snapshot'] as String?,
      golonganObatSnapshot: map['golongan_obat_snapshot'] as String?,
      jenisSpSnapshot: map['jenis_sp_snapshot'] as String?,
      nomorResepSnapshot: map['nomor_resep_snapshot'] as String?,
      pasienSnapshot: map['pasien_snapshot'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      hlcTimestamp: map['hlc_timestamp'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
