import '../enums/farmasi_enums.dart';

class BatchObat {
  const BatchObat({
    required this.id,
    required this.obatId,
    required this.nomorBatch,
    required this.tanggalEd,
    required this.tanggalMasuk,
    this.hargaBeliSatuanDasar = 0,
    this.hppTanpaPpn = 0,
    this.ppnSatuanDasar = 0,
    this.supplierKonsinyasiId,
    this.setoranSatuanDasar,
    this.statusBatch = StatusBatch.aktif,
    required this.createdAt,
  });

  final String id;
  final String obatId;
  final String nomorBatch;
  final String tanggalEd;
  final String tanggalMasuk;
  final int hargaBeliSatuanDasar;

  /// HPP per unit satuan dasar eksklusi PPN (DPP); 0 pada batch lama tanpa
  /// data PPN (fallback memakai [hargaBeliSatuanDasar]).
  final int hppTanpaPpn;

  /// PPN masukan per unit satuan dasar; 0 = biaya termasuk PPN (non-PKP).
  final int ppnSatuanDasar;
  final String? supplierKonsinyasiId;
  final int? setoranSatuanDasar;
  final StatusBatch statusBatch;
  final String createdAt;

  BatchObat copyWith({
    String? id,
    String? obatId,
    String? nomorBatch,
    String? tanggalEd,
    String? tanggalMasuk,
    int? hargaBeliSatuanDasar,
    int? hppTanpaPpn,
    int? ppnSatuanDasar,
    StatusBatch? statusBatch,
    String? createdAt,
  }) {
    return BatchObat(
      id: id ?? this.id,
      obatId: obatId ?? this.obatId,
      nomorBatch: nomorBatch ?? this.nomorBatch,
      tanggalEd: tanggalEd ?? this.tanggalEd,
      tanggalMasuk: tanggalMasuk ?? this.tanggalMasuk,
      hargaBeliSatuanDasar: hargaBeliSatuanDasar ?? this.hargaBeliSatuanDasar,
      hppTanpaPpn: hppTanpaPpn ?? this.hppTanpaPpn,
      ppnSatuanDasar: ppnSatuanDasar ?? this.ppnSatuanDasar,
      supplierKonsinyasiId: supplierKonsinyasiId,
      setoranSatuanDasar: setoranSatuanDasar,
      statusBatch: statusBatch ?? this.statusBatch,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'obat_id': obatId,
      'nomor_batch': nomorBatch.trim(),
      'tanggal_ed': tanggalEd,
      'tanggal_masuk': tanggalMasuk,
      'harga_beli_satuan_dasar': hargaBeliSatuanDasar,
      'hpp_tanpa_ppn': hppTanpaPpn,
      'ppn_satuan_dasar': ppnSatuanDasar,
      if (supplierKonsinyasiId != null) ...{
        'supplier_konsinyasi_id': supplierKonsinyasiId,
        'setoran_satuan_dasar': setoranSatuanDasar,
      },
      'status_batch': statusBatch.dbValue,
      'created_at': createdAt,
    };
  }

  factory BatchObat.fromDbMap(Map<String, Object?> map) {
    return BatchObat(
      id: map['id'] as String,
      obatId: map['obat_id'] as String,
      nomorBatch: map['nomor_batch'] as String,
      tanggalEd: map['tanggal_ed'] as String,
      tanggalMasuk: map['tanggal_masuk'] as String,
      hargaBeliSatuanDasar: map['harga_beli_satuan_dasar'] as int,
      hppTanpaPpn: (map['hpp_tanpa_ppn'] as int?) ?? 0,
      ppnSatuanDasar: (map['ppn_satuan_dasar'] as int?) ?? 0,
      supplierKonsinyasiId: map['supplier_konsinyasi_id'] as String?,
      setoranSatuanDasar: map['setoran_satuan_dasar'] as int?,
      statusBatch: StatusBatch.fromDb(map['status_batch'] as String),
      createdAt: map['created_at'] as String,
    );
  }
}

class BatchStokSummary {
  const BatchStokSummary({
    required this.batch,
    required this.saldoAktif,
    required this.saldoKarantina,
    required this.sisaHari,
    required this.statusEd,
    this.ditahanRekonsiliasi = false,
  });

  final BatchObat batch;
  final int saldoAktif;
  final int saldoKarantina;
  final int sisaHari;
  final StatusEdBatch statusEd;
  final bool ditahanRekonsiliasi;

  bool get bisaDijualFefo =>
      batch.statusBatch == StatusBatch.aktif &&
      !ditahanRekonsiliasi &&
      saldoAktif > 0 &&
      sisaHari > 0;

  bool get isExpiredOrToday => sisaHari <= 0;
}
