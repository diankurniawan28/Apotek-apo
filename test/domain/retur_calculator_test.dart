import 'dart:io';

import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/retur_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const createdAt = '2026-12-06T10:00:00Z';

  Transaksi makeTransaksi({
    required int subtotal,
    int diskonNota = 0,
    int pajakNominal = 0,
    int pembulatanNominal = 0,
    required int totalBayar,
    StatusTransaksi status = StatusTransaksi.selesai,
  }) {
    return Transaksi(
      id: 'trx-1',
      nomorNota: 'TRX-20261206-0001',
      waktuTransaksi: '2026-12-06 10:00:00',
      statusTransaksi: status,
      subtotal: subtotal,
      diskonNota: diskonNota,
      pajakNominal: pajakNominal,
      pembulatanNominal: pembulatanNominal,
      totalBayar: totalBayar,
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: totalBayar,
      kembalian: 0,
      createdAt: createdAt,
    );
  }

  TransaksiItem makeItem({
    required String id,
    required int qtyDasar,
    required int hargaSatuan,
    int diskonItem = 0,
    int? subtotalOverride,
  }) {
    final subtotal = subtotalOverride ?? (qtyDasar * hargaSatuan - diskonItem);
    return TransaksiItem(
      id: id,
      transaksiId: 'trx-1',
      obatId: 'obat-$id',
      satuanId: 'sat-$id',
      namaObatSnapshot: 'Obat $id',
      golonganObatSnapshot: GolonganObat.bebas,
      jenisSpSnapshot: JenisSp.reguler,
      isOwaSnapshot: false,
      isLasaSnapshot: false,
      kondisiSuhuSnapshot: KondisiSuhu.suhuRuang,
      satuanNamaSnapshot: 'Tablet',
      faktorKonversi: 1,
      qtyInput: qtyDasar,
      qtyDasar: qtyDasar,
      hargaSatuan: hargaSatuan,
      diskonItem: diskonItem,
      subtotalItem: subtotal,
    );
  }

  TransaksiItemDetail makeItemDetail(
    TransaksiItem item,
    List<(String batchId, int qty)> batches, {
    Map<String, int> qtyDireturPerBatch = const <String, int>{},
  }) {
    return TransaksiItemDetail(
      item: item,
      batches: batches
          .map(
            (b) => TransaksiItemBatch(
              id: 'tib-${item.id}-${b.$1}',
              transaksiItemId: item.id,
              batchId: b.$1,
              mutasiStokId: 'mut-${item.id}-${b.$1}',
              nomorBatchSnapshot: 'B-${b.$1}',
              tanggalEdSnapshot: '2028-12-31',
              qtyDasar: b.$2,
            ),
          )
          .toList(),
      qtyDireturPerBatch: qtyDireturPerBatch,
    );
  }

  group('retur_calculator.dart — Alokasi Neto & Cap Dua Lapis (Integer Murni)', () {
    test('tidak menggunakan tipe atau konversi floating-point pada sumber kode', () {
      final source = File('lib/domain/utils/retur_calculator.dart')
          .readAsStringSync();
      expect(
        RegExp(r'\b(double|float)\b|toDouble').hasMatch(source),
        isFalse,
      );
    });

    test('hitungAlokasiNetoPerItem: 1 item dengan diskon nota', () {
      final trx = makeTransaksi(
        subtotal: 10000,
        diskonNota: 2500,
        totalBayar: 7500,
      );
      final items = <TransaksiItem>[
        makeItem(id: 'i1', qtyDasar: 5, hargaSatuan: 2000),
      ];

      final alloc = hitungAlokasiNetoPerItem(transaksi: trx, items: items);
      expect(alloc, <String, int>{'i1': 7500});
    });

    test('hitungAlokasiNetoPerItem: multi-item diskon besar & angka tak habis dibagi 3', () {
      // Multi-item diskon besar proporsional eksak.
      final trxBigDisc = makeTransaksi(
        subtotal: 50000,
        diskonNota: 35000,
        totalBayar: 15000,
      );
      final itemsBigDisc = <TransaksiItem>[
        makeItem(id: 'a', qtyDasar: 3, hargaSatuan: 10000),
        makeItem(id: 'b', qtyDasar: 2, hargaSatuan: 10000),
      ];
      expect(
        hitungAlokasiNetoPerItem(transaksi: trxBigDisc, items: itemsBigDisc),
        <String, int>{'a': 9000, 'b': 6000},
      );

      // 3 item identik 10.000 dengan diskon 5.000 -> 25.000 / 3 = 8333 sisa 1 -> 8334, 8333, 8333.
      final trx3 = makeTransaksi(
        subtotal: 30000,
        diskonNota: 5000,
        totalBayar: 25000,
      );
      final items3 = <TransaksiItem>[
        makeItem(id: 'x', qtyDasar: 1, hargaSatuan: 10000),
        makeItem(id: 'y', qtyDasar: 1, hargaSatuan: 10000),
        makeItem(id: 'z', qtyDasar: 1, hargaSatuan: 10000),
      ];
      final alloc3 = hitungAlokasiNetoPerItem(transaksi: trx3, items: items3);
      expect(alloc3, <String, int>{'x': 8334, 'y': 8333, 'z': 8333});
      expect(alloc3.values.fold<int>(0, (s, v) => s + v), 25000);
    });

    test('hitungAlokasiNetoPerItem: tie-breaker deterministik (sisa bagi -> bobot terbesar -> indeks terkecil)', () {
      // Tie-breaker 1: rem sama (200), bobot lebih besar (300 > 100) mendapat +1.
      final trxTieWeight = makeTransaksi(
        subtotal: 400,
        diskonNota: 298,
        totalBayar: 102,
      );
      final itemsTieWeight = <TransaksiItem>[
        makeItem(id: 'kecil', qtyDasar: 1, hargaSatuan: 100),
        makeItem(id: 'besar', qtyDasar: 1, hargaSatuan: 300),
      ];
      expect(
        hitungAlokasiNetoPerItem(
          transaksi: trxTieWeight,
          items: itemsTieWeight,
        ),
        <String, int>{'kecil': 25, 'besar': 77},
      );

      // Tie-breaker 2: rem & bobot sama -> indeks baris terkecil menang.
      final trxTieIdx = makeTransaksi(
        subtotal: 200,
        diskonNota: 99,
        totalBayar: 101,
      );
      final itemsTieIdx = <TransaksiItem>[
        makeItem(id: 'first', qtyDasar: 1, hargaSatuan: 100),
        makeItem(id: 'second', qtyDasar: 1, hargaSatuan: 100),
      ];
      expect(
        hitungAlokasiNetoPerItem(transaksi: trxTieIdx, items: itemsTieIdx),
        <String, int>{'first': 51, 'second': 50},
      );
    });

    test('hitungAlokasiNetoPerItem: item subtotal 0, diskon 100%, fallback W=0, pembulatan & pajak', () {
      // Item gratis + item berbayar: item subtotal 0 wajib tetap 0 saat W > 0.
      final trxZeroAndPaid = makeTransaksi(
        subtotal: 15000,
        diskonNota: 6000,
        totalBayar: 9000,
      );
      final itemsZeroAndPaid = <TransaksiItem>[
        makeItem(id: 'gratis', qtyDasar: 5, hargaSatuan: 1000, diskonItem: 5000),
        makeItem(id: 'b1', qtyDasar: 1, hargaSatuan: 10000),
        makeItem(id: 'b2', qtyDasar: 1, hargaSatuan: 5000),
      ];
      expect(
        hitungAlokasiNetoPerItem(
          transaksi: trxZeroAndPaid,
          items: itemsZeroAndPaid,
        ),
        <String, int>{'gratis': 0, 'b1': 6000, 'b2': 3000},
      );

      // Diskon 100% -> semua alokasi 0.
      final trxFreeAll = makeTransaksi(
        subtotal: 10000,
        diskonNota: 10000,
        totalBayar: 0,
      );
      expect(
        hitungAlokasiNetoPerItem(
          transaksi: trxFreeAll,
          items: <TransaksiItem>[
            makeItem(id: 'i1', qtyDasar: 2, hargaSatuan: 5000),
          ],
        ),
        <String, int>{'i1': 0},
      );

      // Defensive fallback saat W == 0 padahal totalBayar > 0 -> pakai qtyDasar.
      final trxFallback = makeTransaksi(
        subtotal: 0,
        pajakNominal: 100,
        totalBayar: 100,
      );
      final itemsFallback = <TransaksiItem>[
        makeItem(id: 'f1', qtyDasar: 1, hargaSatuan: 0),
        makeItem(id: 'f2', qtyDasar: 3, hargaSatuan: 0),
      ];
      expect(
        hitungAlokasiNetoPerItem(transaksi: trxFallback, items: itemsFallback),
        <String, int>{'f1': 25, 'f2': 75},
      );

      // Pembulatan tunai turun (-200) dan naik (+300), plus pajak legacy.
      final trxRoundDown = makeTransaksi(
        subtotal: 15200,
        pembulatanNominal: -200,
        totalBayar: 15000,
      );
      final itemsRoundDown = <TransaksiItem>[
        makeItem(id: 'r1', qtyDasar: 1, hargaSatuan: 10200),
        makeItem(id: 'r2', qtyDasar: 1, hargaSatuan: 5000),
      ];
      final allocDown = hitungAlokasiNetoPerItem(
        transaksi: trxRoundDown,
        items: itemsRoundDown,
      );
      expect(allocDown.values.fold<int>(0, (s, v) => s + v), 15000);
      expect(allocDown['r1']! + allocDown['r2']!, 15000);

      final trxRoundUpPajak = makeTransaksi(
        subtotal: 14700,
        diskonNota: 1000,
        pajakNominal: 1000,
        pembulatanNominal: 300,
        totalBayar: 15000,
      );
      final allocUp = hitungAlokasiNetoPerItem(
        transaksi: trxRoundUpPajak,
        items: <TransaksiItem>[
          makeItem(id: 'u1', qtyDasar: 1, hargaSatuan: 9700),
          makeItem(id: 'u2', qtyDasar: 1, hargaSatuan: 5000),
        ],
      );
      expect(allocUp.values.fold<int>(0, (s, v) => s + v), 15000);

      // Pemanggilan berulang selalu identik.
      for (var run = 0; run < 10; run++) {
        expect(
          hitungAlokasiNetoPerItem(
            transaksi: trxRoundDown,
            items: itemsRoundDown,
          ),
          equals(allocDown),
        );
      }
    });

    test('invarian alokasi neto lintas beragam kombinasi nilai', () {
      final scenarios = <({List<int> subtotals, int totalBayar})>[
        (subtotals: <int>[1, 1, 1], totalBayar: 2),
        (subtotals: <int>[0, 333, 667, 1000], totalBayar: 1234),
        (subtotals: <int>[999999, 1, 333333], totalBayar: 500001),
        (subtotals: <int>[100, 200, 300, 400], totalBayar: 0),
        (subtotals: <int>[7500, 12500], totalBayar: 20500),
      ];

      for (final sc in scenarios) {
        final sumSub = sc.subtotals.fold<int>(0, (s, v) => s + v);
        final trx = makeTransaksi(
          subtotal: sumSub,
          diskonNota: sumSub > sc.totalBayar ? sumSub - sc.totalBayar : 0,
          pembulatanNominal: sc.totalBayar > sumSub ? sc.totalBayar - sumSub : 0,
          totalBayar: sc.totalBayar,
        );
        final items = <TransaksiItem>[
          for (var i = 0; i < sc.subtotals.length; i++)
            makeItem(
              id: 'it-$i',
              qtyDasar: i + 1,
              hargaSatuan: 0,
              subtotalOverride: sc.subtotals[i],
            ),
        ];
        final alloc = hitungAlokasiNetoPerItem(transaksi: trx, items: items);
        expect(
          alloc.values.fold<int>(0, (s, v) => s + v),
          sc.totalBayar,
        );
        for (var i = 0; i < items.length; i++) {
          final v = alloc[items[i].id]!;
          expect(v, greaterThanOrEqualTo(0));
          if (sc.subtotals[i] == 0 && sumSub > 0) {
            expect(v, 0);
          }
        }
      }
    });

    test('hitungNilaiReturPenjualan: deterministik terhadap urutan Map & terapkan cap dua lapis', () {
      final trx = makeTransaksi(
        subtotal: 30000,
        diskonNota: 5000,
        totalBayar: 25000,
      );
      final itemA = makeItem(id: 'item-a', qtyDasar: 3, hargaSatuan: 5000); // 15000 -> net 12500
      final itemB = makeItem(id: 'item-b', qtyDasar: 3, hargaSatuan: 5000); // 15000 -> net 12500
      final detail = TransaksiDetail(
        transaksi: trx,
        infoFarmasi: const TransaksiInfoFarmasi(
          id: 'inf-1',
          transaksiId: 'trx-1',
          kategoriKepatuhan: KategoriKepatuhan.reguler,
          createdAt: createdAt,
        ),
        items: <TransaksiItemDetail>[
          makeItemDetail(itemA, <(String, int)>[('ba-1', 2), ('ba-2', 1)]),
          makeItemDetail(itemB, <(String, int)>[('bb-1', 3)]),
        ],
        returList: const <ReturPenjualanDetail>[],
      );

      final order1 = <(String, String), int>{
        ('item-a', 'ba-1'): 2,
        ('item-a', 'ba-2'): 1,
        ('item-b', 'bb-1'): 3,
      };
      final order2 = <(String, String), int>{
        ('item-b', 'bb-1'): 3,
        ('item-a', 'ba-2'): 1,
        ('item-a', 'ba-1'): 2,
      };

      final r1 = hitungNilaiReturPenjualan(detail: detail, aggregatedQty: order1);
      final r2 = hitungNilaiReturPenjualan(detail: detail, aggregatedQty: order2);

      expect(r1.totalNilaiRetur, 25000);
      expect(r2.totalNilaiRetur, 25000);
      expect(
        r1.baris.map((b) => '${b.itemDetail.item.id}:${b.batchAlloc.batchId}=${b.nilaiReturItem}').toList(),
        r2.baris.map((b) => '${b.itemDetail.item.id}:${b.batchAlloc.batchId}=${b.nilaiReturItem}').toList(),
      );
      expect(r1.baris[0].nilaiReturItem, 8333);
      expect(r1.baris[1].nilaiReturItem, 4167);
      expect(r1.baris[2].nilaiReturItem, 12500);
      expect(r1.sisaCapTransaksiSesudah, 0);
    });

    test('hitungNilaiReturPenjualan: legacy over-refund parsial & total serta defensive max header/item', () {
      final trx = makeTransaksi(
        subtotal: 30000,
        diskonNota: 10000,
        totalBayar: 20000,
        status: StatusTransaksi.returSebagian,
      );
      // Item A & B masing-masing subtotal 15.000 -> alokasi neto masing-masing 10.000.
      final itemA = makeItem(id: 'item-a', qtyDasar: 3, hargaSatuan: 5000);
      final itemB = makeItem(id: 'item-b', qtyDasar: 3, hargaSatuan: 5000);

      // Sub-kasus 5a: item A sudah diretur 1 unit dengan nilai buggy 12.000 (header 13.000 untuk uji defensive max).
      final detail5a = TransaksiDetail(
        transaksi: trx,
        infoFarmasi: const TransaksiInfoFarmasi(
          id: 'inf-1',
          transaksiId: 'trx-1',
          kategoriKepatuhan: KategoriKepatuhan.reguler,
          createdAt: createdAt,
        ),
        items: <TransaksiItemDetail>[
          makeItemDetail(
            itemA,
            <(String, int)>[('ba', 3)],
            qtyDireturPerBatch: const <String, int>{'ba': 1},
          ),
          makeItemDetail(itemB, <(String, int)>[('bb', 3)]),
        ],
        returList: const <ReturPenjualanDetail>[
          ReturPenjualanDetail(
            retur: ReturPenjualan(
              id: 'ret-1',
              nomorRetur: 'RTR-OLD-1',
              transaksiId: 'trx-1',
              waktuRetur: '2026-12-06 10:05:00',
              alasanRetur: 'Formula lama',
              totalNilaiRetur: 13000,
              createdAt: createdAt,
            ),
            items: <ReturPenjualanItem>[
              ReturPenjualanItem(
                id: 'ri-1',
                returPenjualanId: 'ret-1',
                transaksiItemId: 'item-a',
                batchId: 'ba',
                mutasiStokId: 'm-old-1',
                qtyDasar: 1,
                nilaiReturItem: 12000,
              ),
            ],
          ),
        ],
      );

      // Retur sisa item A saja -> nilai 0 & batasRefundTercapai true.
      final resAOnly = hitungNilaiReturPenjualan(
        detail: detail5a,
        aggregatedQty: const <(String, String), int>{('item-a', 'ba'): 2},
      );
      expect(resAOnly.totalNilaiRetur, 0);
      expect(resAOnly.batasRefundTercapai, isTrue);

      // Retur item B penuh -> dibatasi sisaCapTransaksi (20.000 - 13.000 = 7.000) < alokasiItem (10.000).
      final resBoth = hitungNilaiReturPenjualan(
        detail: detail5a,
        aggregatedQty: const <(String, String), int>{
          ('item-a', 'ba'): 2,
          ('item-b', 'bb'): 3,
        },
      );
      expect(resBoth.baris[0].nilaiReturItem, 0);
      expect(resBoth.baris[1].nilaiReturItem, 7000);
      expect(resBoth.totalNilaiRetur, 7000);
      expect(resBoth.batasRefundTercapai, isFalse);

      // Sub-kasus 5b: total retur historis melampaui totalBayar (25.000 > 20.000) -> semua 0 & tidak negatif.
      final detail5b = TransaksiDetail(
        transaksi: trx,
        infoFarmasi: detail5a.infoFarmasi,
        items: detail5a.items,
        returList: const <ReturPenjualanDetail>[
          ReturPenjualanDetail(
            retur: ReturPenjualan(
              id: 'ret-2',
              nomorRetur: 'RTR-OLD-2',
              transaksiId: 'trx-1',
              waktuRetur: '2026-12-06 10:05:00',
              alasanRetur: 'Over refund lama',
              totalNilaiRetur: 25000,
              createdAt: createdAt,
            ),
            items: <ReturPenjualanItem>[
              ReturPenjualanItem(
                id: 'ri-2',
                returPenjualanId: 'ret-2',
                transaksiItemId: 'item-a',
                batchId: 'ba',
                mutasiStokId: 'm-old-2',
                qtyDasar: 1,
                nilaiReturItem: 25000,
              ),
            ],
          ),
        ],
      );
      final res5b = hitungNilaiReturPenjualan(
        detail: detail5b,
        aggregatedQty: const <(String, String), int>{
          ('item-a', 'ba'): 2,
          ('item-b', 'bb'): 3,
        },
      );
      expect(res5b.totalNilaiRetur, 0);
      expect(res5b.sisaCapTransaksiSebelum, 0);
      expect(res5b.batasRefundTercapai, isTrue);
      for (final b in res5b.baris) {
        expect(b.nilaiReturItem, 0);
      }
    });
  });

  group('hitungKomponenNilaiRetur (brief Bagian 4.5)', () {
    test('retur penuh contoh brief: DPP 4, PPN 1, Tuslah 3, Pembulatan -1',
        () {
      final k = hitungKomponenNilaiRetur(
        totalNilaiRetur: 7,
        dppNota: 4,
        pajakNota: 1,
        tuslahNota: 3,
        pembulatanNota: -1,
      );
      expect(k.dpp, 4);
      expect(k.ppn, 1);
      expect(k.tuslah, 3);
      expect(k.pembulatan, -1);
      expect(k.total, 7);
    });

    test('retur sebagian: total tepat, kolom non-negatif, pembulatan bertanda',
        () {
      for (var t = 0; t <= 7; t++) {
        final k = hitungKomponenNilaiRetur(
          totalNilaiRetur: t,
          dppNota: 4,
          pajakNota: 1,
          tuslahNota: 3,
          pembulatanNota: -1,
        );
        expect(k.total, t, reason: 'total retur $t harus terealisasi tepat');
        expect(k.dpp, greaterThanOrEqualTo(0));
        expect(k.ppn, greaterThanOrEqualTo(0));
        expect(k.tuslah, greaterThanOrEqualTo(0));
      }
    });

    test('nota tanpa komponen pajak/tuslah: seluruhnya DPP', () {
      final k = hitungKomponenNilaiRetur(
        totalNilaiRetur: 9000,
        dppNota: 10000,
        pajakNota: 0,
        tuslahNota: 0,
        pembulatanNota: 0,
      );
      expect(k.dpp, 9000);
      expect(k.ppn, 0);
      expect(k.tuslah, 0);
      expect(k.pembulatan, 0);
      expect(k.total, 9000);
    });

    test('retur nol menghasilkan semua nol', () {
      final k = hitungKomponenNilaiRetur(
        totalNilaiRetur: 0,
        dppNota: 4,
        pajakNota: 1,
        tuslahNota: 3,
        pembulatanNota: -1,
      );
      expect(k.total, 0);
      expect(k.dpp, 0);
      expect(k.ppn, 0);
      expect(k.tuslah, 0);
      expect(k.pembulatan, 0);
    });
  });
}
