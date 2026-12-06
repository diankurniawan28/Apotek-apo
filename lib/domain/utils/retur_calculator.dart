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

  // Susun antrean mengikuti urutan deterministik detail (item, batch) agar UI & repo identik.
  final queued = <({
    TransaksiItemDetail itemDetail,
    TransaksiItemBatch batchAlloc,
    int qtyDasar,
  })>[];
  final seenKeys = <(String, String)>{};
  final reqQtyPerItem = <String, int>{};

  for (final itemDetail in detail.items) {
    final itemId = itemDetail.item.id;
    for (final batchAlloc in itemDetail.batches) {
      final key = (itemId, batchAlloc.batchId);
      if (!seenKeys.add(key)) continue;
      final reqQty = aggregatedQty[key] ?? 0;
      if (reqQty <= 0) continue;
      queued.add((
        itemDetail: itemDetail,
        batchAlloc: batchAlloc,
        qtyDasar: reqQty,
      ));
      reqQtyPerItem[itemId] = (reqQtyPerItem[itemId] ?? 0) + reqQty;
    }
  }

  final allocatedQtyThisCall = <String, int>{};
  final allocatedValThisCall = <String, int>{};
  final baris = <BarisKalkulasiRetur>[];
  var totalNilaiRetur = 0;
  var semuaBarisTanpaSisaCap = queued.isNotEmpty;

  for (final entry in queued) {
    final itemDetail = entry.itemDetail;
    final batchAlloc = entry.batchAlloc;
    final reqQty = entry.qtyDasar;
    final item = itemDetail.item;
    final itemId = item.id;

    final alokasiItem = alokasiPerItem[itemId] ?? 0;
    final sudahDireturItem = (existingReturnedByItem[itemId] ?? 0) +
        (allocatedValThisCall[itemId] ?? 0);
    final sisaCapItem =
        alokasiItem > sudahDireturItem ? alokasiItem - sudahDireturItem : 0;

    if (sisaCapItem > 0 && sisaCapTransaksi > 0) {
      semuaBarisTanpaSisaCap = false;
    }

    final prevAllocatedQty = allocatedQtyThisCall[itemId] ?? 0;
    final totalReqItem = reqQtyPerItem[itemId] ?? 0;
    final isLastPortionOfItem =
        (itemDetail.totalQtyDiretur + totalReqItem == item.qtyDasar) &&
            (prevAllocatedQty + reqQty == totalReqItem);

    final int rawVal;
    if (item.qtyDasar <= 0) {
      rawVal = 0;
    } else if (isLastPortionOfItem) {
      rawVal = sisaCapItem;
    } else {
      rawVal = ((BigInt.from(reqQty) * BigInt.from(alokasiItem)) ~/
              BigInt.from(item.qtyDasar))
          .toInt();
    }

    final cappedItem =
        rawVal < 0 ? 0 : (rawVal > sisaCapItem ? sisaCapItem : rawVal);
    final nilaiBaris =
        cappedItem > sisaCapTransaksi ? sisaCapTransaksi : cappedItem;

    allocatedQtyThisCall[itemId] = prevAllocatedQty + reqQty;
    allocatedValThisCall[itemId] =
        (allocatedValThisCall[itemId] ?? 0) + nilaiBaris;
    sisaCapTransaksi -= nilaiBaris;
    totalNilaiRetur += nilaiBaris;

    baris.add(
      BarisKalkulasiRetur(
        itemDetail: itemDetail,
        batchAlloc: batchAlloc,
        qtyDasar: reqQty,
        nilaiReturItem: nilaiBaris,
      ),
    );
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
