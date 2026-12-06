import '../enums/kasir_enums.dart';
import 'tanggal_ed_parser.dart';

class ParsedPharmacyBarcode {
  const ParsedPharmacyBarcode({
    required this.raw,
    required this.kind,
    required this.barcodeCandidates,
    this.gtin14,
    this.batchNumber,
    this.expiryDateIso,
    this.serialNumber,
    this.nieBpom,
  });

  final String raw;
  final BarcodeKind kind;
  final List<String> barcodeCandidates;
  final String? gtin14;
  final String? batchNumber;
  final String? expiryDateIso;
  final String? serialNumber;
  final String? nieBpom;
}

String normalizeNieBpom(String value) {
  return value.replaceAll(RegExp(r'[\s-]+'), '').trim().toUpperCase();
}

ParsedPharmacyBarcode parsePharmacyBarcode(String rawInput) {
  final trimmed = rawInput.replaceAll(RegExp(r'[\r\n]+'), '').trim();
  if (trimmed.isEmpty) {
    return const ParsedPharmacyBarcode(
      raw: '',
      kind: BarcodeKind.plain1dOrSku,
      barcodeCandidates: <String>[],
    );
  }

  // Deteksi QR BPOM/GS1 berformat tanda kurung seperti (90)... atau (01)...(17)...(10)...
  var body = trimmed;
  final hasSymbologyPrefix = body.startsWith(']d2') ||
      body.startsWith(']C1') ||
      body.startsWith(']Q3');
  if (hasSymbologyPrefix) {
    body = body.substring(3);
  }
  while (body.startsWith('\x1D')) {
    body = body.substring(1);
  }

  final parenMap = _parseParenthesizedGs1(body);
  if (parenMap != null && parenMap.isNotEmpty) {
    return _buildFromAiMap(trimmed, parenMap);
  }

  if (hasSymbologyPrefix || body.contains('\x1D') || _looksLikeRawGs1(body)) {
    final rawMap = _parseRawGs1(body);
    if (rawMap != null && rawMap.isNotEmpty) {
      return _buildFromAiMap(trimmed, rawMap);
    }
  }

  return ParsedPharmacyBarcode(
    raw: trimmed,
    kind: BarcodeKind.plain1dOrSku,
    barcodeCandidates: <String>[trimmed],
  );
}

ParsedPharmacyBarcode _buildFromAiMap(
  String raw,
  Map<String, String> aiValues,
) {
  final rawGtin = aiValues['01']?.trim();
  String? gtin14;
  final candidates = <String>[];

  if (rawGtin != null && RegExp(r'^\d{14}$').hasMatch(rawGtin)) {
    gtin14 = rawGtin;
    candidates.add(rawGtin);
    // Hanya GTIN-14 berawalan '0' yang dipadankan ke EAN-13; jangan strip '1'..'8'.
    if (rawGtin.startsWith('0')) {
      candidates.add(rawGtin.substring(1));
    }
  }

  final expiryIso = _parseGs1Date(aiValues['17']);
  final batch = _cleanValue(aiValues['10']);
  final serial = _cleanValue(aiValues['21']);
  final rawNie = _cleanValue(aiValues['90']);
  final nie = rawNie != null ? normalizeNieBpom(rawNie) : null;

  final BarcodeKind kind;
  if (gtin14 != null) {
    kind = BarcodeKind.gs1DataMatrixOr128;
  } else if (nie != null) {
    kind = BarcodeKind.bpomQr;
  } else {
    kind = BarcodeKind.plain1dOrSku;
    if (candidates.isEmpty) {
      candidates.add(raw);
    }
  }

  return ParsedPharmacyBarcode(
    raw: raw,
    kind: kind,
    barcodeCandidates: candidates,
    gtin14: gtin14,
    batchNumber: batch,
    expiryDateIso: expiryIso,
    serialNumber: serial,
    nieBpom: nie,
  );
}

Map<String, String>? _parseParenthesizedGs1(String input) {
  final matches = RegExp(r'\((\d{2,4})\)([^()]*)').allMatches(input).toList();
  if (matches.isEmpty) return null;
  if (matches.first.start != 0) return null;
  final map = <String, String>{};
  for (final match in matches) {
    final ai = match.group(1)!;
    final val = match.group(2)!.replaceAll('\x1D', '').trim();
    map[ai] = val;
  }
  return map;
}

bool _looksLikeRawGs1(String body) {
  if (RegExp(r'^01\d{14}(17\d{6}|10|21|90|11\d{6}|13\d{6}|15\d{6})')
      .hasMatch(body)) {
    return true;
  }
  if (RegExp(r'^90[A-Za-z]{2,4}[A-Za-z0-9\s-]{6,}$').hasMatch(body)) {
    return true;
  }
  return false;
}

Map<String, String>? _parseRawGs1(String body) {
  const fixedLengths = <String, int>{
    '00': 18,
    '01': 14,
    '02': 14,
    '11': 6,
    '12': 6,
    '13': 6,
    '15': 6,
    '16': 6,
    '17': 6,
    '20': 2,
  };
  const knownVariableAis = <String>{
    '10',
    '21',
    '22',
    '30',
    '37',
    '90',
    '91',
    '92',
    '93',
    '94',
    '95',
    '96',
    '97',
    '98',
    '99',
  };

  final map = <String, String>{};
  var index = 0;

  while (index < body.length) {
    while (index < body.length && body[index] == '\x1D') {
      index++;
    }
    if (index >= body.length) break;
    if (index + 2 > body.length) return null;

    final ai = body.substring(index, index + 2);
    final fixedLen = fixedLengths[ai];
    if (fixedLen != null) {
      index += 2;
      if (index + fixedLen > body.length) return null;
      map[ai] = body.substring(index, index + fixedLen);
      index += fixedLen;
      continue;
    }

    if (knownVariableAis.contains(ai)) {
      index += 2;
      final gsIndex = body.indexOf('\x1D', index);
      if (gsIndex == -1) {
        map[ai] = body.substring(index);
        index = body.length;
      } else {
        map[ai] = body.substring(index, gsIndex);
        index = gsIndex + 1;
      }
      continue;
    }

    return null;
  }

  return map;
}

String? _parseGs1Date(String? rawYyMmDd) {
  if (rawYyMmDd == null) return null;
  final trimmed = rawYyMmDd.trim();
  if (!RegExp(r'^\d{6}$').hasMatch(trimmed)) return null;
  final year = 2000 + int.parse(trimmed.substring(0, 2));
  final month = int.parse(trimmed.substring(2, 4));
  final day = int.parse(trimmed.substring(4, 6));
  if (month < 1 || month > 12) return null;

  if (day == 0) {
    final lastDay = DateTime.utc(year, month + 1, 0);
    return formatIsoDate(lastDay);
  }
  final dt = DateTime.utc(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) {
    return null;
  }
  return formatIsoDate(dt);
}

String? _cleanValue(String? value) {
  if (value == null) return null;
  final trimmed = value.replaceAll('\x1D', '').trim();
  return trimmed.isEmpty ? null : trimmed;
}
