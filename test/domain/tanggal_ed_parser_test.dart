import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/utils/tanggal_ed_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Parser Tanggal ED (MM/YYYY & ISO)', () {
    test('MM/YYYY dikonversi ke hari terakhir bulan termasuk tahun kabisat', () {
      expect(parseTanggalEd('02/2028'), '2028-02-29');
      expect(parseTanggalEd('02/2027'), '2027-02-28');
      expect(parseTanggalEd('02/2100'), '2100-02-28');
      expect(parseTanggalEd('02/2000'), '2000-02-29');
      expect(parseTanggalEd('04/2026'), '2026-04-30');
      expect(parseTanggalEd('12-2026'), '2026-12-31');
      expect(parseTanggalEd('1/2027'), '2027-01-31');
    });

    test('ISO YYYY-MM-DD dan DD/MM/YYYY tervalidasi ketat', () {
      expect(parseTanggalEd('2026-12-06'), '2026-12-06');
      expect(parseTanggalEd('15/08/2027'), '2027-08-15');
    });

    test('Tanggal tidak valid ditolak', () {
      expect(
        () => parseTanggalEd('13/2026'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseTanggalEd('00/2026'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseTanggalEd('2027-02-29'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseTanggalEd('2026-04-31'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseTanggalEd('abc'),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('hitungSisaHariEd menghitung selisih hari eksak', () {
      final today = DateTime(2026, 12, 6, 22, 30);
      expect(hitungSisaHariEd('2026-12-06', today), 0);
      expect(hitungSisaHariEd('2026-12-05', today), -1);
      expect(hitungSisaHariEd('2026-12-07', today), 1);
      expect(hitungSisaHariEd('2027-01-05', today), 30);
    });
  });
}
