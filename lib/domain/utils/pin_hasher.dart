import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/domain_exceptions.dart';

class PinHashRecord {
  const PinHashRecord({
    required this.hashHex,
    required this.saltHex,
    required this.iterations,
  });

  final String hashHex;
  final String saltHex;
  final int iterations;
}

class PinHasher {
  static const int minIterations = 120000;
  static const int defaultIterations = 120000;
  static const int saltLengthBytes = 16;
  static const int derivedKeyLengthBytes = 32;

  static final RegExp _pinPattern = RegExp(r'^\d{6}$');

  static void validatePinFormat(String pin) {
    if (!_pinPattern.hasMatch(pin)) {
      throw const DomainValidationException(
        'PIN pengguna wajib terdiri dari tepat 6 digit angka.',
      );
    }
  }

  static String generateSaltHex({Random? random}) {
    final rng = random ?? Random.secure();
    final bytes = Uint8List(saltLengthBytes);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = rng.nextInt(256);
    }
    return _toHex(bytes);
  }

  static PinHashRecord hashPin(
    String pin, {
    String? saltHex,
    int iterations = defaultIterations,
    Random? random,
  }) {
    validatePinFormat(pin);
    if (iterations < minIterations) {
      throw const DomainValidationException(
        'Jumlah iterasi PBKDF2 PIN minimal 120.000.',
      );
    }
    final effectiveSaltHex = saltHex ?? generateSaltHex(random: random);
    final saltBytes = _fromHex(effectiveSaltHex);
    if (saltBytes.length < saltLengthBytes) {
      throw const DomainValidationException(
        'Salt PIN minimal 16 byte acak.',
      );
    }
    final derived = pbkdf2HmacSha256(
      password: Uint8List.fromList(utf8.encode(pin)),
      salt: saltBytes,
      iterations: iterations,
      keyLength: derivedKeyLengthBytes,
    );
    return PinHashRecord(
      hashHex: _toHex(derived),
      saltHex: effectiveSaltHex.toLowerCase(),
      iterations: iterations,
    );
  }

  static bool verifyPin({
    required String pin,
    required String expectedHashHex,
    required String saltHex,
    required int iterations,
  }) {
    if (!_pinPattern.hasMatch(pin)) return false;
    if (iterations < minIterations) return false;
    try {
      final saltBytes = _fromHex(saltHex);
      final expectedBytes = _fromHex(expectedHashHex);
      if (saltBytes.length < saltLengthBytes || expectedBytes.isEmpty) {
        return false;
      }
      final derived = pbkdf2HmacSha256(
        password: Uint8List.fromList(utf8.encode(pin)),
        salt: saltBytes,
        iterations: iterations,
        keyLength: expectedBytes.length,
      );
      return _constantTimeEquals(derived, expectedBytes);
    } catch (_) {
      return false;
    }
  }

  static Uint8List pbkdf2HmacSha256({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    required int keyLength,
  }) {
    final prf = Hmac(sha256, password);
    const hashLen = 32;
    final blocksNeeded = (keyLength + hashLen - 1) ~/ hashLen;
    final output = Uint8List(blocksNeeded * hashLen);
    final saltBlock = Uint8List(salt.length + 4);
    saltBlock.setRange(0, salt.length, salt);

    for (var blockIndex = 1; blockIndex <= blocksNeeded; blockIndex++) {
      saltBlock[salt.length] = (blockIndex >> 24) & 0xFF;
      saltBlock[salt.length + 1] = (blockIndex >> 16) & 0xFF;
      saltBlock[salt.length + 2] = (blockIndex >> 8) & 0xFF;
      saltBlock[salt.length + 3] = blockIndex & 0xFF;

      var u = Uint8List.fromList(prf.convert(saltBlock).bytes);
      final t = Uint8List.fromList(u);
      for (var iter = 1; iter < iterations; iter++) {
        u = Uint8List.fromList(prf.convert(u).bytes);
        for (var j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }
      output.setRange((blockIndex - 1) * hashLen, blockIndex * hashLen, t);
    }
    return Uint8List.sublistView(output, 0, keyLength);
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String _toHex(Uint8List bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  static Uint8List _fromHex(String hex) {
    final clean = hex.trim();
    if (clean.length.isOdd) {
      throw const FormatException('Hex tidak valid.');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
