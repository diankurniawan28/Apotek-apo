import '../enums/fase4_enums.dart';
import '../enums/kasir_enums.dart';
import '../enums/pembelian_enums.dart';
import 'pembelian.dart';

class PembelianPembayaran {
  const PembelianPembayaran({
    required this.id,
    required this.pembelianId,
    this.jenisEntri = JenisEntriUtangPbf.pembayaran,
    required this.tanggal,
    required this.nominal,
    required this.metode,
    this.nomorReferensi,
    this.nomorFakturSnapshot,
    this.nomorSpSnapshot,
    this.nomorBaRetur,
    this.namaApjSnapshot,
    this.catatan,
    this.apotekerId,
    required this.createdAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String pembelianId;
  final JenisEntriUtangPbf jenisEntri;
  final String tanggal;
  final int nominal;
  final MetodeBayar metode;
  final String? nomorReferensi;
  final String? nomorFakturSnapshot;
  final String? nomorSpSnapshot;
  final String? nomorBaRetur;
  final String? namaApjSnapshot;
  final String? catatan;
  final String? apotekerId;
  final String createdAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'pembelian_id': pembelianId,
      'jenis_entri': jenisEntri.dbValue,
      'tanggal': tanggal,
      'nominal': nominal,
      'metode': metode.dbValue,
      'nomor_referensi': _trimOrNull(nomorReferensi),
      'nomor_faktur_snapshot': _trimOrNull(nomorFakturSnapshot),
      'nomor_sp_snapshot': _trimOrNull(nomorSpSnapshot),
      'nomor_ba_retur': _trimOrNull(nomorBaRetur),
      'nama_apj_snapshot': _trimOrNull(namaApjSnapshot),
      'catatan': _trimOrNull(catatan),
      'apoteker_id': _trimOrNull(apotekerId),
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory PembelianPembayaran.fromDbMap(Map<String, Object?> map) {
    return PembelianPembayaran(
      id: map['id'] as String,
      pembelianId: map['pembelian_id'] as String,
      jenisEntri: JenisEntriUtangPbf.fromDb(
        (map['jenis_entri'] as String?) ?? 'pembayaran',
      ),
      tanggal: map['tanggal'] as String,
      nominal: map['nominal'] as int,
      metode: MetodeBayar.fromDb(map['metode'] as String),
      nomorReferensi: map['nomor_referensi'] as String?,
      nomorFakturSnapshot: map['nomor_faktur_snapshot'] as String?,
      nomorSpSnapshot: map['nomor_sp_snapshot'] as String?,
      nomorBaRetur: map['nomor_ba_retur'] as String?,
      namaApjSnapshot: map['nama_apj_snapshot'] as String?,
      catatan: map['catatan'] as String?,
      apotekerId: map['apoteker_id'] as String?,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class UtangPbfSummary {
  const UtangPbfSummary({
    required this.pembelian,
    required this.namaSupplier,
    this.nomorSp,
    required this.totalDibayar,
    required this.totalPotonganRetur,
    required this.sisaUtang,
    required this.umurHari,
    required this.agingBucket,
    required this.riwayat,
  });

  final Pembelian pembelian;
  final String namaSupplier;
  final String? nomorSp;
  final int totalDibayar;
  final int totalPotonganRetur;
  final int sisaUtang;
  final int umurHari;
  final AgingBucketUtang agingBucket;
  final List<PembelianPembayaran> riwayat;

  bool get isLunas =>
      sisaUtang <= 0 ||
      pembelian.statusPembayaran == StatusPembayaranPembelian.lunas;
}

class Piutang {
  const Piutang({
    required this.id,
    required this.nomorPiutang,
    required this.transaksiId,
    required this.namaDebitur,
    required this.noHpDebitur,
    required this.alamatDebitur,
    required this.totalPiutang,
    required this.sisaPiutang,
    this.returOffsetAwal = 0,
    required this.tanggalPiutang,
    required this.jatuhTempo,
    this.status = StatusPiutang.aktif,
    this.apotekerId,
    this.dibuatOleh,
    this.voidedAt,
    this.catatan,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String nomorPiutang;
  final String transaksiId;
  final String namaDebitur;
  final String noHpDebitur;
  final String alamatDebitur;
  final int totalPiutang;
  final int sisaPiutang;
  final int returOffsetAwal;
  final String tanggalPiutang;
  final String jatuhTempo;
  final StatusPiutang status;
  final String? apotekerId;
  final PeranPengguna? dibuatOleh;
  final String? voidedAt;
  final String? catatan;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nomor_piutang': nomorPiutang,
      'transaksi_id': transaksiId,
      'nama_debitur': namaDebitur.trim(),
      'no_hp_debitur': noHpDebitur.trim(),
      'alamat_debitur': alamatDebitur.trim(),
      'total_piutang': totalPiutang,
      'sisa_piutang': sisaPiutang,
      'retur_offset_awal': returOffsetAwal,
      'tanggal_piutang': tanggalPiutang,
      'jatuh_tempo': jatuhTempo,
      'status': status.dbValue,
      'apoteker_id': _trimOrNull(apotekerId),
      'dibuat_oleh': dibuatOleh?.dbValue,
      'voided_at': _trimOrNull(voidedAt),
      'catatan': _trimOrNull(catatan),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory Piutang.fromDbMap(Map<String, Object?> map) {
    return Piutang(
      id: map['id'] as String,
      nomorPiutang: map['nomor_piutang'] as String,
      transaksiId: map['transaksi_id'] as String,
      namaDebitur: map['nama_debitur'] as String,
      noHpDebitur: map['no_hp_debitur'] as String,
      alamatDebitur: map['alamat_debitur'] as String,
      totalPiutang: map['total_piutang'] as int,
      sisaPiutang: map['sisa_piutang'] as int,
      returOffsetAwal: (map['retur_offset_awal'] as int?) ?? 0,
      tanggalPiutang: map['tanggal_piutang'] as String,
      jatuhTempo: map['jatuh_tempo'] as String,
      status: StatusPiutang.fromDb(map['status'] as String),
      apotekerId: map['apoteker_id'] as String?,
      dibuatOleh: map['dibuat_oleh'] == null
          ? null
          : PeranPengguna.fromDb(map['dibuat_oleh'] as String),
      voidedAt: map['voided_at'] as String?,
      catatan: map['catatan'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class PiutangPembayaran {
  static String kodeBuktiDariId(String id) => id.split('-').first.toUpperCase();

  const PiutangPembayaran({
    required this.id,
    required this.piutangId,
    required this.tanggal,
    required this.nominal,
    required this.metode,
    this.nomorReferensi,
    this.catatan,
    this.kasirId,
    this.diterimaOleh,
    this.shiftId,
    required this.createdAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String piutangId;
  final String tanggal;
  final int nominal;
  final MetodeBayar metode;
  final String? nomorReferensi;
  final String? catatan;
  final String? kasirId;
  final PeranPengguna? diterimaOleh;
  final String? shiftId;
  final String createdAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  String get kodeBukti => kodeBuktiDariId(id);

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'piutang_id': piutangId,
      'tanggal': tanggal,
      'nominal': nominal,
      'metode': metode.dbValue,
      'nomor_referensi': _trimOrNull(nomorReferensi),
      'catatan': _trimOrNull(catatan),
      'kasir_id': _trimOrNull(kasirId),
      'diterima_oleh': diterimaOleh?.dbValue,
      'shift_id': _trimOrNull(shiftId),
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory PiutangPembayaran.fromDbMap(Map<String, Object?> map) {
    return PiutangPembayaran(
      id: map['id'] as String,
      piutangId: map['piutang_id'] as String,
      tanggal: map['tanggal'] as String,
      nominal: map['nominal'] as int,
      metode: MetodeBayar.fromDb(map['metode'] as String),
      nomorReferensi: map['nomor_referensi'] as String?,
      catatan: map['catatan'] as String?,
      kasirId: map['kasir_id'] as String?,
      diterimaOleh: map['diterima_oleh'] == null
          ? null
          : PeranPengguna.fromDb(map['diterima_oleh'] as String),
      shiftId: map['shift_id'] as String?,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class PiutangDetail {
  const PiutangDetail({
    required this.piutang,
    required this.nomorNota,
    required this.totalDibayar,
    required this.riwayat,
  });

  final Piutang piutang;
  final String nomorNota;
  final int totalDibayar;
  final List<PiutangPembayaran> riwayat;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
