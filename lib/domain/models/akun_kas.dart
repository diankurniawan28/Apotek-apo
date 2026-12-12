import '../models/domain_exceptions.dart';

/// Jenis akun kas yang dipetakan ke satu akun COA. Buku kas tidak menyimpan
/// saldo sendiri: saldo selalu turunan dari jurnal pada akun yang dipetakan.
enum JenisAkunKas {
  kasKecil('kas_kecil', 'Kas Kecil'),
  kasTokoh('kas_tokoh', 'Kas Tokoh'),
  qris('qris', 'QRIS'),
  rekeningBank('rekening_bank', 'Rekening Bank');

  const JenisAkunKas(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static JenisAkunKas fromDb(String value) {
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw DomainValidationException('Jenis akun kas tidak dikenal: $value'),
    );
  }
}

class AkunKas {
  const AkunKas({
    required this.id,
    required this.akunId,
    required this.kode,
    required this.nama,
    required this.jenis,
    required this.isDefault,
    required this.isAktif,
    required this.createdAt,
    required this.updatedAt,
    this.akunKode,
    this.akunNama,
  });

  final String id;
  final String akunId;
  final String kode;
  final String nama;
  final JenisAkunKas jenis;
  final bool isDefault;
  final bool isAktif;
  final String createdAt;
  final String updatedAt;

  /// Kode akun COA hasil join (mis. `1-1000`), untuk tampilan.
  final String? akunKode;
  final String? akunNama;

  factory AkunKas.fromDbMap(Map<String, Object?> map) {
    return AkunKas(
      id: map['id'] as String,
      akunId: map['akun_id'] as String,
      kode: map['kode'] as String,
      nama: map['nama'] as String,
      jenis: JenisAkunKas.fromDb(map['jenis'] as String),
      isDefault: (map['is_default'] as int? ?? 0) == 1,
      isAktif: (map['is_aktif'] as int? ?? 1) == 1,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      akunKode: map['akun_kode'] as String?,
      akunNama: map['akun_nama'] as String?,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'akun_id': akunId,
      'kode': kode,
      'nama': nama,
      'jenis': jenis.dbValue,
      'is_default': isDefault ? 1 : 0,
      'is_aktif': isAktif ? 1 : 0,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  AkunKas copyWith({
    String? kode,
    String? nama,
    JenisAkunKas? jenis,
    bool? isDefault,
    bool? isAktif,
    String? updatedAt,
  }) {
    return AkunKas(
      id: id,
      akunId: akunId,
      kode: kode ?? this.kode,
      nama: nama ?? this.nama,
      jenis: jenis ?? this.jenis,
      isDefault: isDefault ?? this.isDefault,
      isAktif: isAktif ?? this.isAktif,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      akunKode: akunKode,
      akunNama: akunNama,
    );
  }
}
