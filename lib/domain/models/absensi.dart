/// Satu baris absensi petugas untuk satu tanggal dan satu shift.
/// Jam disimpan sebagai ISO-8601 penuh agar urutan dan selisih tetap pasti.
class Absensi {
  const Absensi({
    required this.id,
    required this.petugasId,
    required this.tanggal,
    required this.shiftId,
    this.jamMasuk,
    this.jamPulang,
    this.catatan,
    this.koreksiOleh,
    this.alasanKoreksi,
    required this.deviceId,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String petugasId;
  final String tanggal;
  final String shiftId;
  final String? jamMasuk;
  final String? jamPulang;
  final String? catatan;
  final String? koreksiOleh;
  final String? alasanKoreksi;
  final String deviceId;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  bool get sudahMasuk => (jamMasuk ?? '').isNotEmpty;
  bool get sudahPulang => (jamPulang ?? '').isNotEmpty;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'petugas_id': petugasId,
      'tanggal': tanggal,
      'shift_id': shiftId,
      'jam_masuk': _trimOrNull(jamMasuk),
      'jam_pulang': _trimOrNull(jamPulang),
      'catatan': _trimOrNull(catatan),
      'koreksi_oleh': _trimOrNull(koreksiOleh),
      'alasan_koreksi': _trimOrNull(alasanKoreksi),
      'device_id': deviceId,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory Absensi.fromDbMap(Map<String, Object?> map) {
    return Absensi(
      id: map['id'] as String,
      petugasId: map['petugas_id'] as String,
      tanggal: map['tanggal'] as String,
      shiftId: map['shift_id'] as String,
      jamMasuk: map['jam_masuk'] as String?,
      jamPulang: map['jam_pulang'] as String?,
      catatan: map['catatan'] as String?,
      koreksiOleh: map['koreksi_oleh'] as String?,
      alasanKoreksi: map['alasan_koreksi'] as String?,
      deviceId: (map['device_id'] as String?) ?? 'local',
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

/// Baris rekap absensi bulanan: satu petugas, jumlah hari hadir, dan
/// total jam kerja dalam menit (integer, tanpa pembulatan jam pecahan).
class RekapAbsensi {
  const RekapAbsensi({
    required this.petugasId,
    required this.namaPetugas,
    required this.jumlahHari,
    required this.totalMenit,
    required this.jumlahTerlambatMasuk,
  });

  final String petugasId;
  final String namaPetugas;
  final int jumlahHari;
  final int totalMenit;
  final int jumlahTerlambatMasuk;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
