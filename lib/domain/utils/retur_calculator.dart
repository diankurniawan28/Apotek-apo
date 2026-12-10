import '../models/transaksi.dart';

/// Rincian satu baris alokasi nilai retur pelanggan hasil kalkulasi deterministik.
class BarisKalkulasiRetur {
  const BarisKalkulasiRetur({
    required this.itemDetail,
    required this.batchAlloc,
    required this.qtyDasar,
    required this.nilaiReturItem,
  });

  final TransaksiItemDetail itemDetail;
  final TransaksiItemBatch batchAlloc;
  final int qtyDasar;
  final int nilaiReturItem;
}

/// Hasil kalkulasi nilai retur penjualan berbasis alokasi neto dan cap dua lapis.
class HasilKalkulasiRetur {
  const HasilKalkulasiRetur({
    required this.alokasiNetoPerItem,
    required this.baris,
    required this.totalNilaiRetur,
    required this.existingTotalReturnedTransaksi,
    required this.sisaCapTransaksiSebelum,
    required this.sisaCapTransaksiSesudah,
    required this.semuaBarisTanpaSisaCap,
  });

  final Map<String, int> alokasiNetoPerItem;
  final List<BarisKalkulasiRetur> baris;
  final int totalNilaiRetur;
  final int existingTotalReturnedTransaksi;
  final int sisaCapTransaksiSebelum;
  final int sisaCapTransaksiSesudah;
  final bool semuaBarisTanpaSisaCap;

  bool get batasRefundTercapai =>
      sisaCapTransaksiSebelum <= 0 ||
      (baris.isNotEmpty && totalNilaiRetur == 0 && semuaBarisTanpaSisaCap);
}

class _AlokasiKandidat {
  const _AlokasiKandidat({
    required this.index,
    required this.weight,
    required this.rem,
  });

  final int index;
  final int weight;
  final BigInt rem;
}

/// Mengalokasikan [transaksi.totalBayar] secara deterministik ke setiap item
/// menggunakan aritmetika bilangan bulat (`int`/`BigInt`) dan metode largest-remainder.
Map<String, int> hitungAlokasiNetoPerItem({
  required Transaksi transaksi,
  required List<TransaksiItem> items,
}) {
  final targetTotal = transaksi.totalBayar < 0 ? 0 : transaksi.totalBayar;
  if (items.isEmpty || targetTotal == 0) {
    return <String, int>{for (final item in items) item.id: 0};
  }

  var weights = items
      .map((item) => item.subtotalItem < 0 ? 0 : item.subtotalItem)
      .toList();
  var bigW = weights.fold<BigInt>(
    BigInt.zero,
    (sum, w) => sum + BigInt.from(w),
  );

  // Fallback defensif hanya saat semua subtotal_item bernilai 0 padahal total_bayar > 0.
  if (bigW == BigInt.zero) {
    weights =
        items.map((item) => item.qtyDasar < 0 ? 0 : item.qtyDasar).toList();
    bigW = weights.fold<BigInt>(
      BigInt.zero,
      (sum, w) => sum + BigInt.from(w),
    );
    if (bigW == BigInt.zero) {
      return <String, int>{for (final item in items) item.id: 0};
    }
  }

  final bigTarget = BigInt.from(targetTotal);
  final bases = List<int>.filled(items.length, 0);
  final kandidat = <_AlokasiKandidat>[];

  for (var i = 0; i < items.length; i++) {
    final w = weights[i];
    final numI = bigTarget * BigInt.from(w);
    bases[i] = (numI ~/ bigW).toInt();
    kandidat.add(
      _AlokasiKandidat(
        index: i,
        weight: w,
        rem: numI % bigW,
      ),
    );
  }

  final sumBase = bases.fold<int>(0, (sum, v) => sum + v);
  final sisaRupiah = targetTotal - sumBase;

  kandidat.sort((a, b) {
    final cmpRem = b.rem.compareTo(a.rem);
    if (cmpRem != 0) return cmpRem;
    final cmpWeight = b.weight.compareTo(a.weight);
    if (cmpWeight != 0) return cmpWeight;
    return a.index.compareTo(b.index);
  });

  for (var k = 0; k < sisaRupiah && k < kandidat.length; k++) {
    bases[kandidat[k].index] += 1;
  }

  return <String, int>{
    for (var i = 0; i < items.length; i++) items[i].id: bases[i],
  };
}

/// Menghitung nilai retur penjualan dengan urutan baris deterministik serta cap
/// dua lapis (per item dan per transaksi) agar tidak pernah melebihi pembayaran bersih.
HasilKalkulasiRetur hitungNilaiReturPenjualan({
  required TransaksiDetail detail,
  required Map<(String, String), int> aggregatedQty,
}) {
  final alokasiPerItem = hitungAlokasiNetoPerItem(
    transaksi: detail.transaksi,
    items: detail.items.map((d) => d.item).toList(),
  );

  final existingReturnedByItem = <String, int>{};
  var sumHeaderRetur = 0;
  var sumItemRetur = 0;
  for (final ret in detail.returList) {
    sumHeaderRetur += ret.retur.totalNilaiRetur;
    for (final ri in ret.items) {
      existingReturnedByItem[ri.transaksiItemId] =
          (existingReturnedByItem[ri.transaksiItemId] ?? 0) +
              ri.nilaiReturItem;
      sumItemRetur += ri.nilaiReturItem;
    }
  }
  final existingTotalReturnedTransaksi =
      sumHeaderRetur > sumItemRetur ? sumHeaderRetur : sumItemRetur;

  final targetBayar =
      detail.transaksi.totalBayar < 0 ? 0 : detail.transaksi.totalBayar;
  final sisaCapTransaksiSebelum = targetBayar > existingTotalReturnedTransaksi
      ? targetBayar - existingTotalReturnedTransaksi
      : 0;
  var sisaCapTransaksi = sisaCapTransaksiSebelum;

  // Susun antrean per item mengikuti urutan deterministik detail (item, batch) agar UI & repo identik.
  final queuedByItem = <String,
      List<({
        TransaksiItemDetail itemDetail,
        TransaksiItemBatch batchAlloc,
        int qtyDasar,
      })>>{};
  final orderedItemIds = <String>[];
  final seenKeys = <(String, String)>{};

  for (final itemDetail in detail.items) {
    final itemId = itemDetail.item.id;
    for (final batchAlloc in itemDetail.batches) {
      final key = (itemId, batchAlloc.batchId);
      if (!seenKeys.add(key)) continue;
      final reqQty = aggregatedQty[key] ?? 0;
      if (reqQty <= 0) continue;
      if (!queuedByItem.containsKey(itemId)) {
        orderedItemIds.add(itemId);
        queuedByItem[itemId] = <({
          TransaksiItemDetail itemDetail,
          TransaksiItemBatch batchAlloc,
          int qtyDasar,
        })>[];
      }
      queuedByItem[itemId]!.add((
        itemDetail: itemDetail,
        batchAlloc: batchAlloc,
        qtyDasar: reqQty,
      ));
    }
  }

  final baris = <BarisKalkulasiRetur>[];
  var totalNilaiRetur = 0;
  var semuaBarisTanpaSisaCap = orderedItemIds.isNotEmpty;

  for (final itemId in orderedItemIds) {
    final entries = queuedByItem[itemId]!;
    final itemDetail = entries.first.itemDetail;
    final item = itemDetail.item;

    final alokasiItem = alokasiPerItem[itemId] ?? 0;
    final sudahDireturItem = existingReturnedByItem[itemId] ?? 0;
    final sisaCapItem =
        alokasiItem > sudahDireturItem ? alokasiItem - sudahDireturItem : 0;

    if (sisaCapItem > 0 && sisaCapTransaksi > 0) {
      semuaBarisTanpaSisaCap = false;
    }

    final totalReqItem = entries.fold<int>(0, (sum, e) => sum + e.qtyDasar);
    final isFullCompletionOfItem =
        itemDetail.totalQtyDiretur + totalReqItem == item.qtyDasar;

    final int rawItemVal;
    if (item.qtyDasar <= 0 || totalReqItem <= 0) {
      rawItemVal = 0;
    } else if (isFullCompletionOfItem) {
      rawItemVal = sisaCapItem;
    } else {
      rawItemVal = ((BigInt.from(totalReqItem) * BigInt.from(alokasiItem)) ~/
              BigInt.from(item.qtyDasar))
          .toInt();
    }

    final cappedItem =
        rawItemVal < 0 ? 0 : (rawItemVal > sisaCapItem ? sisaCapItem : rawItemVal);
    final effectiveItemTarget =
        cappedItem > sisaCapTransaksi ? sisaCapTransaksi : cappedItem;

    // Distribusi target item ke tiap baris batch menggunakan BigInt largest-remainder (anti-hilang Rupiah multi-batch).
    final batchValues = List<int>.filled(entries.length, 0);
    if (effectiveItemTarget > 0 && totalReqItem > 0) {
      final bigTarget = BigInt.from(effectiveItemTarget);
      final bigQtyTotal = BigInt.from(totalReqItem);
      final kandidat = <_AlokasiKandidat>[];
      var sumBase = 0;
      for (var i = 0; i < entries.length; i++) {
        final q = entries[i].qtyDasar;
        final numI = bigTarget * BigInt.from(q);
        final baseVal = (numI ~/ bigQtyTotal).toInt();
        batchValues[i] = baseVal;
        sumBase += baseVal;
        kandidat.add(
          _AlokasiKandidat(index: i, weight: q, rem: numI % bigQtyTotal),
        );
      }
      var leftover = effectiveItemTarget - sumBase;
      kandidat.sort((a, b) {
        final cmpRem = b.rem.compareTo(a.rem);
        if (cmpRem != 0) return cmpRem;
        final cmpWeight = b.weight.compareTo(a.weight);
        if (cmpWeight != 0) return cmpWeight;
        return a.index.compareTo(b.index);
      });
      for (var k = 0; k < leftover && k < kandidat.length; k++) {
        batchValues[kandidat[k].index] += 1;
      }
    }

    sisaCapTransaksi -= effectiveItemTarget;
    totalNilaiRetur += effectiveItemTarget;

    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      baris.add(
        BarisKalkulasiRetur(
          itemDetail: entry.itemDetail,
          batchAlloc: entry.batchAlloc,
          qtyDasar: entry.qtyDasar,
          nilaiReturItem: batchValues[i],
        ),
      );
    }
  }

  return HasilKalkulasiRetur(
    alokasiNetoPerItem: alokasiPerItem,
    baris: baris,
    totalNilaiRetur: totalNilaiRetur,
    existingTotalReturnedTransaksi: existingTotalReturnedTransaksi,
    sisaCapTransaksiSebelum: sisaCapTransaksiSebelum,
    sisaCapTransaksiSesudah: sisaCapTransaksi,
    semuaBarisTanpaSisaCap: semuaBarisTanpaSisaCap,
  );
}

/// Pemisahan nilai retur menjadi komponen nota (brief Bagian 4.5).
class KomponenNilaiRetur {
  const KomponenNilaiRetur({
    required this.dpp,
    required this.ppn,
    required this.tuslah,
    required this.pembulatan,
  });

  final int dpp;
  final int ppn;
  final int tuslah;
  final int pembulatan;

  int get total => dpp + ppn + tuslah + pembulatan;
}

/// Membagi [totalNilaiRetur] proporsional ke komponen nota: DPP, PPN, Tuslah,
/// dan Pembulatan (bertanda). Memakai BigInt largest-remainder dengan urutan
/// deterministik agar `dpp + ppn + tuslah + pembulatan == totalNilaiRetur`
/// tepat; residual maksimum 1 Rupiah per komponen. Pembulatan negatif dibalik
/// di jurnal sebagai kredit, jadi tandanya dipertahankan.
KomponenNilaiRetur hitungKomponenNilaiRetur({
  required int totalNilaiRetur,
  required int dppNota,
  required int pajakNota,
  required int tuslahNota,
  required int pembulatanNota,
}) {
  if (totalNilaiRetur == 0) {
    return const KomponenNilaiRetur(dpp: 0, ppn: 0, tuslah: 0, pembulatan: 0);
  }
  final parts = <int>[dppNota, pajakNota, tuslahNota, pembulatanNota];
  final totalBayar = parts.fold<int>(0, (a, b) => a + b);
  if (totalBayar == 0) {
    return KomponenNilaiRetur(
      dpp: totalNilaiRetur,
      ppn: 0,
      tuslah: 0,
      pembulatan: 0,
    );
  }
  final target = BigInt.from(totalNilaiRetur);
  final denom = BigInt.from(totalBayar);
  final base = List<int>.filled(4, 0);
  final absRem = List<BigInt>.filled(4, BigInt.zero);
  var sumBase = 0;
  for (var i = 0; i < 4; i++) {
    final num = target * BigInt.from(parts[i]);
    base[i] = (num ~/ denom).toInt();
    absRem[i] = num.remainder(denom).abs();
    sumBase += base[i];
  }
  var r = totalNilaiRetur - sumBase;
  if (r > 0) {
    final order = List<int>.generate(4, (i) => i)
      ..sort((a, b) {
        final c = absRem[b].compareTo(absRem[a]);
        return c != 0 ? c : a.compareTo(b);
      });
    var k = 0;
    while (r > 0) {
      base[order[k % 4]] += 1;
      r -= 1;
      k++;
    }
  } else if (r < 0) {
    // Pembulatan tanpa CHECK boleh negatif: serap residual negatif di sana
    // agar kolom dpp/ppn/tuslah tetap >= 0.
    while (r < 0) {
      base[3] -= 1;
      r += 1;
    }
  }
  return KomponenNilaiRetur(
    dpp: base[0],
    ppn: base[1],
    tuslah: base[2],
    pembulatan: base[3],
  );
}
