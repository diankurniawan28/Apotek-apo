import '../models/domain_exceptions.dart';
import 'rupiah.dart';

class HppItemInput {
  const HppItemInput({
    required this.qtyBeliInput,
    this.qtyBonusInput = 0,
    required this.faktorKonversi,
    required this.hargaBeliSatuan,
    this.diskonItem = 0,
    this.ppnMasukanItem = 0,
  });

  final int qtyBeliInput;
  final int qtyBonusInput;
  final int faktorKonversi;
  final int hargaBeliSatuan;
  final int diskonItem;
  final int ppnMasukanItem;
}

class HppItemResult {
  const HppItemResult({
    required this.brutoItem,
    required this.diskonItem,
    required this.ppnMasukanItem,
    required this.totalBiayaItem,
    required this.alokasiDiskonFaktur,
    required this.biayaBersihItem,
    required this.qtyTotalDasar,
    required this.hppSatuanDasar,
    required this.hppSatuanDasarTanpaPpn,
    required this.ppnSatuanDasar,
  });

  final int brutoItem;
  final int diskonItem;
  final int ppnMasukanItem;
  final int totalBiayaItem;
  final int alokasiDiskonFaktur;
  final int biayaBersihItem;
  final int qtyTotalDasar;
  final int hppSatuanDasar;

  /// HPP per unit satuan dasar eksklusi PPN (DPP bersih per unit). Dipakai
  /// sebagai `batch_obat.hpp_tanpa_ppn`: di mode PKP, persediaan dibeli
  /// senilai DPP dan PPN Masukan dicatat terpisah, jadi HPP penjualan,
  /// retur, dan pemusnahan harus memakai nilai ini, bukan [hppSatuanDasar].
  final int hppSatuanDasarTanpaPpn;

  /// PPN masukan per unit satuan dasar; identitas
  /// [hppSatuanDasar] = [hppSatuanDasarTanpaPpn] + [ppnSatuanDasar] selalu
  /// berlaku per unit (pembulatan PPN diserap sisi [ppnSatuanDasar]).
  final int ppnSatuanDasar;
}

class HppFakturCalculation {
  const HppFakturCalculation({
    required this.subtotalBruto,
    required this.totalDiskonItem,
    required this.diskonFaktur,
    required this.totalPpnMasukan,
    required this.totalFaktur,
    required this.items,
  });

  final int subtotalBruto;
  final int totalDiskonItem;
  final int diskonFaktur;
  final int totalPpnMasukan;
  final int totalFaktur;
  final List<HppItemResult> items;
}

int hitungPpnMasukan11Persen(int dpp) {
  validateRupiah(dpp, fieldName: 'Dasar pengenaan PPN');
  return ((BigInt.from(dpp) * BigInt.from(11) + BigInt.from(50)) ~/
          BigInt.from(100))
      .toInt();
}

HppFakturCalculation hitungFakturDanHpp({
  required List<HppItemInput> items,
  int diskonFaktur = 0,
}) {
  if (items.isEmpty) {
    throw const DomainValidationException('Faktur wajib memiliki minimal satu item.');
  }
  validateRupiah(diskonFaktur, fieldName: 'Diskon faktur');

  final brutos = <int>[];
  final totalBiayas = <int>[];
  final qtyDasars = <int>[];

  var subtotalBruto = 0;
  var totalDiskonItem = 0;
  var totalPpnMasukan = 0;
  var sumTotalBiayaItem = 0;

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (item.qtyBeliInput < 0 || item.qtyBonusInput < 0) {
      throw const DomainValidationException('Qty beli dan qty bonus tidak boleh negatif.');
    }
    if (item.qtyBeliInput + item.qtyBonusInput <= 0) {
      throw const DomainValidationException(
        'Jumlah beli + bonus pada setiap baris wajib lebih dari 0.',
      );
    }
    if (item.faktorKonversi < 1) {
      throw const DomainValidationException('Faktor konversi satuan minimal 1.');
    }
    validateRupiah(item.hargaBeliSatuan, fieldName: 'Harga beli satuan');
    validateRupiah(item.diskonItem, fieldName: 'Diskon item');
    validateRupiah(item.ppnMasukanItem, fieldName: 'PPN masukan item');

    final bruto = item.qtyBeliInput * item.hargaBeliSatuan;
    if (item.diskonItem > bruto) {
      throw const DomainValidationException(
        'Diskon item tidak boleh melebihi bruto item.',
      );
    }
    final totalBiaya = bruto - item.diskonItem + item.ppnMasukanItem;
    final qtyTotalDasar =
        (item.qtyBeliInput + item.qtyBonusInput) * item.faktorKonversi;

    brutos.add(bruto);
    totalBiayas.add(totalBiaya);
    qtyDasars.add(qtyTotalDasar);

    subtotalBruto += bruto;
    totalDiskonItem += item.diskonItem;
    totalPpnMasukan += item.ppnMasukanItem;
    sumTotalBiayaItem += totalBiaya;
  }

  if (diskonFaktur > sumTotalBiayaItem) {
    throw const DomainValidationException(
      'Diskon faktur tidak boleh melebihi total biaya seluruh item.',
    );
  }

  // Alokasi proporsional BigInt + Largest Remainder menjaga total tepat dan mencegah overflow int64.
  final shares = List<int>.filled(items.length, 0);
  if (diskonFaktur > 0 && sumTotalBiayaItem > 0) {
    final bigDiskon = BigInt.from(diskonFaktur);
    final bigSum = BigInt.from(sumTotalBiayaItem);
    final remainders = <({int index, BigInt remainder})>[];
    var allocated = 0;
    for (var i = 0; i < items.length; i++) {
      final numerator = bigDiskon * BigInt.from(totalBiayas[i]);
      final baseShare = (numerator ~/ bigSum).toInt();
      final rem = numerator % bigSum;
      shares[i] = baseShare;
      allocated += baseShare;
      remainders.add((index: i, remainder: rem));
    }
    remainders.sort((a, b) {
      final cmp = b.remainder.compareTo(a.remainder);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });
    var leftover = diskonFaktur - allocated;
    for (final entry in remainders) {
      if (leftover <= 0) break;
      if (shares[entry.index] < totalBiayas[entry.index]) {
        shares[entry.index] += 1;
        leftover--;
      }
    }
  }

  final results = <HppItemResult>[];
  var totalFaktur = 0;
  for (var i = 0; i < items.length; i++) {
    final biayaBersih = totalBiayas[i] - shares[i];
    final qtyDasar = qtyDasars[i];
    final hpp = ((BigInt.from(biayaBersih) + BigInt.from(qtyDasar ~/ 2)) ~/
            BigInt.from(qtyDasar))
        .toInt();
    // DPP bersih = biaya bersih dikurangi PPN masukan item; PPN per unit
    // dihitung sebagai selisih agar identitas hpp = dpp + ppn per unit
    // tetap eksak meski keduanya dibulatkan.
    final dppBersih = biayaBersih - items[i].ppnMasukanItem;
    final hppTanpaPpn =
        ((BigInt.from(dppBersih) + BigInt.from(qtyDasar ~/ 2)) ~/
                BigInt.from(qtyDasar))
            .toInt();
    final ppnSatuanDasar = hpp - hppTanpaPpn;
    totalFaktur += biayaBersih;
    results.add(
      HppItemResult(
        brutoItem: brutos[i],
        diskonItem: items[i].diskonItem,
        ppnMasukanItem: items[i].ppnMasukanItem,
        totalBiayaItem: totalBiayas[i],
        alokasiDiskonFaktur: shares[i],
        biayaBersihItem: biayaBersih,
        qtyTotalDasar: qtyDasar,
        hppSatuanDasar: hpp,
        hppSatuanDasarTanpaPpn: hppTanpaPpn,
        ppnSatuanDasar: ppnSatuanDasar,
      ),
    );
  }

  return HppFakturCalculation(
    subtotalBruto: subtotalBruto,
    totalDiskonItem: totalDiskonItem,
    diskonFaktur: diskonFaktur,
    totalPpnMasukan: totalPpnMasukan,
    totalFaktur: totalFaktur,
    items: results,
  );
}
