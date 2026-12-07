import '../enums/farmasi_enums.dart';
import '../enums/pembelian_enums.dart';
import 'obat.dart';
import 'supplier.dart';

class SuratPesanan {
  const SuratPesanan({
    required this.id,
    required this.nomorSp,
    required this.jenisSp,
    required this.supplierId,
    required this.tanggalSp,
    this.statusSp = StatusSp.draft,
    this.namaApoteker,
    this.nomorSipa,
    this.isAutoDariFaktur = false,
    this.catatan,
    this.alasanBatal,
    this.sourceDeviceId,
    this.syncedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String nomorSp;
  final JenisSp jenisSp;
  final String supplierId;
  final String tanggalSp;
  final StatusSp statusSp;
  final String? namaApoteker;
  final String? nomorSipa;
  final bool isAutoDariFaktur;
  final String? catatan;
  final String? alasanBatal;
  final String? sourceDeviceId;
  final String? syncedAt;
  final String createdAt;
  final String updatedAt;

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'nomor_sp': nomorSp.trim(),
      'jenis_sp': jenisSp.dbValue,
      'supplier_id': supplierId,
      'tanggal_sp': tanggalSp,
      'status_sp': statusSp.dbValue,
      'nama_apoteker': _trimOrNull(namaApoteker),
      'nomor_sipa': _trimOrNull(nomorSipa),
      'is_auto_dari_faktur': isAutoDariFaktur ? 1 : 0,
      'catatan': _trimOrNull(catatan),
      'alasan_batal': _trimOrNull(alasanBatal),
      if (includeV5) 'source_device_id': _trimOrNull(sourceDeviceId),
      if (includeV5) 'synced_at': _trimOrNull(syncedAt),
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory SuratPesanan.fromDbMap(Map<String, Object?> map) {
    return SuratPesanan(
      id: map['id'] as String,
      nomorSp: map['nomor_sp'] as String,
      jenisSp: JenisSp.fromDb(map['jenis_sp'] as String),
      supplierId: map['supplier_id'] as String,
      tanggalSp: map['tanggal_sp'] as String,
      statusSp: StatusSp.fromDb(map['status_sp'] as String),
      namaApoteker: map['nama_apoteker'] as String?,
      nomorSipa: map['nomor_sipa'] as String?,
      isAutoDariFaktur: (map['is_auto_dari_faktur'] as int) == 1,
      catatan: map['catatan'] as String?,
      alasanBatal: map['alasan_batal'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }
}

class SuratPesananItem {
  const SuratPesananItem({
    required this.id,
    required this.suratPesananId,
    required this.obatId,
    required this.satuanId,
    required this.namaObatSnapshot,
    this.bentukSediaanSnapshot,
    this.kekuatanSnapshot,
    this.zatAktifSnapshot,
    required this.satuanNamaSnapshot,
    required this.faktorKonversi,
    required this.qtyPesanInput,
    required this.qtyPesanDasar,
    this.qtyDiterimaDasar = 0,
    this.catatan,
    this.urutanBaris = 0,
  });

  final String id;
  final String suratPesananId;
  final String obatId;
  final String satuanId;
  final String namaObatSnapshot;
  final String? bentukSediaanSnapshot;
  final String? kekuatanSnapshot;
  final String? zatAktifSnapshot;
  final String satuanNamaSnapshot;
  final int faktorKonversi;
  final int qtyPesanInput;
  final int qtyPesanDasar;
  final int qtyDiterimaDasar;
  final String? catatan;
  final int urutanBaris;

  int get sisaBelumDiterimaDasar {
    final rem = qtyPesanDasar - qtyDiterimaDasar;
    return rem < 0 ? 0 : rem;
  }

  Map<String, Object?> toDbMap({bool includeV5 = true}) {
    return <String, Object?>{
      'id': id,
      'surat_pesanan_id': suratPesananId,
      'obat_id': obatId,
      'satuan_id': satuanId,
      'nama_obat_snapshot': namaObatSnapshot,
      'bentuk_sediaan_snapshot': _trimOrNull(bentukSediaanSnapshot),
      'kekuatan_snapshot': _trimOrNull(kekuatanSnapshot),
      'zat_aktif_snapshot': _trimOrNull(zatAktifSnapshot),
      'satuan_nama_snapshot': satuanNamaSnapshot,
      'faktor_konversi': faktorKonversi,
      'qty_pesan_input': qtyPesanInput,
      'qty_pesan_dasar': qtyPesanDasar,
      'qty_diterima_dasar': qtyDiterimaDasar,
      'catatan': _trimOrNull(catatan),
      if (includeV5) 'urutan_baris': urutanBaris,
    };
  }

  factory SuratPesananItem.fromDbMap(Map<String, Object?> map) {
    return SuratPesananItem(
      id: map['id'] as String,
      suratPesananId: map['surat_pesanan_id'] as String,
      obatId: map['obat_id'] as String,
      satuanId: map['satuan_id'] as String,
      namaObatSnapshot: map['nama_obat_snapshot'] as String,
      bentukSediaanSnapshot: map['bentuk_sediaan_snapshot'] as String?,
      kekuatanSnapshot: map['kekuatan_snapshot'] as String?,
      zatAktifSnapshot: map['zat_aktif_snapshot'] as String?,
      satuanNamaSnapshot: map['satuan_nama_snapshot'] as String,
      faktorKonversi: map['faktor_konversi'] as int,
      qtyPesanInput: map['qty_pesan_input'] as int,
      qtyPesanDasar: map['qty_pesan_dasar'] as int,
      qtyDiterimaDasar: map['qty_diterima_dasar'] as int,
      catatan: map['catatan'] as String?,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
    );
  }
}

class SuratPesananDetail {
  const SuratPesananDetail({
    required this.suratPesanan,
    required this.supplier,
    required this.items,
  });

  final SuratPesanan suratPesanan;
  final Supplier supplier;
  final List<SuratPesananItem> items;
}

class SuratPesananSummary {
  const SuratPesananSummary({
    required this.suratPesanan,
    required this.namaSupplier,
    required this.jumlahItem,
    required this.totalQtyPesanDasar,
    required this.totalQtyDiterimaDasar,
  });

  final SuratPesanan suratPesanan;
  final String namaSupplier;
  final int jumlahItem;
  final int totalQtyPesanDasar;
  final int totalQtyDiterimaDasar;
}

class SuratPesananItemInput {
  const SuratPesananItemInput({
    required this.obat,
    required this.satuan,
    required this.qtyPesanInput,
    this.catatan,
  });

  final Obat obat;
  final SatuanObat satuan;
  final int qtyPesanInput;
  final String? catatan;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
