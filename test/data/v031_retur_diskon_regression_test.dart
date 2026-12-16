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
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  var nowClock = DateTime(2026, 12, 10, 10, 0);

  setUp(() async {
    nowClock = DateTime(2026, 12, 10, 10, 0);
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

  Future<ObatWithSatuan> seedObatDanStok({
    required String id,
    required String sku,
    required String nama,
    required int hargaJual,
    List<({String batch, String ed, int qty})> batches = const <({
      String batch,
      String ed,
      int qty,
    })>[],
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
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: hargaJual ~/ 2,
      createdAt: nowClock.toIso8601String(),
      updatedAt: nowClock.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-tab',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaJual,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    for (final b in batches) {
      await stokRepo.catatStokMasuk(
        obatId: id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: b.batch,
        tanggalEdInput: b.ed,
        satuan: sat,
        qtyInput: b.qty,
        hargaBeliSatuanInput: hargaJual ~/ 2,
      );
    }
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Regresi Hotfix v0.3.1+4 — Alokasi Diskon Nota, Pembulatan & Cap Retur', () {
    test('Invarian kontrak: skema terkini & subtotal_item simpanPenjualan tetap gross - diskon_item', () async {
      expect(await appDb.db.getVersion(), AppDatabase.schemaVersion);
      final ob = await seedObatDanStok(
        id: 'o-contract',
        sku: 'OBT-C01',
        nama: 'Paracetamol Kontrak',
        hargaJual: 2000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-C01', ed: '12/2028', qty: 20),
        ],
      );

      final detail = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ob.obat,
            satuan: ob.satuanList.first,
            qtyInput: 5,
            diskonItem: 500,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 1500,
        nominalDiterima: 10000,
      );

      expect(detail.items.single.item.subtotalItem, 5 * 2000 - 500);
      expect(detail.transaksi.subtotal, 9500);
      expect(detail.transaksi.diskonNota, 1500);
      expect(detail.transaksi.totalBayar, 8000);
    });

    test('Kasus 1: Nota 1 item dengan diskon_nota > 0 — retur sebagian, retur penuh, & getRingkasanHarian bersih 0', () async {
      final tgl = DateTime(2026, 12, 10, 11, 0);
      nowClock = tgl;
      final ob = await seedObatDanStok(
        id: 'o-k1',
        sku: 'OBT-K1',
        nama: 'Vitamin C 500 mg',
        hargaJual: 2000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-K1', ed: '12/2028', qty: 20),
        ],
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ob.obat,
            satuan: ob.satuanList.first,
            qtyInput: 10,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 5000,
        nominalDiterima: 15000,
        waktuTransaksiOverride: tgl,
      );
      expect(trx.transaksi.totalBayar, 15000);

      final itemId = trx.items.single.item.id;
      final batchId = trx.items.single.batches.single.batchId;

      final ret1 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemId,
            batchId: batchId,
            qtyDasar: 4,
          ),
        ],
        alasanRetur: 'Retur sebagian 4 tablet',
        waktuReturOverride: tgl,
      );
      expect(ret1.returList.first.retur.totalNilaiRetur, 6000);
      expect(ret1.transaksi.statusTransaksi, StatusTransaksi.returSebagian);

      final ret2 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemId,
            batchId: batchId,
            qtyDasar: 6,
          ),
        ],
        alasanRetur: 'Retur sisa 6 tablet',
        waktuReturOverride: tgl,
      );
      expect(ret2.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      final totalRefund = ret2.returList.fold<int>(
        0,
        (s, r) => s + r.retur.totalNilaiRetur,
      );
      expect(totalRefund, trx.transaksi.totalBayar);

      final ringkasan = await trxRepo.getRingkasanHarian(tanggal: tgl);
      expect(ringkasan.totalOmzetKotor, 15000);
      expect(ringkasan.totalReturHariIni, 15000);
      expect(ringkasan.totalOmzetBersih, 0);
    });

    test('Kasus 2: Multi-item diskon_nota besar & angka tak habis dibagi — tidak melebihi alokasi item atau total_bayar', () async {
      final tgl = DateTime(2026, 12, 11, 11, 0);
      nowClock = tgl;
      final obA = await seedObatDanStok(
        id: 'o-k2a',
        sku: 'OBT-K2A',
        nama: 'Obat K2A',
        hargaJual: 10000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-K2A', ed: '12/2028', qty: 10),
        ],
      );
      final obB = await seedObatDanStok(
        id: 'o-k2b',
        sku: 'OBT-K2B',
        nama: 'Obat K2B',
        hargaJual: 10000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-K2B', ed: '12/2028', qty: 10),
        ],
      );
      final obC = await seedObatDanStok(
        id: 'o-k2c',
        sku: 'OBT-K2C',
        nama: 'Obat K2C',
        hargaJual: 10000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-K2C', ed: '12/2028', qty: 10),
        ],
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obA.obat,
            satuan: obA.satuanList.first,
            qtyInput: 3,
          ),
          CartItemRequest(
            obat: obB.obat,
            satuan: obB.satuanList.first,
            qtyInput: 3,
          ),
          CartItemRequest(
            obat: obC.obat,
            satuan: obC.satuanList.first,
            qtyInput: 3,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.qris,
        diskonNota: 65000,
        waktuTransaksiOverride: tgl,
      );
      expect(trx.transaksi.subtotal, 90000);
      expect(trx.transaksi.totalBayar, 25000);

      final alokasi = hitungAlokasiNetoPerItem(
        transaksi: trx.transaksi,
        items: trx.items.map((d) => d.item).toList(),
      );
      final itemA = trx.items[0];
      final itemB = trx.items[1];
      final itemC = trx.items[2];
      expect(alokasi[itemA.item.id], 8334);
      expect(alokasi[itemB.item.id], 8333);
      expect(alokasi[itemC.item.id], 8333);

      // Retur parsial A (1 unit) dan B (2 unit).
      final ret1 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemA.item.id,
            batchId: itemA.batches.single.batchId,
            qtyDasar: 1,
          ),
          ReturItemRequest(
            transaksiItemId: itemB.item.id,
            batchId: itemB.batches.single.batchId,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur parsial A dan B',
        waktuReturOverride: tgl,
      );
      expect(ret1.returList.first.items[0].nilaiReturItem, 2778);
      expect(ret1.returList.first.items[1].nilaiReturItem, 5555);
      expect(ret1.returList.first.items[0].nilaiReturItem, lessThanOrEqualTo(alokasi[itemA.item.id]!));
      expect(ret1.returList.first.items[1].nilaiReturItem, lessThanOrEqualTo(alokasi[itemB.item.id]!));

      // Retur sisa hingga penuh.
      final ret2 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemA.item.id,
            batchId: itemA.batches.single.batchId,
            qtyDasar: 2,
          ),
          ReturItemRequest(
            transaksiItemId: itemB.item.id,
            batchId: itemB.batches.single.batchId,
            qtyDasar: 1,
          ),
          ReturItemRequest(
            transaksiItemId: itemC.item.id,
            batchId: itemC.batches.single.batchId,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Retur sisa penuh',
        waktuReturOverride: tgl,
      );
      expect(ret2.transaksi.statusTransaksi, StatusTransaksi.returPenuh);

      final sumPerItem = <String, int>{};
      var totalRefund = 0;
      for (final r in ret2.returList) {
        totalRefund += r.retur.totalNilaiRetur;
        for (final ri in r.items) {
          sumPerItem[ri.transaksiItemId] =
              (sumPerItem[ri.transaksiItemId] ?? 0) + ri.nilaiReturItem;
        }
      }
      expect(sumPerItem[itemA.item.id], alokasi[itemA.item.id]);
      expect(sumPerItem[itemB.item.id], alokasi[itemB.item.id]);
      expect(sumPerItem[itemC.item.id], alokasi[itemC.item.id]);
      expect(totalRefund, trx.transaksi.totalBayar);
      expect((await trxRepo.getRingkasanHarian(tanggal: tgl)).totalOmzetBersih, 0);
    });

    test('Kasus 3: Pembulatan tunai turun (< 0) dan pembulatan naik (> 0) — retur penuh == total_bayar', () async {
      final cfg = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(
        cfg.copyWith(pembulatanTunaiKelipatan: 500),
      );

      // Sub-kasus pembulatan turun: 3 x 1.040 = 3.120 -> -120 -> totalBayar 3.000.
      final tglDown = DateTime(2026, 12, 12, 10, 0);
      nowClock = tglDown;
      final obDown = await seedObatDanStok(
        id: 'o-k3-down',
        sku: 'OBT-K3D',
        nama: 'Obat Bulat Turun',
        hargaJual: 1040,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-K3D', ed: '12/2028', qty: 10),
        ],
      );
      final trxDown = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obDown.obat,
            satuan: obDown.satuanList.first,
            qtyInput: 3,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 5000,
        waktuTransaksiOverride: tglDown,
      );
      expect(trxDown.transaksi.subtotal, 3120);
      expect(trxDown.transaksi.pembulatanNominal, -120);
      expect(trxDown.transaksi.totalBayar, 3000);

      final retDown = await trxRepo.catatReturPenjualan(
        transaksiId: trxDown.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trxDown.items.single.item.id,
            batchId: trxDown.items.single.batches.single.batchId,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Retur penuh bulat turun',
        waktuReturOverride: tglDown,
      );
      expect(retDown.returList.single.retur.totalNilaiRetur, 3000);
      expect(retDown.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect((await trxRepo.getRingkasanHarian(tanggal: tglDown)).totalOmzetBersih, 0);

      // Sub-kasus pembulatan naik: 3 x 1.110 = 3.330 -> +170 -> totalBayar 3.500.
      final tglUp = DateTime(2026, 12, 13, 10, 0);
      nowClock = tglUp;
      final obUp = await seedObatDanStok(
        id: 'o-k3-up',
        sku: 'OBT-K3U',
        nama: 'Obat Bulat Naik',
        hargaJual: 1110,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-K3U', ed: '12/2028', qty: 10),
        ],
      );
      final trxUp = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obUp.obat,
            satuan: obUp.satuanList.first,
            qtyInput: 3,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 5000,
        waktuTransaksiOverride: tglUp,
      );
      expect(trxUp.transaksi.subtotal, 3330);
      expect(trxUp.transaksi.pembulatanNominal, 170);
      expect(trxUp.transaksi.totalBayar, 3500);

      final retUp = await trxRepo.catatReturPenjualan(
        transaksiId: trxUp.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trxUp.items.single.item.id,
            batchId: trxUp.items.single.batches.single.batchId,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Retur penuh bulat naik',
        waktuReturOverride: tglUp,
      );
      expect(retUp.returList.single.retur.totalNilaiRetur, 3500);
      expect(retUp.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect((await trxRepo.getRingkasanHarian(tanggal: tglUp)).totalOmzetBersih, 0);
    });

    test('Kasus 4: Retur sebagian bertahap (multi-panggilan & multi-batch FEFO) hingga penuh', () async {
      final tgl = DateTime(2026, 12, 14, 10, 0);
      nowClock = tgl;
      final obX = await seedObatDanStok(
        id: 'o-k4x',
        sku: 'OBT-K4X',
        nama: 'Obat Multi Batch',
        hargaJual: 1500,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-M1', ed: '03/2027', qty: 4),
          (batch: 'B-M2', ed: '09/2027', qty: 6),
        ],
      );
      final obY = await seedObatDanStok(
        id: 'o-k4y',
        sku: 'OBT-K4Y',
        nama: 'Obat Pendamping',
        hargaJual: 2000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-Y1', ed: '12/2028', qty: 5),
        ],
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obX.obat,
            satuan: obX.satuanList.first,
            qtyInput: 7,
          ),
          CartItemRequest(
            obat: obY.obat,
            satuan: obY.satuanList.first,
            qtyInput: 3,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.transfer,
        diskonNota: 4000,
        waktuTransaksiOverride: tgl,
      );
      expect(trx.transaksi.subtotal, 16500);
      expect(trx.transaksi.totalBayar, 12500);

      final itemX = trx.items[0];
      final itemY = trx.items[1];
      expect(itemX.batches.length, 2);
      final bM1 = itemX.batches[0].batchId;
      final bM2 = itemX.batches[1].batchId;
      final bY1 = itemY.batches.single.batchId;

      final step1 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemX.item.id,
            batchId: bM1,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Tahap 1',
        waktuReturOverride: tgl,
      );
      expect(step1.returList.first.retur.totalNilaiRetur, greaterThanOrEqualTo(0));
      expect(step1.transaksi.statusTransaksi, StatusTransaksi.returSebagian);

      final step2 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemX.item.id,
            batchId: bM1,
            qtyDasar: 2,
          ),
          ReturItemRequest(
            transaksiItemId: itemX.item.id,
            batchId: bM2,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Tahap 2',
        waktuReturOverride: tgl,
      );
      expect(step2.returList.first.retur.totalNilaiRetur, greaterThanOrEqualTo(0));
      expect(step2.transaksi.statusTransaksi, StatusTransaksi.returSebagian);

      final step3 = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemX.item.id,
            batchId: bM2,
            qtyDasar: 2,
          ),
          ReturItemRequest(
            transaksiItemId: itemY.item.id,
            batchId: bY1,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Tahap 3 penuh',
        waktuReturOverride: tgl,
      );
      expect(step3.transaksi.statusTransaksi, StatusTransaksi.returPenuh);

      final totalRefund = step3.returList.fold<int>(
        0,
        (s, r) => s + r.retur.totalNilaiRetur,
      );
      expect(totalRefund, trx.transaksi.totalBayar);

      final sumX = await obatRepo.getObatSummary(obX.obat.id, hariIni: tgl);
      final sumY = await obatRepo.getObatSummary(obY.obat.id, hariIni: tgl);
      expect(sumX!.totalStokKarantina, 7);
      expect(sumX.totalStokLayakJual, 3);
      expect(sumY!.totalStokKarantina, 3);
      expect(sumY.totalStokLayakJual, 2);
    });

    test('Kasus 5a & 5b: Nota lama yang sudah pernah over-refund tetap konsisten, tidak negatif, dan patuh cap dua lapis', () async {
      // Sub-kasus 5a: over-refund parsial pada item A (12.000 > alokasi 10.000), total masih < total_bayar (20.000).
      final tgl5a = DateTime(2026, 12, 15, 10, 0);
      nowClock = tgl5a;
      final ob5aA = await seedObatDanStok(
        id: 'o-5aa',
        sku: 'OBT-5AA',
        nama: 'Obat Legacy 5a A',
        hargaJual: 5000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-5AA', ed: '12/2028', qty: 10),
        ],
      );
      final ob5aB = await seedObatDanStok(
        id: 'o-5ab',
        sku: 'OBT-5AB',
        nama: 'Obat Legacy 5a B',
        hargaJual: 5000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-5AB', ed: '12/2028', qty: 10),
        ],
      );

      final trx5a = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ob5aA.obat,
            satuan: ob5aA.satuanList.first,
            qtyInput: 3,
          ),
          CartItemRequest(
            obat: ob5aB.obat,
            satuan: ob5aB.satuanList.first,
            qtyInput: 3,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 10000,
        nominalDiterima: 20000,
        waktuTransaksiOverride: tgl5a,
      );
      final item5aA = trx5a.items[0];
      final item5aB = trx5a.items[1];
      final batch5aA = item5aA.batches.single.batchId;
      final batch5aB = item5aB.batches.single.batchId;

      // Sisipkan data historis retur buggy: 1 unit A diretur dengan nilai 12.000 (> alokasi neto A 10.000).
      await appDb.db.transaction((txn) async {
        await txn.rawInsert('''
          INSERT INTO mutasi_stok (
            id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
            tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
            efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
            faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
            saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
          ) VALUES (
            'm-buggy-5a', '2026-12-15 10:05:00', ?, ?, 'B-5AA', '2028-12-31',
            'retur_pelanggan_karantina', 1, 0, 0, 1, 'Tablet', 1, 1, 2500, 7, 7,
            'retur_penjualan', 'RTR-OLD-5A', 'Owner'
          )
        ''', <Object?>[ob5aA.obat.id, batch5aA]);
        await txn.rawInsert('''
          INSERT INTO retur_penjualan (
            id, nomor_retur, transaksi_id, waktu_retur, alasan_retur,
            total_nilai_retur, metode_refund, petugas, created_at
          ) VALUES (
            'ret-old-5a', 'RTR-OLD-5A', ?, '2026-12-15 10:05:00', 'Retur buggy v0.3.0',
            12000, 'tunai', 'Owner', '2026-12-15T10:05:00Z'
          )
        ''', <Object?>[trx5a.transaksi.id]);
        await txn.rawInsert('''
          INSERT INTO retur_penjualan_item (
            id, retur_penjualan_id, transaksi_item_id, batch_id,
            mutasi_stok_id, qty_dasar, nilai_retur_item
          ) VALUES (
            'ri-old-5a', 'ret-old-5a', ?, ?, 'm-buggy-5a', 1, 12000
          )
        ''', <Object?>[item5aA.item.id, batch5aA]);
        await txn.update(
          'transaksi',
          <String, Object?>{'status_transaksi': StatusTransaksi.returSebagian.dbValue},
          where: 'id = ?',
          whereArgs: <Object?>[trx5a.transaksi.id],
        );
      });

      // Retur sisa 2 unit item A -> Rp 0 (tidak negatif), stok karantina A naik jadi 3.
      final afterA = await trxRepo.catatReturPenjualan(
        transaksiId: trx5a.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item5aA.item.id,
            batchId: batch5aA,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur sisa A pasca over-refund',
        waktuReturOverride: tgl5a.add(const Duration(minutes: 10)),
      );
      expect(afterA.returList.first.retur.totalNilaiRetur, 0);
      expect(afterA.returList.first.items.single.nilaiReturItem, 0);
      expect(afterA.transaksi.statusTransaksi, StatusTransaksi.returSebagian);

      // Retur penuh 3 unit item B -> dibatasi sisa cap transaksi 20.000 - 12.000 = 8.000 (< alokasi B 10.000).
      final afterB = await trxRepo.catatReturPenjualan(
        transaksiId: trx5a.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item5aB.item.id,
            batchId: batch5aB,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Retur B dibatasi sisa cap nota',
        waktuReturOverride: tgl5a.add(const Duration(minutes: 20)),
      );
      expect(afterB.returList.first.retur.totalNilaiRetur, 8000);
      expect(afterB.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      final total5a = afterB.returList.fold<int>(
        0,
        (s, r) => s + r.retur.totalNilaiRetur,
      );
      expect(total5a, trx5a.transaksi.totalBayar);
      expect((await obatRepo.getObatSummary(ob5aA.obat.id))!.totalStokKarantina, 3);
      expect((await obatRepo.getObatSummary(ob5aB.obat.id))!.totalStokKarantina, 3);

      // Sub-kasus 5b: over-refund melampaui total_bayar (30.000 > 20.000).
      final tgl5b = DateTime(2026, 12, 16, 10, 0);
      nowClock = tgl5b;
      final ob5bA = await seedObatDanStok(
        id: 'o-5ba',
        sku: 'OBT-5BA',
        nama: 'Obat Legacy 5b A',
        hargaJual: 10000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-5BA', ed: '12/2028', qty: 10),
        ],
      );
      final ob5bB = await seedObatDanStok(
        id: 'o-5bb',
        sku: 'OBT-5BB',
        nama: 'Obat Legacy 5b B',
        hargaJual: 10000,
        batches: <({String batch, String ed, int qty})>[
          (batch: 'B-5BB', ed: '12/2028', qty: 10),
        ],
      );
      final trx5b = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ob5bA.obat,
            satuan: ob5bA.satuanList.first,
            qtyInput: 3,
          ),
          CartItemRequest(
            obat: ob5bB.obat,
            satuan: ob5bB.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 30000,
        nominalDiterima: 20000,
        waktuTransaksiOverride: tgl5b,
      );
      final item5bA = trx5b.items[0];
      final item5bB = trx5b.items[1];
      final batch5bA = item5bA.batches.single.batchId;
      final batch5bB = item5bB.batches.single.batchId;

      await appDb.db.transaction((txn) async {
        await txn.rawInsert('''
          INSERT INTO mutasi_stok (
            id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
            tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
            efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
            faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
            saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
          ) VALUES (
            'm-buggy-5b-a', '2026-12-16 10:05:00', ?, ?, 'B-5BA', '2028-12-31',
            'retur_pelanggan_karantina', 2, 0, 0, 2, 'Tablet', 2, 1, 5000, 7, 7,
            'retur_penjualan', 'RTR-OLD-5B', 'Owner'
          )
        ''', <Object?>[ob5bA.obat.id, batch5bA]);
        await txn.rawInsert('''
          INSERT INTO mutasi_stok (
            id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
            tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
            efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
            faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
            saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
          ) VALUES (
            'm-buggy-5b-b', '2026-12-16 10:05:00', ?, ?, 'B-5BB', '2028-12-31',
            'retur_pelanggan_karantina', 1, 0, 0, 1, 'Tablet', 1, 1, 5000, 8, 8,
            'retur_penjualan', 'RTR-OLD-5B', 'Owner'
          )
        ''', <Object?>[ob5bB.obat.id, batch5bB]);
        await txn.rawInsert('''
          INSERT INTO retur_penjualan (
            id, nomor_retur, transaksi_id, waktu_retur, alasan_retur,
            total_nilai_retur, metode_refund, petugas, created_at
          ) VALUES (
            'ret-old-5b', 'RTR-OLD-5B', ?, '2026-12-16 10:05:00', 'Over-refund melampaui total bayar',
            30000, 'tunai', 'Owner', '2026-12-16T10:05:00Z'
          )
        ''', <Object?>[trx5b.transaksi.id]);
        await txn.rawInsert('''
          INSERT INTO retur_penjualan_item (
            id, retur_penjualan_id, transaksi_item_id, batch_id,
            mutasi_stok_id, qty_dasar, nilai_retur_item
          ) VALUES (
            'ri-old-5b-a', 'ret-old-5b', ?, ?, 'm-buggy-5b-a', 2, 20000
          )
        ''', <Object?>[item5bA.item.id, batch5bA]);
        await txn.rawInsert('''
          INSERT INTO retur_penjualan_item (
            id, retur_penjualan_id, transaksi_item_id, batch_id,
            mutasi_stok_id, qty_dasar, nilai_retur_item
          ) VALUES (
            'ri-old-5b-b', 'ret-old-5b', ?, ?, 'm-buggy-5b-b', 1, 10000
          )
        ''', <Object?>[item5bB.item.id, batch5bB]);
        await txn.update(
          'transaksi',
          <String, Object?>{'status_transaksi': StatusTransaksi.returSebagian.dbValue},
          where: 'id = ?',
          whereArgs: <Object?>[trx5b.transaksi.id],
        );
      });

      final final5b = await trxRepo.catatReturPenjualan(
        transaksiId: trx5b.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item5bA.item.id,
            batchId: batch5bA,
            qtyDasar: 1,
          ),
          ReturItemRequest(
            transaksiItemId: item5bB.item.id,
            batchId: batch5bB,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Retur sisa pasca over-refund total',
        waktuReturOverride: tgl5b.add(const Duration(minutes: 10)),
      );
      expect(final5b.returList.first.retur.totalNilaiRetur, 0);
      for (final ri in final5b.returList.first.items) {
        expect(ri.nilaiReturItem, 0);
      }
      expect(final5b.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect((await obatRepo.getObatSummary(ob5bA.obat.id))!.totalStokKarantina, 3);
      expect((await obatRepo.getObatSummary(ob5bA.obat.id))!.totalStokLayakJual, 7);
      expect((await obatRepo.getObatSummary(ob5bB.obat.id))!.totalStokKarantina, 2);
      expect((await obatRepo.getObatSummary(ob5bB.obat.id))!.totalStokLayakJual, 8);
    });
  });
}
