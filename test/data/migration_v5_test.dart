import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Migrasi SQLite v1/v2/v3/v4 -> v5 & Trigger Hardening v5', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v5_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('Migrasi nyata v1/v2/v3/v4 -> v5 mengonversi status_batch legacy, lolos foreign_key_check, & idempoten', () async {
      for (final startVersion in <int>[1, 2, 3, 4]) {
        final dbPath = p.join(tempDir.path, 'mig_v${startVersion}_to_v5.db');
        final oldDb = await AppDatabase.openAtPath(
          dbPath,
          factory: databaseFactoryFfiNoIsolate,
          version: startVersion,
        );

        await oldDb.db.rawInsert('''
          INSERT INTO obat (
            id, kode_sku, nama_obat, golongan_obat, jenis_sp, wajib_resep,
            is_owa, batas_maks_owa, is_lasa, lemari_khusus_npp, kondisi_suhu,
            satuan_dasar, harga_jual_dasar, harga_beli_referensi, stok_minimal,
            status_retur_pbf, status_dijual, is_aktif, created_at, updated_at
          ) VALUES (
            'o-v5', 'OBT-0001', 'Paracetamol v$startVersion', 'bebas', 'reguler', 0,
            0, NULL, 0, 0, 'suhu_ruang', 'Tablet', 500, 300, 10,
            'bebas', 1, 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z'
          )
        ''');
        await oldDb.db.rawInsert('''
          INSERT INTO satuan_obat (
            id, obat_id, nama_satuan, faktor_ke_dasar, is_satuan_dasar, harga_jual,
            is_satuan_jual_default, is_satuan_beli_default
          ) VALUES ('s-v5', 'o-v5', 'Tablet', 1, 1, 500, 1, 1)
        ''');
        // Sisipkan 3 batch dengan 3 status legacy ('aktif', 'karantina', 'dimusnahkan').
        await oldDb.db.rawInsert('''
          INSERT INTO batch_obat (
            id, obat_id, nomor_batch, tanggal_ed, tanggal_masuk,
            harga_beli_satuan_dasar, status_batch, created_at
          ) VALUES
            ('b-akt', 'o-v5', 'B-AKT', '2028-12-31', '2026-12-01', 300, 'aktif', '2026-12-01T00:00:00Z'),
            ('b-kar', 'o-v5', 'B-KAR', '2028-12-31', '2026-12-01', 300, 'karantina', '2026-12-01T00:00:00Z'),
            ('b-mus', 'o-v5', 'B-MUS', '2026-11-30', '2026-11-01', 300, 'dimusnahkan', '2026-11-01T00:00:00Z')
        ''');
        await oldDb.db.rawInsert('''
          INSERT INTO mutasi_stok (
            id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
            tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
            efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
            faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
            saldo_akhir_obat, petugas
          ) VALUES
            ('m-1', '2026-12-01 09:00:00', 'o-v5', 'b-akt', 'B-AKT', '2028-12-31', 'saldo_awal', 25, 0, 25, 0, 'Tablet', 25, 1, 300, 25, 25, 'Owner'),
            ('m-2', '2026-12-01 09:05:00', 'o-v5', 'b-kar', 'B-KAR', '2028-12-31', 'retur_pelanggan_karantina', 4, 0, 0, 4, 'Tablet', 4, 1, 300, 0, 25, 'Owner')
        ''');
        await oldDb.close();

        // Upgrade ke v5.
        final v5Db = await AppDatabase.openAtPath(
          dbPath,
          factory: databaseFactoryFfiNoIsolate,
        );
        expect(await v5Db.db.getVersion(), AppDatabase.schemaVersion);

        // PRAGMA foreign_keys wajib ON pasca-open dan foreign_key_check wajib 0 pelanggaran.
        final fkOn = await v5Db.db.rawQuery('PRAGMA foreign_keys');
        expect(fkOn.first.values.first, 1);
        final fkCheck = await v5Db.db.rawQuery('PRAGMA foreign_key_check');
        expect(fkCheck, isEmpty);

        // Status batch legacy terkonversi tepat ke skema v5.
        final batchRows = await v5Db.db.query('batch_obat', orderBy: 'id ASC');
        final statusById = <String, String>{
          for (final r in batchRows) r['id'] as String: r['status_batch'] as String,
        };
        expect(statusById['b-akt'], 'aktif');
        expect(statusById['b-kar'], 'karantina_lot');
        expect(statusById['b-mus'], 'dimusnahkan_lot');

        // CHECK constraint v5 menolak nilai legacy 'karantina' dan menerima 'recall'.
        await expectLater(
          v5Db.db.update(
            'batch_obat',
            <String, Object?>{'status_batch': 'karantina'},
            where: 'id = ?',
            whereArgs: const <Object?>['b-akt'],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await v5Db.db.update(
          'batch_obat',
          <String, Object?>{'status_batch': 'recall'},
          where: 'id = ?',
          whereArgs: const <Object?>['b-kar'],
        );

        // Kolom baru v5 pada transaksi_info_farmasi & pembelian hadir.
        final infoCols = (await v5Db.db.rawQuery(
          'PRAGMA table_info(transaksi_info_farmasi)',
        ))
            .map((r) => r['name'] as String)
            .toSet();
        expect(
          infoCols,
          containsAll(<String>[
            'sip_dokter',
            'dokter_kontak',
            'pasien_identitas_ringkas',
            'verifikasi_identitas_18',
          ]),
        );

        final pbCols =
            (await v5Db.db.rawQuery('PRAGMA table_info(pembelian)'))
                .map((r) => r['name'] as String)
                .toSet();
        expect(
          pbCols,
          containsAll(<String>[
            'suhu_terima_kulkas_c_sepuluh',
            'suhu_terima_beku_c_sepuluh',
            'kondisi_vvm_kontainer',
            'tanggal_lunas',
            'catatan_pelunasan',
          ]),
        );

        // Saldo & mutasi utuh.
        final summary = await ObatRepository(v5Db).getObatSummary('o-v5');
        expect(summary!.totalStokLayakJual, 25);
        expect(summary.totalStokKarantina, 4);

        // Idempotensi applyV5Schema.
        await AppDatabase.applyV5Schema(v5Db.db);
        expect(await v5Db.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

        await v5Db.close();
      }
    });

    test('Trigger v5: transaksi_info_farmasi immutable, terminalitas status transaksi, & pelunasan tempo terkontrol', () async {
      final db = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(db.close);

      final fixedNow = DateTime(2026, 12, 6, 10, 0);
      final obatRepo = ObatRepository(db, clock: () => fixedNow);
      final stokRepo = StokRepository(db, clock: () => fixedNow);
      final pengaturanRepo = PengaturanRepository(db, clock: () => fixedNow);
      final trxRepo = TransaksiRepository(
        db,
        pengaturanRepository: pengaturanRepo,
        clock: () => fixedNow,
      );
      final supplierRepo = SupplierRepository(db, clock: () => fixedNow);
      final pembelianRepo = PembelianRepository(db, clock: () => fixedNow);

      const obat = Obat(
        id: 'o-t5',
        kodeSku: 'OBT-T5',
        namaObat: 'Obat Trigger V5',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1000,
        hargaBeliReferensi: 500,
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      const sat = SatuanObat(
        id: 's-t5',
        obatId: 'o-t5',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
      );
      await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
      final batch = await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-T5',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 20,
        hargaBeliSatuanInput: 500,
      );

      final trx = await trxRepo.simpanPenjualan(
        items: const <CartItemRequest>[
          CartItemRequest(obat: obat, satuan: sat, qtyInput: 4),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 4000,
      );

      // P3 trigger: UPDATE transaksi_info_farmasi ditolak.
      await expectLater(
        db.db.update(
          'transaksi_info_farmasi',
          <String, Object?>{'nama_pasien': 'Diubah Ilegal'},
          where: 'id = ?',
          whereArgs: <Object?>[trx.infoFarmasi.id],
        ),
        throwsA(isA<DatabaseException>()),
      );

      // Retur sebagian -> tidak boleh mundur ke 'selesai' atau loncat ke 'dibatalkan'.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx.items.single.item.id,
            batchId: batch.batch.id,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Uji terminalitas',
      );
      await expectLater(
        db.db.update(
          'transaksi',
          <String, Object?>{'status_transaksi': 'selesai'},
          where: 'id = ?',
          whereArgs: <Object?>[trx.transaksi.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'transaksi',
          <String, Object?>{'status_transaksi': 'dibatalkan'},
          where: 'id = ?',
          whereArgs: <Object?>[trx.transaksi.id],
        ),
        throwsA(isA<DatabaseException>()),
      );

      // Retur sisa 3 -> status terminal 'retur_penuh', segala UPDATE ditolak.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx.items.single.item.id,
            batchId: batch.batch.id,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Sisa penuh',
      );
      await expectLater(
        db.db.update(
          'transaksi',
          <String, Object?>{'status_transaksi': 'retur_sebagian'},
          where: 'id = ?',
          whereArgs: <Object?>[trx.transaksi.id],
        ),
        throwsA(isA<DatabaseException>()),
      );

      // Pelunasan tempo terkontrol pada pembelian diposting (belum_lunas -> lunas).
      final sup = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-t5',
          kodeSupplier: 'SUP-T5',
          namaSupplier: 'PBF Trigger V5',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-T5',
          terminHariDefault: 30,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final pbDraft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-T5-TEMPO',
        supplierId: sup.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        verifikasiFisikSesuai: true,
        items: const <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: sat,
            nomorBatch: 'B-T5-P',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 10,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      final posted = await pembelianRepo.postingPembelian(pbDraft.pembelian.id);
      expect(posted.pembelian.statusPembayaran, StatusPembayaranPembelian.belumLunas);

      // Transisi sah belum_lunas -> lunas via lunasiPembelian berhasil.
      final lunas = await pembelianRepo.lunasiPembelian(
        pembelianId: posted.pembelian.id,
        tanggalLunasInput: '2026-12-20',
        catatanPelunasan: 'Transfer BCA #991',
      );
      expect(lunas.pembelian.statusPembayaran, StatusPembayaranPembelian.lunas);
      expect(lunas.pembelian.tanggalLunas, '2026-12-20');
      expect(lunas.pembelian.catatanPelunasan, 'Transfer BCA #991');

      // Setelah lunas, balik ke belum_lunas atau ubah tanggal_lunas ditolak trigger SQLite.
      await expectLater(
        db.db.update(
          'pembelian',
          <String, Object?>{'status_pembayaran': 'belum_lunas'},
          where: 'id = ?',
          whereArgs: <Object?>[posted.pembelian.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'pembelian',
          <String, Object?>{'tanggal_lunas': '2026-12-25'},
          where: 'id = ?',
          whereArgs: <Object?>[posted.pembelian.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
    });
  });
}
