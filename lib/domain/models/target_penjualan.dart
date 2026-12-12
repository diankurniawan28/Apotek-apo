enum SasaranTargetPenjualan {
  toko('toko', 'Toko'),
  petugas('petugas', 'Petugas');

  const SasaranTargetPenjualan(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static SasaranTargetPenjualan fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError(
        'SasaranTargetPenjualan tidak dikenal: $value',
      ),
    );
  }
}

class TargetPenjualan {
  const TargetPenjualan({
    required this.id,
    required this.periode,
    required this.sasaran,
    this.petugasId,
    required this.nominal,
    this.dibuatOleh,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String periode;
  final SasaranTargetPenjualan sasaran;
  final String? petugasId;
  final int nominal;
  final String? dibuatOleh;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'periode': periode,
      'sasaran': sasaran.dbValue,
      'petugas_id': _trimOrNull(petugasId),
      'nominal': nominal,
      'dibuat_oleh': _trimOrNull(dibuatOleh),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory TargetPenjualan.fromDbMap(Map<String, Object?> map) {
    return TargetPenjualan(
      id: map['id'] as String,
      periode: map['periode'] as String,
      sasaran: SasaranTargetPenjualan.fromDb(map['sasaran'] as String),
      petugasId: map['petugas_id'] as String?,
      nominal: (map['nominal'] as int?) ?? 0,
      dibuatOleh: map['dibuat_oleh'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

/// Realisasi tidak disimpan: dihitung ulang dari transaksi sah periode itu,
/// dikurangi retur. Persentase memakai basis poin integer (10000 = 100,00%)
/// supaya tidak ada pembulatan float.
class RealisasiTarget {
  const RealisasiTarget({
    required this.target,
    required this.realisasi,
  });

  final TargetPenjualan target;
  final int realisasi;

  int get sisa {
    final s = target.nominal - realisasi;
    return s < 0 ? 0 : s;
  }

  bool get tercapai => realisasi >= target.nominal;

  /// 10000 = 100,00%. Dibulatkan ke bawah agar deterministik.
  int get persenBasisPoin {
    if (target.nominal <= 0) return 0;
    return (realisasi * 10000) ~/ target.nominal;
  }

  String get persenTeks {
    final bp = persenBasisPoin;
    return '${bp ~/ 100},${(bp % 100).toString().padLeft(2, '0')}%';
  }
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
