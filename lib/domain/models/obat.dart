import '../enums/farmasi_enums.dart';

const Object _unsetObatField = Object();

class Obat {
  const Obat({
    required this.id,
    required this.kodeSku,
    required this.namaObat,
    this.zatAktif,
    this.bentukSediaan,
    this.kekuatan,
    required this.golonganObat,
    required this.jenisSp,
    required this.wajibResep,
    this.isOwa = false,
    this.batasMaksOwa,
    this.isLasa = false,
    required this.lemariKhususNpp,
    this.kondisiSuhu = KondisiSuhu.suhuRuang,
    required this.satuanDasar,
    this.hargaJualDasar = 0,
    this.hargaBeliReferensi = 0,
    this.stokMinimal = 0,
    this.statusReturPbf = StatusReturPbf.bebas,
    this.batasReturEdHari,
    this.lokasiRak,
    this.rakId,
    this.leadTimeHari,
    this.safetyStock,
    this.kategoriTerapi,
    this.nieBpom,
    this.pabrikPrinsipal,
    this.indikasi,
    this.catatan,
    this.statusDijual = true,
    this.isAktif = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String kodeSku;
  final String namaObat;
  final String? zatAktif;
  final String? bentukSediaan;
  final String? kekuatan;
  final GolonganObat golonganObat;
  final JenisSp jenisSp;
  final bool wajibResep;
  final bool isOwa;
  final int? batasMaksOwa;
  final bool isLasa;
  final bool lemariKhususNpp;
  final KondisiSuhu kondisiSuhu;
  final String satuanDasar;
  final int hargaJualDasar;
  final int hargaBeliReferensi;
  final int stokMinimal;
  final StatusReturPbf statusReturPbf;
  final int? batasReturEdHari;
  final String? lokasiRak;
  /// FK ke master `rak` (v11). `lokasiRak` tetap menyimpan teks untuk
  /// kompatibilitas filter opname lama.
  final String? rakId;

  /// Lead time pengadaan (hari). Null berarti pakai default apotek.
  final int? leadTimeHari;

  /// Safety stock dalam satuan dasar. Null berarti pakai default apotek.
  final int? safetyStock;
  final String? kategoriTerapi;
  final String? nieBpom;
  final String? pabrikPrinsipal;
  final String? indikasi;
  final String? catatan;
  final bool statusDijual;
  final bool isAktif;
  final String createdAt;
  final String updatedAt;

  Obat copyWith({
    String? id,
    String? kodeSku,
    String? namaObat,
    Object? zatAktif = _unsetObatField,
    Object? bentukSediaan = _unsetObatField,
    Object? kekuatan = _unsetObatField,
    GolonganObat? golonganObat,
    JenisSp? jenisSp,
    bool? wajibResep,
    bool? isOwa,
    Object? batasMaksOwa = _unsetObatField,
    bool clearBatasMaksOwa = false,
    bool? isLasa,
    bool? lemariKhususNpp,
    KondisiSuhu? kondisiSuhu,
    String? satuanDasar,
    int? hargaJualDasar,
    int? hargaBeliReferensi,
    int? stokMinimal,
    StatusReturPbf? statusReturPbf,
    Object? batasReturEdHari = _unsetObatField,
    bool clearBatasReturEdHari = false,
    Object? lokasiRak = _unsetObatField,
    Object? rakId = _unsetObatField,
    Object? leadTimeHari = _unsetObatField,
    Object? safetyStock = _unsetObatField,
    Object? kategoriTerapi = _unsetObatField,
    Object? nieBpom = _unsetObatField,
    Object? pabrikPrinsipal = _unsetObatField,
    Object? indikasi = _unsetObatField,
    Object? catatan = _unsetObatField,
    bool? statusDijual,
    bool? isAktif,
    String? createdAt,
    String? updatedAt,
  }) {
    return Obat(
      id: id ?? this.id,
      kodeSku: kodeSku ?? this.kodeSku,
      namaObat: namaObat ?? this.namaObat,
      zatAktif: identical(zatAktif, _unsetObatField)
          ? this.zatAktif
          : zatAktif as String?,
      bentukSediaan: identical(bentukSediaan, _unsetObatField)
          ? this.bentukSediaan
          : bentukSediaan as String?,
      kekuatan: identical(kekuatan, _unsetObatField)
          ? this.kekuatan
          : kekuatan as String?,
      golonganObat: golonganObat ?? this.golonganObat,
      jenisSp: jenisSp ?? this.jenisSp,
      wajibResep: wajibResep ?? this.wajibResep,
      isOwa: isOwa ?? this.isOwa,
      batasMaksOwa: clearBatasMaksOwa
          ? null
          : (identical(batasMaksOwa, _unsetObatField)
              ? this.batasMaksOwa
              : batasMaksOwa as int?),
      isLasa: isLasa ?? this.isLasa,
      lemariKhususNpp: lemariKhususNpp ?? this.lemariKhususNpp,
      kondisiSuhu: kondisiSuhu ?? this.kondisiSuhu,
      satuanDasar: satuanDasar ?? this.satuanDasar,
      hargaJualDasar: hargaJualDasar ?? this.hargaJualDasar,
      hargaBeliReferensi: hargaBeliReferensi ?? this.hargaBeliReferensi,
      stokMinimal: stokMinimal ?? this.stokMinimal,
      statusReturPbf: statusReturPbf ?? this.statusReturPbf,
      batasReturEdHari: clearBatasReturEdHari
          ? null
          : (identical(batasReturEdHari, _unsetObatField)
              ? this.batasReturEdHari
              : batasReturEdHari as int?),
      lokasiRak: identical(lokasiRak, _unsetObatField)
          ? this.lokasiRak
          : lokasiRak as String?,
      rakId: identical(rakId, _unsetObatField)
          ? this.rakId
          : rakId as String?,
      leadTimeHari: identical(leadTimeHari, _unsetObatField)
          ? this.leadTimeHari
          : leadTimeHari as int?,
      safetyStock: identical(safetyStock, _unsetObatField)
          ? this.safetyStock
          : safetyStock as int?,
      kategoriTerapi: identical(kategoriTerapi, _unsetObatField)
          ? this.kategoriTerapi
          : kategoriTerapi as String?,
      nieBpom: identical(nieBpom, _unsetObatField)
          ? this.nieBpom
          : nieBpom as String?,
      pabrikPrinsipal: identical(pabrikPrinsipal, _unsetObatField)
          ? this.pabrikPrinsipal
          : pabrikPrinsipal as String?,
      indikasi: identical(indikasi, _unsetObatField)
          ? this.indikasi
          : indikasi as String?,
      catatan: identical(catatan, _unsetObatField)
          ? this.catatan
          : catatan as String?,
      statusDijual: statusDijual ?? this.statusDijual,
      isAktif: isAktif ?? this.isAktif,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'kode_sku': kodeSku.trim(),
      'nama_obat': namaObat.trim(),
      'zat_aktif': _trimOrNull(zatAktif),
      'bentuk_sediaan': _trimOrNull(bentukSediaan),
      'kekuatan': _trimOrNull(kekuatan),
      'golongan_obat': golonganObat.dbValue,
      'jenis_sp': jenisSp.dbValue,
      'wajib_resep': wajibResep ? 1 : 0,
      'is_owa': isOwa ? 1 : 0,
      'batas_maks_owa': isOwa ? batasMaksOwa : null,
      'is_lasa': isLasa ? 1 : 0,
      'lemari_khusus_npp': lemariKhususNpp ? 1 : 0,
      'kondisi_suhu': kondisiSuhu.dbValue,
      'satuan_dasar': satuanDasar.trim(),
      'harga_jual_dasar': hargaJualDasar,
      'harga_beli_referensi': hargaBeliReferensi,
      'stok_minimal': stokMinimal,
      'status_retur_pbf': statusReturPbf.dbValue,
      'batas_retur_ed_hari':
          statusReturPbf == StatusReturPbf.batasHari ? batasReturEdHari : null,
      'lokasi_rak': _trimOrNull(lokasiRak),
      'rak_id': _trimOrNull(rakId),
      'lead_time_hari': leadTimeHari,
      'safety_stock': safetyStock,
      'kategori_terapi': _trimOrNull(kategoriTerapi),
      'nie_bpom': _trimOrNull(nieBpom),
      'pabrik_prinsipal': _trimOrNull(pabrikPrinsipal),
      'indikasi': _trimOrNull(indikasi),
      'catatan': _trimOrNull(catatan),
      'status_dijual': statusDijual ? 1 : 0,
      'is_aktif': isAktif ? 1 : 0,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory Obat.fromDbMap(Map<String, Object?> map) {
    return Obat(
      id: map['id'] as String,
      kodeSku: map['kode_sku'] as String,
      namaObat: map['nama_obat'] as String,
      zatAktif: map['zat_aktif'] as String?,
      bentukSediaan: map['bentuk_sediaan'] as String?,
      kekuatan: map['kekuatan'] as String?,
      golonganObat: GolonganObat.fromDb(map['golongan_obat'] as String),
      jenisSp: JenisSp.fromDb(map['jenis_sp'] as String),
      wajibResep: (map['wajib_resep'] as int) == 1,
      isOwa: (map['is_owa'] as int) == 1,
      batasMaksOwa: map['batas_maks_owa'] as int?,
      isLasa: (map['is_lasa'] as int) == 1,
      lemariKhususNpp: (map['lemari_khusus_npp'] as int) == 1,
      kondisiSuhu: KondisiSuhu.fromDb(map['kondisi_suhu'] as String),
      satuanDasar: map['satuan_dasar'] as String,
      hargaJualDasar: map['harga_jual_dasar'] as int,
      hargaBeliReferensi: map['harga_beli_referensi'] as int,
      stokMinimal: map['stok_minimal'] as int,
      statusReturPbf: StatusReturPbf.fromDb(map['status_retur_pbf'] as String),
      batasReturEdHari: map['batas_retur_ed_hari'] as int?,
      lokasiRak: map['lokasi_rak'] as String?,
      rakId: map['rak_id'] as String?,
      leadTimeHari: map['lead_time_hari'] as int?,
      safetyStock: map['safety_stock'] as int?,
      kategoriTerapi: map['kategori_terapi'] as String?,
      nieBpom: map['nie_bpom'] as String?,
      pabrikPrinsipal: map['pabrik_prinsipal'] as String?,
      indikasi: map['indikasi'] as String?,
      catatan: map['catatan'] as String?,
      statusDijual: (map['status_dijual'] as int) == 1,
      isAktif: (map['is_aktif'] as int) == 1,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
    );
  }
}

class SatuanObat {
  const SatuanObat({
    required this.id,
    required this.obatId,
    required this.namaSatuan,
    required this.faktorKeDasar,
    this.isSatuanDasar = false,
    this.hargaJual = 0,
    this.barcode,
    this.isSatuanJualDefault = false,
    this.isSatuanBeliDefault = false,
  });

  final String id;
  final String obatId;
  final String namaSatuan;
  final int faktorKeDasar;
  final bool isSatuanDasar;
  final int hargaJual;
  final String? barcode;
  final bool isSatuanJualDefault;
  final bool isSatuanBeliDefault;

  SatuanObat copyWith({
    String? id,
    String? obatId,
    String? namaSatuan,
    int? faktorKeDasar,
    bool? isSatuanDasar,
    int? hargaJual,
    String? barcode,
    bool clearBarcode = false,
    bool? isSatuanJualDefault,
    bool? isSatuanBeliDefault,
  }) {
    return SatuanObat(
      id: id ?? this.id,
      obatId: obatId ?? this.obatId,
      namaSatuan: namaSatuan ?? this.namaSatuan,
      faktorKeDasar: faktorKeDasar ?? this.faktorKeDasar,
      isSatuanDasar: isSatuanDasar ?? this.isSatuanDasar,
      hargaJual: hargaJual ?? this.hargaJual,
      barcode: clearBarcode ? null : (barcode ?? this.barcode),
      isSatuanJualDefault: isSatuanJualDefault ?? this.isSatuanJualDefault,
      isSatuanBeliDefault: isSatuanBeliDefault ?? this.isSatuanBeliDefault,
    );
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'obat_id': obatId,
      'nama_satuan': namaSatuan.trim(),
      'faktor_ke_dasar': faktorKeDasar,
      'is_satuan_dasar': isSatuanDasar ? 1 : 0,
      'harga_jual': hargaJual,
      'barcode': _trimOrNull(barcode),
      'is_satuan_jual_default': isSatuanJualDefault ? 1 : 0,
      'is_satuan_beli_default': isSatuanBeliDefault ? 1 : 0,
    };
  }

  factory SatuanObat.fromDbMap(Map<String, Object?> map) {
    return SatuanObat(
      id: map['id'] as String,
      obatId: map['obat_id'] as String,
      namaSatuan: map['nama_satuan'] as String,
      faktorKeDasar: map['faktor_ke_dasar'] as int,
      isSatuanDasar: (map['is_satuan_dasar'] as int) == 1,
      hargaJual: map['harga_jual'] as int,
      barcode: map['barcode'] as String?,
      isSatuanJualDefault: (map['is_satuan_jual_default'] as int) == 1,
      isSatuanBeliDefault: (map['is_satuan_beli_default'] as int) == 1,
    );
  }
}

class ObatWithSatuan {
  const ObatWithSatuan({
    required this.obat,
    required this.satuanList,
  });

  final Obat obat;
  final List<SatuanObat> satuanList;
}

class ObatSummary {
  const ObatSummary({
    required this.obat,
    required this.satuanList,
    required this.totalStokLayakJual,
    required this.totalStokEdAktif,
    required this.totalStokKarantina,
    required this.edTerdekatIso,
    required this.statusEdTerdekat,
    required this.hasEdKritisAtauLewat,
    required this.hasEdWaspada,
    required this.hasPraReturPbf,
    required this.isStokMenipis,
  });

  final Obat obat;
  final List<SatuanObat> satuanList;
  final int totalStokLayakJual;
  final int totalStokEdAktif;
  final int totalStokKarantina;
  final String? edTerdekatIso;
  final StatusEdBatch? statusEdTerdekat;
  final bool hasEdKritisAtauLewat;
  final bool hasEdWaspada;
  final bool hasPraReturPbf;
  final bool isStokMenipis;

  int get totalStokAktifSeluruhBatch => totalStokLayakJual + totalStokEdAktif;
}

class BerandaRingkasan {
  const BerandaRingkasan({
    required this.totalObatAktif,
    required this.jumlahStokMenipis,
    required this.jumlahEdKritisAtauLewat,
    required this.jumlahWaspadaEd,
    required this.jumlahPraReturPbf,
  });

  final int totalObatAktif;
  final int jumlahStokMenipis;
  final int jumlahEdKritisAtauLewat;
  final int jumlahWaspadaEd;
  final int jumlahPraReturPbf;
}

class BerandaLoadResult {
  const BerandaLoadResult({
    required this.ringkasan,
    required this.items,
  });

  final BerandaRingkasan ringkasan;
  final List<ObatSummary> items;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
