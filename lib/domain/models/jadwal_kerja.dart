enum StatusJadwalShift {
  draf('draf', 'Draf'),
  finalJadwal('final', 'Final');

  const StatusJadwalShift(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static StatusJadwalShift fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw ArgumentError('StatusJadwalShift tidak dikenal: $value'),
    );
  }
}

/// Jadwal satu petugas pada satu shift dan satu tanggal.
class JadwalShift {
  const JadwalShift({
    required this.id,
    required this.tanggal,
    required this.shiftId,
    required this.petugasId,
    this.status = StatusJadwalShift.draf,
    this.dibuatOleh,
    this.disetujuiOleh,
    this.catatan,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String tanggal;
  final String shiftId;
  final String petugasId;
  final StatusJadwalShift status;
  final String? dibuatOleh;
  final String? disetujuiOleh;
  final String? catatan;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'tanggal': tanggal,
      'shift_id': shiftId,
      'petugas_id': petugasId,
      'status': status.dbValue,
      'dibuat_oleh': _trimOrNull(dibuatOleh),
      'disetujui_oleh': _trimOrNull(disetujuiOleh),
      'catatan': _trimOrNull(catatan),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory JadwalShift.fromDbMap(Map<String, Object?> map) {
    return JadwalShift(
      id: map['id'] as String,
      tanggal: map['tanggal'] as String,
      shiftId: map['shift_id'] as String,
      petugasId: map['petugas_id'] as String,
      status: StatusJadwalShift.fromDb((map['status'] as String?) ?? 'draf'),
      dibuatOleh: map['dibuat_oleh'] as String?,
      disetujuiOleh: map['disetujui_oleh'] as String?,
      catatan: map['catatan'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

/// Jejak revisi jadwal final: baris baru, bukan menimpa riwayat.
class RevisiJadwalShift {
  const RevisiJadwalShift({
    required this.id,
    required this.jadwalId,
    required this.tanggal,
    this.shiftId,
    this.petugasId,
    required this.statusSebelum,
    required this.statusSesudah,
    this.catatan,
    this.diubahOleh,
    required this.waktu,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String jadwalId;
  final String tanggal;
  final String? shiftId;
  final String? petugasId;
  final String statusSebelum;
  final String statusSesudah;
  final String? catatan;
  final String? diubahOleh;
  final String waktu;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'jadwal_id': jadwalId,
      'tanggal': tanggal,
      'shift_id': _trimOrNull(shiftId),
      'petugas_id': _trimOrNull(petugasId),
      'status_sebelum': statusSebelum,
      'status_sesudah': statusSesudah,
      'catatan': _trimOrNull(catatan),
      'diubah_oleh': _trimOrNull(diubahOleh),
      'waktu': waktu,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory RevisiJadwalShift.fromDbMap(Map<String, Object?> map) {
    return RevisiJadwalShift(
      id: map['id'] as String,
      jadwalId: map['jadwal_id'] as String,
      tanggal: map['tanggal'] as String,
      shiftId: map['shift_id'] as String?,
      petugasId: map['petugas_id'] as String?,
      statusSebelum: map['status_sebelum'] as String,
      statusSesudah: map['status_sesudah'] as String,
      catatan: map['catatan'] as String?,
      diubahOleh: map['diubah_oleh'] as String?,
      waktu: map['waktu'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

/// Baris laporan jadwal vs absensi: jadwal yang tidak punya absensi masuk.
class JadwalVsAbsensi {
  const JadwalVsAbsensi({
    required this.jadwal,
    required this.namaPetugas,
    required this.adaAbsensiMasuk,
    this.jamMasuk,
    this.jamPulang,
  });

  final JadwalShift jadwal;
  final String namaPetugas;
  final bool adaAbsensiMasuk;
  final String? jamMasuk;
  final String? jamPulang;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
