import 'dart:convert';
import 'dart:typed_data';

import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/utils/ai_farmasi_rules.dart';
import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Draf hanya mengambil kolom produk yang diizinkan', () {
    final draft = AiDraft.parse(AiDraftKind.produk, {
      'namaObat': 'Contoh',
      'golonganObat': 'bebas',
      'wajibResep': 'tidak',
      'jenisSp': 'reguler',
      'lemariKhususNpp': 'tidak',
    });
    expect(draft.fields, {'namaObat': 'Contoh'});
  });

  test('Kuota habis menghentikan pengiriman dan menawarkan input manual', () async {
    var calls = 0;
    final service = GeminiFotoService(client: MockClient((request) async {
      calls++;
      expect(request.url.query, isEmpty);
      expect(request.headers['x-goog-api-key'], 'contoh-lokal');
      expect(request.body, isNot(contains('contoh-lokal')));
      expect(request.followRedirects, isFalse);
      return http.Response('contoh-lokal', 429);
    }));
    addTearDown(service.dispose);
    await expectLater(
      service.read(AiDraftKind.produk, Uint8List(1), 'contoh-lokal'),
      throwsA(isA<AiUnavailableException>().having(
        (e) => e.reason,
        'pesan',
        'Kuota gratis habis. Lanjutkan secara manual.',
      )),
    );
    expect(calls, 1);
  });

  test('Dua pembacaan berbeda tetap terpisah saat teks sama', () async {
    final body = jsonEncode({
      'candidates': [
        {
          'finishReason': 'STOP',
          'content': {
            'parts': [
              {'text': jsonEncode({'namaObat': 'Contoh'})},
            ],
          },
        },
      ],
    });
    final service = GeminiFotoService(client: MockClient((_) async => http.Response(body, 200)));
    addTearDown(service.dispose);
    final a = await service.read(AiDraftKind.produk, Uint8List(1), 'uji');
    final b = await service.read(AiDraftKind.produk, Uint8List(2), 'uji');
    expect(a.fields, b.fields);
    expect(a.captureId, isNotNull);
    expect(b.captureId, isNot(a.captureId));
  });

  for (final entry in const {
    400: 'Permintaan ditolak',
    403: 'Akses ditolak',
    404: 'Model Gemini',
    503: 'Layanan Gemini',
    302: 'Permintaan Gemini',
    200: 'Foto tidak terbaca',
  }.entries) {
    test('Galat ${entry.key} aman dan menawarkan input manual', () async {
      final service = GeminiFotoService(client: MockClient((request) async =>
          http.Response('isi-rahasia ${request.body} kunci-uji', entry.key)));
      addTearDown(service.dispose);
      await expectLater(
        service.read(AiDraftKind.produk, Uint8List.fromList([1, 2, 3]), 'kunci-uji'),
        throwsA(isA<AiUnavailableException>().having(
          (e) => e.reason, 'kategori', allOf(
            startsWith(entry.value), endsWith('Lanjutkan secara manual.'),
            isNot(contains('isi-rahasia')), isNot(contains('kunci-uji')), isNot(contains('AQID')),
          ),
        )),
      );
    });
  }

  final invalid = throwsA(isA<DomainValidationException>());
  test('NIE tidak lengkap harus diperiksa manual', () {
    expect(() => productKey('ABC', '5 mg', 'tablet', 'dus'), invalid);
  });

  test('Kemasan membedakan produk dengan NIE dan kekuatan sama', () {
    const nie = 'ABC1234567890A1';
    final box = productKey(nie, '5 mg', 'tablet', 'dus');
    expect(productKey(nie, '5 mg', 'tablet', 'strip'), isNot(box));
    expect(productKey(nie, '5 mg', 'tablet', ' DUS '), box);
  });

  test('Rupiah harus bilangan bulat tanpa pemisah', () {
    expect(angkaFoto('12500'), 12500);
    for (final value in ['12.500', '12500,50', '-1', '1e3']) {
      expect(() => angkaFoto(value), invalid);
    }
  });

  test('Selisih baris maupun satu Rupiah menggagalkan validasi faktur', () {
    expect(() => checkTotals(1, 12500, 2, 12500), invalid);
    expect(() => checkTotals(2, 12501, 2, 12500), invalid);
    checkTotals(2, 12500, 2, 12500);
  });
}
