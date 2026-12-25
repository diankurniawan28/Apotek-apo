import 'package:apotek_app/services/privasi_foto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('digitBerisiko menahan PIN, mengizinkan uang, faktur, dan tanggal', () {
    // Uang dengan pemisah ribuan diizinkan.
    expect(digitBerisiko('Harga Rp 12.500'), isFalse);
    expect(digitBerisiko('Harga Rp12.500'), isFalse);
    expect(digitBerisiko('Harga Rpl2.500'), isFalse); // salah-baca ML Kit: 1 -> l
    expect(digitBerisiko('Total Rp 1.250.000'), isFalse);
    expect(digitBerisiko('Rp 250.000'), isFalse);
    // Tanggal diizinkan.
    expect(digitBerisiko('ED 10/2027'), isFalse);
    expect(digitBerisiko('10-01-2026'), isFalse);
    // Kode berformat dengan awalan huruf diizinkan.
    expect(digitBerisiko('Faktur INV-2026-001'), isFalse);
    expect(digitBerisiko('INV-2026-001'), isFalse);
    // PIN dan digit lepas tetap ditahan, termasuk contoh audit Jarvis.
    expect(digitBerisiko('PIN 4826'), isTrue);
    expect(digitBerisiko('4826'), isTrue);
    expect(digitBerisiko('PIN: 4826'), isTrue);
    expect(digitBerisiko('kode 12345'), isTrue);
    expect(digitBerisiko('Harga Rp 12.500 dan PIN 4826'), isTrue);
    expect(digitBerisiko('PIN4826'), isTrue);
    expect(digitBerisiko('Total Rp 10.000 4826'), isTrue);
    expect(digitBerisiko('Rp 12.500 4826'), isTrue);
    expect(digitBerisiko('12.34'), isTrue);
    expect(digitBerisiko('Kode akses 12.34'), isTrue);
    expect(digitBerisiko('NO. 1234'), isTrue);
    expect(digitBerisiko('NO.1234'), isTrue);
    // Salah-baca OCR 1 -> I/l tetap ditahan (FN pin_samar run 51651209253).
    expect(digitBerisiko('PIN I457'), isTrue);
    expect(digitBerisiko('PIN L457'), isTrue);
    expect(digitBerisiko('P1N I457'), isTrue);
    expect(digitBerisiko('P1N L457'), isTrue);
    expect(digitBerisiko('PIN I457'), isTrue);
    expect(digitBerisiko('PIN L457'), isTrue);
    expect(digitBerisiko('P1N 1457'), isTrue);
    // I/l lain bukan digit: kode huruf tetap tidak ditahan sembarangan.
    expect(digitBerisiko('INV-2026-001'), isFalse);
    expect(digitBerisiko('ED 10/2027'), isFalse);
    // OCR parah: PIN 4 digit salah baca jadi PNI4S7 (1->I, 5->S).
    expect(digitBerisiko('PNI4S7'), isTrue);
    // Baris pendek tanpa N atau dengan 1 digit saja tidak ikut aturan ini.
    expect(digitBerisiko('P 1 N 1457'), isTrue);
    expect(digitBerisiko('A1B2'), isFalse);
    expect(digitBerisiko('NOMOR 5'), isFalse);
  });
}
