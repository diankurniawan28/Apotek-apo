enum TipePoinMutasi {
  earn('earn', 'Perolehan'),
  redeem('redeem', 'Penukaran'),
  koreksi('koreksi', 'Koreksi');

  const TipePoinMutasi(this.dbValue, this.label);

  final String dbValue;
  final String label;

  /// Arah saldo: earn dan koreksi positif menambah, redeem mengurangi.
  int get arah => this == redeem ? -1 : 1;

  static TipePoinMutasi fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError('TipePoinMutasi tidak dikenal: $value'),
    );
  }
}

class Member {
  const Member({
    required this.id,
    required this.nama,
    this.telepon,
    required this.tanggalDaftar,
    this.aktif = true,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String nama;
  final String? telepon;
  final String tanggalDaftar;
  final bool aktif;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nama': nama,
      'telepon': _trimOrNull(telepon),
      'tanggal_daftar': tanggalDaftar,
      'aktif': aktif ? 1 : 0,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory Member.fromDbMap(Map<String, Object?> map) {
    return Member(
      id: map['id'] as String,
      nama: map['nama'] as String,
      telepon: map['telepon'] as String?,
      tanggalDaftar: map['tanggal_daftar'] as String,
      aktif: ((map['aktif'] as int?) ?? 1) == 1,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class MemberPoinMutasi {
  const MemberPoinMutasi({
    required this.id,
    required this.memberId,
    required this.tipe,
    required this.poin,
    this.rujukanTransaksiId,
    this.alasan,
    this.dibuatOleh,
    required this.waktu,
    required this.createdAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String memberId;
  final TipePoinMutasi tipe;
  final int poin;
  final String? rujukanTransaksiId;
  final String? alasan;
  final String? dibuatOleh;
  final String waktu;
  final String createdAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  int get nilaiSaldo => tipe.arah * poin;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'member_id': memberId,
      'tipe': tipe.dbValue,
      'poin': poin,
      'rujukan_transaksi_id': _trimOrNull(rujukanTransaksiId),
      'alasan': _trimOrNull(alasan),
      'dibuat_oleh': _trimOrNull(dibuatOleh),
      'waktu': waktu,
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory MemberPoinMutasi.fromDbMap(Map<String, Object?> map) {
    return MemberPoinMutasi(
      id: map['id'] as String,
      memberId: map['member_id'] as String,
      tipe: TipePoinMutasi.fromDb(map['tipe'] as String),
      poin: (map['poin'] as int?) ?? 0,
      rujukanTransaksiId: map['rujukan_transaksi_id'] as String?,
      alasan: map['alasan'] as String?,
      dibuatOleh: map['dibuat_oleh'] as String?,
      waktu: map['waktu'] as String,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class MemberDenganSaldo {
  const MemberDenganSaldo({
    required this.member,
    required this.saldoPoin,
  });

  final Member member;

  /// Selalu SUM mutasi; tidak pernah angka tersimpan.
  final int saldoPoin;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
