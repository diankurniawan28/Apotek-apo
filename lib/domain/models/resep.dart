import '../enums/fase4_enums.dart';

class Resep {
  const Resep({
    required this.id,
    required this.nomorResep,
    this.nomorUrutGolongan = 1,
    this.golonganArsip = GolonganArsipResep.reguler,
    required this.tanggalResep,
    required this.waktuTerima,
    required this.jenisResep,
    this.status = StatusResep.draft,
    required this.namaPasien,
    this.usiaTahun,
    this.jenisKelamin,
    this.beratBadanGram,
    this.alamatPasien,
    this.noHpPasien,
    required this.namaDokter,
    this.sipDokter,
    this.alamatDokter,
    this.telpDokter,
    this.parafDokterAda = false,
    this.jumlahIterDokter = 0,
    this.resepAsliTersimpan = true,
    this.skriningAdministratif = StatusSkrining.belum,
    this.skriningFarmasetik = StatusSkrining.belum,
    this.skriningKlinis = StatusSkrining.belum,
    this.catatanAdministratif,
    this.catatanFarmasetik,
    this.catatanKlinis,
    this.apotekerSkriningId,
    this.waktuSkrining,
    this.tuslahEmbalase = 0,
    this.catatan,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String nomorResep;
  final int nomorUrutGolongan;
  final GolonganArsipResep golonganArsip;
  final String tanggalResep;
  final String waktuTerima;
  final JenisResep jenisResep;
  final StatusResep status;
  final String namaPasien;
  final int? usiaTahun;
  final String? jenisKelamin;
  final int? beratBadanGram;
  final String? alamatPasien;
  final String? noHpPasien;
  final String namaDokter;
  final String? sipDokter;
  final String? alamatDokter;
  final String? telpDokter;
  final bool parafDokterAda;
  final int jumlahIterDokter;
  final bool resepAsliTersimpan;
  final StatusSkrining skriningAdministratif;
  final StatusSkrining skriningFarmasetik;
  final StatusSkrining skriningKlinis;
  final String? catatanAdministratif;
  final String? catatanFarmasetik;
  final String? catatanKlinis;
  final String? apotekerSkriningId;
  final String? waktuSkrining;
  final int tuslahEmbalase;
  final String? catatan;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  bool get adaKetidaksesuaian =>
      skriningAdministratif == StatusSkrining.tidakSesuai ||
      skriningFarmasetik == StatusSkrining.tidakSesuai ||
      skriningKlinis == StatusSkrining.tidakSesuai;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nomor_resep': nomorResep,
      'nomor_urut_golongan': nomorUrutGolongan,
      'golongan_arsip': golonganArsip.dbValue,
      'tanggal_resep': tanggalResep,
      'waktu_terima': waktuTerima,
      'jenis_resep': jenisResep.dbValue,
      'status': status.dbValue,
      'nama_pasien': namaPasien.trim(),
      'usia_tahun': usiaTahun,
      'jenis_kelamin': _trimOrNull(jenisKelamin),
      'berat_badan_gram': beratBadanGram,
      'alamat_pasien': _trimOrNull(alamatPasien),
      'no_hp_pasien': _trimOrNull(noHpPasien),
      'nama_dokter': namaDokter.trim(),
      'sip_dokter': _trimOrNull(sipDokter),
      'alamat_dokter': _trimOrNull(alamatDokter),
      'telp_dokter': _trimOrNull(telpDokter),
      'paraf_dokter_ada': parafDokterAda ? 1 : 0,
      'jumlah_iter_dokter': jumlahIterDokter,
      'resep_asli_tersimpan': resepAsliTersimpan ? 1 : 0,
      'skrining_administratif': skriningAdministratif.dbValue,
      'skrining_farmasetik': skriningFarmasetik.dbValue,
      'skrining_klinis': skriningKlinis.dbValue,
      'catatan_administratif': _trimOrNull(catatanAdministratif),
      'catatan_farmasetik': _trimOrNull(catatanFarmasetik),
      'catatan_klinis': _trimOrNull(catatanKlinis),
      'apoteker_skrining_id': _trimOrNull(apotekerSkriningId),
      'waktu_skrining': _trimOrNull(waktuSkrining),
      'tuslah_embalase': tuslahEmbalase,
      'catatan': _trimOrNull(catatan),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory Resep.fromDbMap(Map<String, Object?> map) {
    return Resep(
      id: map['id'] as String,
      nomorResep: map['nomor_resep'] as String,
      nomorUrutGolongan: (map['nomor_urut_golongan'] as int?) ?? 1,
      golonganArsip: GolonganArsipResep.fromDb(
        (map['golongan_arsip'] as String?) ?? 'reguler',
      ),
      tanggalResep: map['tanggal_resep'] as String,
      waktuTerima: map['waktu_terima'] as String,
      jenisResep: JenisResep.fromDb(map['jenis_resep'] as String),
      status: StatusResep.fromDb(map['status'] as String),
      namaPasien: map['nama_pasien'] as String,
      usiaTahun: map['usia_tahun'] as int?,
      jenisKelamin: map['jenis_kelamin'] as String?,
      beratBadanGram: map['berat_badan_gram'] as int?,
      alamatPasien: map['alamat_pasien'] as String?,
      noHpPasien: map['no_hp_pasien'] as String?,
      namaDokter: map['nama_dokter'] as String,
      sipDokter: map['sip_dokter'] as String?,
      alamatDokter: map['alamat_dokter'] as String?,
      telpDokter: map['telp_dokter'] as String?,
      parafDokterAda: ((map['paraf_dokter_ada'] as int?) ?? 0) == 1,
      jumlahIterDokter: (map['jumlah_iter_dokter'] as int?) ?? 0,
      resepAsliTersimpan: ((map['resep_asli_tersimpan'] as int?) ?? 1) == 1,
      skriningAdministratif:
          StatusSkrining.fromDb(map['skrining_administratif'] as String),
      skriningFarmasetik:
          StatusSkrining.fromDb(map['skrining_farmasetik'] as String),
      skriningKlinis: StatusSkrining.fromDb(map['skrining_klinis'] as String),
      catatanAdministratif: map['catatan_administratif'] as String?,
      catatanFarmasetik: map['catatan_farmasetik'] as String?,
      catatanKlinis: map['catatan_klinis'] as String?,
      apotekerSkriningId: map['apoteker_skrining_id'] as String?,
      waktuSkrining: map['waktu_skrining'] as String?,
      tuslahEmbalase: (map['tuslah_embalase'] as int?) ?? 0,
      catatan: map['catatan'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class ResepItem {
  const ResepItem({
    required this.id,
    required this.resepId,
    required this.obatId,
    required this.satuanId,
    required this.qtyInput,
    required this.qtyDasar,
    this.aturanPakai,
    this.signa,
    this.isRacikan = false,
    this.qtyDisiapkanDasar = 0,
    this.qtyDiserahkanDasar = 0,
    this.urutanBaris = 0,
    required this.createdAt,
    this.sourceDeviceId,
  });

  final String id;
  final String resepId;
  final String obatId;
  final String satuanId;
  final int qtyInput;
  final int qtyDasar;
  final String? aturanPakai;
  final String? signa;
  final bool isRacikan;
  final int qtyDisiapkanDasar;
  final int qtyDiserahkanDasar;
  final int urutanBaris;
  final String createdAt;
  final String? sourceDeviceId;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'resep_id': resepId,
      'obat_id': obatId,
      'satuan_id': satuanId,
      'qty_input': qtyInput,
      'qty_dasar': qtyDasar,
      'aturan_pakai': _trimOrNull(aturanPakai),
      'signa': _trimOrNull(signa),
      'is_racikan': isRacikan ? 1 : 0,
      'qty_disiapkan_dasar': qtyDisiapkanDasar,
      'qty_diserahkan_dasar': qtyDiserahkanDasar,
      'urutan_baris': urutanBaris,
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
    };
  }

  factory ResepItem.fromDbMap(Map<String, Object?> map) {
    return ResepItem(
      id: map['id'] as String,
      resepId: map['resep_id'] as String,
      obatId: map['obat_id'] as String,
      satuanId: map['satuan_id'] as String,
      qtyInput: map['qty_input'] as int,
      qtyDasar: map['qty_dasar'] as int,
      aturanPakai: map['aturan_pakai'] as String?,
      signa: map['signa'] as String?,
      isRacikan: ((map['is_racikan'] as int?) ?? 0) == 1,
      qtyDisiapkanDasar: (map['qty_disiapkan_dasar'] as int?) ?? 0,
      qtyDiserahkanDasar: (map['qty_diserahkan_dasar'] as int?) ?? 0,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
    );
  }
}

class Racikan {
  const Racikan({
    required this.id,
    required this.resepItemId,
    required this.bentuk,
    this.subtipeCairan,
    this.isTopikal = false,
    this.isObatLuarAtauSuntik = false,
    required this.jumlahSediaan,
    required this.satuanSediaan,
    this.bobotPerSediaanMg,
    required this.aturanPakai,
    required this.budHari,
    required this.budTanggal,
    required this.dasarBud,
    required this.caraSimpan,
    required this.warnaEtiket,
    this.kocokDahulu = false,
    this.edukasiHabiskan = false,
    this.statusRacikan = 'selesai',
    required this.apotekerPeracikId,
    required this.waktuPeracik,
    required this.createdAt,
    required this.updatedAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String resepItemId;
  final BentukRacikan bentuk;
  final SubtipeCairanRacikan? subtipeCairan;
  final bool isTopikal;
  final bool isObatLuarAtauSuntik;
  final int jumlahSediaan;
  final String satuanSediaan;
  final int? bobotPerSediaanMg;
  final String aturanPakai;
  final int budHari;
  final String budTanggal;
  final String dasarBud;
  final String caraSimpan;
  final WarnaEtiket warnaEtiket;
  final bool kocokDahulu;
  final bool edukasiHabiskan;
  final String statusRacikan;
  final String apotekerPeracikId;
  final String waktuPeracik;
  final String createdAt;
  final String updatedAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  bool get isAktif => statusRacikan == 'selesai';

  bool isBudExpiredOn(DateTime today) {
    final parsed = DateTime.tryParse(budTanggal);
    if (parsed == null) return true;
    final todayDate = DateTime(today.year, today.month, today.day);
    final budDate = DateTime(parsed.year, parsed.month, parsed.day);
    return budDate.isBefore(todayDate);
  }

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'resep_item_id': resepItemId,
      'bentuk': bentuk.dbValue,
      'subtipe_cairan': subtipeCairan?.dbValue,
      'is_topikal': isTopikal ? 1 : 0,
      'is_obat_luar_atau_suntik': isObatLuarAtauSuntik ? 1 : 0,
      'jumlah_sediaan': jumlahSediaan,
      'satuan_sediaan': satuanSediaan.trim(),
      'bobot_per_sediaan_mg': bobotPerSediaanMg,
      'aturan_pakai': aturanPakai.trim(),
      'bud_hari': budHari,
      'bud_tanggal': budTanggal,
      'dasar_bud': dasarBud,
      'cara_simpan': caraSimpan.trim(),
      'warna_etiket': warnaEtiket.dbValue,
      'kocok_dahulu': kocokDahulu ? 1 : 0,
      'edukasi_habiskan': edukasiHabiskan ? 1 : 0,
      'status_racikan': statusRacikan,
      'apoteker_peracik_id': apotekerPeracikId,
      'waktu_peracik': waktuPeracik,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory Racikan.fromDbMap(Map<String, Object?> map) {
    final subRaw = map['subtipe_cairan'] as String?;
    return Racikan(
      id: map['id'] as String,
      resepItemId: map['resep_item_id'] as String,
      bentuk: BentukRacikan.fromDb(map['bentuk'] as String),
      subtipeCairan:
          subRaw == null ? null : SubtipeCairanRacikan.fromDb(subRaw),
      isTopikal: ((map['is_topikal'] as int?) ?? 0) == 1,
      isObatLuarAtauSuntik:
          ((map['is_obat_luar_atau_suntik'] as int?) ?? 0) == 1,
      jumlahSediaan: map['jumlah_sediaan'] as int,
      satuanSediaan: map['satuan_sediaan'] as String,
      bobotPerSediaanMg: map['bobot_per_sediaan_mg'] as int?,
      aturanPakai: map['aturan_pakai'] as String,
      budHari: map['bud_hari'] as int,
      budTanggal: map['bud_tanggal'] as String,
      dasarBud: map['dasar_bud'] as String,
      caraSimpan: map['cara_simpan'] as String,
      warnaEtiket: WarnaEtiket.fromDb(map['warna_etiket'] as String),
      kocokDahulu: ((map['kocok_dahulu'] as int?) ?? 0) == 1,
      edukasiHabiskan: ((map['edukasi_habiskan'] as int?) ?? 0) == 1,
      statusRacikan: (map['status_racikan'] as String?) ?? 'selesai',
      apotekerPeracikId: map['apoteker_peracik_id'] as String,
      waktuPeracik: map['waktu_peracik'] as String,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class RacikanBahan {
  const RacikanBahan({
    required this.id,
    required this.racikanId,
    required this.obatId,
    required this.batchId,
    required this.qtyDasar,
    required this.mutasiId,
    this.urutanBaris = 0,
    required this.createdAt,
    this.sourceDeviceId,
  });

  final String id;
  final String racikanId;
  final String obatId;
  final String batchId;
  final int qtyDasar;
  final String mutasiId;
  final int urutanBaris;
  final String createdAt;
  final String? sourceDeviceId;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'racikan_id': racikanId,
      'obat_id': obatId,
      'batch_id': batchId,
      'qty_dasar': qtyDasar,
      'mutasi_id': mutasiId,
      'urutan_baris': urutanBaris,
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
    };
  }

  factory RacikanBahan.fromDbMap(Map<String, Object?> map) {
    return RacikanBahan(
      id: map['id'] as String,
      racikanId: map['racikan_id'] as String,
      obatId: map['obat_id'] as String,
      batchId: map['batch_id'] as String,
      qtyDasar: map['qty_dasar'] as int,
      mutasiId: map['mutasi_id'] as String,
      urutanBaris: (map['urutan_baris'] as int?) ?? 0,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
    );
  }
}

class ResepKomunikasi {
  const ResepKomunikasi({
    required this.id,
    required this.resepId,
    required this.waktu,
    required this.kanal,
    required this.lawanBicara,
    required this.hasil,
    required this.apotekerId,
    required this.createdAt,
    this.sourceDeviceId,
  });

  final String id;
  final String resepId;
  final String waktu;
  final KanalKomunikasiDokter kanal;
  final String lawanBicara;
  final String hasil;
  final String apotekerId;
  final String createdAt;
  final String? sourceDeviceId;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'resep_id': resepId,
      'waktu': waktu,
      'kanal': kanal.dbValue,
      'lawan_bicara': lawanBicara.trim(),
      'hasil': hasil.trim(),
      'apoteker_id': apotekerId,
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
    };
  }

  factory ResepKomunikasi.fromDbMap(Map<String, Object?> map) {
    return ResepKomunikasi(
      id: map['id'] as String,
      resepId: map['resep_id'] as String,
      waktu: map['waktu'] as String,
      kanal: KanalKomunikasiDokter.fromDb(map['kanal'] as String),
      lawanBicara: map['lawan_bicara'] as String,
      hasil: map['hasil'] as String,
      apotekerId: map['apoteker_id'] as String,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
    );
  }
}

class SalinanResep {
  const SalinanResep({
    required this.id,
    required this.nomorSalinan,
    required this.resepId,
    required this.jenis,
    this.iterKe = 0,
    required this.statusPenyerahan,
    required this.apotekerId,
    required this.waktuDibuat,
    this.catatan,
    required this.createdAt,
    this.sourceDeviceId,
    this.syncedAt,
  });

  final String id;
  final String nomorSalinan;
  final String resepId;
  final JenisSalinanResep jenis;
  final int iterKe;
  final StatusPenyerahanSalinan statusPenyerahan;
  final String apotekerId;
  final String waktuDibuat;
  final String? catatan;
  final String createdAt;
  final String? sourceDeviceId;
  final String? syncedAt;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nomor_salinan': nomorSalinan,
      'resep_id': resepId,
      'jenis': jenis.dbValue,
      'iter_ke': iterKe,
      'status_penyerahan': statusPenyerahan.dbValue,
      'apoteker_id': apotekerId,
      'waktu_dibuat': waktuDibuat,
      'catatan': _trimOrNull(catatan),
      'created_at': createdAt,
      'source_device_id': _trimOrNull(sourceDeviceId),
      'synced_at': _trimOrNull(syncedAt),
    };
  }

  factory SalinanResep.fromDbMap(Map<String, Object?> map) {
    return SalinanResep(
      id: map['id'] as String,
      nomorSalinan: map['nomor_salinan'] as String,
      resepId: map['resep_id'] as String,
      jenis: JenisSalinanResep.fromDb(map['jenis'] as String),
      iterKe: (map['iter_ke'] as int?) ?? 0,
      statusPenyerahan:
          StatusPenyerahanSalinan.fromDb(map['status_penyerahan'] as String),
      apotekerId: map['apoteker_id'] as String,
      waktuDibuat: map['waktu_dibuat'] as String,
      catatan: map['catatan'] as String?,
      createdAt: map['created_at'] as String,
      sourceDeviceId: map['source_device_id'] as String?,
      syncedAt: map['synced_at'] as String?,
    );
  }
}

class ResepItemDetail {
  const ResepItemDetail({
    required this.item,
    required this.namaObat,
    required this.namaSatuan,
    this.racikan,
    this.bahanList = const <RacikanBahan>[],
  });

  final ResepItem item;
  final String namaObat;
  final String namaSatuan;
  final Racikan? racikan;
  final List<RacikanBahan> bahanList;
}

class ResepDetail {
  const ResepDetail({
    required this.versiDiperiksa,
    required this.resep,
    required this.items,
    this.komunikasiList = const <ResepKomunikasi>[],
    this.salinanList = const <SalinanResep>[],
    this.namaApotekerSkrining,
    this.sipaApotekerSkrining,
  });

  final String versiDiperiksa;
  final Resep resep;
  final List<ResepItemDetail> items;
  final List<ResepKomunikasi> komunikasiList;
  final List<SalinanResep> salinanList;
  final String? namaApotekerSkrining;
  final String? sipaApotekerSkrining;
}

class ResepItemInput {
  const ResepItemInput({
    required this.obatId,
    required this.satuanId,
    required this.qtyInput,
    this.aturanPakai,
    this.signa,
    this.isRacikan = false,
  });

  final String obatId;
  final String satuanId;
  final int qtyInput;
  final String? aturanPakai;
  final String? signa;
  final bool isRacikan;
}

class RacikanBahanInput {
  const RacikanBahanInput({
    required this.obatId,
    required this.qtyDasar,
  });

  final String obatId;
  final int qtyDasar;
}

class EtiketData {
  const EtiketData({
    required this.namaPasien,
    required this.nomorResep,
    required this.tanggalRacik,
    required this.namaSediaan,
    required this.aturanPakai,
    required this.budTanggal,
    required this.budHari,
    required this.caraSimpan,
    required this.warnaEtiket,
    this.kocokDahulu = false,
    this.edukasiHabiskan = false,
    this.jumlahLabel,
  });

  final String namaPasien;
  final String nomorResep;
  final String tanggalRacik;
  final String namaSediaan;
  final String aturanPakai;
  final String budTanggal;
  final int budHari;
  final String caraSimpan;
  final WarnaEtiket warnaEtiket;
  final bool kocokDahulu;
  final bool edukasiHabiskan;
  final String? jumlahLabel;
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
