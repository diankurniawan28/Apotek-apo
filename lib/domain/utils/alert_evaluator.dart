import '../enums/farmasi_enums.dart';
import 'tanggal_ed_parser.dart';

const int kDefaultPraReturPbfHari = 180;

StatusEdBatch evaluasiStatusEdBatch({
  required String tanggalEdIso,
  required DateTime hariIni,
  required StatusReturPbf statusReturPbf,
  int? batasReturEdHari,
}) {
  final sisaHari = hitungSisaHariEd(tanggalEdIso, hariIni);
  return evaluasiStatusEdDariSisaHari(
    sisaHari: sisaHari,
    statusReturPbf: statusReturPbf,
    batasReturEdHari: batasReturEdHari,
  );
}

StatusEdBatch evaluasiStatusEdDariSisaHari({
  required int sisaHari,
  required StatusReturPbf statusReturPbf,
  int? batasReturEdHari,
}) {
  if (sisaHari <= 0) {
    return StatusEdBatch.edBlokirJual;
  }
  if (sisaHari <= 30) {
    return StatusEdBatch.kritis;
  }
  if (sisaHari <= 90) {
    return StatusEdBatch.waspada;
  }
  if (statusReturPbf != StatusReturPbf.tidakBisa) {
    final limit = statusReturPbf == StatusReturPbf.batasHari
        ? (batasReturEdHari ?? kDefaultPraReturPbfHari)
        : kDefaultPraReturPbfHari;
    if (limit >= 91 && sisaHari <= limit) {
      return StatusEdBatch.praReturPbf;
    }
  }
  return StatusEdBatch.aman;
}

bool isBatchPraReturPbf({
  required int sisaHari,
  required StatusReturPbf statusReturPbf,
  int? batasReturEdHari,
}) {
  if (sisaHari <= 0 || statusReturPbf == StatusReturPbf.tidakBisa) {
    return false;
  }
  final limit = statusReturPbf == StatusReturPbf.batasHari
      ? (batasReturEdHari ?? kDefaultPraReturPbfHari)
      : kDefaultPraReturPbfHari;
  return limit > 0 && sisaHari <= limit;
}

bool isStokMenipis({
  required int stokMinimal,
  required int totalStokLayakJual,
}) {
  return stokMinimal > 0 && totalStokLayakJual <= stokMinimal;
}
