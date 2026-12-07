import '../enums/fase4_enums.dart';

class Pengguna {
  const Pengguna({
    required this.id,
    required this.nama,
    required this.peran,
    required this.pinHash,
    required this.pinSalt,
    this.pinIterations = 120000,
    this.nomorSipa,
    this.sipaKadaluarsa,
    this.delegasiTerimaNpp = false,
    this.isAktif = true,
    this.pinFailedCount = 0,
    this.pinLockedUntil,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String nama;
  final PeranPengguna peran;
  final String pinHash;
  final String pinSalt;
  final int pinIterations;
  final String? nomorSipa;
  final String? sipaKadaluarsa;
  final bool delegasiTerimaNpp;
  final bool isAktif;
  final int pinFailedCount;
  final String? pinLockedUntil;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  bool hasValidSipaOn(DateTime now) {
    final sipa = nomorSipa?.trim() ?? '';
    if (sipa.isEmpty) return false;
    final exp = sipaKadaluarsa?.trim() ?? '';
    if (exp.isEmpty) return true;
    final parsed = DateTime.tryParse(exp);
    if (parsed == null) return false;
    final today = DateTime(now.year, now.month, now.day);
    final expDate = DateTime(parsed.year, parsed.month, parsed.day);
    return !expDate.isBefore(today);
  }

  Pengguna copyWith({
    String? nama,
    PeranPengguna? peran,
    String? pinHash,
    String? pinSalt,
    int? pinIterations,
    String? nomorSipa,
    bool clearNomorSipa = false,
    String? sipaKadaluarsa,
    bool clearSipaKadaluarsa = false,
    bool? delegasiTerimaNpp,
    bool? isAktif,
    int? pinFailedCount,
    String? pinLockedUntil,
    bool clearPinLockedUntil = false,
    String? updatedAt,
    String? sourceDeviceId,
    String? syncedAt,
  }) {
    return Pengguna(
      id: id,
      nama: nama ?? this.nama,
      peran: peran ?? this.peran,
      pinHash: pinHash ?? this.pinHash,
      pinSalt: pinSalt ?? this.pinSalt,
      pinIterations: pinIterations ?? this.pinIterations,
      nomorSipa: clearNomorSipa ? null : (nomorSipa ?? this.nomorSipa),
      sipaKadaluarsa: clearSipaKadaluarsa
          ? null
          : (sipaKadaluarsa ?? this.sipaKadaluarsa),
      delegasiTerimaNpp: delegasiTerimaNpp ?? this.delegasiTerimaNpp,
      isAktif: isAktif ?? this.isAktif,
      pinFailedCount: pinFailedCount ?? this.pinFailedCount,
      pinLockedUntil: clearPinLockedUntil
          ? null
          : (pinLockedUntil ?? this.pinLockedUntil),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      sourceDeviceId: sourceDeviceId ?? this.sourceDeviceId,
      syncedAt: syncedAt ?? this.syncedAt,
    );
  }

  Map<String, Object?> toDbMap({bool forSync = false}) {
    return <String, Object?>{
      'id': id,
      'nama': nama.trim(),
      'peran': peran.dbValue,
      'pin_hash': pinHash,
      'pin_salt': pinSalt,
      'pin_iterations': pinIterations,
      'nomor_sipa': _trimOrNull(nomorSipa),
      'sipa_kadaluarsa': _trimOrNull(sipaKadaluarsa),
      'delegasi_terima_npp': delegasiTerimaNpp ? 1 : 0,
      'is_aktif': isAktif ? 1 : 0,
      if (!forSync) 'pin_failed_count': pinFailedCount,
      if (!forSync) 'pin_locked_until': _trimOrNull(pinLockedUntil),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory Pengguna.fromDbMap(Map<String, Object?> map) {
    return Pengguna(
      id: map['id'] as String,
      nama: map['nama'] as String,
      peran: PeranPengguna.fromDb(map['peran'] as String),
      pinHash: map['pin_hash'] as String,
      pinSalt: map['pin_salt'] as String,
      pinIterations: (map['pin_iterations'] as int?) ?? 120000,
      nomorSipa: map['nomor_sipa'] as String?,
      sipaKadaluarsa: map['sipa_kadaluarsa'] as String?,
      delegasiTerimaNpp: ((map['delegasi_terima_npp'] as int?) ?? 0) == 1,
      isAktif: ((map['is_aktif'] as int?) ?? 1) == 1,
      pinFailedCount: (map['pin_failed_count'] as int?) ?? 0,
      pinLockedUntil: map['pin_locked_until'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class AuditApotekEntry {
  const AuditApotekEntry({
    required this.id,
    required this.waktu,
    this.aktorId,
    this.aktorNama,
    required this.aktorPeran,
    required this.aksi,
    required this.entitas,
    this.entitasId,
    this.detailJson,
    required this.createdAt,
    this.sourceDeviceId,
  });

  final String id;
  final String waktu;
  final String? aktorId;
  final String? aktorNama;
  final String aktorPeran;
  final String aksi;
  final String entitas;
  final String? entitasId;
  final String? detailJson;
  final String createdAt;
  final String? sourceDeviceId;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'waktu': waktu,
      'aktor_id': _trimOrNull(aktorId),
      'aktor_nama': _trimOrNull(aktorNama),
      'aktor_peran': aktorPeran,
      'aksi': aksi,
      'entitas': entitas,
      'entitas_id': _trimOrNull(entitasId),
      'detail_json': _trimOrNull(detailJson),
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
    };
  }

  factory AuditApotekEntry.fromDbMap(Map<String, Object?> map) {
    return AuditApotekEntry(
      id: map['id'] as String,
      waktu: map['waktu'] as String,
      aktorId: map['aktor_id'] as String?,
      aktorNama: map['aktor_nama'] as String?,
      aktorPeran: map['aktor_peran'] as String,
      aksi: map['aksi'] as String,
      entitas: map['entitas'] as String,
      entitasId: map['entitas_id'] as String?,
      detailJson: map['detail_json'] as String?,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
    );
  }
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
