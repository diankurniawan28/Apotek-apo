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

  for (final kind in AiDraftKind.values) {
    test('Blokir langsung ${kind.name} tanpa permintaan atau antrean saat sambung ulang', () async {
      final requests = <http.Request>[];
      var online = false;
      await http.runWithClient(() async {
        final service = GeminiFotoService();
        final metadata = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgrfgKAAH4AXPJer0OAAAAHXRFWHRDb21tZW50AEdQUy1TSU5URVRJUyBQSU4gMDAwMOWqpYMAAAAASUVORK5CYII=',
        );
        expect(latin1.decode(metadata), contains('GPS-SINTETIS PIN 0000'));
        for (final koneksi in [false, true]) {
          online = koneksi;
          await Future<void>.delayed(Duration.zero);
          expect(requests, isEmpty);
          for (final pembaca in [service, GeminiFotoService()]) {
            for (final bytes in [metadata, Uint8List(0), Uint8List(2048)]) {
              await expectLater(pembaca.read(kind, bytes, 'konfigurasi-uji'),
                  throwsA(isA<AiUnavailableException>().having(
                      (e) => e.reason, 'pesan', GeminiFotoService.blokir)));
            }
          }
        }
        await Future<void>.delayed(Duration.zero);
        expect(requests, isEmpty);
      }, () => MockClient((req) async {
        requests.add(req);
        if (!online) throw http.ClientException('offline');
        return http.Response('', 200);
      }));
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
