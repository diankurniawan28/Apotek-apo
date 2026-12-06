import '../../data/db/schema.dart';

class PengaturanApotek {
  const PengaturanApotek({
    this.id = 'default',
    required this.namaApotek,
    this.alamatApotek,
    this.teleponApotek,
    this.nomorSia,
    this.namaApoteker,
    this.nomorSipa,
    required this.footerStruk,
    this.lebarKertasMm = 58,
    this.tampilkanBatchEdStruk = false,
    this.namaKasirDefault = 'Owner',
    this.printerMacAddress,
    this.printerNama,
    this.modePkp = false,
    this.pembulatanTunaiKelipatan = 0,
    required this.updatedAt,
  });

  final String id;
  final String namaApotek;
  final String? alamatApotek;
  final String? teleponApotek;
  final String? nomorSia;
  final String? namaApoteker;
  final String? nomorSipa;
  final String footerStruk;
  final int lebarKertasMm;
  final bool tampilkanBatchEdStruk;
  final String namaKasirDefault;
  final String? printerMacAddress;
  final String? printerNama;
  final bool modePkp;
  final int pembulatanTunaiKelipatan;
  final String updatedAt;

  int get lebarKarakterStruk => lebarKertasMm == 80 ? 48 : 32;

  factory PengaturanApotek.defaultConfig({String? updatedAt}) {
    return PengaturanApotek(
      id: 'default',
      namaApotek: 'Apotek Pribadi',
      footerStruk: kDefaultFooterStruk,
      lebarKertasMm: 58,
      tampilkanBatchEdStruk: false,
      namaKasirDefault: 'Owner',
      modePkp: false,
      pembulatanTunaiKelipatan: 0,
      updatedAt: updatedAt ?? DateTime.now().toIso8601String(),
    );
  }

  PengaturanApotek copyWith({
    String? namaApotek,
    String? alamatApotek,
    bool clearAlamatApotek = false,
    String? teleponApotek,
    bool clearTeleponApotek = false,
    String? nomorSia,
    bool clearNomorSia = false,
    String? namaApoteker,
    bool clearNamaApoteker = false,
    String? nomorSipa,
    bool clearNomorSipa = false,
    String? footerStruk,
    int? lebarKertasMm,
    bool? tampilkanBatchEdStruk,
    String? namaKasirDefault,
    String? printerMacAddress,
    String? printerNama,
    bool clearPrinter = false,
    bool? modePkp,
    int? pembulatanTunaiKelipatan,
    String? updatedAt,
  }) {
    return PengaturanApotek(
      id: id,
      namaApotek: namaApotek ?? this.namaApotek,
      alamatApotek:
          clearAlamatApotek ? null : (alamatApotek ?? this.alamatApotek),
      teleponApotek:
          clearTeleponApotek ? null : (teleponApotek ?? this.teleponApotek),
      nomorSia: clearNomorSia ? null : (nomorSia ?? this.nomorSia),
      namaApoteker:
          clearNamaApoteker ? null : (namaApoteker ?? this.namaApoteker),
      nomorSipa: clearNomorSipa ? null : (nomorSipa ?? this.nomorSipa),
      footerStruk: footerStruk ?? this.footerStruk,
      lebarKertasMm: lebarKertasMm ?? this.lebarKertasMm,
      tampilkanBatchEdStruk:
          tampilkanBatchEdStruk ?? this.tampilkanBatchEdStruk,
      namaKasirDefault: namaKasirDefault ?? this.namaKasirDefault,
      printerMacAddress:
          clearPrinter ? null : (printerMacAddress ?? this.printerMacAddress),
      printerNama: clearPrinter ? null : (printerNama ?? this.printerNama),
      modePkp: modePkp ?? this.modePkp,
      pembulatanTunaiKelipatan:
          pembulatanTunaiKelipatan ?? this.pembulatanTunaiKelipatan,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nama_apotek':
          namaApotek.trim().isEmpty ? 'Apotek Pribadi' : namaApotek.trim(),
      'alamat_apotek': _trimOrNull(alamatApotek),
      'telepon_apotek': _trimOrNull(teleponApotek),
      'nomor_sia': _trimOrNull(nomorSia),
      'nama_apoteker': _trimOrNull(namaApoteker),
      'nomor_sipa': _trimOrNull(nomorSipa),
      'footer_struk':
          footerStruk.trim().isEmpty ? kDefaultFooterStruk : footerStruk.trim(),
      'lebar_kertas_mm': lebarKertasMm,
      'tampilkan_batch_ed_struk': tampilkanBatchEdStruk ? 1 : 0,
      'nama_kasir_default': namaKasirDefault.trim().isEmpty
          ? 'Owner'
          : namaKasirDefault.trim(),
      'printer_mac_address': _trimOrNull(printerMacAddress),
      'printer_nama': _trimOrNull(printerNama),
      'mode_pkp': modePkp ? 1 : 0,
      'pembulatan_tunai_kelipatan': pembulatanTunaiKelipatan,
      'updated_at': updatedAt,
    };
  }

  factory PengaturanApotek.fromDbMap(Map<String, Object?> map) {
    return PengaturanApotek(
      id: map['id'] as String,
      namaApotek: map['nama_apotek'] as String,
      alamatApotek: map['alamat_apotek'] as String?,
      teleponApotek: map['telepon_apotek'] as String?,
      nomorSia: map['nomor_sia'] as String?,
      namaApoteker: map['nama_apoteker'] as String?,
      nomorSipa: map['nomor_sipa'] as String?,
      footerStruk: map['footer_struk'] as String,
      lebarKertasMm: map['lebar_kertas_mm'] as int,
      tampilkanBatchEdStruk: (map['tampilkan_batch_ed_struk'] as int) == 1,
      namaKasirDefault: map['nama_kasir_default'] as String,
      printerMacAddress: map['printer_mac_address'] as String?,
      printerNama: map['printer_nama'] as String?,
      modePkp: (map['mode_pkp'] as int) == 1,
      pembulatanTunaiKelipatan: map['pembulatan_tunai_kelipatan'] as int,
      updatedAt: map['updated_at'] as String,
    );
  }
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
