import '../models/domain_exceptions.dart';

int konversiKeSatuanDasar({
  required int qtyInput,
  required int faktorKeDasar,
}) {
  if (qtyInput <= 0) {
    throw const DomainValidationException('Jumlah harus lebih dari 0.');
  }
  if (faktorKeDasar < 1) {
    throw const DomainValidationException(
      'Faktor konversi ke satuan dasar minimal 1.',
    );
  }
  return qtyInput * faktorKeDasar;
}
