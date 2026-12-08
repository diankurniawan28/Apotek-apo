import '../enums/fase4_enums.dart';

class UtangAgingCalculator {
  /// Menghitung sisa utang faktur PBF dengan aritmetika BigInt anti-overflow:
  /// `sisa = totalFaktur - totalDibayar - totalPotonganRetur` (di-clamp >= 0).
  static int hitungSisaUtang({
    required int totalFaktur,
    required int totalDibayar,
    required int totalPotonganRetur,
  }) {
    final sisa = BigInt.from(totalFaktur) -
        BigInt.from(totalDibayar) -
        BigInt.from(totalPotonganRetur);
    if (sisa <= BigInt.zero) return 0;
    return sisa.toInt();
  }

  /// Menghitung sisa piutang pelanggan secara deterministik tanpa float.
  static int hitungSisaPiutang({
    required int totalPiutang,
    required int totalDibayar,
  }) {
    final sisa = BigInt.from(totalPiutang) - BigInt.from(totalDibayar);
    if (sisa <= BigInt.zero) return 0;
    return sisa.toInt();
  }

  /// Menghitung umur hari lewat jatuh tempo (atau sejak tanggal faktur bila jatuh tempo kosong)
  /// dan mengklasifikasikannya ke bucket 0-30, 31-60, 61-90, atau >90 hari.
  static ({int umurHari, AgingBucketUtang bucket}) hitungAging({
    required String? tanggalJatuhTempoIso,
    required String tanggalFakturIso,
    required DateTime tanggalAcuan,
  }) {
    final refDate = DateTime.utc(
      tanggalAcuan.year,
      tanggalAcuan.month,
      tanggalAcuan.day,
    );
    final basisStr =
        (tanggalJatuhTempoIso != null && tanggalJatuhTempoIso.trim().isNotEmpty)
            ? tanggalJatuhTempoIso.trim()
            : tanggalFakturIso.trim();
    final parsed = DateTime.tryParse(basisStr);
    if (parsed == null) {
      return (umurHari: 0, bucket: AgingBucketUtang.hari0Sampai30);
    }
    final dueDate = DateTime.utc(parsed.year, parsed.month, parsed.day);
    final diff = refDate.difference(dueDate).inDays;

    if (tanggalJatuhTempoIso != null &&
        tanggalJatuhTempoIso.trim().isNotEmpty &&
        diff < 0) {
      return (umurHari: diff, bucket: AgingBucketUtang.belumJatuhTempo);
    }
    final effectiveDays = diff < 0 ? 0 : diff;
    if (effectiveDays <= 30) {
      return (umurHari: effectiveDays, bucket: AgingBucketUtang.hari0Sampai30);
    }
    if (effectiveDays <= 60) {
      return (umurHari: effectiveDays, bucket: AgingBucketUtang.hari31Sampai60);
    }
    if (effectiveDays <= 90) {
      return (umurHari: effectiveDays, bucket: AgingBucketUtang.hari61Sampai90);
    }
    return (
      umurHari: effectiveDays,
      bucket: AgingBucketUtang.lebihDari90Hari,
    );
  }
}
