import '../enums/pembelian_enums.dart';
import 'obat.dart';
import 'supplier.dart';
import 'surat_pesanan.dart';

class Pembelian {
  const Pembelian({
    required this.id,
    required this.nomorPenerimaan,
    required this.nomorFaktur,
    required this.supplierId,
    this.suratPesananId,
    this.nomorSpReferensi,
    required this.tanggalFaktur,
    required this.tanggalTerima,
    this.metodePembayaran = MetodePembayaranPembelian.tunai,
    this.tanggalJatuhTempo,
    this.statusPembayaran = StatusPembayaranPembelian.lunas,
    this.statusFaktur = StatusFaktur.draft,
    this.subtotalBruto = 0,
    this.totalDiskonItem = 0,
    this.diskonFaktur = 0,
    this.totalPpnMasukan = 0,
    this.totalFaktur = 0,
    this.petugasPenerima = 'Owner',
    this.namaApotekerVerifikasi,
    this.nomorSipaVerifikasi,
    this.adaItemCcp = false,
    this.suhuTerimaCSepuluh,
    this.suhuTerimaKulkasCSepuluh,
    this.suhuTerimaBekuCSepuluh,
    this.kondisiCoolboxIcepack,
    this.statusVvm,
    this.kondisiVvmKontainer,
    this.verifikasiFisikSesuai = false,
    this.catatan,
    this.dipostingPada,
    this.tanggalLunas,
    this.catatanPelunasan,
    this.dibatalkanPada,
    this.alasanBatal,
    this.dibatalkanOleh,
    this.sourceDeviceId,
    this.syncedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String nomorPenerimaan;
  final String nomorFaktur;
  final String supplierId;
  final String? suratPesananId;
  final String? nomorSpReferensi;
  final String tanggalFaktur;
  final String tanggalTerima;
  final MetodePembayaranPembelian metodePembayaran;
  final String? tanggalJatuhTempo;
  final StatusPembayaranPembelian statusPembayaran;
  final StatusFaktur statusFaktur;
  final int subtotalBruto;
  final int totalDiskonItem;
  final int diskonFaktur;
  final int totalPpnMasukan;
  final int totalFaktur;
  final String petugasPenerima;
  final String? namaApotekerVerifikasi;
  final String? nomorSipaVerifikasi;
  final bool adaItemCcp;
  final int? suhuTerimaCSepuluh;
  final int? suhuTerimaKulkasCSepuluh;
  final int? suhuTerimaBekuCSepuluh;
  final KondisiCoolbox? kondisiCoolboxIcepack;
  final StatusVvm? statusVvm;
  final String? kondisiVvmKontainer;
  final bool verifikasiFisikSesuai;
  final String? catatan;
  final String? dipostingPada;
  final String? tanggalLunas;
  final String? catatanPelunasan;
  final String? dibatalkanPada;
  final String? alasanBatal;
  final String? dibatalkanOleh;
  final String? sourceDeviceId;
  final String? syncedAt;
  final String createdAt;
  final String updatedAt;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'nomor_penerimaan': nomorPenerimaan.trim(),
      'nomor_faktur': nomorFaktur.trim(),
      'supplier_id': supplierId,
      'surat_pesanan_id': _trimOrNull(suratPesananId),
      'nomor_sp_referensi': _trimOrNull(nomorSpReferensi),
      'tanggal_faktur': tanggalFaktur,
      'tanggal_terima': tanggalTerima,
      'metode_pembayaran': metodePembayaran.dbValue,
      'tanggal_jatuh_tempo': _trimOrNull(tanggalJatuhTempo),
      'status_pembayaran': statusPembayaran.dbValue,
      'status_faktur': statusFaktur.dbValue,
      'subtotal_bruto': subtotalBruto,
      'total_diskon_item': totalDiskonItem,
      'diskon_faktur': diskonFaktur,
      'total_ppn_masukan': totalPpnMasukan,
      'total_faktur': totalFaktur,
      'petugas_penerima':
          petugasPenerima.trim().isEmpty ? 'Owner' : petugasPenerima.trim(),
      'nama_apoteker_verifikasi': _trimOrNull(namaApotekerVerifikasi),
      'nomor_sipa_verifikasi': _trimOrNull(nomorSipaVerifikasi),
      'ada_item_ccp': adaItemCcp ? 1 : 0,
      'suhu_terima_c_sepuluh': suhuTerimaCSepuluh,
      'suhu_terima_kulkas_c_sepuluh': suhuTerimaKulkasCSepuluh,
      'suhu_terima_beku_c_sepuluh': suhuTerimaBekuCSepuluh,
      'kondisi_coolbox_icepack': kondisiCoolboxIcepack?.dbValue,
      'status_vvm': statusVvm?.dbValue,
      'kondisi_vvm_kontainer': _trimOrNull(kondisiVvmKontainer),
      'verifikasi_fisik_sesuai': verifikasiFisikSesuai ? 1 : 0,
      'catatan': _trimOrNull(catatan),
      'diposting_pada': _trimOrNull(dipostingPada),
      'tanggal_lunas': _trimOrNull(tanggalLunas),
      'catatan_pelunasan': _trimOrNull(catatanPelunasan),
      'dibatalkan_pada': _trimOrNull(dibatalkanPada),
      'alasan_batal': _trimOrNull(alasanBatal),
      'dibatalkan_oleh': _trimOrNull(dibatalkanOleh),
      if (includeV5) 'source_device_id': _trimOrNull(sourceDeviceId),
      if (includeV5) 'synced_at': _trimOrNull(syncedAt),
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory Pembelian.fromDbMap(Map<String, Object?> map) {
    final rawCoolbox = map['kondisi_coolbox_icepack'] as String?;
    final rawVvm = map['status_vvm'] as String?;
    return Pembelian(
      id: map['id'] as String,
      nomorPenerimaan: map['nomor_penerimaan'] as String,
      nomorFaktur: map['nomor_faktur'] as String,
      supplierId: map['supplier_id'] as String,
      suratPesananId: map['surat_pesanan_id'] as String?,
      nomorSpReferensi: map['nomor_sp_referensi'] as String?,
      tanggalFaktur: map['tanggal_faktur'] as String,
      tanggalTerima: map['tanggal_terima'] as String,
      metodePembayaran: MetodePembayaranPembelian.fromDb(
        map['metode_pembayaran'] as String,
      ),
      tanggalJatuhTempo: map['tanggal_jatuh_tempo'] as String?,
      statusPembayaran: StatusPembayaranPembelian.fromDb(
        map['status_pembayaran'] as String,
      ),
      statusFaktur: StatusFaktur.fromDb(map['status_faktur'] as String),
      subtotalBruto: map['subtotal_bruto'] as int,
      totalDiskonItem: map['total_diskon_item'] as int,
      diskonFaktur: map['diskon_faktur'] as int,
      totalPpnMasukan: map['total_ppn_masukan'] as int,
      totalFaktur: map['total_faktur'] as int,
      petugasPenerima: map['petugas_penerima'] as String,
      namaApotekerVerifikasi: map['nama_apoteker_verifikasi'] as String?,
      nomorSipaVerifikasi: map['nomor_sipa_verifikasi'] as String?,
      adaItemCcp: (map['ada_item_ccp'] as int) == 1,
      suhuTerimaCSepuluh: map['suhu_terima_c_sepuluh'] as int?,
      suhuTerimaKulkasCSepuluh: map['suhu_terima_kulkas_c_sepuluh'] as int?,
      suhuTerimaBekuCSepuluh: map['suhu_terima_beku_c_sepuluh'] as int?,
      kondisiCoolboxIcepack:
          rawCoolbox == null ? null : KondisiCoolbox.fromDb(rawCoolbox),
      statusVvm: rawVvm == null ? null : StatusVvm.fromDb(rawVvm),
      kondisiVvmKontainer: map['kondisi_vvm_kontainer'] as String?,
      verifikasiFisikSesuai: (map['verifikasi_fisik_sesuai'] as int) == 1,
      catatan: map['catatan'] as String?,
      dipostingPada: map['diposting_pada'] as String?,
      tanggalLunas: map['tanggal_lunas'] as String?,
      catatanPelunasan: map['catatan_pelunasan'] as String?,
      dibatalkanPada: map['dibatalkan_pada'] as String?,
      alasanBatal: map['alasan_batal'] as String?,
      dibatalkanOleh: map['dibatalkan_oleh'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }
}

class PembelianItem {
  const PembelianItem({
    required this.id,
    required this.pembelianId,
    this.suratPesananItemId,
    required this.obatId,
    required this.satuanId,
    required this.namaObatSnapshot,
    this.bentukSediaanSnapshot,
    this.kekuatanSnapshot,
    required this.satuanNamaSnapshot,
    required this.faktorKonversi,
    required this.nomorBatch,
    required this.tanggalEd,
    required this.qtyBeliInput,
    this.qtyBonusInput = 0,
    required this.qtyTotalDasar,
    required this.hargaBeliSatuan,
    this.diskonItem = 0,
    this.ppnMasukanItem = 0,
    required this.totalBiayaItem,
    required this.hppSatuanDasar,
    this.ppnSatuanDasar = 0,
    this.batchId,
    this.mutasiStokId,
    this.mutasiReversalId,
    this.konfirmasiEdDekat = false,
    this.catatan,
    this.urutanBaris = 0,
  });

  final String id;
  final String pembelianId;
  final String? suratPesananItemId;
  final String obatId;
  final String satuanId;
  final String namaObatSnapshot;
  final String? bentukSediaanSnapshot;
  final String? kekuatanSnapshot;
  final String satuanNamaSnapshot;
  final int faktorKonversi;
  final String nomorBatch;
  final String tanggalEd;
  final int qtyBeliInput;
  final int qtyBonusInput;
  final int qtyTotalDasar;
  final int hargaBeliSatuan;
  final int diskonItem;
  final int ppnMasukanItem;
  final int totalBiayaItem;
  final int hppSatuanDasar;

  /// PPN masukan per unit satuan dasar (v9+); 0 pada baris lama.
  final int ppnSatuanDasar;
  final String? batchId;
  final String? mutasiStokId;
  final String? mutasiReversalId;
  final bool konfirmasiEdDekat;
  final String? catatan;
  final int urutanBaris;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'pembelian_id': pembelianId,
      'surat_pesanan_item_id': _trimOrNull(suratPesananItemId),
      'obat_id': obatId,
      'satuan_id': satuanId,
      'nama_obat_snapshot': namaObatSnapshot,
      'bentuk_sediaan_snapshot': _trimOrNull(bentukSediaanSnapshot),
      'kekuatan_snapshot': _trimOrNull(kekuatanSnapshot),
      'satuan_nama_snapshot': satuanNamaSnapshot,
      'faktor_konversi': faktorKonversi,
      'nomor_batch': nomorBatch.trim(),
      'tanggal_ed': tanggalEd,
      'qty_beli_input': qtyBeliInput,
      'qty_bonus_input': qtyBonusInput,
      'qty_total_dasar': qtyTotalDasar,
      'harga_beli_satuan': hargaBeliSatuan,
      'diskon_item': diskonItem,
      'ppn_masukan_item': ppnMasukanItem,
      'total_biaya_item': totalBiayaItem,
      'hpp_satuan_dasar': hppSatuanDasar,
      'ppn_satuan_dasar': ppnSatuanDasar,
      'batch_id': _trimOrNull(batchId),
      'mutasi_stok_id': _trimOrNull(mutasiStokId),
      'mutasi_reversal_id': _trimOrNull(mutasiReversalId),
      'konfirmasi_ed_dekat': konfirmasiEdDekat ? 1 : 0,
      'catatan': _trimOrNull(catatan),
      if (includeV5) 'urutan_baris': urutanBaris,
    };
  }

  factory PembelianItem.fromDbMap(Map<String, Object?> map) {
    return PembelianItem(
      id: map['id'] as String,
      pembelianId: map['pembelian_id'] as String,
      suratPesananItemId: map['surat_pesanan_item_id'] as String?,
      obatId: map['obat_id'] as String,
      satuanId: map['satuan_id'] as String,
      namaObatSnapshot: map['nama_obat_snapshot'] as String,
      bentukSediaanSnapshot: map['bentuk_sediaan_snapshot'] as String?,
      kekuatanSnapshot: map['kekuatan_snapshot'] as String?,
      satuanNamaSnapshot: map['satuan_nama_snapshot'] as String,
      faktorKonversi: map['faktor_konversi'] as int,
      nomorBatch: map['nomor_batch'] as String,
      tanggalEd: map['tanggal_ed'] as String,
      qtyBeliInput: map['qty_beli_input'] as int,
      qtyBonusInput: map['qty_bonus_input'] as int,
      qtyTotalDasar: map['qty_total_dasar'] as int,
      hargaBeliSatuan: map['harga_beli_satuan'] as int,
      diskonItem: map['diskon_item'] as int,
      ppnMasukanItem: map['ppn_masukan_item'] as int,
      totalBiayaItem: map['total_biaya_item'] as int,
      hppSatuanDasar: map['hpp_satuan_dasar'] as int,
      ppnSatuanDasar: (map['ppn_satuan_dasar'] as int?) ?? 0,
      batchId: map['batch_id'] as String?,
      mutasiStokId: map['mutasi_stok_id'] as String?,
      mutasiReversalId: map['mutasi_reversal_id'] as String?,
      konfirmasiEdDekat: (map['konfirmasi_ed_dekat'] as int) == 1,
      catatan: map['catatan'] as String?,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
    );
  }
}

class PembelianDetail {
  const PembelianDetail({
    required this.pembelian,
    required this.supplier,
    this.suratPesanan,
    required this.items,
  });

  final Pembelian pembelian;
  final Supplier supplier;
  final SuratPesanan? suratPesanan;
  final List<PembelianItem> items;
}

class PembelianSummary {
  const PembelianSummary({
    required this.pembelian,
    required this.namaSupplier,
    required this.jumlahItem,
  });

  final Pembelian pembelian;
  final String namaSupplier;
  final int jumlahItem;
}

class PembelianItemInput {
  const PembelianItemInput({
    this.suratPesananItemId,
    required this.obat,
    required this.satuan,
    required this.nomorBatch,
    required this.tanggalEdInput,
    required this.qtyBeliInput,
    this.qtyBonusInput = 0,
    required this.hargaBeliSatuan,
    this.diskonItem = 0,
    this.ppnMasukanItem = 0,
    this.konfirmasiEdDekat = false,
    this.catatan,
  });

  final String? suratPesananItemId;
  final Obat obat;
  final SatuanObat satuan;
  final String nomorBatch;
  final String tanggalEdInput;
  final int qtyBeliInput;
  final int qtyBonusInput;
  final int hargaBeliSatuan;
  final int diskonItem;
  final int ppnMasukanItem;
  final bool konfirmasiEdDekat;
  final String? catatan;
}

class PembelianReversalEligibility {
  const PembelianReversalEligibility({
    required this.allowed,
    this.blockingReason,
  });

  final bool allowed;
  final String? blockingReason;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
