import '../models/domain_exceptions.dart';

const List<String> _namaBulanId = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'Mei',
  'Jun',
  'Jul',
  'Agu',
  'Sep',
  'Okt',
  'Nov',
  'Des',
];

String parseTanggalEd(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    throw const DomainValidationException('Tanggal kedaluwarsa (ED) wajib diisi.');
  }

  final mmYyyyMatch = RegExp(r'^(\d{1,2})[/-](\d{4})$').firstMatch(trimmed);
  if (mmYyyyMatch != null) {
    final month = int.parse(mmYyyyMatch.group(1)!);
    final year = int.parse(mmYyyyMatch.group(2)!);
    _validateYearMonth(year, month);
    // DateTime.utc(year, month + 1, 0) otomatis memberi hari terakhir bulan tersebut, termasuk tahun kabisat.
    final lastDay = DateTime.utc(year, month + 1, 0);
    return formatIsoDate(lastDay);
  }

  final isoMatch = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(trimmed);
  if (isoMatch != null) {
    final year = int.parse(isoMatch.group(1)!);
    final month = int.parse(isoMatch.group(2)!);
    final day = int.parse(isoMatch.group(3)!);
    return _validateAndFormatDate(year, month, day);
  }

  final ddMmYyyyMatch = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(trimmed);
  if (ddMmYyyyMatch != null) {
    final day = int.parse(ddMmYyyyMatch.group(1)!);
    final month = int.parse(ddMmYyyyMatch.group(2)!);
    final year = int.parse(ddMmYyyyMatch.group(3)!);
    return _validateAndFormatDate(year, month, day);
  }

  throw const DomainValidationException(
    'Format tanggal ED tidak valid. Gunakan MM/YYYY atau YYYY-MM-DD.',
  );
}

int hitungSisaHariEd(String tanggalEdIso, DateTime hariIni) {
  final edDate = parseIsoDateUtc(tanggalEdIso);
  final todayUtc = DateTime.utc(hariIni.year, hariIni.month, hariIni.day);
  return edDate.difference(todayUtc).inDays;
}

DateTime parseIsoDateUtc(String isoDate) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(isoDate.trim());
  if (match == null) {
    throw DomainValidationException('Format tanggal ISO tidak valid: $isoDate');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  _validateAndFormatDate(year, month, day);
  return DateTime.utc(year, month, day);
}

String formatIsoDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String formatWaktuMutasi(DateTime dt) {
  final date = formatIsoDate(dt);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  final ss = dt.second.toString().padLeft(2, '0');
  return '$date $hh:$mm:$ss';
}

String formatTanggalId(String isoDate) {
  final dt = parseIsoDateUtc(isoDate);
  final bulan = _namaBulanId[dt.month - 1];
  return '${dt.day.toString().padLeft(2, '0')} $bulan ${dt.year}';
}

void _validateYearMonth(int year, int month) {
  if (year < 1900 || year > 2199) {
    throw const DomainValidationException('Tahun ED harus antara 1900 sampai 2199.');
  }
  if (month < 1 || month > 12) {
    throw const DomainValidationException('Bulan ED harus antara 01 sampai 12.');
  }
}

String _validateAndFormatDate(int year, int month, int day) {
  _validateYearMonth(year, month);
  final dt = DateTime.utc(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) {
    throw const DomainValidationException('Tanggal ED tidak ada di kalender.');
  }
  return formatIsoDate(dt);
}
