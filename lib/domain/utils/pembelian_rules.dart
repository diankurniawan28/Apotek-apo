import '../enums/farmasi_enums.dart';
import '../enums/pembelian_enums.dart';
import '../models/domain_exceptions.dart';
import '../models/obat.dart';
import '../models/supplier.dart';

bool isObatWajibPbf(Obat obat) {
  return obat.golonganObat == GolonganObat.bebas ||
      obat.golonganObat == GolonganObat.bebasTerbatas ||
      obat.golonganObat == GolonganObat.keras ||
      obat.golonganObat == GolonganObat.psikotropika ||
      obat.golonganObat == GolonganObat.narkotika ||
      obat.jenisSp == JenisSp.prekursor ||
      obat.jenisSp == JenisSp.oot ||
      obat.jenisSp == JenisSp.psikotropika ||
      obat.jenisSp == JenisSp.narkotika;
}

bool isItemNarkotika(Obat obat) {
  return obat.golonganObat == GolonganObat.narkotika ||
      obat.jenisSp == JenisSp.narkotika;
}

bool isItemNpp(Obat obat) {
  return obat.golonganObat.isNpp ||
      obat.jenisSp == JenisSp.narkotika ||
      obat.jenisSp == JenisSp.psikotropika;
}

bool isItemCcp(Obat obat) {
  return obat.kondisiSuhu == KondisiSuhu.dinginKulkas ||
      obat.kondisiSuhu == KondisiSuhu.beku;
}

bool isObatTerkendaliOpname({
  required GolonganObat golongan,
  required JenisSp jenisSp,
}) {
  return golongan.isNpp ||
      jenisSp == JenisSp.narkotika ||
      jenisSp == JenisSp.psikotropika ||
      jenisSp == JenisSp.oot ||
      jenisSp == JenisSp.prekursor;
}

void validateSupplierUntukObat({
  required Supplier supplier,
  required Obat obat,
}) {
  if (!supplier.isAktif) {
    throw DomainValidationException(
      'Supplier "${supplier.namaSupplier}" sedang diarsipkan dan tidak dapat dipilih.',
    );
  }
  if (isObatWajibPbf(obat) && !supplier.jenisPemasok.isPbf) {
    throw DomainValidationException(
      'Pengadaan "${obat.namaObat}" (${obat.golonganObat.label} / SP ${obat.jenisSp.label}) wajib dari supplier berizin PBF Resmi atau PBF Narkotika.',
    );
  }
  if (isItemNarkotika(obat) &&
      supplier.jenisPemasok != JenisPemasok.pbfNarkotika) {
    throw DomainValidationException(
      'Pengadaan item Narkotika "${obat.namaObat}" wajib melalui PBF Izin Khusus Narkotika.',
    );
  }
}

List<String> cekPeringatanSupplierPbf({
  required Supplier supplier,
  required List<Obat> obatList,
}) {
  final warnings = <String>[];
  final hasObat = obatList.any(isObatWajibPbf);
  final hasNarkotika = obatList.any(isItemNarkotika);
  if (hasObat &&
      supplier.jenisPemasok.isPbf &&
      (supplier.noIzinPbf ?? '').trim().isEmpty) {
    warnings.add(
      'Nomor izin PBF untuk "${supplier.namaSupplier}" masih kosong. Lengkapi di Master Supplier sebelum verifikasi audit CDOB.',
    );
  }
  if (hasNarkotika &&
      supplier.jenisPemasok == JenisPemasok.pbfNarkotika &&
      (supplier.noIzinKhususNarkotika ?? '').trim().isEmpty) {
    warnings.add(
      'Nomor izin khusus penyaluran Narkotika pada "${supplier.namaSupplier}" masih kosong.',
    );
  }
  return warnings;
}

/// Mengurai string suhu (°C) menjadi integer persepuluh °C tanpa float (mis. "4,5" -> 45, "-18" -> -180).
int parseSuhuPersepuluh(String raw) {
  final cleaned = raw.trim().replaceAll(',', '.');
  if (cleaned.isEmpty) {
    throw const DomainValidationException('Suhu terima Cold Chain wajib diisi.');
  }
  final match = RegExp(r'^([+-]?)(\d{1,3})(?:\.(\d))?$').firstMatch(cleaned);
  if (match == null) {
    throw const DomainValidationException(
      'Format suhu tidak valid. Masukkan angka wajar dengan maksimal 1 angka desimal (contoh: 4,5 atau -18,0).',
    );
  }
  final sign = match.group(1) == '-' ? -1 : 1;
  final whole = int.tryParse(match.group(2)!);
  final tenth = match.group(3) != null ? int.tryParse(match.group(3)!) : 0;
  if (whole == null || tenth == null) {
    throw const DomainValidationException('Format suhu tidak valid.');
  }
  final value = sign * (whole * 10 + tenth);
  if (value < -1000 || value > 1000) {
    throw const DomainValidationException(
      'Suhu terima di luar batas wajar (-100,0 °C s.d. 100,0 °C).',
    );
  }
  return value;
}

String formatSuhuPersepuluh(int? suhuSepuluh) {
  if (suhuSepuluh == null) return '-';
  final sign = suhuSepuluh < 0 ? '-' : '';
  final abs = suhuSepuluh.abs();
  final whole = abs ~/ 10;
  final tenth = abs % 10;
  return '$sign$whole,$tenth °C';
}

bool isSuhuKulkasDiLuarRentang(int suhuSepuluh) {
  return suhuSepuluh < 20 || suhuSepuluh > 80;
}

bool isSuhuBekuDiLuarRentang(int suhuSepuluh) {
  return suhuSepuluh < -250 || suhuSepuluh > -150;
}

bool isSuhuCcpDiLuarRentang({
  required int suhuSepuluh,
  required bool hasDinginKulkas,
  required bool hasBeku,
}) {
  if (hasDinginKulkas && isSuhuKulkasDiLuarRentang(suhuSepuluh)) {
    return true;
  }
  if (hasBeku && isSuhuBekuDiLuarRentang(suhuSepuluh)) {
    return true;
  }
  return false;
}

bool isSuhuCcpZonaDiLuarRentang({
  int? suhuKulkasSepuluh,
  int? suhuBekuSepuluh,
  required bool hasDinginKulkas,
  required bool hasBeku,
}) {
  if (hasDinginKulkas) {
    if (suhuKulkasSepuluh == null ||
        isSuhuKulkasDiLuarRentang(suhuKulkasSepuluh)) {
      return true;
    }
  }
  if (hasBeku) {
    if (suhuBekuSepuluh == null || isSuhuBekuDiLuarRentang(suhuBekuSepuluh)) {
      return true;
    }
  }
  return false;
}
