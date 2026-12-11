import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pembayaran_calculator.dart';
import 'package:apotek_app/domain/utils/pembelian_calculator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Regresi v0.6.2: HPP mode PKP memakai DPP per unit (hpp_tanpa_ppn) dari
/// alur pembelian, bukan harga beli termasuk PPN. Mode non-PKP tidak berubah.
void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 12, 6, 10, 0);

  group('Kalkulator HPP: pemisahan DPP dan PPN per unit', () {
    test('PKP: hpp = hppTanpaPpn + ppnSatuanDasar per unit', () {
      final calc = hitungFakturDanHpp(
        items: <HppItemInput>[
          const HppItemInput(
            qtyBeliInput: 1000,
            faktorKonversi: 1,
            hargaBeliSatuan: 1000,
            ppnMasukanItem: 110000,
          ),
        ],
      );
      final item = calc.items.single;
      expect(item.hppSatuanDasar, 1110);
      expect(item.hppSatuanDasarTanpaPpn, 1000);
      expect(item.ppnSatuanDasar, 110);
      expect(
        item.hppSatuanDasarTanpaPpn + item.ppnSatuanDasar,
        item.hppSatuanDasar,
        reason: 'identitas per unit harus eksak',
      );
    });

    test('Pembulatan tidak pecah: identitas tetap berlaku', () {
      final calc = hitungFakturDanHpp(
        items: <HppItemInput>[
          const HppItemInput(
            qtyBeliInput: 3,
            faktorKonversi: 1,
            hargaBeliSatuan: 100,
            ppnMasukanItem: 11,
          ),
        ],
      );
      final item = calc.items.single;
      expect(item.hppSatuanDasar, 104);
      expect(item.hppSatuanDasarTanpaPpn + item.ppnSatuanDasar, 104);
      expect(item.hppSatuanDasarTanpaPpn, 100);
      expect(item.ppnSatuanDasar, 4);
    });

    test('Non-PKP (tanpa PPN masukan): hppTanpaPpn == hppSatuanDasar', () {
      final calc = hitungFakturDanHpp(
        items: <HppItemInput>[
          const HppItemInput(
            qtyBeliInput: 10,
            faktorKonversi: 1,
            hargaBeliSatuan: 5000,
          ),
        ],
      );
      final item = calc.items.single;
      expect(item.hppSatuanDasar, 5000);
      expect(item.hppSatuanDasarTanpaPpn, 5000);
      expect(item.ppnSatuanDasar, 0);
    });

    test('Diskon faktur dialokasikan proporsional ke DPP dan PPN per unit', () {
      final calc = hitungFakturDanHpp(
        items: <HppItemInput>[
          const HppItemInput(
            qtyBeliInput: 2,
            faktorKonversi: 1,
            hargaBeliSatuan: 1000,
            ppnMasukanItem: 220,
          ),
        ],
        diskonFaktur: 110,
      );
      final item = calc.items.single;
      // Biaya bersih = (2000 + 220) - 110 = 2110 -> hpp 1055/unit;
      // DPP bersih = 2110 - 220 = 1890 -> 945/unit; PPN/unit 110.
      expect(item.hppSatuanDasar, 1055);
      expect(item.hppSatuanDasarTanpaPpn, 945);
      expect(item.ppnSatuanDasar, 110);
    });
  });

  group('End-to-end PKP: HPP jual memakai DPP per unit dari batch', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late PengaturanRepository pengaturanRepo;
    late TransaksiRepository trxRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );
      final pengaturan = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: true));
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-v062',
          kodeSupplier: 'SUP-V062',
          namaSupplier: 'PT PBF V062',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat({
      required String idSuffix,
      required int hargaJual,
    }) async {
      final obat = Obat(
        id: 'obat-$idSuffix',
        kodeSku: 'OBT-${idSuffix.toUpperCase()}',
        namaObat: 'Obat V062 $idSuffix',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: hargaJual,
        hargaBeliReferensi: 1000,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      final satuan = SatuanObat(
        id: 'obat-$idSuffix-s1',
        obatId: 'obat-$idSuffix',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: hargaJual,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(obat.id))!;
    }

    Future<void> beli({
      required ObatWithSatuan obat,
      required String nomorFaktur,
      required int qty,
      required int hargaBeliSatuan,
      required int ppnMasukanItem,
    }) async {
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: nomorFaktur,
        supplierId: 'sup-v062',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        tanggalJatuhTempoInput: '2026-12-31',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            nomorBatch: 'B-V062',
            tanggalEdInput: '12/2028',
            qtyBeliInput: qty,
            hargaBeliSatuan: hargaBeliSatuan,
            ppnMasukanItem: ppnMasukanItem,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(draft.pembelian.id);
    }

    Future<Map<String, List<int>>> saldoAkun() async {
      final rows = await appDb.db.rawQuery('''
        SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit
        FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
      ''');
      final saldo = <String, List<int>>{};
      for (final row in rows) {
        final kode = row['kode'] as String;
        final s = saldo.putIfAbsent(kode, () => <int>[0, 0]);
        s[0] += (row['debit'] as int?) ?? 0;
        s[1] += (row['kredit'] as int?) ?? 0;
      }
      return saldo;
    }

    test(
      'Beli 1000 unit (DPP 1.000.000 + PPN 110.000), jual habis: '
      'HPP 1.000/unit, Persediaan nol, PPN Masukan tetap 110.000',
      () async {
        final obat = await buatObat(idSuffix: 'e2e', hargaJual: 1100);
        await beli(
          obat: obat,
          nomorFaktur: 'FAK-V062-E2E',
          qty: 1000,
          hargaBeliSatuan: 1000,
          ppnMasukanItem: 110000,
        );

        final batch = (await appDb.db.query(
          'batch_obat',
          where: 'obat_id = ?',
          whereArgs: <Object?>[obat.obat.id],
        ))
            .single;
        expect(batch['harga_beli_satuan_dasar'], 1110);
        expect(batch['hpp_tanpa_ppn'], 1000);
        expect(batch['ppn_satuan_dasar'], 110);

        final detail = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: obat.obat,
              satuan: obat.satuanList.first,
              qtyInput: 1000,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 1210000,
          pajakNominal: 110000,
        );
        expect(detail.transaksi.totalBayar, 1210000);

        final hpp = (await appDb.db.query(
          'jurnal',
          where: 'tipe_sumber = ?',
          whereArgs: <Object?>['hpp_penjualan'],
        ))
            .single;
        expect(hpp['total_debit'], 1000000,
            reason: 'HPP PKP = DPP 1.000/unit tanpa PPN');

        final saldo = await saldoAkun();
        expect(saldo['1-1300'], <int>[1000000, 1000000],
            reason: 'Persediaan balik nol setelah seluruh stok terjual');
        expect(saldo['1-1400'], <int>[110000, 0],
            reason: 'PPN Masukan tidak tersentuh penjualan');
        expect(saldo['5-1000'], <int>[1000000, 0]);

        for (final j in await appDb.db.query('jurnal')) {
          expect(j['total_debit'], j['total_kredit']);
        }
      },
    );

    test('Retur PKP membalik HPP senilai DPP per unit', () async {
      final obat = await buatObat(idSuffix: 'retur', hargaJual: 1100);
      await beli(
        obat: obat,
        nomorFaktur: 'FAK-V062-RETUR',
        qty: 100,
        hargaBeliSatuan: 1000,
        ppnMasukanItem: 11000,
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 100,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 121000,
        pajakNominal: 11000,
      );
      final item = trx.items.single;
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item.item.id,
            batchId: item.batches.first.batchId,
            qtyDasar: 100,
          ),
        ],
        alasanRetur: 'Retur penuh v062',
      );

      final hpp = (await appDb.db.query(
        'jurnal',
        where: 'tipe_sumber = ?',
        whereArgs: <Object?>['hpp_retur'],
      ))
          .single;
      expect(hpp['total_debit'], 100000,
          reason: 'HPP retur PKP = DPP 1.000/unit x 100');
      final saldo = await saldoAkun();
      expect(saldo['5-1000'], <int>[100000, 100000]);
    });
  });

  group('PPN Keluaran kasir mode PKP: pecah subtotal harga termasuk PPN', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late PengaturanRepository pengaturanRepo;
    late TransaksiRepository trxRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );
      final pengaturan = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: true));
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-v062',
          kodeSupplier: 'SUP-V062',
          namaSupplier: 'PT PBF V062',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat({
      required String idSuffix,
      required int hargaJual,
    }) async {
      final obat = Obat(
        id: 'obat-$idSuffix',
        kodeSku: 'OBT-${idSuffix.toUpperCase()}',
        namaObat: 'Obat V062 $idSuffix',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: hargaJual,
        hargaBeliReferensi: 1000,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      final satuan = SatuanObat(
        id: 'obat-$idSuffix-s1',
        obatId: 'obat-$idSuffix',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: hargaJual,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(obat.id))!;
    }

    Future<void> beli({
      required ObatWithSatuan obat,
      required String nomorFaktur,
      required int qty,
    }) async {
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: nomorFaktur,
        supplierId: 'sup-v062',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        tanggalJatuhTempoInput: '2026-12-31',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            nomorBatch: 'B-V062',
            tanggalEdInput: '12/2028',
            qtyBeliInput: qty,
            hargaBeliSatuan: 1000,
            ppnMasukanItem: 110,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(draft.pembelian.id);
    }

    Future<Map<String, List<int>>> barisJurnal(String jurnalId) async {
      final rows = await appDb.db.rawQuery(
        'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit '
        'FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id '
        'WHERE b.jurnal_id = ?',
        <Object?>[jurnalId],
      );
      final saldo = <String, List<int>>{};
      for (final row in rows) {
        final kode = row['kode'] as String;
        final s = saldo.putIfAbsent(kode, () => <int>[0, 0]);
        s[0] += (row['debit'] as int?) ?? 0;
        s[1] += (row['kredit'] as int?) ?? 0;
      }
      return saldo;
    }

    test('Kalkulator: PPN keluaran dari harga termasuk PPN, bulat ke Rupiah', () {
      expect(hitungPpnKeluaranDariHargaTermasukPpn(1110), 110);
      expect(hitungPpnKeluaranDariHargaTermasukPpn(5500), 545);
      expect(hitungPpnKeluaranDariHargaTermasukPpn(100), 10);
      expect(hitungPpnKeluaranDariHargaTermasukPpn(0), 0);
      // DPP = total - PPN selalu non-negatif dan PPN <= total.
      for (final total in <int>[1, 99, 100, 111, 12345, 1000000]) {
        final ppn = hitungPpnKeluaranDariHargaTermasukPpn(total);
        expect(ppn, inInclusiveRange(0, total));
      }
    });

    test(
      'Penjualan kasir PKP tanpa pajak eksplisit: DPP 10.000 + PPN 1.100 '
      'dari subtotal 11.100, total bayar tetap 11.100',
      () async {
        final obat = await buatObat(idSuffix: 'pkpjual', hargaJual: 1110);
        await beli(obat: obat, nomorFaktur: 'FAK-V062-JUAL', qty: 10);

        final detail = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: obat.obat,
              satuan: obat.satuanList.first,
              qtyInput: 10,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 11100,
        );
        // 11100 x 11/111 = 1100 tepat.
        expect(detail.transaksi.pajakNominal, 1100);
        expect(detail.transaksi.totalBayar, 11100);

        final penjualan = (await appDb.db.query(
          'jurnal',
          where: 'tipe_sumber = ?',
          whereArgs: <Object?>['penjualan'],
        ))
            .single;
        expect(penjualan['total_debit'], 11100);
        expect(penjualan['total_kredit'], 11100);
        final baris = await barisJurnal(penjualan['id'] as String);
        expect(baris['1-1000'], <int>[11100, 0]);
        expect(baris['4-1000'], <int>[0, 10000],
            reason: 'Penjualan Obat dikredit DPP saja');
        expect(baris['2-1100'], <int>[0, 1100],
            reason: 'PPN Keluaran tercatat dari pecahan subtotal');

        for (final j in await appDb.db.query('jurnal')) {
          expect(j['total_debit'], j['total_kredit']);
        }
      },
    );

    test('Retur penjualan PKP pecah subtotal membalik PPN Keluaran', () async {
      final obat = await buatObat(idSuffix: 'pkpretur', hargaJual: 1110);
      await beli(obat: obat, nomorFaktur: 'FAK-V062-RT2', qty: 10);

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 10,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 11100,
      );
      final item = trx.items.single;
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item.item.id,
            batchId: item.batches.first.batchId,
            qtyDasar: 10,
          ),
        ],
        alasanRetur: 'Retur penuh kasir PKP',
      );

      final retur = (await appDb.db.query('retur_penjualan')).single;
      expect(retur['total_nilai_retur'], 11100);
      expect(retur['dpp_retur'], 10000);
      expect(retur['ppn_retur'], 1100);

      final nilai = (await appDb.db.query(
        'jurnal',
        where: 'tipe_sumber = ?',
        whereArgs: <Object?>['retur_penjualan'],
      ))
          .single;
      final baris = await barisJurnal(nilai['id'] as String);
      expect(baris['4-1200'], <int>[10000, 0]);
      expect(baris['2-1100'], <int>[1100, 0]);
      expect(baris['1-1000'], <int>[0, 11100]);
    });

    test('Void penjualan PKP pecah subtotal membalik PPN Keluaran', () async {
      final obat = await buatObat(idSuffix: 'pkpvoid', hargaJual: 1110);
      await beli(obat: obat, nomorFaktur: 'FAK-V062-VOID', qty: 10);

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 10,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 11100,
      );
      await trxRepo.batalkanTransaksi(
        transaksiId: trx.transaksi.id,
        alasanBatal: 'Uji void kasir PKP',
        konfirmasiFisikBelumKeluar: true,
      );

      final voidJurnal = (await appDb.db.query(
        'jurnal',
        where: 'tipe_sumber = ?',
        whereArgs: <Object?>['void_penjualan'],
      ))
          .single;
      final baris = await barisJurnal(voidJurnal['id'] as String);
      expect(baris['4-1000'], <int>[10000, 0],
          reason: 'Void membalik Penjualan sebesar DPP');
      expect(baris['2-1100'], <int>[1100, 0],
          reason: 'Void membalik PPN Keluaran');
      expect(baris['1-1000'], <int>[0, 11100]);
    });

    test('Non-PKP: tanpa pajak eksplisit tetap satu baris Penjualan', () async {
      final pengaturan = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: false));

      final obat = await buatObat(idSuffix: 'npkpjual', hargaJual: 1110);
      await beli(obat: obat, nomorFaktur: 'FAK-V062-NPKP', qty: 10);

      final detail = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 10,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 11100,
      );
      expect(detail.transaksi.pajakNominal, 0);
      expect(detail.transaksi.totalBayar, 11100);

      final penjualan = (await appDb.db.query(
        'jurnal',
        where: 'tipe_sumber = ?',
        whereArgs: <Object?>['penjualan'],
      ))
          .single;
      final baris = await barisJurnal(penjualan['id'] as String);
      expect(baris['4-1000'], <int>[0, 11100]);
      expect(baris.containsKey('2-1100'), isFalse,
          reason: 'Non-PKP tidak memiliki baris PPN Keluaran');
    });
  });

  group('Migrasi v10: repair batch lama dari detail pembelian', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v10_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('batch dengan jejak pembelian ber-PPN dihitung ulang; tanpa jejak '
        'tetap fallback', () async {
      final dbPath = p.join(tempDir.path, 'v9-ke-v10.db');
      final v9 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 9,
      );
      final db = v9.db;
      await db.insert('supplier', <String, Object?>{
        'id': 'sup-mig',
        'kode_supplier': 'SUP-MIG',
        'nama_supplier': 'PBF Mig',
        'jenis_pemasok': 'pbf_resmi',
        'is_aktif': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('obat', <String, Object?>{
        'id': 'o-mig',
        'kode_sku': 'SKU-MIG',
        'nama_obat': 'Obat Mig',
        'golongan_obat': 'bebas',
        'jenis_sp': 'reguler',
        'wajib_resep': 0,
        'is_owa': 0,
        'is_lasa': 0,
        'lemari_khusus_npp': 0,
        'kondisi_suhu': 'suhu_ruang',
        'satuan_dasar': 'Tablet',
        'harga_jual_dasar': 1100,
        'harga_beli_referensi': 1110,
        'stok_minimal': 0,
        'status_retur_pbf': 'bebas',
        'status_dijual': 1,
        'is_aktif': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('satuan_obat', <String, Object?>{
        'id': 's-mig',
        'obat_id': 'o-mig',
        'nama_satuan': 'Tablet',
        'faktor_ke_dasar': 1,
        'is_satuan_dasar': 1,
        'harga_jual': 1100,
        'is_satuan_jual_default': 1,
      });
      // Batch lama pra-v10 dengan jejak pembelian ber-PPN. Nilai
      // hpp_tanpa_ppn = harga_beli mensimulasikan hasil backfill v9
      // (biaya termasuk PPN).
      await db.insert('batch_obat', <String, Object?>{
        'id': 'b-mig-ppn',
        'obat_id': 'o-mig',
        'nomor_batch': 'B-PPN',
        'tanggal_ed': '2028-12-31',
        'tanggal_masuk': '2026-12-01',
        'harga_beli_satuan_dasar': 1110,
        'hpp_tanpa_ppn': 1110,
        'status_batch': 'aktif',
        'created_at': '2026-12-01T00:00:00Z',
      });
      // Batch lama tanpa jejak pembelian (saldo awal): harus tak tersentuh.
      await db.insert('batch_obat', <String, Object?>{
        'id': 'b-mig-saldo',
        'obat_id': 'o-mig',
        'nomor_batch': 'B-SALDO',
        'tanggal_ed': '2028-12-31',
        'tanggal_masuk': '2026-12-01',
        'harga_beli_satuan_dasar': 1110,
        'hpp_tanpa_ppn': 1110,
        'status_batch': 'aktif',
        'created_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('pembelian', <String, Object?>{
        'id': 'pb-mig',
        'nomor_penerimaan': 'RCV-MIG-1',
        'nomor_faktur': 'FAK-MIG-1',
        'supplier_id': 'sup-mig',
        'tanggal_faktur': '2026-12-01',
        'tanggal_terima': '2026-12-01',
        'status_faktur': 'diposting',
        'subtotal_bruto': 1000000,
        'total_ppn_masukan': 110000,
        'total_faktur': 1110000,
        'verifikasi_fisik_sesuai': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('pembelian_item', <String, Object?>{
        'id': 'pi-mig',
        'pembelian_id': 'pb-mig',
        'obat_id': 'o-mig',
        'satuan_id': 's-mig',
        'nama_obat_snapshot': 'Obat Mig',
        'satuan_nama_snapshot': 'Tablet',
        'faktor_konversi': 1,
        'nomor_batch': 'B-PPN',
        'tanggal_ed': '2028-12-31',
        'qty_beli_input': 1000,
        'qty_total_dasar': 1000,
        'harga_beli_satuan': 1000,
        'ppn_masukan_item': 110000,
        'total_biaya_item': 1110000,
        'hpp_satuan_dasar': 1110,
        'urutan_baris': 1,
      });
      await v9.close();

      final v10 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final batchPpn = (await v10.db.query(
        'batch_obat',
        where: 'id = ?',
        whereArgs: <Object?>['b-mig-ppn'],
      ))
          .single;
      expect(batchPpn['ppn_satuan_dasar'], 110);
      expect(batchPpn['hpp_tanpa_ppn'], 1000);
      final batchSaldo = (await v10.db.query(
        'batch_obat',
        where: 'id = ?',
        whereArgs: <Object?>['b-mig-saldo'],
      ))
          .single;
      expect(batchSaldo['ppn_satuan_dasar'], 0);
      expect(batchSaldo['hpp_tanpa_ppn'], 1110);

      // Buka ulang: repair idempoten.
      await v10.close();
      final v10b = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final batchPpn2 = (await v10b.db.query(
        'batch_obat',
        where: 'id = ?',
        whereArgs: <Object?>['b-mig-ppn'],
      ))
          .single;
      expect(batchPpn2['ppn_satuan_dasar'], 110);
      expect(batchPpn2['hpp_tanpa_ppn'], 1000);
      await v10b.close();
    });
  });
}
