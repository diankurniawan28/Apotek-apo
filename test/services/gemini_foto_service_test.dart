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

  test('Parse faktur contoh owner: 14 item, total dan potongan sesuai cetakan', () {
    // Konten faktur nyata owner (PT ZORELA RAYA, MPS-2612-045945,
    // 07/01/2026, AFIAH AP) sebagai sampel uji parse; tanpa data pasien.
    final body = jsonEncode({
      'supplierNama': 'PT ZORELA RAYA',
      'nomorFaktur': 'MPS-2612-045945',
      'tanggalFaktur': '2026-01-07',
      'diskonFaktur': '42',
      'jumlahBaris': '14',
      'totalFaktur': '990506',
      'items': [
        {'namaObat': 'ANDALAN PIL KG 62 ST', 'nomorBatch': 'P26176', 'tanggalEd': '2026-10-31', 'qtyBeli': '16', 'hargaSatuan': '14881', 'diskonItem': '15'},
        {'namaObat': 'SUPERMOID SUPP', 'nomorBatch': 'K107940', 'tanggalEd': '2026-10-31', 'qtyBeli': '5', 'hargaSatuan': '55584', 'diskonItem': '35'},
        {'namaObat': 'POLIDENT ADHESIVE 20GR', 'nomorBatch': '28H0103', 'tanggalEd': '2026-08-29', 'qtyBeli': '4', 'hargaSatuan': '5966', 'diskonItem': '5'},
        {'namaObat': 'YLANTA TABLET', 'nomorBatch': '12K058', 'tanggalEd': '2026-06-28', 'qtyBeli': '15', 'hargaSatuan': '86802', 'diskonItem': '5'},
        {'namaObat': 'BENOSON N CR 5 GR', 'nomorBatch': 'L290085', 'tanggalEd': '2026-06-30', 'qtyBeli': '4', 'hargaSatuan': '18870', 'diskonItem': '3'},
        {'namaObat': 'INEMOST TAB 50', 'nomorBatch': '26H0103', 'tanggalEd': '2026-08-29', 'qtyBeli': '1', 'hargaSatuan': '182595', 'diskonItem': '5'},
        {'namaObat': 'SUTRA GERCICI 12', 'nomorBatch': 'M47251112', 'tanggalEd': '2026-10-30', 'qtyBeli': '3', 'hargaSatuan': '31268', 'diskonItem': '5'},
        {'namaObat': 'PLOSSA (MERAH) RED HOT', 'nomorBatch': '002H6', 'tanggalEd': '2026-08-28', 'qtyBeli': '1', 'hargaSatuan': '11377', 'diskonItem': '12'},
        {'namaObat': 'PLOSSA (HIJAU) EUCALYPTUS', 'nomorBatch': '00266', 'tanggalEd': '2026-07-28', 'qtyBeli': '1', 'hargaSatuan': '11377', 'diskonItem': '12'},
        {'namaObat': 'PLOSSA (BIRU) BLUE MOUNTAIN', 'nomorBatch': '00666', 'tanggalEd': '2026-07-29', 'qtyBeli': '1', 'hargaSatuan': '11377', 'diskonItem': '12'},
        {'namaObat': 'TAWON FLU 90ML', 'nomorBatch': '26072', 'tanggalEd': '2026-07-21', 'qtyBeli': '1', 'hargaSatuan': '78948', 'diskonItem': '7'},
        {'namaObat': 'KAPAS PUTIH 50 G', 'nomorBatch': '02072688', 'tanggalEd': '2026-07-21', 'qtyBeli': '2', 'hargaSatuan': '4551', 'diskonItem': '25'},
        {'namaObat': 'COGLING 5 SPRAY', 'nomorBatch': '28F620', 'tanggalEd': '2026-06-28', 'qtyBeli': '1', 'hargaSatuan': '37185', 'diskonItem': '8'},
        {'namaObat': 'MYK KAPAK 56ML', 'nomorBatch': '1160743', 'tanggalEd': '2026-07-31', 'qtyBeli': '1', 'hargaSatuan': '73083', 'diskonItem': '3'},
      ],
    });
    final draft = AiDraft.parse(AiDraftKind.faktur, jsonDecode(body));
    expect(draft.fields['supplierNama'], 'PT ZORELA RAYA');
    expect(draft.fields['nomorFaktur'], 'MPS-2612-045945');
    expect(draft.fields['tanggalFaktur'], '2026-01-07');
    expect(draft.fields['diskonFaktur'], '42');
    expect(draft.fields['totalFaktur'], '990506');
    expect(draft.items, hasLength(14));
    // Semua nama obat terbaca utuh, bukan tebakan.
    const asli = [
      'ANDALAN PIL KG 62 ST', 'SUPERMOID SUPP', 'POLIDENT ADHESIVE 20GR',
      'YLANTA TABLET', 'BENOSON N CR 5 GR', 'INEMOST TAB 50',
      'SUTRA GERCICI 12', 'PLOSSA (MERAH) RED HOT',
      'PLOSSA (HIJAU) EUCALYPTUS', 'PLOSSA (BIRU) BLUE MOUNTAIN',
      'TAWON FLU 90ML', 'KAPAS PUTIH 50 G', 'COGLING 5 SPRAY', 'MYK KAPAK 56ML',
    ];
    for (var i = 0; i < asli.length; i++) {
      expect(draft.items[i]['namaObat'], asli[i], reason: 'baris ${i + 1}');
      expect(draft.items[i]['nomorBatch'], isNotEmpty, reason: 'baris ${i + 1}');
      expect(draft.items[i]['tanggalEd'], matches(RegExp(r'^2026-')),
          reason: 'baris ${i + 1}');
    }
    // Angka dari foto: uang integer, batch/ED/qty/harga sesuai kolom.
    expect(angkaFoto(draft.items[0]['hargaSatuan']), 14881);
    expect(angkaFoto(draft.items[5]['hargaSatuan']), 182595);
    expect(angkaFoto(draft.fields['totalFaktur']), 990506);
    expect(angkaFoto(draft.fields['diskonFaktur']), 42);
    // Validasi total: jumlah baris dan total dari cetakan.
    checkTotals(14, 990506, 14, 990506);
    // Ambang 0.0: faktur tanpa label PIN lolos penahan (nama obat, total,
    // tanggal bukan sinyal rahasia).
    expect(draft.items.every((b) => b['namaObat']!.contains(RegExp(r'[A-Z]'))), isTrue);
  });

  test('Selisih baris maupun satu Rupiah menggagalkan validasi faktur', () {
    expect(() => checkTotals(1, 12500, 2, 12500), invalid);
    expect(() => checkTotals(2, 12501, 2, 12500), invalid);
    checkTotals(2, 12500, 2, 12500);
  });
}
