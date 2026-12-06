import '../enums/pembelian_enums.dart';

const Object _unsetSupplierField = Object();

class Supplier {
  const Supplier({
    required this.id,
    required this.kodeSupplier,
    required this.namaSupplier,
    required this.jenisPemasok,
    this.noIzinPbf,
    this.noSertifikatCdob,
    this.tglBerlakuCdob,
    this.noIzinKhususNarkotika,
    this.alamat,
    this.telepon,
    this.namaSales,
    this.npwp,
    this.terminHariDefault = 0,
    this.catatan,
    this.isAktif = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String kodeSupplier;
  final String namaSupplier;
  final JenisPemasok jenisPemasok;
  final String? noIzinPbf;
  final String? noSertifikatCdob;
  final String? tglBerlakuCdob;
  final String? noIzinKhususNarkotika;
  final String? alamat;
  final String? telepon;
  final String? namaSales;
  final String? npwp;
  final int terminHariDefault;
  final String? catatan;
  final bool isAktif;
  final String createdAt;
  final String updatedAt;

  Supplier copyWith({
    String? id,
    String? kodeSupplier,
    String? namaSupplier,
    JenisPemasok? jenisPemasok,
    Object? noIzinPbf = _unsetSupplierField,
    Object? noSertifikatCdob = _unsetSupplierField,
    Object? tglBerlakuCdob = _unsetSupplierField,
    Object? noIzinKhususNarkotika = _unsetSupplierField,
    Object? alamat = _unsetSupplierField,
    Object? telepon = _unsetSupplierField,
    Object? namaSales = _unsetSupplierField,
    Object? npwp = _unsetSupplierField,
    int? terminHariDefault,
    Object? catatan = _unsetSupplierField,
    bool? isAktif,
    String? createdAt,
    String? updatedAt,
  }) {
    return Supplier(
      id: id ?? this.id,
      kodeSupplier: kodeSupplier ?? this.kodeSupplier,
      namaSupplier: namaSupplier ?? this.namaSupplier,
      jenisPemasok: jenisPemasok ?? this.jenisPemasok,
      noIzinPbf: identical(noIzinPbf, _unsetSupplierField)
          ? this.noIzinPbf
          : noIzinPbf as String?,
      noSertifikatCdob: identical(noSertifikatCdob, _unsetSupplierField)
          ? this.noSertifikatCdob
          : noSertifikatCdob as String?,
      tglBerlakuCdob: identical(tglBerlakuCdob, _unsetSupplierField)
          ? this.tglBerlakuCdob
          : tglBerlakuCdob as String?,
      noIzinKhususNarkotika: identical(
        noIzinKhususNarkotika,
        _unsetSupplierField,
      )
          ? this.noIzinKhususNarkotika
          : noIzinKhususNarkotika as String?,
      alamat: identical(alamat, _unsetSupplierField)
          ? this.alamat
          : alamat as String?,
      telepon: identical(telepon, _unsetSupplierField)
          ? this.telepon
          : telepon as String?,
      namaSales: identical(namaSales, _unsetSupplierField)
          ? this.namaSales
          : namaSales as String?,
      npwp: identical(npwp, _unsetSupplierField) ? this.npwp : npwp as String?,
      terminHariDefault: terminHariDefault ?? this.terminHariDefault,
      catatan: identical(catatan, _unsetSupplierField)
          ? this.catatan
          : catatan as String?,
      isAktif: isAktif ?? this.isAktif,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'kode_supplier': kodeSupplier.trim(),
      'nama_supplier': namaSupplier.trim(),
      'jenis_pemasok': jenisPemasok.dbValue,
      'no_izin_pbf': _trimOrNull(noIzinPbf),
      'no_sertifikat_cdob': _trimOrNull(noSertifikatCdob),
      'tgl_berlaku_cdob': _trimOrNull(tglBerlakuCdob),
      'no_izin_khusus_narkotika': _trimOrNull(noIzinKhususNarkotika),
      'alamat': _trimOrNull(alamat),
      'telepon': _trimOrNull(telepon),
      'nama_sales': _trimOrNull(namaSales),
      'npwp': _trimOrNull(npwp),
      'termin_hari_default': terminHariDefault,
      'catatan': _trimOrNull(catatan),
      'is_aktif': isAktif ? 1 : 0,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory Supplier.fromDbMap(Map<String, Object?> map) {
    return Supplier(
      id: map['id'] as String,
      kodeSupplier: map['kode_supplier'] as String,
      namaSupplier: map['nama_supplier'] as String,
      jenisPemasok: JenisPemasok.fromDb(map['jenis_pemasok'] as String),
      noIzinPbf: map['no_izin_pbf'] as String?,
      noSertifikatCdob: map['no_sertifikat_cdob'] as String?,
      tglBerlakuCdob: map['tgl_berlaku_cdob'] as String?,
      noIzinKhususNarkotika: map['no_izin_khusus_narkotika'] as String?,
      alamat: map['alamat'] as String?,
      telepon: map['telepon'] as String?,
      namaSales: map['nama_sales'] as String?,
      npwp: map['npwp'] as String?,
      terminHariDefault: map['termin_hari_default'] as int,
      catatan: map['catatan'] as String?,
      isAktif: (map['is_aktif'] as int) == 1,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
