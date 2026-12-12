import '../models/analitik.dart';

/// Menyusun baris Pareto dari nilai beli. Urutan: nilai turun, lalu label
/// naik (dan kunci) supaya deterministik saat nilai sama. Semua pembagian
/// memakai integer; persentase dalam permil.
List<BarisPareto> hitungPareto(List<ParetoEntri> entri) {
  final terurut = List<ParetoEntri>.of(entri)
    ..sort((a, b) {
      final byNilai = b.nilai.compareTo(a.nilai);
      if (byNilai != 0) return byNilai;
      final byLabel = a.label.toLowerCase().compareTo(b.label.toLowerCase());
      if (byLabel != 0) return byLabel;
      return a.kunci.compareTo(b.kunci);
    });
  final total = terurut.fold<int>(0, (acc, e) => acc + e.nilai);
  if (total <= 0) {
    return List<BarisPareto>.unmodifiable(
      terurut.map(
        (e) => BarisPareto(
          kunci: e.kunci,
          label: e.label,
          nilai: e.nilai,
          qty: e.qty,
          persenPermil: 0,
          kumulatifPermil: 0,
          dalamKelompok80: false,
        ),
      ),
    );
  }
  var kumulatif = 0;
  final hasil = <BarisPareto>[];
  for (final e in terurut) {
    final persen = e.nilai * 1000 ~/ total;
    final sebelumnya = kumulatif;
    kumulatif += persen;
    hasil.add(
      BarisPareto(
        kunci: e.kunci,
        label: e.label,
        nilai: e.nilai,
        qty: e.qty,
        persenPermil: persen,
        kumulatifPermil: kumulatif,
        dalamKelompok80: sebelumnya < 800,
      ),
    );
  }
  return List<BarisPareto>.unmodifiable(hasil);
}
