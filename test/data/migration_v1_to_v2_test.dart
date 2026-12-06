import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/db/schema.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Migrasi SQLite v1 -> v2 & Trigger Append-Only v2', () {
    late Directory tempDir;
    late String dbPath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v1_v2_');
      dbPath = p.join(tempDir.path, 'legacy_v1.db');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'Migrasi nyata file DB v1 -> v2 mempertahankan data & trigger v1 serta membentuk tabel/trigger/setting default v2 secara idempoten',
      () async {
        // 1. Buat database v1 asli berisi data Fase 0.
        final v1Db = await AppDatabase.openAtPath(
          dbPath,
          factory: databaseFactoryFfiNoIsolate,
          version: 1,
        );
        final v1ObatRepo = ObatRepository(v1Db);
        final v1StokRepo = StokRepository(v1Db);

        const obat = Obat(
          id: 'obat-mig-1',
          kodeSku: 'OBT-0001',
          namaObat: 'Paracetamol Legacy',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 500,
          hargaBeliReferensi: 300,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        );
        const satuan = SatuanObat(
          id: 'sat-mig-1',
          obatId: 'obat-mig-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 500,
          isSatuanJualDefault: true,
        );
        await v1ObatRepo.saveObat(
          obat: obat,
          satuanList: const <SatuanObat>[satuan],
        );
        await v1StokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-MIG-01',
          tanggalEdInput: '12/2028',
          satuan: satuan,
          qtyInput: 40,
          hargaBeliSatuanInput: 300,
        );

        final tablesV1 = await v1Db.db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        );
        expect(
          tablesV1.map((r) => r['name']).contains('transaksi'),
          isFalse,
        );
        await v1Db.close();

        // 2. Open at the current database version.
        final v2Db = await AppDatabase.openAtPath(
          dbPath,
          factory: databaseFactoryFfiNoIsolate,
        );

        final v2ObatRepo = ObatRepository(v2Db);
        final v2StokRepo = StokRepository(v2Db);
        final v2PengaturanRepo = PengaturanRepository(v2Db);

        final summary = await v2ObatRepo.getObatSummary('obat-mig-1');
        expect(summary, isNotNull);
        expect(summary!.totalStokLayakJual, 40);
        final mutasi = await v2StokRepo.listMutasiStok('obat-mig-1');
        expect(mutasi.length, 1);

        // Trigger v1 masih aktif.
        await expectLater(
          v2Db.db.delete(
            'mutasi_stok',
            where: 'id = ?',
            whereArgs: <Object?>[mutasi.first.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          v2Db.db.delete(
            'obat',
            where: 'id = ?',
            whereArgs: <Object?>['obat-mig-1'],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // Tabel dan pengaturan default v2 terbentuk.
        final pengaturan = await v2PengaturanRepo.getPengaturan();
        expect(pengaturan.namaApotek, 'Apotek Pribadi');
        expect(pengaturan.lebarKertasMm, 58);
        expect(pengaturan.tampilkanBatchEdStruk, isFalse);
        expect(pengaturan.modePkp, isFalse);
        expect(pengaturan.pembulatanTunaiKelipatan, 0);
        expect(pengaturan.footerStruk, kDefaultFooterStruk);

        // Kolom v3 item_jumlah_sesuai_resep terbentuk pada transaksi_info_farmasi.
        final infoColumns = await v2Db.db.rawQuery(
          'PRAGMA table_info(transaksi_info_farmasi)',
        );
        expect(
          infoColumns.map((row) => row['name']),
          contains('item_jumlah_sesuai_resep'),
        );

        // Idempotensi: ubah nama apotek lalu jalankan applyV2Schema ulang tidak menimpa setting user.
        await v2PengaturanRepo.savePengaturan(
          pengaturan.copyWith(namaApotek: 'Apotek Dian Sehat'),
        );
        await AppDatabase.applyV2Schema(v2Db.db);
        final afterReapply = await v2PengaturanRepo.getPengaturan();
        expect(afterReapply.namaApotek, 'Apotek Dian Sehat');

        await v2Db.close();
      },
    );

    test(
      'Trigger v2 menolak DELETE/UPDATE ilegal pada transaksi, item, batch, info farmasi, dan retur penjualan',
      () async {
        final appDb = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        addTearDown(appDb.close);

        final fixedNow = DateTime(2026, 12, 6, 10, 0);
        final obatRepo = ObatRepository(appDb, clock: () => fixedNow);
        final stokRepo = StokRepository(appDb, clock: () => fixedNow);
        final trxRepo = TransaksiRepository(appDb, clock: () => fixedNow);

        const obat = Obat(
          id: 'o-trg-1',
          kodeSku: 'OBT-0001',
          namaObat: 'Obat Trigger',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        );
        const satuan = SatuanObat(
          id: 's-trg-1',
          obatId: 'o-trg-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
        );
        await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[satuan]);
        final batch = await stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-TRG',
          tanggalEdInput: '12/2027',
          satuan: satuan,
          qtyInput: 10,
          hargaBeliSatuanInput: 500,
        );

        final detail = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            const CartItemRequest(obat: obat, satuan: satuan, qtyInput: 3),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 5000,
        );

        // transaksi: larang delete & larang ubah kolom finansial/identitas.
        await expectLater(
          appDb.db.delete(
            'transaksi',
            where: 'id = ?',
            whereArgs: <Object?>[detail.transaksi.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.update(
            'transaksi',
            <String, Object?>{'total_bayar': 99999},
            where: 'id = ?',
            whereArgs: <Object?>[detail.transaksi.id],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.update(
            'transaksi',
            <String, Object?>{'nomor_nota': 'TRX-PALSU'},
            where: 'id = ?',
            whereArgs: <Object?>[detail.transaksi.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // transaksi_item & transaksi_item_batch: append-only.
        final itemId = detail.items.single.item.id;
        final batchLinkId = detail.items.single.batches.single.id;
        await expectLater(
          appDb.db.update(
            'transaksi_item',
            <String, Object?>{'qty_input': 99},
            where: 'id = ?',
            whereArgs: <Object?>[itemId],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.delete(
            'transaksi_item',
            where: 'id = ?',
            whereArgs: <Object?>[itemId],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.update(
            'transaksi_item_batch',
            <String, Object?>{'qty_dasar': 99},
            where: 'id = ?',
            whereArgs: <Object?>[batchLinkId],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.delete(
            'transaksi_item_batch',
            where: 'id = ?',
            whereArgs: <Object?>[batchLinkId],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // transaksi_info_farmasi: larang delete.
        await expectLater(
          appDb.db.delete(
            'transaksi_info_farmasi',
            where: 'id = ?',
            whereArgs: <Object?>[detail.infoFarmasi.id],
          ),
          throwsA(isA<DatabaseException>()),
        );

        // retur_penjualan & retur_penjualan_item: append-only.
        final afterRetur = await trxRepo.catatReturPenjualan(
          transaksiId: detail.transaksi.id,
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: itemId,
              batchId: batch.batch.id,
              qtyDasar: 1,
            ),
          ],
          alasanRetur: 'Salah beli oleh pasien',
        );
        final returId = afterRetur.returList.single.retur.id;
        final returItemId = afterRetur.returList.single.items.single.id;

        await expectLater(
          appDb.db.update(
            'retur_penjualan',
            <String, Object?>{'alasan_retur': 'Diubah'},
            where: 'id = ?',
            whereArgs: <Object?>[returId],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.delete(
            'retur_penjualan',
            where: 'id = ?',
            whereArgs: <Object?>[returId],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.update(
            'retur_penjualan_item',
            <String, Object?>{'qty_dasar': 99},
            where: 'id = ?',
            whereArgs: <Object?>[returItemId],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          appDb.db.delete(
            'retur_penjualan_item',
            where: 'id = ?',
            whereArgs: <Object?>[returItemId],
          ),
          throwsA(isA<DatabaseException>()),
        );
      },
    );
  });
}
