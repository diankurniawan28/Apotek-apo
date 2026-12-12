import 'package:apotek_app/domain/models/analitik.dart';
import 'package:apotek_app/domain/utils/pareto_utils.dart';
import 'package:apotek_app/domain/utils/usul_belanja_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tes rumus murni v0.9.0: Pareto dan usul belanja berbasis pemakaian.
void main() {
  group('Pareto', () {
    test('urut nilai turun, persen kumulatif, tanda 80 persen', () {
      final hasil = hitungPareto(<ParetoEntri>[
        const ParetoEntri(kunci: 'a', label: 'Alfa', nilai: 500, qty: 5),
        const ParetoEntri(kunci: 'b', label: 'Beta', nilai: 300, qty: 3),
        const ParetoEntri(kunci: 'c', label: 'Gamma', nilai: 200, qty: 2),
      ]);
      expect(hasil.map((e) => e.kunci), <String>['a', 'b', 'c']);
      expect(hasil.map((e) => e.persenPermil), <int>[500, 300, 200]);
      expect(hasil.map((e) => e.kumulatifPermil), <int>[500, 800, 1000]);
      expect(hasil.map((e) => e.dalamKelompok80), <bool>[true, true, false]);
    });

    test('nilai sama diurut label, total nol tidak membagi nol', () {
      final hasil = hitungPareto(<ParetoEntri>[
        const ParetoEntri(kunci: 'z', label: 'Zeta', nilai: 100),
        const ParetoEntri(kunci: 'a', label: 'Alfa', nilai: 100),
      ]);
      expect(hasil.first.label, 'Alfa');
      final kosong = hitungPareto(<ParetoEntri>[
        const ParetoEntri(kunci: 'x', label: 'Kosong', nilai: 0),
      ]);
      expect(kosong.single.persenPermil, 0);
      expect(kosong.single.dalamKelompok80, isFalse);
    });
  });

  group('Rumus usul belanja', () {
    test('fast mover tanpa stok minimal tetap diusulkan', () {
      final usul = hitungUsulBelanja(
        pemakaianPeriode: 300,
        periodeHari: 30,
        leadTimeHari: 7,
        safetyStock: 0,
        stokLayakJual: 0,
        onOrder: 0,
        stokMinimal: 0,
      );
      expect(usul, 70);
    });

    test('stok cukup tidak diusulkan', () {
      final usul = hitungUsulBelanja(
        pemakaianPeriode: 300,
        periodeHari: 30,
        leadTimeHari: 7,
        safetyStock: 5,
        stokLayakJual: 100,
        onOrder: 0,
        stokMinimal: 10,
      );
      expect(usul, 0);
    });

    test('periode acuan lebih pendek menurunkan usul', () {
      final tigaPuluh = hitungUsulBelanja(
        pemakaianPeriode: 300,
        periodeHari: 30,
        leadTimeHari: 7,
        safetyStock: 0,
        stokLayakJual: 0,
        onOrder: 0,
        stokMinimal: 0,
      );
      final tujuh = hitungUsulBelanja(
        pemakaianPeriode: 0,
        periodeHari: 7,
        leadTimeHari: 7,
        safetyStock: 0,
        stokLayakJual: 0,
        onOrder: 0,
        stokMinimal: 0,
      );
      expect(tigaPuluh, 70);
      expect(tujuh, 0);
    });

    test('on order mengurangi usul, stok minimal jadi lantai', () {
      final denganOnOrder = hitungUsulBelanja(
        pemakaianPeriode: 300,
        periodeHari: 30,
        leadTimeHari: 7,
        safetyStock: 0,
        stokLayakJual: 0,
        onOrder: 50,
        stokMinimal: 0,
      );
      expect(denganOnOrder, 20);

      final lantai = hitungUsulBelanja(
        pemakaianPeriode: 0,
        periodeHari: 30,
        leadTimeHari: 7,
        safetyStock: 0,
        stokLayakJual: 2,
        onOrder: 0,
        stokMinimal: 10,
      );
      expect(lantai, 8);
    });

    test('pembulatan kebutuhan ke atas, tidak pernah negatif', () {
      final usul = hitungUsulBelanja(
        pemakaianPeriode: 1,
        periodeHari: 30,
        leadTimeHari: 7,
        safetyStock: 0,
        stokLayakJual: 0,
        onOrder: 0,
        stokMinimal: 0,
      );
      // 1/30 hari x 7 hari = 0,233 unit -> dibulatkan 1.
      expect(usul, 1);
      expect(
        hitungUsulBelanja(
          pemakaianPeriode: 0,
          periodeHari: 0,
          leadTimeHari: 7,
          safetyStock: 0,
          stokLayakJual: 100,
          onOrder: 100,
          stokMinimal: 0,
        ),
        0,
      );
    });

    test('safety stock menambah kebutuhan', () {
      expect(
        hitungUsulBelanja(
          pemakaianPeriode: 0,
          periodeHari: 30,
          leadTimeHari: 7,
          safetyStock: 15,
          stokLayakJual: 5,
          onOrder: 0,
          stokMinimal: 0,
        ),
        10,
      );
    });
  });
}
