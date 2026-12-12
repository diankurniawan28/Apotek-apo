/// Default apotek bila lead time/safety stock per obat kosong.
const int kLeadTimeDefaultHari = 7;
const int kSafetyStockDefault = 0;

/// Pilihan periode acuan pemakaian (hari).
const List<int> kPeriodeAcuanHari = <int>[7, 30, 90];

/// Rumus usul belanja:
/// (rata-rata pemakaian harian x lead time) + safety stock
/// - (stok layak jual + on order),
/// dengan stok minimal sebagai lantai dan hasil tidak pernah negatif.
///
/// Rata-rata pemakaian disimpan dalam permil (`qty * 1000 / hari`) agar
/// tidak memakai floating point. Pembulatan kebutuhan ke atas, karena
/// kekurangan setengah unit tetap harus dipesan satu unit.
int hitungUsulBelanja({
  required int pemakaianPeriode,
  required int periodeHari,
  required int leadTimeHari,
  required int safetyStock,
  required int stokLayakJual,
  required int onOrder,
  required int stokMinimal,
}) {
  final pemakaianHarianPermil =
      periodeHari <= 0 ? 0 : pemakaianPeriode * 1000 ~/ periodeHari;
  final proyeksiPemakaian =
      (pemakaianHarianPermil * leadTimeHari + 999) ~/ 1000;
  final kebutuhan = proyeksiPemakaian + (safetyStock < 0 ? 0 : safetyStock);
  final tersedia = stokLayakJual + onOrder;
  final usulWaktu = kebutuhan - tersedia;
  final usulLantai = stokMinimal - tersedia;
  final hasil = usulWaktu > usulLantai ? usulWaktu : usulLantai;
  return hasil < 0 ? 0 : hasil;
}
