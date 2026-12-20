import '../models/domain_exceptions.dart';
import '../models/obat.dart';
import '../enums/farmasi_enums.dart';

String normal(String? text) => (text ?? '').trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

String productKey(String? nie, String? strength, String? form, String? pack) {
  final parts = [nie, strength, form, pack].map(normal).toList();
  if (!RegExp(r'^[A-Z]{3}[0-9]{10}[A-Z][0-9]$').hasMatch(parts.first) ||
      parts.any((v) => v.isEmpty || v.contains('|'))) {
    throw const DomainValidationException('Perlu cek manual: NIE obat, kekuatan, bentuk dan kemasan harus lengkap. Untuk format lain gunakan input manual.');
  }
  return parts.join('|');
}

String masterKey(Obat o, SatuanObat s) => productKey(o.nieBpom, o.kekuatan, o.bentukSediaan, s.namaSatuan);

void regularOnly(Obat o) {
  if (o.golonganObat.isNpp || o.jenisSp != JenisSp.reguler || o.lemariKhususNpp) {
    throw const DomainValidationException('Obat terkendali: gunakan penerimaan manual dan Register NPP.');
  }
}

int angkaFoto(String? text) {
  if (text == null || !RegExp(r'^[0-9]{1,14}$').hasMatch(text)) {
    throw const DomainValidationException('Periksa angka pada faktur. Gunakan bilangan bulat tanpa pemisah.');
  }
  return int.parse(text);
}

void checkTotals(int rows, int total, int expectedRows, int expectedTotal) {
  if (rows < 1 || rows != expectedRows || total < 0 || total != expectedTotal) {
    throw const DomainValidationException('Jumlah baris atau total berbeda dari faktur. Stok belum berubah.');
  }
}
