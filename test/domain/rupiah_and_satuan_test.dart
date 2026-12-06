import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/obat_rules.dart';
import 'package:apotek_app/domain/utils/rupiah.dart';
import 'package:apotek_app/domain/utils/satuan_converter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Integer Rupiah & Konversi Satuan', () {
    test('parseRupiahInput dan formatRupiah memproses integer bulat', () {
      expect(parseRupiahInput('15000'), 15000);
      expect(parseRupiahInput('15.000'), 15000);
      expect(parseRupiahInput('Rp 1.250.000'), 1250000);
      expect(parseRupiahInput(''), 0);

      expect(formatRupiah(0), 'Rp 0');
      expect(formatRupiah(15000), 'Rp 15.000');
      expect(formatRupiah(1250000), 'Rp 1.250.000');
    });

    test('parseRupiahInput dan validateRupiah menolak negatif dan desimal', () {
      expect(() => validateRupiah(-1), throwsA(isA<DomainValidationException>()));
      expect(
        () => parseRupiahInput('-5000'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseRupiahInput('1500.50'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseRupiahInput('1500,5'),
        throwsA(isA<DomainValidationException>()),
      );
      for (final malformed in <String>[
        '1.500.50',
        '1500.125',
        '10.5000',
        '1..000',
        '.500',
        '1500.',
      ]) {
        expect(
          () => parseRupiahInput(malformed),
          throwsA(isA<DomainValidationException>()),
          reason: 'Format tidak valid harus ditolak: $malformed',
        );
      }
      expect(parseRupiahInput('0.500'), 500);
    });

    test('konversiKeSatuanDasar menghitung faktor integer dengan ketat', () {
      expect(
        konversiKeSatuanDasar(qtyInput: 3, faktorKeDasar: 10),
        30,
      );
      expect(
        konversiKeSatuanDasar(qtyInput: 2, faktorKeDasar: 100),
        200,
      );
      expect(
        () => konversiKeSatuanDasar(qtyInput: 0, faktorKeDasar: 10),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => konversiKeSatuanDasar(qtyInput: 1, faktorKeDasar: 0),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('validateObatDanSatuan menolak barcode duplikat dan satuan tanpa dasar', () {
      const obat = Obat(
        id: 'o1',
        kodeSku: 'OBT-0001',
        namaObat: 'Obat Uji',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 500,
        createdAt: '2026-01-01T00:00:00Z',
        updatedAt: '2026-01-01T00:00:00Z',
      );

      expect(
        () => validateObatDanSatuan(
          obat: obat,
          satuanList: const <SatuanObat>[
            SatuanObat(
              id: 's1',
              obatId: 'o1',
              namaSatuan: 'Strip',
              faktorKeDasar: 10,
              isSatuanDasar: false,
              hargaJual: 5000,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      expect(
        () => validateObatDanSatuan(
          obat: obat,
          satuanList: const <SatuanObat>[
            SatuanObat(
              id: 's1',
              obatId: 'o1',
              namaSatuan: 'Tablet',
              faktorKeDasar: 1,
              isSatuanDasar: true,
              hargaJual: 500,
              barcode: '899000111',
            ),
            SatuanObat(
              id: 's2',
              obatId: 'o1',
              namaSatuan: 'Strip',
              faktorKeDasar: 10,
              hargaJual: 4500,
              barcode: '899000111',
            ),
          ],
        ),
        throwsA(isA<DuplicateBarcodeException>()),
      );
    });
  });
}
