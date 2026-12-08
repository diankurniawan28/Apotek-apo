import '../enums/fase4_enums.dart';
import '../models/domain_exceptions.dart';

class BudCalculationResult {
  const BudCalculationResult({
    required this.budHari,
    required this.budTanggalIso,
    required this.dasarBud,
    required this.batasPraktikHari,
    this.batasProduksiAwalHari,
    this.earliestBatchEdIso,
    required this.warnaEtiketOtomatis,
    required this.kocokDahuluOtomatis,
    required this.caraSimpanDefault,
  });

  final int budHari;
  final String budTanggalIso;
  final String dasarBud;
  final int batasPraktikHari;
  final int? batasProduksiAwalHari;
  final String? earliestBatchEdIso;
  final WarnaEtiket warnaEtiketOtomatis;
  final bool kocokDahuluOtomatis;
  final String caraSimpanDefault;
}

class BudCalculator {
  /// Menghitung Beyond-Use Date (BUD) sebagai batas terpendek antara:
  /// 1. Tabel praktik berbasis USP 795 (bukan pasal regulasi, diberi label "praktik"),
  /// 2. Batas produksi awal PerBPOM 5/2026 butir 2.59-2.60 (bila lebih ketat),
  /// 3. Tanggal kedaluwarsa (ED) terpendek dari bahan obat penyusun (bila tersedia).
  static BudCalculationResult hitung({
    required BentukRacikan bentuk,
    SubtipeCairanRacikan? subtipeCairan,
    required DateTime tanggalRacik,
    int? batasProduksiAwalHari,
    bool? isObatLuarAtauSuntik,
    DateTime? earliestBatchEd,
  }) {
    if (bentuk == BentukRacikan.steril) {
      throw const DomainValidationException(
        'Ditolak: Sediaan steril membutuhkan teknik dan fasilitas aseptik (PerBPOM 5/2026 butir 2.53). Apotek ini tidak mendukung peracikan sediaan steril.',
      );
    }
    if (batasProduksiAwalHari != null && batasProduksiAwalHari <= 0) {
      throw const DomainValidationException(
        'Batas produksi awal BUD harus lebih besar dari 0 hari.',
      );
    }

    final baseDate = DateTime.utc(
      tanggalRacik.year,
      tanggalRacik.month,
      tanggalRacik.day,
    );

    final (int praktikHari, String praktikLabel, String caraSimpan) =
        _praktikDefault(bentuk, subtipeCairan);

    var effectiveHari = praktikHari;
    var alasanPenentu = praktikLabel;

    if (batasProduksiAwalHari != null && batasProduksiAwalHari < effectiveHari) {
      effectiveHari = batasProduksiAwalHari;
      alasanPenentu =
          'Batas produksi awal PerBPOM 5/2026 butir 2.59-2.60 ($batasProduksiAwalHari hari), lebih ketat dari $praktikLabel';
    }

    DateTime budDate = baseDate.add(Duration(days: effectiveHari));
    String? earliestEdIso;

    if (earliestBatchEd != null) {
      final edUtc = DateTime.utc(
        earliestBatchEd.year,
        earliestBatchEd.month,
        earliestBatchEd.day,
      );
      earliestEdIso = _formatIsoDate(edUtc);
      if (edUtc.isBefore(budDate)) {
        final diffDays = edUtc.difference(baseDate).inDays;
        if (diffDays <= 0) {
          throw const DomainValidationException(
            'Bahan obat penyusun sudah kedaluwarsa atau ED jatuh pada hari ini; racikan tidak dapat dibuat.',
          );
        }
        effectiveHari = diffDays;
        budDate = edUtc;
        alasanPenentu =
            'ED terpendek bahan penyusun ($earliestEdIso, $diffDays hari), lebih pendek dari $alasanPenentu';
      }
    }

    final obatLuar = isObatLuarAtauSuntik ?? bentuk.isTopikalDefault;
    final warna = obatLuar ? WarnaEtiket.biru : WarnaEtiket.putih;
    final kocok = subtipeCairan?.requiresKocokDahulu ?? false;

    final dasar = batasProduksiAwalHari != null
        ? 'Terpendek: $effectiveHari hari ($alasanPenentu; tabel praktik=$praktikHari hr, produksi awal=$batasProduksiAwalHari hr).'
        : 'Terpendek: $effectiveHari hari ($alasanPenentu).';

    return BudCalculationResult(
      budHari: effectiveHari,
      budTanggalIso: _formatIsoDate(budDate),
      dasarBud: dasar,
      batasPraktikHari: praktikHari,
      batasProduksiAwalHari: batasProduksiAwalHari,
      earliestBatchEdIso: earliestEdIso,
      warnaEtiketOtomatis: warna,
      kocokDahuluOtomatis: kocok,
      caraSimpanDefault: caraSimpan,
    );
  }

  static (int, String, String) _praktikDefault(
    BentukRacikan bentuk,
    SubtipeCairanRacikan? subtipeCairan,
  ) {
    switch (bentuk) {
      case BentukRacikan.puyer:
      case BentukRacikan.kapsul:
        return (
          180,
          'Praktik USP 795 (non-pasal): sediaan padat (puyer/kapsul) 180 hari',
          'Simpan di tempat kering, tertutup rapat, suhu ruang (15-30 C), jauh dari cahaya langsung.',
        );
      case BentukRacikan.salep:
      case BentukRacikan.krim:
        return (
          30,
          'Praktik USP 795 (non-pasal): sediaan semi padat (salep/krim) 30 hari',
          'Simpan di tempat sejuk dan kering, wadah tertutup rapat, hanya untuk pemakaian luar.',
        );
      case BentukRacikan.sirup:
      case BentukRacikan.tetes:
        switch (subtipeCairan) {
          case SubtipeCairanRacikan.nonAir:
            return (
              90,
              'Praktik USP 795 (non-pasal): larutan non-air 90 hari',
              'Simpan di suhu ruang (15-30 C), tertutup rapat, jauh dari cahaya langsung.',
            );
          case SubtipeCairanRacikan.airBerpengawet:
          case SubtipeCairanRacikan.suspensi:
          case SubtipeCairanRacikan.emulsi:
            return (
              35,
              'Praktik USP 795 (non-pasal): sediaan air berpengawet maksimal 35 hari',
              'Simpan di tempat sejuk/kulkas sesuai stabilitas, botol tertutup rapat.',
            );
          case SubtipeCairanRacikan.airTanpaPengawet:
          case null:
            return (
              7,
              'Praktik USP 795 (non-pasal): larutan air tanpa pengawet 7 hari',
              'Simpan di kulkas (2-8 C), jangan dibekukan, segera buang bila berubah warna/bau.',
            );
        }
      case BentukRacikan.lain:
        return (
          30,
          'Praktik USP 795 (non-pasal): sediaan non-steril lainnya 30 hari',
          'Simpan tertutup rapat sesuai petunjuk apoteker.',
        );
      case BentukRacikan.steril:
        throw const DomainValidationException(
          'Sediaan steril diblokir di apotek ini.',
        );
    }
  }

  static String _formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
