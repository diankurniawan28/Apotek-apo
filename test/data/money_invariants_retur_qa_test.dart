import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/retur_calculator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const createdAt = '2026-12-06T10:00:00Z';

  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  var nowClock = DateTime(2026, 12, 20, 10, 0);

  setUp(() async {
    nowClock = DateTime(2026, 12, 20, 10, 0);
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => nowClock);
    stokRepo = StokRepository(appDb, clock: () => nowClock);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => nowClock);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => nowClock,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Transaksi makeDomainTransaksi({
    required int subtotal,
    int diskonNota = 0,
    int pajakNominal = 0,
    int pembulatanNominal = 0,
    required int totalBayar,
    StatusTransaksi status = StatusTransaksi.selesai,
  }) {
    return Transaksi(
      id: 'trx-qa',
      nomorNota: 'TRX-QA-0001',
      waktuTransaksi: '2026-12-20 10:00:00',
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

  TransaksiItem makeDomainItem({
    required String id,
    required int qtyDasar,
    required int subtotalItem,
  }) {
    return TransaksiItem(
      id: id,
      transaksiId: 'trx-qa',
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
      hargaSatuan: 0,
      diskonItem: 0,
      subtotalItem: subtotalItem,
    );
  }

  TransaksiItemDetail makeDomainItemDetail(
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

  Future<ObatWithSatuan> seedObatMultiSatuan({
    required String id,
    required String sku,
    required String nama,
    required int hargaDasar,
    required int hargaStrip,
    required int qtyStripMasuk,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaDasar,
      hargaBeliReferensi: hargaDasar ~/ 2,
      createdAt: nowClock.toIso8601String(),
      updatedAt: nowClock.toIso8601String(),
    );
    final satDasar = SatuanObat(
      id: '$id-tab',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaDasar,
      isSatuanJualDefault: false,
    );
    final satStrip = SatuanObat(
      id: '$id-str',
      obatId: id,
      namaSatuan: 'Strip',
      faktorKeDasar: 10,
      isSatuanDasar: false,
      hargaJual: hargaStrip,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(
      obat: obat,
      satuanList: <SatuanObat>[satDasar, satStrip],
    );
    await stokRepo.catatStokMasuk(
      obatId: id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'B-$sku',
      tanggalEdInput: '12/2028',
      satuan: satStrip,
      qtyInput: qtyStripMasuk,
      hargaBeliSatuanInput: hargaStrip ~/ 2,
    );
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('QA Suite Invarian Uang (Money Invariants) — Hotfix v0.3.1+4', () {
    test('Invarian statis: nol floating-point di retur_calculator.dart dan catatReturPenjualan', () {
      final calcSource = File('lib/domain/utils/retur_calculator.dart')
          .readAsStringSync();
      expect(
        RegExp(r'\b(double|float)\b|toDouble').hasMatch(calcSource),
        isFalse,
      );

      final repoSource = File('lib/data/repositories/transaksi_repository.dart')
          .readAsStringSync();
      final startIdx = repoSource.indexOf('Future<TransaksiDetail> catatReturPenjualan(');
      final endIdx = repoSource.indexOf('Future<TransaksiDetail?> getTransaksiDetail(');
      expect(startIdx, greaterThan(-1));
      expect(endIdx, greaterThan(startIdx));
      final returMethodSource = repoSource.substring(startIdx, endIdx);
      expect(
        RegExp(r'\b(double|float)\b|toDouble').hasMatch(returMethodSource),
        isFalse,
      );
    });

    test('Invarian BigInt anti-overflow int64 & defensive max kedua arah (sumItemRetur > sumHeaderRetur)', () {
      // 4.000.000.000 * 3.000.000.000 = 1.2e19 > max signed int64 (~9.22e18).
      final trxBig = makeDomainTransaksi(
        subtotal: 9000000000,
        diskonNota: 5000000000,
        totalBayar: 4000000000,
      );
      final itemsBig = <TransaksiItem>[
        makeDomainItem(id: 'big-1', qtyDasar: 3, subtotalItem: 3000000000),
        makeDomainItem(id: 'big-2', qtyDasar: 3, subtotalItem: 3000000000),
        makeDomainItem(id: 'big-3', qtyDasar: 3, subtotalItem: 3000000000),
      ];
      final allocBig = hitungAlokasiNetoPerItem(
        transaksi: trxBig,
        items: itemsBig,
      );
      expect(allocBig['big-1'], 1333333334);
      expect(allocBig['big-2'], 1333333333);
      expect(allocBig['big-3'], 1333333333);
      expect(allocBig.values.fold<int>(0, (s, v) => s + v), 4000000000);

      final detailBig = TransaksiDetail(
        transaksi: trxBig,
        infoFarmasi: const TransaksiInfoFarmasi(
          id: 'inf-big',
          transaksiId: 'trx-qa',
          kategoriKepatuhan: KategoriKepatuhan.reguler,
          createdAt: createdAt,
        ),
        items: <TransaksiItemDetail>[
          makeDomainItemDetail(itemsBig[0], const <(String, int)>[('b1', 3)]),
          makeDomainItemDetail(itemsBig[1], const <(String, int)>[('b2', 3)]),
          makeDomainItemDetail(itemsBig[2], const <(String, int)>[('b3', 3)]),
        ],
        returList: const <ReturPenjualanDetail>[],
      );
      final retBigPartial = hitungNilaiReturPenjualan(
        detail: detailBig,
        aggregatedQty: const <(String, String), int>{('big-1', 'b1'): 1},
      );
      expect(retBigPartial.totalNilaiRetur, 444444444);

      // Defensive max arah kebalikan: sumItemRetur (14.000) > sumHeaderRetur (12.000).
      final trxDef = makeDomainTransaksi(
        subtotal: 30000,
        diskonNota: 10000,
        totalBayar: 20000,
        status: StatusTransaksi.returSebagian,
      );
      final itemA = makeDomainItem(id: 'def-a', qtyDasar: 3, subtotalItem: 15000);
      final itemB = makeDomainItem(id: 'def-b', qtyDasar: 3, subtotalItem: 15000);
      final detailDef = TransaksiDetail(
        transaksi: trxDef,
        infoFarmasi: const TransaksiInfoFarmasi(
          id: 'inf-def',
          transaksiId: 'trx-qa',
          kategoriKepatuhan: KategoriKepatuhan.reguler,
          createdAt: createdAt,
        ),
        items: <TransaksiItemDetail>[
          makeDomainItemDetail(
            itemA,
            const <(String, int)>[('ba', 3)],
            qtyDireturPerBatch: const <String, int>{'ba': 1},
          ),
          makeDomainItemDetail(itemB, const <(String, int)>[('bb', 3)]),
        ],
        returList: const <ReturPenjualanDetail>[
          ReturPenjualanDetail(
            retur: ReturPenjualan(
              id: 'ret-def',
              nomorRetur: 'RTR-DEF-1',
              transaksiId: 'trx-qa',
              waktuRetur: '2026-12-20 10:05:00',
              alasanRetur: 'Header lebih kecil dari sum item',
              totalNilaiRetur: 12000,
              createdAt: createdAt,
            ),
            items: <ReturPenjualanItem>[
              ReturPenjualanItem(
                id: 'ri-def-1',
                returPenjualanId: 'ret-def',
                transaksiItemId: 'def-a',
                batchId: 'ba',
                mutasiStokId: 'm-def-1',
                qtyDasar: 1,
                nilaiReturItem: 14000,
              ),
            ],
          ),
        ],
      );

      final resDef = hitungNilaiReturPenjualan(
        detail: detailDef,
        aggregatedQty: const <(String, String), int>{('def-b', 'bb'): 3},
      );
      expect(resDef.existingTotalReturnedTransaksi, 14000);
      expect(resDef.sisaCapTransaksiSebelum, 6000);
      expect(resDef.totalNilaiRetur, 6000);
      expect(resDef.sisaCapTransaksiSesudah, 0);
    });

    test('Invarian multi-kombinasi: konservasi total, cap dua lapis bertahap, & determinisme permutasi', () {
      const scenarios = <({
        List<({int subtotal, List<int> batchQtys})> items,
        int totalBayar,
      })>[
        (
          items: <({int subtotal, List<int> batchQtys})>[
            (subtotal: 10000, batchQtys: <int>[3]),
          ],
          totalBayar: 7500,
        ),
        (
          items: <({int subtotal, List<int> batchQtys})>[
            (subtotal: 10000, batchQtys: <int>[2, 1]),
            (subtotal: 10000, batchQtys: <int>[3]),
            (subtotal: 10000, batchQtys: <int>[1, 2]),
          ],
          totalBayar: 25000,
        ),
        (
          items: <({int subtotal, List<int> batchQtys})>[
            (subtotal: 0, batchQtys: <int>[2]),
            (subtotal: 333, batchQtys: <int>[1, 2]),
            (subtotal: 667, batchQtys: <int>[4]),
            (subtotal: 1000, batchQtys: <int>[2, 3]),
          ],
          totalBayar: 1234,
        ),
        (
          items: <({int subtotal, List<int> batchQtys})>[
            (subtotal: 5000, batchQtys: <int>[5]),
            (subtotal: 7500, batchQtys: <int>[2, 3]),
          ],
          totalBayar: 0,
        ),
        (
          items: <({int subtotal, List<int> batchQtys})>[
            (subtotal: 3120, batchQtys: <int>[2, 1]),
            (subtotal: 4110, batchQtys: <int>[2]),
          ],
          totalBayar: 7500, // pembulatan naik +270
        ),
        (
          items: <({int subtotal, List<int> batchQtys})>[
            (subtotal: 1, batchQtys: <int>[3]),
            (subtotal: 1, batchQtys: <int>[3]),
            (subtotal: 1, batchQtys: <int>[3]),
          ],
          totalBayar: 2,
        ),
      ];

      for (var sIdx = 0; sIdx < scenarios.length; sIdx++) {
        final sc = scenarios[sIdx];
        final sumSub = sc.items.fold<int>(0, (s, it) => s + it.subtotal);
        final trx = makeDomainTransaksi(
          subtotal: sumSub,
          diskonNota: sumSub > sc.totalBayar ? sumSub - sc.totalBayar : 0,
          pembulatanNominal:
              sc.totalBayar > sumSub ? sc.totalBayar - sumSub : 0,
          totalBayar: sc.totalBayar,
        );

        final domainItems = <TransaksiItem>[];
        final itemDetailsInit = <TransaksiItemDetail>[];
        for (var i = 0; i < sc.items.length; i++) {
          final qtyTotal = sc.items[i].batchQtys.fold<int>(0, (s, q) => s + q);
          final item = makeDomainItem(
            id: 'sc$sIdx-it$i',
            qtyDasar: qtyTotal,
            subtotalItem: sc.items[i].subtotal,
          );
          domainItems.add(item);
          final batches = <(String, int)>[
            for (var b = 0; b < sc.items[i].batchQtys.length; b++)
              ('b$i-$b', sc.items[i].batchQtys[b]),
          ];
          itemDetailsInit.add(makeDomainItemDetail(item, batches));
        }

        final alokasi = hitungAlokasiNetoPerItem(
          transaksi: trx,
          items: domainItems,
        );
        expect(
          alokasi.values.fold<int>(0, (s, v) => s + v),
          sc.totalBayar,
          reason: 'Skenario $sIdx gagal konservasi total alokasi',
        );
        for (var i = 0; i < sc.items.length; i++) {
          final v = alokasi[domainItems[i].id]!;
          expect(v, greaterThanOrEqualTo(0));
          if (sc.items[i].subtotal == 0 && sumSub > 0) {
            expect(v, 0);
          }
        }

        // Cek determinisme permutasi Map untuk retur penuh dalam 1 panggilan.
        final fullForward = <(String, String), int>{};
        for (final d in itemDetailsInit) {
          for (final b in d.batches) {
            fullForward[(d.item.id, b.batchId)] = b.qtyDasar;
          }
        }
        final fullReversed = <(String, String), int>{
          for (final e in fullForward.entries.toList().reversed) e.key: e.value,
        };
        final detailInit = TransaksiDetail(
          transaksi: trx,
          infoFarmasi: const TransaksiInfoFarmasi(
            id: 'inf-sc',
            transaksiId: 'trx-qa',
            kategoriKepatuhan: KategoriKepatuhan.reguler,
            createdAt: createdAt,
          ),
          items: itemDetailsInit,
          returList: const <ReturPenjualanDetail>[],
        );
        final resFwd = hitungNilaiReturPenjualan(
          detail: detailInit,
          aggregatedQty: fullForward,
        );
        final resRev = hitungNilaiReturPenjualan(
          detail: detailInit,
          aggregatedQty: fullReversed,
        );
        expect(resFwd.totalNilaiRetur, sc.totalBayar);
        expect(resRev.totalNilaiRetur, sc.totalBayar);
        expect(
          resFwd.baris
              .map((b) => '${b.itemDetail.item.id}:${b.batchAlloc.batchId}=${b.nilaiReturItem}')
              .toList(),
          resRev.baris
              .map((b) => '${b.itemDetail.item.id}:${b.batchAlloc.batchId}=${b.nilaiReturItem}')
              .toList(),
        );

        // Simulasi retur bertahap 1 unit per panggilan sampai penuh.
        final qtyReturned = <String, Map<String, int>>{};
        final valReturnedPerItem = <String, int>{};
        final returHistory = <ReturPenjualanDetail>[];
        var cumulativeTotal = 0;
        var stepCounter = 0;

        for (final d in itemDetailsInit) {
          for (final b in d.batches) {
            for (var u = 0; u < b.qtyDasar; u++) {
              stepCounter++;
              final currentDetails = itemDetailsInit
                  .map(
                    (orig) => TransaksiItemDetail(
                      item: orig.item,
                      batches: orig.batches,
                      qtyDireturPerBatch: Map<String, int>.from(
                        qtyReturned[orig.item.id] ?? const <String, int>{},
                      ),
                    ),
                  )
                  .toList();
              final currentTrxDetail = TransaksiDetail(
                transaksi: trx,
                infoFarmasi: detailInit.infoFarmasi,
                items: currentDetails,
                returList: List<ReturPenjualanDetail>.from(returHistory),
              );

              final stepRes = hitungNilaiReturPenjualan(
                detail: currentTrxDetail,
                aggregatedQty: <(String, String), int>{
                  (d.item.id, b.batchId): 1,
                },
              );
              final lineVal = stepRes.baris.single.nilaiReturItem;
              expect(lineVal, greaterThanOrEqualTo(0));
              expect(stepRes.totalNilaiRetur, lineVal);
              expect(
                stepRes.totalNilaiRetur,
                lessThanOrEqualTo(stepRes.sisaCapTransaksiSebelum),
              );

              valReturnedPerItem[d.item.id] =
                  (valReturnedPerItem[d.item.id] ?? 0) + lineVal;
              expect(
                valReturnedPerItem[d.item.id]!,
                lessThanOrEqualTo(alokasi[d.item.id]!),
              );

              cumulativeTotal += stepRes.totalNilaiRetur;
              expect(cumulativeTotal, lessThanOrEqualTo(sc.totalBayar));

              final byBatch = qtyReturned.putIfAbsent(
                d.item.id,
                () => <String, int>{},
              );
              byBatch[b.batchId] = (byBatch[b.batchId] ?? 0) + 1;

              returHistory.add(
                ReturPenjualanDetail(
                  retur: ReturPenjualan(
                    id: 'r-$sIdx-$stepCounter',
                    nomorRetur: 'RTR-$sIdx-$stepCounter',
                    transaksiId: trx.id,
                    waktuRetur: '2026-12-20 10:10:00',
                    alasanRetur: 'Bertahap',
                    totalNilaiRetur: stepRes.totalNilaiRetur,
                    createdAt: createdAt,
                  ),
                  items: <ReturPenjualanItem>[
                    ReturPenjualanItem(
                      id: 'ri-$sIdx-$stepCounter',
                      returPenjualanId: 'r-$sIdx-$stepCounter',
                      transaksiItemId: d.item.id,
                      batchId: b.batchId,
                      mutasiStokId: 'm-$sIdx-$stepCounter',
                      qtyDasar: 1,
                      nilaiReturItem: lineVal,
                    ),
                  ],
                ),
              );
            }
          }
        }

        expect(cumulativeTotal, sc.totalBayar);
        for (final item in domainItems) {
          expect(valReturnedPerItem[item.id] ?? 0, alokasi[item.id]);
        }
      }
    });

    test('Invarian SQLite: multi-satuan (faktor 10) + diskon_item + diskon_nota + pembulatan + lintas urutan retur', () async {
      final cfg = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(
        cfg.copyWith(pembulatanTunaiKelipatan: 500),
      );

      final obA = await seedObatMultiSatuan(
        id: 'o-qa-ms-a',
        sku: 'OBT-QMSA',
        nama: 'Obat Multi Satuan A',
        hargaDasar: 1000,
        hargaStrip: 9700,
        qtyStripMasuk: 10,
      );
      final obB = await seedObatMultiSatuan(
        id: 'o-qa-ms-b',
        sku: 'OBT-QMSB',
        nama: 'Obat Multi Satuan B',
        hargaDasar: 1000,
        hargaStrip: 7300,
        qtyStripMasuk: 10,
      );
      final stripA = obA.satuanList.firstWhere((s) => s.faktorKeDasar == 10);
      final stripB = obB.satuanList.firstWhere((s) => s.faktorKeDasar == 10);

      Future<TransaksiDetail> buatNotaIdentik(DateTime tgl) {
        nowClock = tgl;
        return trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: obA.obat,
              satuan: stripA,
              qtyInput: 2,
              diskonItem: 300, // 2*9700 - 300 = 19.100 (20 Tablet)
            ),
            CartItemRequest(
              obat: obB.obat,
              satuan: stripB,
              qtyInput: 3,
              diskonItem: 200, // 3*7300 - 200 = 21.700 (30 Tablet)
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          diskonNota: 5680, // 40.800 - 5.680 = 35.120 -> bulat turun -120 -> 35.000
          nominalDiterima: 40000,
          waktuTransaksiOverride: tgl,
        );
      }

      final tgl1 = DateTime(2026, 12, 20, 11, 0);
      final trx1 = await buatNotaIdentik(tgl1);
      expect(trx1.transaksi.subtotal, 40800);
      expect(trx1.transaksi.pembulatanNominal, -120);
      expect(trx1.transaksi.totalBayar, 35000);
      expect(trx1.items[0].item.qtyDasar, 20);
      expect(trx1.items[1].item.qtyDasar, 30);

      final tgl2 = DateTime(2026, 12, 21, 11, 0);
      final trx2 = await buatNotaIdentik(tgl2);
      expect(trx2.transaksi.totalBayar, 35000);

      // Nota 1: retur A bertahap (7 + 13 Tablet), lalu B bertahap (11 + 19 Tablet).
      await trxRepo.catatReturPenjualan(
        transaksiId: trx1.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx1.items[0].item.id,
            batchId: trx1.items[0].batches.single.batchId,
            qtyDasar: 7,
          ),
        ],
        alasanRetur: 'Nota 1 tahap A1',
        waktuReturOverride: tgl1.add(const Duration(minutes: 5)),
      );
      await trxRepo.catatReturPenjualan(
        transaksiId: trx1.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx1.items[0].item.id,
            batchId: trx1.items[0].batches.single.batchId,
            qtyDasar: 13,
          ),
        ],
        alasanRetur: 'Nota 1 tahap A2',
        waktuReturOverride: tgl1.add(const Duration(minutes: 10)),
      );
      await trxRepo.catatReturPenjualan(
        transaksiId: trx1.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx1.items[1].item.id,
            batchId: trx1.items[1].batches.single.batchId,
            qtyDasar: 11,
          ),
        ],
        alasanRetur: 'Nota 1 tahap B1',
        waktuReturOverride: tgl1.add(const Duration(minutes: 15)),
      );
      final done1 = await trxRepo.catatReturPenjualan(
        transaksiId: trx1.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx1.items[1].item.id,
            batchId: trx1.items[1].batches.single.batchId,
            qtyDasar: 19,
          ),
        ],
        alasanRetur: 'Nota 1 tahap B2',
        waktuReturOverride: tgl1.add(const Duration(minutes: 20)),
      );

      // Nota 2: urutan dibalik — retur B bertahap (11 + 19 Tablet), lalu A bertahap (7 + 13 Tablet).
      await trxRepo.catatReturPenjualan(
        transaksiId: trx2.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx2.items[1].item.id,
            batchId: trx2.items[1].batches.single.batchId,
            qtyDasar: 11,
          ),
        ],
        alasanRetur: 'Nota 2 tahap B1',
        waktuReturOverride: tgl2.add(const Duration(minutes: 5)),
      );
      await trxRepo.catatReturPenjualan(
        transaksiId: trx2.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx2.items[1].item.id,
            batchId: trx2.items[1].batches.single.batchId,
            qtyDasar: 19,
          ),
        ],
        alasanRetur: 'Nota 2 tahap B2',
        waktuReturOverride: tgl2.add(const Duration(minutes: 10)),
      );
      await trxRepo.catatReturPenjualan(
        transaksiId: trx2.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx2.items[0].item.id,
            batchId: trx2.items[0].batches.single.batchId,
            qtyDasar: 7,
          ),
        ],
        alasanRetur: 'Nota 2 tahap A1',
        waktuReturOverride: tgl2.add(const Duration(minutes: 15)),
      );
      final done2 = await trxRepo.catatReturPenjualan(
        transaksiId: trx2.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx2.items[0].item.id,
            batchId: trx2.items[0].batches.single.batchId,
            qtyDasar: 13,
          ),
        ],
        alasanRetur: 'Nota 2 tahap A2',
        waktuReturOverride: tgl2.add(const Duration(minutes: 20)),
      );

      Map<String, int> sumReturByObat(TransaksiDetail d) {
        final obatByItemId = <String, String>{
          for (final it in d.items) it.item.id: it.item.obatId,
        };
        final out = <String, int>{};
        for (final ret in d.returList) {
          final sumItems = ret.items.fold<int>(0, (s, r) => s + r.nilaiReturItem);
          expect(ret.retur.totalNilaiRetur, sumItems);
          for (final ri in ret.items) {
            final obatId = obatByItemId[ri.transaksiItemId]!;
            out[obatId] = (out[obatId] ?? 0) + ri.nilaiReturItem;
          }
        }
        return out;
      }

      expect(done1.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect(done2.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      final byObat1 = sumReturByObat(done1);
      final byObat2 = sumReturByObat(done2);
      expect(byObat1, equals(byObat2));
      expect(byObat1.values.fold<int>(0, (s, v) => s + v), 35000);

      final ring1 = await trxRepo.getRingkasanHarian(tanggal: tgl1);
      final ring2 = await trxRepo.getRingkasanHarian(tanggal: tgl2);
      expect(ring1.totalOmzetBersih, 0);
      expect(ring1.totalTunai, 0);
      expect(ring2.totalOmzetBersih, 0);
      expect(ring2.totalTunai, 0);
    });

    test('Invarian SQLite: diskon nota 100% (total_bayar == 0) & duplikat baris dalam satu panggilan retur', () async {
      final ob = await seedObatMultiSatuan(
        id: 'o-qa-100',
        sku: 'OBT-Q100',
        nama: 'Obat Diskon 100 & Duplikat',
        hargaDasar: 2000,
        hargaStrip: 20000,
        qtyStripMasuk: 10,
      );
      final satTab = ob.satuanList.firstWhere((s) => s.faktorKeDasar == 1);

      // Sub-kasus A: Diskon nota 100% (total_bayar == 0).
      final tglFree = DateTime(2026, 12, 22, 10, 0);
      nowClock = tglFree;
      final trxFree = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ob.obat,
            satuan: satTab,
            qtyInput: 10,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 20000,
        nominalDiterima: 0,
        waktuTransaksiOverride: tglFree,
      );
      expect(trxFree.transaksi.totalBayar, 0);

      final itemFree = trxFree.items.single;
      final retFree1 = await trxRepo.catatReturPenjualan(
        transaksiId: trxFree.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemFree.item.id,
            batchId: itemFree.batches.single.batchId,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Retur parsial diskon 100%',
        waktuReturOverride: tglFree.add(const Duration(minutes: 5)),
      );
      expect(retFree1.returList.first.retur.totalNilaiRetur, 0);
      expect(retFree1.transaksi.statusTransaksi, StatusTransaksi.returSebagian);

      final retFree2 = await trxRepo.catatReturPenjualan(
        transaksiId: trxFree.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemFree.item.id,
            batchId: itemFree.batches.single.batchId,
            qtyDasar: 7,
          ),
        ],
        alasanRetur: 'Retur sisa diskon 100%',
        waktuReturOverride: tglFree.add(const Duration(minutes: 10)),
      );
      expect(retFree2.returList.first.retur.totalNilaiRetur, 0);
      expect(retFree2.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect((await obatRepo.getObatSummary(ob.obat.id))!.totalStokKarantina, 10);

      final ringFree = await trxRepo.getRingkasanHarian(tanggal: tglFree);
      expect(ringFree.totalOmzetKotor, 0);
      expect(ringFree.totalReturHariIni, 0);
      expect(ringFree.totalOmzetBersih, 0);

      // Sub-kasus B: Duplikat baris (transaksiItemId, batchId) dalam satu panggilan.
      final tglDup = DateTime(2026, 12, 23, 10, 0);
      nowClock = tglDup;
      final trxDup = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ob.obat,
            satuan: satTab,
            qtyInput: 10,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 5000,
        nominalDiterima: 15000,
        waktuTransaksiOverride: tglDup,
      );
      final itemDup = trxDup.items.single;
      final batchDup = itemDup.batches.single.batchId;

      final retDup1 = await trxRepo.catatReturPenjualan(
        transaksiId: trxDup.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemDup.item.id,
            batchId: batchDup,
            qtyDasar: 2,
          ),
          ReturItemRequest(
            transaksiItemId: itemDup.item.id,
            batchId: batchDup,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Duplikat baris 2+2=4',
        waktuReturOverride: tglDup.add(const Duration(minutes: 5)),
      );
      expect(retDup1.returList.first.items.length, 1);
      expect(retDup1.returList.first.items.single.qtyDasar, 4);
      expect(retDup1.returList.first.retur.totalNilaiRetur, 6000);

      final retDup2 = await trxRepo.catatReturPenjualan(
        transaksiId: trxDup.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemDup.item.id,
            batchId: batchDup,
            qtyDasar: 2,
          ),
          ReturItemRequest(
            transaksiItemId: itemDup.item.id,
            batchId: batchDup,
            qtyDasar: 4,
          ),
        ],
        alasanRetur: 'Duplikat baris sisa 2+4=6',
        waktuReturOverride: tglDup.add(const Duration(minutes: 10)),
      );
      expect(retDup2.returList.first.retur.totalNilaiRetur, 9000);
      expect(retDup2.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      final totalDupRefund = retDup2.returList.fold<int>(
        0,
        (s, r) => s + r.retur.totalNilaiRetur,
      );
      expect(totalDupRefund, 15000);
      expect((await trxRepo.getRingkasanHarian(tanggal: tglDup)).totalOmzetBersih, 0);
    });
  });
}
