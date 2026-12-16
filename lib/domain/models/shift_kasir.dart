import '../enums/fase4_enums.dart';

class ShiftKasir {
  const ShiftKasir({
    required this.id,
    required this.nomorShift,
    required this.penggunaId,
    this.apotekerJagaId,
    required this.waktuBuka,
    required this.modalAwal,
    this.waktuTutup,
    this.status = StatusShift.buka,
    this.totalTunai = 0,
    this.totalNonTunai = 0,
    this.totalRetur = 0,
    this.totalVoid = 0,
    this.totalPelunasanPiutang = 0,
    this.kasFisik,
    this.selisihKas,
    this.catatan,
    this.apjPenutupId,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId = 'local',
    this.syncedAt,
  });

  final String id;
  final String nomorShift;
  final String penggunaId;
  final String? apotekerJagaId;
  final String waktuBuka;
  final int modalAwal;
  final String? waktuTutup;
  final StatusShift status;
  final int totalTunai;
  final int totalNonTunai;
  final int totalRetur;
  final int totalVoid;
  final int totalPelunasanPiutang;
  final int? kasFisik;
  final int? selisihKas;
  final String? catatan;
  final String? apjPenutupId;
  final String createdAt;
  final String updatedAt;
  final String sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nomor_shift': nomorShift,
      'pengguna_id': penggunaId,
      'apoteker_jaga_id': _trimOrNull(apotekerJagaId),
      'waktu_buka': waktuBuka,
      'modal_awal': modalAwal,
      'waktu_tutup': _trimOrNull(waktuTutup),
      'status': status.dbValue,
      'total_tunai': totalTunai,
      'total_non_tunai': totalNonTunai,
      'total_retur': totalRetur,
      'total_void': totalVoid,
      'total_pelunasan_piutang': totalPelunasanPiutang,
      'kas_fisik': kasFisik,
      'selisih_kas': selisihKas,
      'catatan': _trimOrNull(catatan),
      'apj_penutup_id': _trimOrNull(apjPenutupId),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': sourceDeviceId.trim().isEmpty
          ? 'local'
          : sourceDeviceId.trim(),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory ShiftKasir.fromDbMap(Map<String, Object?> map) {
    return ShiftKasir(
      id: map['id'] as String,
      nomorShift: map['nomor_shift'] as String,
      penggunaId: map['pengguna_id'] as String,
      apotekerJagaId: map['apoteker_jaga_id'] as String?,
      waktuBuka: map['waktu_buka'] as String,
      modalAwal: (map['modal_awal'] as int?) ?? 0,
      waktuTutup: map['waktu_tutup'] as String?,
      status: StatusShift.fromDb(map['status'] as String),
      totalTunai: (map['total_tunai'] as int?) ?? 0,
      totalNonTunai: (map['total_non_tunai'] as int?) ?? 0,
      totalRetur: (map['total_retur'] as int?) ?? 0,
      totalVoid: (map['total_void'] as int?) ?? 0,
      totalPelunasanPiutang: (map['total_pelunasan_piutang'] as int?) ?? 0,
      kasFisik: map['kas_fisik'] as int?,
      selisihKas: map['selisih_kas'] as int?,
      catatan: map['catatan'] as String?,
      apjPenutupId: map['apj_penutup_id'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: (map['source_device_id'] as String?) ?? 'local',
      syncedAt: map['synced_at'] as String?,
    );
  }
}

typedef ReturTunaiTransisi = ({
  String id,
  String nomorRetur,
  String nomorNota,
  String waktuRetur,
  int nominal,
});

typedef KonfirmasiReturTunaiTransisi = ({
  Set<String> ditinjau,
  Set<String> dibayarDariLaci,
  String alasan,
});

typedef SengketaReturTunaiTransisi = ({
  String returId,
  String nomorRetur,
  String nomorNota,
  int nominal,
  Set<String> shiftTerkait,
  String? shiftPembayar,
  String? shiftBuktiSinkron,
  bool buktiLuarShift,
  Set<String> keputusanAktif,
  bool perluKeputusan,
});

class ShiftRingkasan {
  const ShiftRingkasan({
    required this.shift,
    required this.namaKasir,
    required this.peranKasir,
    this.namaApotekerJaga,
    required this.jumlahTransaksi,
    required this.totalTunai,
    required this.totalNonTunai,
    required this.totalRetur,
    required this.totalReturTunai,
    required this.totalVoid,
    required this.totalPelunasanPiutang,
    required this.totalPelunasanPiutangTunai,
    this.totalSetoranKonsinyasiTunai = 0,
    required this.adaTransaksiTerkendali,
    required this.adaApotekerAktif,
  });

  final ShiftKasir shift;
  final String namaKasir;
  final PeranPengguna peranKasir;
  final String? namaApotekerJaga;
  final int jumlahTransaksi;
  final int totalTunai;
  final int totalNonTunai;
  final int totalRetur;
  final int totalReturTunai;
  final int totalVoid;
  final int totalPelunasanPiutang;
  final int totalPelunasanPiutangTunai;
  final int totalSetoranKonsinyasiTunai;
  final bool adaTransaksiTerkendali;
  final bool adaApotekerAktif;

  int get ekspektasiKas =>
      shift.kasFisik != null && shift.selisihKas != null
      ? shift.kasFisik! - shift.selisihKas!
      : shift.modalAwal +
      totalTunai +
      totalPelunasanPiutangTunai -
      totalReturTunai -
      totalSetoranKonsinyasiTunai;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
