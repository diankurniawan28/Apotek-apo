import 'dart:io';

import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/utils/pembelian_calculator.dart';
import 'package:apotek_app/domain/utils/pembelian_rules.dart';
import 'package:apotek_app/domain/utils/terbilang.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Utilitas Terbilang, Suhu Persepuluh, & Kalkulator HPP Integer', () {
    test('terbilangIndonesia memformat angka dengan benar', () {
      expect(terbilangIndonesia(0), 'nol');
      expect(terbilangIndonesia(1), 'satu');
      expect(terbilangIndonesia(11), 'sebelas');
      expect(terbilangIndonesia(15), 'lima belas');
      expect(terbilangIndonesia(42), 'empat puluh dua');
      expect(terbilangIndonesia(100), 'seratus');
      expect(terbilangIndonesia(105), 'seratus lima');
      expect(terbilangIndonesia(1000), 'seribu');
      expect(terbilangIndonesia(2345), 'dua ribu tiga ratus empat puluh lima');
      expect(terbilangIndonesia(1000000), 'satu juta');
      expect(terbilangIndonesia(-7), 'minus tujuh');
    });

    test('parseSuhuPersepuluh & cek rentang CCP bekerja murni integer tanpa float', () {
      expect(parseSuhuPersepuluh('4,5'), 45);
      expect(parseSuhuPersepuluh('4.5'), 45);
      expect(parseSuhuPersepuluh('-18,0'), -180);
      expect(parseSuhuPersepuluh('2'), 20);
      expect(formatSuhuPersepuluh(45), '4,5 °C');
      expect(formatSuhuPersepuluh(-180), '-18,0 °C');

      expect(
        () => parseSuhuPersepuluh('4.25'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        isSuhuCcpDiLuarRentang(
          suhuSepuluh: 50,
          hasDinginKulkas: true,
          hasBeku: false,
        ),
        isFalse,
      );
      expect(
        isSuhuCcpDiLuarRentang(
          suhuSepuluh: 95,
          hasDinginKulkas: true,
          hasBeku: false,
        ),
        isTrue,
      );
      expect(
        isSuhuCcpDiLuarRentang(
          suhuSepuluh: -120,
          hasDinginKulkas: false,
          hasBeku: true,
        ),
        isTrue,
      );
    });

    test('hitungFakturDanHpp menghitung PPN masukan Non-PKP, bonus, & alokasi diskon faktur eksak tanpa selisih', () {
      expect(hitungPpnMasukan11Persen(100000), 11000);
      expect(hitungPpnMasukan11Persen(1000), 110);

      // 3 item dengan diskon faktur Rp 1.000 yang perlu alokasi sisa terbesar.
      final calc = hitungFakturDanHpp(
        items: const <HppItemInput>[
          HppItemInput(
            qtyBeliInput: 10,
            qtyBonusInput: 2,
            faktorKonversi: 10,
            hargaBeliSatuan: 10000,
            diskonItem: 5000,
            ppnMasukanItem: 10450,
          ),
          HppItemInput(
            qtyBeliInput: 3,
            qtyBonusInput: 0,
            faktorKonversi: 1,
            hargaBeliSatuan: 11111,
            diskonItem: 0,
            ppnMasukanItem: 0,
          ),
          HppItemInput(
            qtyBeliInput: 0,
            qtyBonusInput: 5,
            faktorKonversi: 10,
            hargaBeliSatuan: 0,
            diskonItem: 0,
            ppnMasukanItem: 0,
          ),
        ],
        diskonFaktur: 1000,
      );

      expect(calc.subtotalBruto, 133333);
      expect(calc.totalDiskonItem, 5000);
      expect(calc.totalPpnMasukan, 10450);
      expect(calc.diskonFaktur, 1000);
      expect(calc.totalFaktur, 137783);

      // Invarian wajib: SUM(biayaBersihItem) == totalFaktur persis & SUM(alokasiDiskonFaktur) == diskonFaktur persis.
      final sumBiayaBersih =
          calc.items.fold<int>(0, (s, e) => s + e.biayaBersihItem);
      final sumDiskonAlloc =
          calc.items.fold<int>(0, (s, e) => s + e.alokasiDiskonFaktur);
      expect(sumBiayaBersih, calc.totalFaktur);
      expect(sumDiskonAlloc, 1000);

      // Bonus menurunkan HPP: item 0 biaya bersih / 120 unit dasar; item 2 bonus murni -> HPP 0.
      expect(calc.items[0].qtyTotalDasar, 120);
      expect(
        calc.items[0].hppSatuanDasar,
        (calc.items[0].biayaBersihItem + 60) ~/ 120,
      );
      expect(calc.items[2].qtyTotalDasar, 50);
      expect(calc.items[2].hppSatuanDasar, 0);
    });

    test('hitungFakturDanHpp anti-overflow BigInt untuk perkalian diskon faktur nominal besar (> int64)', () {
      // Pada int64, 2_000_000_000_000 * 5_000_000_000_000 = 10^25 > 9.22e18 -> tanpa BigInt akan overflow silent.
      final calc = hitungFakturDanHpp(
        items: const <HppItemInput>[
          HppItemInput(
            qtyBeliInput: 1000,
            faktorKonversi: 1,
            hargaBeliSatuan: 5000000000,
          ),
          HppItemInput(
            qtyBeliInput: 1000,
            faktorKonversi: 1,
            hargaBeliSatuan: 3333333333,
          ),
          HppItemInput(
            qtyBeliInput: 1000,
            faktorKonversi: 1,
            hargaBeliSatuan: 1666666667,
          ),
        ],
        diskonFaktur: 2000000000000,
      );

      expect(calc.subtotalBruto, 10000000000000);
      expect(calc.totalFaktur, 8000000000000);
      final sumBiayaBersih =
          calc.items.fold<int>(0, (s, e) => s + e.biayaBersihItem);
      final sumDiskonAlloc =
          calc.items.fold<int>(0, (s, e) => s + e.alokasiDiskonFaktur);
      expect(sumDiskonAlloc, 2000000000000);
      expect(sumBiayaBersih, calc.totalFaktur);
      expect(calc.items[0].alokasiDiskonFaktur, 1000000000000);
      expect(calc.items[1].alokasiDiskonFaktur, 666666666600);
      expect(calc.items[2].alokasiDiskonFaktur, 333333333400);

      final source = File('lib/domain/utils/pembelian_calculator.dart')
          .readAsStringSync();
      expect(
        RegExp(r'\b(double|float)\b|toDouble').hasMatch(source),
        isFalse,
      );
    });
  });
}
