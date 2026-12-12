import '../models/domain_exceptions.dart';

/// Zona suhu penyimpanan rak. Nilai boleh kosong (tidak ditentukan).
enum ZonaSuhuRak {
  suhuRuang('suhu_ruang', 'Suhu Ruang'),
  sejuk('sejuk', 'Sejuk (2-8 C)'),
  dingin('dingin', 'Dingin / Chiller'),
  beku('beku', 'Beku / Freezer');

  const ZonaSuhuRak(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static ZonaSuhuRak? fromDb(String? value) {
    if (value == null) return null;
    return values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () =>
          throw DomainValidationException('Zona suhu rak tidak dikenal: $value'),
    );
  }
}

/// Master rak penyimpanan terstruktur. Menggantikan teks bebas
/// `obat.lokasi_rak` (kolom lama tetap disimpan untuk kompatibilitas).
class Rak {
  const Rak({
    required this.id,
    required this.kode,
    required this.nama,
    required this.isAktif,
    required this.createdAt,
    required this.updatedAt,
    this.zonaSuhu,
  });

  final String id;
  final String kode;
  final String nama;
  final ZonaSuhuRak? zonaSuhu;
  final bool isAktif;
  final String createdAt;
  final String updatedAt;

  factory Rak.fromDbMap(Map<String, Object?> map) {
    return Rak(
      id: map['id'] as String,
      kode: map['kode'] as String,
      nama: map['nama'] as String,
      zonaSuhu: ZonaSuhuRak.fromDb(map['zona_suhu'] as String?),
      isAktif: (map['is_aktif'] as int? ?? 1) == 1,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'kode': kode,
      'nama': nama,
      'zona_suhu': zonaSuhu?.dbValue,
      'is_aktif': isAktif ? 1 : 0,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }
}
