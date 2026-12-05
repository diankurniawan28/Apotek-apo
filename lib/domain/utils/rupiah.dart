import '../models/domain_exceptions.dart';

int validateRupiah(int amount, {String fieldName = 'Nominal Rupiah'}) {
  if (amount < 0) {
    throw DomainValidationException('$fieldName tidak boleh bernilai negatif.');
  }
  return amount;
}

int parseRupiahInput(
  String raw, {
  String fieldName = 'Nominal Rupiah',
  bool allowEmptyAsZero = true,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    if (allowEmptyAsZero) return 0;
    throw DomainValidationException('$fieldName wajib diisi.');
  }
  if (trimmed.startsWith('-')) {
    throw DomainValidationException('$fieldName tidak boleh bernilai negatif.');
  }

  var cleaned = trimmed.replaceAll(RegExp(r'^rp\.?\s*', caseSensitive: false), '');
  cleaned = cleaned.replaceAll(' ', '');

  if (cleaned.contains(',')) {
    throw DomainValidationException(
      '$fieldName wajib bilangan bulat Rupiah tanpa desimal.',
    );
  }
  if (RegExp(r'^\d+\.\d{1,2}$').hasMatch(cleaned)) {
    throw DomainValidationException(
      '$fieldName wajib bilangan bulat Rupiah tanpa desimal.',
    );
  }

  final normalizedDigits = cleaned.replaceAll('.', '');
  if (!RegExp(r'^\d+$').hasMatch(normalizedDigits)) {
    throw DomainValidationException(
      '$fieldName hanya boleh berisi angka Rupiah bulat.',
    );
  }

  final parsed = int.tryParse(normalizedDigits);
  if (parsed == null || parsed < 0) {
    throw DomainValidationException('$fieldName di luar batas bilangan bulat.');
  }
  return parsed;
}

String formatRupiah(int amount, {bool withPrefix = true}) {
  final isNegative = amount < 0;
  final digits = amount.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final posFromRight = digits.length - i;
    if (i > 0 && posFromRight % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }
  final formatted = buffer.toString();
  final sign = isNegative ? '-' : '';
  return withPrefix ? '${sign}Rp $formatted' : '$sign$formatted';
}
