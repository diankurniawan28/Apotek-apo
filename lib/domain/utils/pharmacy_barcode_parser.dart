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
  bool get isQrBpomWithNie =>
      kind == BarcodeKind.bpomQr && nieBpom != null;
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
      body.startsWith(']Q3') ||
      body.startsWith(']e0');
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
    barcodeCandidates: _plainBarcodeCandidates(trimmed),
  );
}

List<String> _plainBarcodeCandidates(String value) {
  if (RegExp(r'^\d{13}$').hasMatch(value)) {
    return <String>[value, '0$value'];
  }
  if (RegExp(r'^0\d{13}$').hasMatch(value)) {
    return <String>[value, value.substring(1)];
  }
  return <String>[value];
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
    // A zero-indicator GTIN-14 and its EAN-13 representation are aliases.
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
    // Pertahankan raw sebagai fallback lookup barcode/SKU internal jika bukan NIE BPOM.
    if (!candidates.contains(raw)) {
      candidates.add(raw);
    }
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

const Map<String, int> _kFixedGs1Lengths = <String, int>{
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
  '410': 13,
  '411': 13,
  '412': 13,
  '413': 13,
  '414': 13,
  '415': 13,
  '416': 13,
  '417': 13,
  '7003': 10,
};

const Set<String> _kKnownVariableGs1Ais = <String>{
  '10',
  '21',
  '22',
  '30',
  '37',
  '240',
  '241',
  '242',
  '243',
  '250',
  '251',
  '400',
  '401',
  '402',
  '420',
  '421',
  '710',
  '711',
  '712',
  '713',
  '714',
  '715',
  '7001',
  '7002',
  '7004',
  '7005',
  '7006',
  '7007',
  '7008',
  '7009',
  '8001',
  '8002',
  '8003',
  '8004',
  '8005',
  '8006',
  '8007',
  '8008',
  '8018',
  '8020',
  '8200',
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

bool _isKnownGs1Ai(String ai) {
  if (_kFixedGs1Lengths.containsKey(ai) || _kKnownVariableGs1Ais.contains(ai)) {
    return true;
  }
  if (ai.length == 4 && RegExp(r'^3[1-6]\d{2}$').hasMatch(ai)) {
    return true;
  }
  return false;
}

Map<String, String>? _parseParenthesizedGs1(String input) {
  final allTokens = RegExp(r'\((\d{2,4})\)').allMatches(input).toList();
  final aiTokens =
      allTokens.where((m) => _isKnownGs1Ai(m.group(1)!)).toList();
  if (aiTokens.isEmpty) return null;
  if (aiTokens.first.start != 0) return null;

  final map = <String, String>{};
  for (var i = 0; i < aiTokens.length; i++) {
    final token = aiTokens[i];
    final ai = token.group(1)!;
    final valStart = token.end;
    final valEnd =
        (i + 1 < aiTokens.length) ? aiTokens[i + 1].start : input.length;
    final val = input.substring(valStart, valEnd).replaceAll('\x1D', '').trim();
    map[ai] = val;
  }
  return map;
}

bool _looksLikeRawGs1(String body) {
  if (RegExp(r'^01\d{14}$').hasMatch(body)) {
    return true;
  }
  if (RegExp(r'^01\d{14}(17\d{6}|10|21|90|11\d{6}|13\d{6}|15\d{6}|71[0-5]|240|7003)')
      .hasMatch(body)) {
    return true;
  }
  if (RegExp(r'^90[A-Za-z]{2,4}[A-Za-z0-9\s-]{6,}$').hasMatch(body)) {
    return true;
  }
  return false;
}

({String ai, int? fixedLen})? _matchNextRawAi(String body, int index) {
  // Cek AI 2-digit fixed/variable lebih dulu, lalu 3-digit, lalu 4-digit (prefiks GS1 bersifat prefix-free).
  for (final len in const <int>[2, 3, 4]) {
    if (index + len > body.length) continue;
    final candidate = body.substring(index, index + len);
    if (_kFixedGs1Lengths.containsKey(candidate)) {
      return (ai: candidate, fixedLen: _kFixedGs1Lengths[candidate]);
    }
    if (len == 4 && RegExp(r'^3[1-6]\d{2}$').hasMatch(candidate)) {
      return (ai: candidate, fixedLen: 6);
    }
    if (_kKnownVariableGs1Ais.contains(candidate)) {
      return (ai: candidate, fixedLen: null);
    }
  }
  return null;
}

/// Jika scanner HID tidak mengirim FNC1 (\x1D) setelah AI (10) batch, cari batas AI tanggal
/// valid berikutnya (AI 17 + YYMMDD valid, tahun >= 2020) sambil mencegah false-split
/// pada batch numerik yang memuat angka "17" + 6 digit (mis. tahun 2017...).
int? _findEmbeddedDateAiAfterBatch(String body, int startIndex) {
  final maxSearch =
      (startIndex + 20 < body.length) ? startIndex + 20 : body.length;
  final tailIsAllDigits = RegExp(r'^\d+$').hasMatch(body.substring(startIndex));
  for (var pos = startIndex + 1; pos <= maxSearch; pos++) {
    if (pos + 8 > body.length) break;
    final nextAi = body.substring(pos, pos + 2);
    if (nextAi != '17' && nextAi != '11' && nextAi != '13' && nextAi != '15') {
      continue;
    }
    final prefix = body.substring(startIndex, pos);
    // Hindari memecah angka tahun seperti "2017..." / "1917..." di dalam batch numerik.
    if (RegExp(r'^\d+$').hasMatch(prefix) &&
        (prefix.endsWith('19') || prefix.endsWith('20'))) {
      continue;
    }
    final datePart = body.substring(pos + 2, pos + 8);
    final parsedDate = _parseGs1Date(datePart);
    if (parsedDate == null) continue;
    final yy = int.parse(datePart.substring(0, 2));
    if (yy < 20) continue;

    final afterDate = pos + 8;
    // Pada batch murni numerik, hanya pecah bila AI 17 tepat di akhir atau diikuti FNC1 / AI farmasi ketat.
    if (tailIsAllDigits) {
      if (nextAi != '17') continue;
      if (afterDate == body.length) {
        // Jika prefix terlalu pendek (<=2 digit), anggap bagian dari nomor batch numerik.
        if (prefix.length <= 2) continue;
        return pos;
      }
      if (body[afterDate] == '\x1D') return pos;
      final follow = body.substring(afterDate);
      if (follow.startsWith('21') || follow.startsWith('90')) {
        return pos;
      }
      continue;
    }

    if (afterDate == body.length ||
        body[afterDate] == '\x1D' ||
        _matchNextRawAi(body, afterDate) != null) {
      return pos;
    }
  }
  return null;
}

/// Jika QR BPOM AI (90) tidak mengirim FNC1 (\x1D) setelah NIE BPOM,
/// pisahkan tepat sebelum AI 17/10/21 yang mengikuti pola NIE BPOM.
int? _findEmbeddedAiAfterBpomNie(String body, int startIndex) {
  final tail = body.substring(startIndex);
  // Pola NIE BPOM obat/alkes (mis. DKL98765432A1 atau DTL-11223344-01A1).
  final nieMatch = RegExp(
    r'^[A-Za-z]{2,4}[\s-]?\d{6,11}[\s-]?[A-Za-z]\d',
  ).firstMatch(tail);
  if (nieMatch != null && nieMatch.end < tail.length) {
    final splitPos = startIndex + nieMatch.end;
    final nextTwo = body.substring(splitPos, splitPos + 2 > body.length ? body.length : splitPos + 2);
    if (nextTwo == '17' &&
        splitPos + 8 <= body.length &&
        _parseGs1Date(body.substring(splitPos + 2, splitPos + 8)) != null) {
      return splitPos;
    }
    if (nextTwo == '10' || nextTwo == '21') {
      return splitPos;
    }
  }
  // Fallback: cari AI 17 + YYMMDD valid (tahun >= 2020) setelah minimal 9 karakter NIE.
  for (var pos = startIndex + 9; pos + 8 <= body.length; pos++) {
    if (body.substring(pos, pos + 2) != '17') continue;
    final datePart = body.substring(pos + 2, pos + 8);
    if (_parseGs1Date(datePart) == null) continue;
    if (int.parse(datePart.substring(0, 2)) < 20) continue;
    final afterDate = pos + 8;
    if (afterDate == body.length ||
        body[afterDate] == '\x1D' ||
        body.substring(afterDate).startsWith('10') ||
        body.substring(afterDate).startsWith('21')) {
      return pos;
    }
  }
  return null;
}

Map<String, String>? _parseRawGs1(String body) {
  final map = <String, String>{};
  var index = 0;

  while (index < body.length) {
    while (index < body.length && body[index] == '\x1D') {
      index++;
    }
    if (index >= body.length) break;

    final matched = _matchNextRawAi(body, index);
    if (matched == null) {
      // Jangan buang field valid (mis. 01/17/10/90) jika ada AI tambahan tak dikenal di belakang.
      final hasCoreField = map.containsKey('01') ||
          map.containsKey('17') ||
          map.containsKey('10') ||
          map.containsKey('90');
      return hasCoreField ? map : null;
    }

    final ai = matched.ai;
    final fixedLen = matched.fixedLen;
    index += ai.length;

    if (fixedLen != null) {
      if (index + fixedLen > body.length) {
        final hasCoreField = map.containsKey('01') || map.containsKey('90');
        return hasCoreField ? map : null;
      }
      map[ai] = body.substring(index, index + fixedLen);
      index += fixedLen;
      continue;
    }

    final gsIndex = body.indexOf('\x1D', index);
    if (gsIndex != -1) {
      map[ai] = body.substring(index, gsIndex);
      index = gsIndex + 1;
      continue;
    }

    // Tanpa FNC1 (\x1D): untuk AI (90) BPOM, pisahkan sebelum AI 17/10/21 agar NIE tidak menelan field berikut.
    if (ai == '90') {
      final splitPos = _findEmbeddedAiAfterBpomNie(body, index);
      if (splitPos != null) {
        map[ai] = body.substring(index, splitPos);
        index = splitPos;
        continue;
      }
    }

    // Tanpa FNC1 (\x1D): untuk AI (10) batch, deteksi AI tanggal valid berikutnya agar ED tidak tertelan.
    if (ai == '10' && !map.containsKey('17')) {
      final splitPos = _findEmbeddedDateAiAfterBatch(body, index);
      if (splitPos != null) {
        map[ai] = body.substring(index, splitPos);
        index = splitPos;
        continue;
      }
    }

    map[ai] = body.substring(index);
    index = body.length;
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
