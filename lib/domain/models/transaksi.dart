import '../enums/farmasi_enums.dart';
import '../enums/kasir_enums.dart';
import 'obat.dart';

class Transaksi {
  const Transaksi({
    required this.id,
    required this.nomorNota,
    required this.waktuTransaksi,
    this.statusTransaksi = StatusTransaksi.selesai,
    required this.subtotal,
    this.diskonNota = 0,
    this.pajakNominal = 0,
    this.pembulatanNominal = 0,
    this.tuslahEmbalase = 0,
    required this.totalBayar,
    required this.metodeBayar,
    required this.nominalDiterima,
    required this.kembalian,
    this.statusBayar,
    this.totalTagihan,
    this.dibayarDp,
    this.sisaPiutang,
    this.referensiPembayaran,
    this.namaKasir = 'Owner',
    this.catatan,
    this.dibatalkanPada,
    this.alasanBatal,
    this.dibatalkanOleh,
    this.shiftId,
    this.petugasId,
    this.resepId,
    this.sourceDeviceId,
    this.syncedAt,
    required this.createdAt,
  });

  final String id;
  final String nomorNota;
  final String waktuTransaksi;
  final StatusTransaksi statusTransaksi;
  final int subtotal;
  final int diskonNota;
  final int pajakNominal;
  final int pembulatanNominal;
  final int tuslahEmbalase;
  final int totalBayar;
  final MetodeBayar metodeBayar;
  final int nominalDiterima;
  final int kembalian;
  final StatusBayar? statusBayar;
  final int? totalTagihan;
  final int? dibayarDp;
  final int? sisaPiutang;
  final String? referensiPembayaran;

  StatusBayar get statusBayarEfektif =>
      statusBayar ??
      StatusBayar.hitung(
        statusTransaksi: statusTransaksi,
        metodeBayar: metodeBayar,
        sisaPiutang: sisaPiutangEfektif,
      );

  int get totalTagihanEfektif => totalTagihan ?? totalBayar;

  int get dibayarDpEfektif =>
      dibayarDp ?? (metodeBayar == MetodeBayar.tempo ? 0 : totalBayar);

  int get sisaPiutangEfektif =>
      sisaPiutang ?? (metodeBayar == MetodeBayar.tempo ? totalBayar : 0);
  final String namaKasir;
  final String? catatan;
  final String? dibatalkanPada;
  final String? alasanBatal;
  final String? dibatalkanOleh;
  final String? shiftId;
  final String? petugasId;
  final String? resepId;
  final String? sourceDeviceId;
  final String? syncedAt;
  final String createdAt;

  Map<String, Object?> toDbMap({
    bool includeV5 = true,
    bool includeV7 = true,
  }) {
    return <String, Object?>{
      'id': id,
      'nomor_nota': nomorNota,
      'waktu_transaksi': waktuTransaksi,
      'status_transaksi': statusTransaksi.dbValue,
      'subtotal': subtotal,
      'diskon_nota': diskonNota,
      'pajak_nominal': pajakNominal,
      'pembulatan_nominal': pembulatanNominal,
      if (includeV7) 'tuslah_embalase': tuslahEmbalase,
      'total_bayar': totalBayar,
      'metode_bayar': metodeBayar.dbValue,
      if (includeV7) 'status_bayar': statusBayarEfektif.dbValue,
      if (includeV7) 'total_tagihan': totalTagihanEfektif,
      if (includeV7) 'dibayar_dp': dibayarDpEfektif,
      if (includeV7) 'sisa_piutang': sisaPiutangEfektif,
      'nominal_diterima': nominalDiterima,
      'kembalian': kembalian,
      'referensi_pembayaran': _trimOrNull(referensiPembayaran),
      'nama_kasir': namaKasir.trim().isEmpty ? 'Owner' : namaKasir.trim(),
      'catatan': _trimOrNull(catatan),
      'dibatalkan_pada': _trimOrNull(dibatalkanPada),
      'alasan_batal': _trimOrNull(alasanBatal),
      'dibatalkan_oleh': _trimOrNull(dibatalkanOleh),
      if (includeV7) 'shift_id': _trimOrNull(shiftId),
      if (includeV7) 'petugas_id': _trimOrNull(petugasId),
      if (includeV7) 'resep_id': _trimOrNull(resepId),
      if (includeV5) 'source_device_id': _trimOrNull(sourceDeviceId),
      if (includeV5) 'synced_at': _trimOrNull(syncedAt),
      'created_at': createdAt,
    };
  }

  factory Transaksi.fromDbMap(Map<String, Object?> map) {
    return Transaksi(
      id: map['id'] as String,
      nomorNota: map['nomor_nota'] as String,
      waktuTransaksi: map['waktu_transaksi'] as String,
      statusTransaksi:
          StatusTransaksi.fromDb(map['status_transaksi'] as String),
      subtotal: map['subtotal'] as int,
      diskonNota: map['diskon_nota'] as int,
      pajakNominal: map['pajak_nominal'] as int,
      pembulatanNominal: map['pembulatan_nominal'] as int,
      tuslahEmbalase: (map['tuslah_embalase'] as int?) ?? 0,
      totalBayar: map['total_bayar'] as int,
      metodeBayar: MetodeBayar.fromDb(map['metode_bayar'] as String),
      statusBayar: map['status_bayar'] == null
          ? null
          : StatusBayar.fromDb(map['status_bayar'] as String),
      totalTagihan: map['total_tagihan'] as int?,
      dibayarDp: map['dibayar_dp'] as int?,
      sisaPiutang: map['sisa_piutang'] as int?,
      nominalDiterima: map['nominal_diterima'] as int,
      kembalian: map['kembalian'] as int,
      referensiPembayaran: map['referensi_pembayaran'] as String?,
      namaKasir: map['nama_kasir'] as String,
      catatan: map['catatan'] as String?,
      dibatalkanPada: map['dibatalkan_pada'] as String?,
      alasanBatal: map['alasan_batal'] as String?,
      dibatalkanOleh: map['dibatalkan_oleh'] as String?,
      shiftId: map['shift_id'] as String?,
      petugasId: map['petugas_id'] as String?,
      resepId: map['resep_id'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
      createdAt: map['created_at'] as String,
    );
  }
}

class TransaksiItem {
  const TransaksiItem({
    required this.id,
    required this.transaksiId,
    required this.obatId,
    required this.satuanId,
    required this.namaObatSnapshot,
    this.bentukSediaanSnapshot,
    this.kekuatanSnapshot,
    required this.golonganObatSnapshot,
    required this.jenisSpSnapshot,
    required this.isOwaSnapshot,
    required this.isLasaSnapshot,
    required this.kondisiSuhuSnapshot,
    required this.satuanNamaSnapshot,
    required this.faktorKonversi,
    required this.qtyInput,
    required this.qtyDasar,
    required this.hargaSatuan,
    this.diskonItem = 0,
    required this.subtotalItem,
    this.urutanBaris = 0,
  });

  final String id;
  final String transaksiId;
  final String obatId;
  final String satuanId;
  final String namaObatSnapshot;
  final String? bentukSediaanSnapshot;
  final String? kekuatanSnapshot;
  final GolonganObat golonganObatSnapshot;
  final JenisSp jenisSpSnapshot;
  final bool isOwaSnapshot;
  final bool isLasaSnapshot;
  final KondisiSuhu kondisiSuhuSnapshot;
  final String satuanNamaSnapshot;
  final int faktorKonversi;
  final int qtyInput;
  final int qtyDasar;
  final int hargaSatuan;
  final int diskonItem;
  final int subtotalItem;
  final int urutanBaris;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'transaksi_id': transaksiId,
      'obat_id': obatId,
      'satuan_id': satuanId,
      'nama_obat_snapshot': namaObatSnapshot,
      'bentuk_sediaan_snapshot': _trimOrNull(bentukSediaanSnapshot),
      'kekuatan_snapshot': _trimOrNull(kekuatanSnapshot),
      'golongan_obat_snapshot': golonganObatSnapshot.dbValue,
      'jenis_sp_snapshot': jenisSpSnapshot.dbValue,
      'is_owa_snapshot': isOwaSnapshot ? 1 : 0,
      'is_lasa_snapshot': isLasaSnapshot ? 1 : 0,
      'kondisi_suhu_snapshot': kondisiSuhuSnapshot.dbValue,
      'satuan_nama_snapshot': satuanNamaSnapshot,
      'faktor_konversi': faktorKonversi,
      'qty_input': qtyInput,
      'qty_dasar': qtyDasar,
      'harga_satuan': hargaSatuan,
      'diskon_item': diskonItem,
      'subtotal_item': subtotalItem,
      if (includeV5) 'urutan_baris': urutanBaris,
    };
  }

  factory TransaksiItem.fromDbMap(Map<String, Object?> map) {
    return TransaksiItem(
      id: map['id'] as String,
      transaksiId: map['transaksi_id'] as String,
      obatId: map['obat_id'] as String,
      satuanId: map['satuan_id'] as String,
      namaObatSnapshot: map['nama_obat_snapshot'] as String,
      bentukSediaanSnapshot: map['bentuk_sediaan_snapshot'] as String?,
      kekuatanSnapshot: map['kekuatan_snapshot'] as String?,
      golonganObatSnapshot:
          GolonganObat.fromDb(map['golongan_obat_snapshot'] as String),
      jenisSpSnapshot: JenisSp.fromDb(map['jenis_sp_snapshot'] as String),
      isOwaSnapshot: (map['is_owa_snapshot'] as int) == 1,
      isLasaSnapshot: (map['is_lasa_snapshot'] as int) == 1,
      kondisiSuhuSnapshot:
          KondisiSuhu.fromDb(map['kondisi_suhu_snapshot'] as String),
      satuanNamaSnapshot: map['satuan_nama_snapshot'] as String,
      faktorKonversi: map['faktor_konversi'] as int,
      qtyInput: map['qty_input'] as int,
      qtyDasar: map['qty_dasar'] as int,
      hargaSatuan: map['harga_satuan'] as int,
      diskonItem: map['diskon_item'] as int,
      subtotalItem: map['subtotal_item'] as int,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
    );
  }
}

class TransaksiItemBatch {
  const TransaksiItemBatch({
    required this.id,
    required this.transaksiItemId,
    required this.batchId,
    required this.mutasiStokId,
    required this.nomorBatchSnapshot,
    required this.tanggalEdSnapshot,
    required this.qtyDasar,
    this.setoranSatuanDasar,
    this.urutanBaris = 0,
  });

  final String id;
  final String transaksiItemId;
  final String batchId;
  final String mutasiStokId;
  final String nomorBatchSnapshot;
  final String tanggalEdSnapshot;
  final int qtyDasar;
  final int? setoranSatuanDasar;
  final int urutanBaris;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'transaksi_item_id': transaksiItemId,
      'batch_id': batchId,
      'mutasi_stok_id': mutasiStokId,
      'nomor_batch_snapshot': nomorBatchSnapshot,
      'tanggal_ed_snapshot': tanggalEdSnapshot,
      'qty_dasar': qtyDasar,
      if (setoranSatuanDasar != null) 'setoran_satuan_dasar': setoranSatuanDasar,
      if (includeV5) 'urutan_baris': urutanBaris,
    };
  }

  factory TransaksiItemBatch.fromDbMap(Map<String, Object?> map) {
    return TransaksiItemBatch(
      id: map['id'] as String,
      transaksiItemId: map['transaksi_item_id'] as String,
      batchId: map['batch_id'] as String,
      mutasiStokId: map['mutasi_stok_id'] as String,
      nomorBatchSnapshot: map['nomor_batch_snapshot'] as String,
      tanggalEdSnapshot: map['tanggal_ed_snapshot'] as String,
      qtyDasar: map['qty_dasar'] as int,
      setoranSatuanDasar: map['setoran_satuan_dasar'] as int?,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
    );
  }
}

class TransaksiInfoFarmasi {
  const TransaksiInfoFarmasi({
    required this.id,
    required this.transaksiId,
    this.resepId,
    required this.kategoriKepatuhan,
    this.noResep,
    this.tanggalResep,
    this.namaDokter,
    this.sipDokter,
    this.dokterKontak,
    this.namaPasien,
    this.pasienIdentitasRingkas,
    this.alamatPasien,
    this.noHpPasien,
    this.usiaPasien,
    this.noIdentitasPembeli,
    this.verifikasiIdentitas18,
    this.verifikasiResepAsli = false,
    this.konfirmasiUsia18Wajar = false,
    this.konfirmasiEdukasiOwa = false,
    this.konfirmasiCekLasa = false,
    this.peringatanRantaiDinginTampil = false,
    this.catatanPenyerahan,
    this.itemJumlahSesuaiResep = false,
    required this.createdAt,
  });

  final String id;
  final String transaksiId;
  final String? resepId;
  final KategoriKepatuhan kategoriKepatuhan;
  final String? noResep;
  final String? tanggalResep;
  final String? namaDokter;
  final String? sipDokter;
  final String? dokterKontak;
  final String? namaPasien;
  final String? pasienIdentitasRingkas;
  final String? alamatPasien;
  final String? noHpPasien;
  final String? usiaPasien;
  final String? noIdentitasPembeli;
  final String? verifikasiIdentitas18;
  final bool verifikasiResepAsli;
  final bool konfirmasiUsia18Wajar;
  final bool konfirmasiEdukasiOwa;
  final bool konfirmasiCekLasa;
  final bool peringatanRantaiDinginTampil;
  final String? catatanPenyerahan;
  final bool itemJumlahSesuaiResep;
  final String createdAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'transaksi_id': transaksiId,
      'resep_id': _trimOrNull(resepId),
      'kategori_kepatuhan': kategoriKepatuhan.dbValue,
      'no_resep': _trimOrNull(noResep),
      'tanggal_resep': _trimOrNull(tanggalResep),
      'nama_dokter': _trimOrNull(namaDokter),
      'sip_dokter': _trimOrNull(sipDokter),
      'dokter_kontak': _trimOrNull(dokterKontak),
      'nama_pasien': _trimOrNull(namaPasien),
      'pasien_identitas_ringkas': _trimOrNull(pasienIdentitasRingkas),
      'alamat_pasien': _trimOrNull(alamatPasien),
      'no_hp_pasien': _trimOrNull(noHpPasien),
      'usia_pasien': _trimOrNull(usiaPasien),
      'no_identitas_pembeli': _trimOrNull(noIdentitasPembeli),
      'verifikasi_identitas_18': _trimOrNull(verifikasiIdentitas18),
      'verifikasi_resep_asli': verifikasiResepAsli ? 1 : 0,
      'konfirmasi_usia_18_wajar': konfirmasiUsia18Wajar ? 1 : 0,
      'konfirmasi_edukasi_owa': konfirmasiEdukasiOwa ? 1 : 0,
      'konfirmasi_cek_lasa': konfirmasiCekLasa ? 1 : 0,
      'peringatan_rantai_dingin_tampil':
          peringatanRantaiDinginTampil ? 1 : 0,
      'catatan_penyerahan': _trimOrNull(catatanPenyerahan),
      'item_jumlah_sesuai_resep': itemJumlahSesuaiResep ? 1 : 0,
      'created_at': createdAt,
    };
  }

  factory TransaksiInfoFarmasi.fromDbMap(Map<String, Object?> map) {
    return TransaksiInfoFarmasi(
      id: map['id'] as String,
      transaksiId: map['transaksi_id'] as String,
      resepId: map['resep_id'] as String?,
      kategoriKepatuhan:
          KategoriKepatuhan.fromDb(map['kategori_kepatuhan'] as String),
      noResep: map['no_resep'] as String?,
      tanggalResep: map['tanggal_resep'] as String?,
      namaDokter: map['nama_dokter'] as String?,
      sipDokter: map['sip_dokter'] as String?,
      dokterKontak: map['dokter_kontak'] as String?,
      namaPasien: map['nama_pasien'] as String?,
      pasienIdentitasRingkas: map['pasien_identitas_ringkas'] as String?,
      alamatPasien: map['alamat_pasien'] as String?,
      noHpPasien: map['no_hp_pasien'] as String?,
      usiaPasien: map['usia_pasien'] as String?,
      noIdentitasPembeli: map['no_identitas_pembeli'] as String?,
      verifikasiIdentitas18: map['verifikasi_identitas_18'] as String?,
      verifikasiResepAsli: (map['verifikasi_resep_asli'] as int) == 1,
      konfirmasiUsia18Wajar: (map['konfirmasi_usia_18_wajar'] as int) == 1,
      konfirmasiEdukasiOwa: (map['konfirmasi_edukasi_owa'] as int) == 1,
      konfirmasiCekLasa: (map['konfirmasi_cek_lasa'] as int) == 1,
      peringatanRantaiDinginTampil:
          (map['peringatan_rantai_dingin_tampil'] as int) == 1,
      catatanPenyerahan: map['catatan_penyerahan'] as String?,
      itemJumlahSesuaiResep: (map['item_jumlah_sesuai_resep'] as int) == 1,
      createdAt: map['created_at'] as String,
    );
  }
}

class ReturPenjualan {
  const ReturPenjualan({
    required this.id,
    required this.nomorRetur,
    required this.transaksiId,
    required this.waktuRetur,
    required this.alasanRetur,
    required this.totalNilaiRetur,
    this.nilaiPotongPiutang = 0,
    this.metodeRefund,
    this.shiftRefundId,
    this.dppRetur = 0,
    this.ppnRetur = 0,
    this.tuslahRetur = 0,
    this.pembulatanRetur = 0,
    this.petugas = 'Owner',
    this.catatan,
    this.sourceDeviceId,
    this.syncedAt,
    required this.createdAt,
  });

  final String id;
  final String nomorRetur;
  final String transaksiId;
  final String waktuRetur;
  final String alasanRetur;
  final int totalNilaiRetur;
  final int nilaiPotongPiutang;
  final MetodeBayar? metodeRefund;
  final String? shiftRefundId;

  /// Pemisahan nilai retur per komponen nota (Fase 5, brief Bagian 4.5):
  /// dpp + ppn + tuslah + pembulatan = total_nilai_retur tepat.
  final int dppRetur;
  final int ppnRetur;
  final int tuslahRetur;
  final int pembulatanRetur;
  final String petugas;
  final String? catatan;
  final String? sourceDeviceId;
  final String? syncedAt;
  final String createdAt;

  Map<String, Object?> toDbMap({bool includeV5 = true, bool includeV9 = false}) {
    return <String, Object?>{
      'id': id,
      'nomor_retur': nomorRetur,
      'transaksi_id': transaksiId,
      'waktu_retur': waktuRetur,
      'alasan_retur': alasanRetur.trim(),
      'total_nilai_retur': totalNilaiRetur,
      'nilai_potong_piutang': nilaiPotongPiutang,
      if (includeV9) 'dpp_retur': dppRetur,
      if (includeV9) 'ppn_retur': ppnRetur,
      if (includeV9) 'tuslah_retur': tuslahRetur,
      if (includeV9) 'pembulatan_retur': pembulatanRetur,
      'metode_refund': metodeRefund?.dbValue,
      if (shiftRefundId != null) 'shift_refund_id': shiftRefundId,
      'petugas': petugas.trim().isEmpty ? 'Owner' : petugas.trim(),
      'catatan': _trimOrNull(catatan),
      if (includeV5) 'source_device_id': _trimOrNull(sourceDeviceId),
      if (includeV5) 'synced_at': _trimOrNull(syncedAt),
      'created_at': createdAt,
    };
  }

  factory ReturPenjualan.fromDbMap(Map<String, Object?> map) {
    final rawMetode = map['metode_refund'] as String?;
    return ReturPenjualan(
      id: map['id'] as String,
      nomorRetur: map['nomor_retur'] as String,
      transaksiId: map['transaksi_id'] as String,
      waktuRetur: map['waktu_retur'] as String,
      alasanRetur: map['alasan_retur'] as String,
      totalNilaiRetur: map['total_nilai_retur'] as int,
      nilaiPotongPiutang: (map['nilai_potong_piutang'] as int?) ?? 0,
      dppRetur: (map['dpp_retur'] as int?) ?? 0,
      ppnRetur: (map['ppn_retur'] as int?) ?? 0,
      tuslahRetur: (map['tuslah_retur'] as int?) ?? 0,
      pembulatanRetur: (map['pembulatan_retur'] as int?) ?? 0,
      metodeRefund:
          rawMetode == null ? null : MetodeBayar.fromDb(rawMetode),
      shiftRefundId: map['shift_refund_id'] as String?,
      petugas: map['petugas'] as String,
      catatan: map['catatan'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
      createdAt: map['created_at'] as String,
    );
  }
}

class ReturPenjualanItem {
  const ReturPenjualanItem({
    required this.id,
    required this.returPenjualanId,
    required this.transaksiItemId,
    required this.batchId,
    required this.mutasiStokId,
    required this.qtyDasar,
    required this.nilaiReturItem,
    this.urutanBaris = 0,
  });

  final String id;
  final String returPenjualanId;
  final String transaksiItemId;
  final String batchId;
  final String mutasiStokId;
  final int qtyDasar;
  final int nilaiReturItem;
  final int urutanBaris;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'retur_penjualan_id': returPenjualanId,
      'transaksi_item_id': transaksiItemId,
      'batch_id': batchId,
      'mutasi_stok_id': mutasiStokId,
      'qty_dasar': qtyDasar,
      'nilai_retur_item': nilaiReturItem,
      if (includeV5) 'urutan_baris': urutanBaris,
    };
  }

  factory ReturPenjualanItem.fromDbMap(Map<String, Object?> map) {
    return ReturPenjualanItem(
      id: map['id'] as String,
      returPenjualanId: map['retur_penjualan_id'] as String,
      transaksiItemId: map['transaksi_item_id'] as String,
      batchId: map['batch_id'] as String,
      mutasiStokId: map['mutasi_stok_id'] as String,
      qtyDasar: map['qty_dasar'] as int,
      nilaiReturItem: map['nilai_retur_item'] as int,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
    );
  }
}

class TransaksiItemDetail {
  const TransaksiItemDetail({
    required this.item,
    required this.batches,
    required this.qtyDireturPerBatch,
    this.isRacikan = false,
  });

  final TransaksiItem item;
  final List<TransaksiItemBatch> batches;
  final Map<String, int> qtyDireturPerBatch;
  final bool isRacikan;

  int get totalQtyDiretur =>
      qtyDireturPerBatch.values.fold<int>(0, (sum, q) => sum + q);

  int get sisaQtyDasarBisaDiretur {
    if (isRacikan) return 0;
    final left = item.qtyDasar - totalQtyDiretur;
    return left < 0 ? 0 : left;
  }

  int sisaUntukBatch(TransaksiItemBatch batch) {
    if (isRacikan || batches.where((b) => b.batchId == batch.batchId).length != 1) return 0;
    final alreadyReturned = qtyDireturPerBatch[batch.batchId] ?? 0;
    final left = batch.qtyDasar - alreadyReturned;
    return left < 0 ? 0 : left;
  }
}

class ReturPenjualanDetail {
  const ReturPenjualanDetail({
    required this.retur,
    required this.items,
  });

  final ReturPenjualan retur;
  final List<ReturPenjualanItem> items;
}

class TransaksiDetail {
  const TransaksiDetail({
    required this.transaksi,
    required this.infoFarmasi,
    required this.items,
    required this.returList,
    this.hasKonflikVoidVsRetur = false,
  });

  final Transaksi transaksi;
  final TransaksiInfoFarmasi infoFarmasi;
  final List<TransaksiItemDetail> items;
  final List<ReturPenjualanDetail> returList;
  final bool hasKonflikVoidVsRetur;

  bool get hasNppOrOotItem => items.any(
        (d) =>
            d.item.golonganObatSnapshot.isNpp ||
            d.item.jenisSpSnapshot == JenisSp.oot ||
            d.item.jenisSpSnapshot == JenisSp.narkotika ||
            d.item.jenisSpSnapshot == JenisSp.psikotropika,
      );

  bool get hasRetur => returList.isNotEmpty;
}

class TransaksiSummary {
  const TransaksiSummary({
    required this.transaksi,
    required this.kategoriKepatuhan,
    required this.jumlahJenisItem,
    required this.totalQtyDasar,
    required this.hasLasa,
    required this.hasColdChain,
    this.namaPasien,
    this.hasKonflikVoidVsRetur = false,
  });

  final Transaksi transaksi;
  final KategoriKepatuhan kategoriKepatuhan;
  final int jumlahJenisItem;
  final int totalQtyDasar;
  final bool hasLasa;
  final bool hasColdChain;
  final String? namaPasien;
  final bool hasKonflikVoidVsRetur;
}

class RingkasanHarian {
  const RingkasanHarian({
    required this.jumlahTransaksiSelesai,
    required this.jumlahDibatalkan,
    this.jumlahVoidLintasHari = 0,
    required this.jumlahRetur,
    required this.jumlahReturLintasHari,
    required this.totalOmzetKotor,
    required this.totalReturHariIni,
    this.totalVoidLintasHari = 0,
    required this.totalOmzetBersih,
    required this.totalTunaiKotor,
    required this.totalRefundTunai,
    this.totalVoidTunaiLintasHari = 0,
    required this.totalTunai,
    required this.totalNonTunaiKotor,
    required this.totalRefundNonTunai,
    this.totalVoidNonTunaiLintasHari = 0,
    required this.totalNonTunai,
    this.jumlahKonflikVoidVsRetur = 0,
  });

  final int jumlahTransaksiSelesai;
  final int jumlahDibatalkan;
  final int jumlahVoidLintasHari;
  final int jumlahRetur;
  final int jumlahReturLintasHari;
  final int totalOmzetKotor;
  final int totalReturHariIni;
  final int totalVoidLintasHari;
  final int totalOmzetBersih;
  final int totalTunaiKotor;
  final int totalRefundTunai;
  final int totalVoidTunaiLintasHari;
  final int totalTunai;
  final int totalNonTunaiKotor;
  final int totalRefundNonTunai;
  final int totalVoidNonTunaiLintasHari;
  final int totalNonTunai;
  final int jumlahKonflikVoidVsRetur;
}

class CartItemRequest {
  const CartItemRequest({
    required this.obat,
    required this.satuan,
    required this.qtyInput,
    this.diskonItem = 0,
  });

  final Obat obat;
  final SatuanObat satuan;
  final int qtyInput;
  final int diskonItem;
}

class InfoFarmasiInput {
  const InfoFarmasiInput({
    this.resepId,
    this.noResep,
    this.tanggalResep,
    this.namaDokter,
    this.sipDokter,
    this.dokterKontak,
    this.namaPasien,
    this.pasienIdentitasRingkas,
    this.alamatPasien,
    this.noHpPasien,
    this.usiaPasien,
    this.noIdentitasPembeli,
    this.verifikasiIdentitas18,
    this.verifikasiResepAsli = false,
    this.konfirmasiUsia18Wajar = false,
    this.konfirmasiEdukasiOwa = false,
    this.konfirmasiCekLasa = false,
    this.catatanPenyerahan,
    this.itemJumlahSesuaiResep = false,
  });

  final String? resepId;
  final String? noResep;
  final String? tanggalResep;
  final String? namaDokter;
  final String? sipDokter;
  final String? dokterKontak;
  final String? namaPasien;
  final String? pasienIdentitasRingkas;
  final String? alamatPasien;
  final String? noHpPasien;
  final String? usiaPasien;
  final String? noIdentitasPembeli;
  final String? verifikasiIdentitas18;
  final bool verifikasiResepAsli;
  final bool konfirmasiUsia18Wajar;
  final bool konfirmasiEdukasiOwa;
  final bool konfirmasiCekLasa;
  final String? catatanPenyerahan;
  final bool itemJumlahSesuaiResep;
}

class ReturItemRequest {
  const ReturItemRequest({
    required this.transaksiItemId,
    required this.batchId,
    required this.qtyDasar,
  });

  final String transaksiItemId;
  final String batchId;
  final int qtyDasar;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
