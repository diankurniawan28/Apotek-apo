import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Migrasi SQLite v1/v2/v3 -> v4 & Trigger Append-Only v4', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v4_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> seedBaseCatalogAndStock(AppDatabase db) async {
      final obatRepo = ObatRepository(db);
      final stokRepo = StokRepository(db);

      const obat = Obat(
        id: 'o-legacy',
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
        id: 's-legacy',
        obatId: 'o-legacy',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 500,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[satuan]);
      await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-LEG-01',
        tanggalEdInput: '12/2028',
        satuan: satuan,
        qtyInput: 30,
        hargaBeliSatuanInput: 300,
      );

      // Sisipkan data legacy OWA tanpa batas langsung ke tabel obat seperti versi v0.1.0/v0.2.0.
      await db.db.rawInsert('''
        INSERT INTO obat (
          id, kode_sku, nama_obat, golongan_obat, jenis_sp, wajib_resep,
          is_owa, batas_maks_owa, is_lasa, lemari_khusus_npp, kondisi_suhu,
          satuan_dasar, harga_jual_dasar, harga_beli_referensi, stok_minimal,
          status_retur_pbf, status_dijual, is_aktif, created_at, updated_at
        ) VALUES (
          'o-owa-legacy', 'OBT-0002', 'OWA Legacy Tanpa Batas', 'keras', 'reguler', 0,
          1, NULL, 0, 0, 'suhu_ruang', 'Tablet', 1200, 800, 0,
          'bebas', 1, 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z'
        )
      ''');
      await db.db.rawInsert('''
        INSERT INTO satuan_obat (
          id, obat_id, nama_satuan, faktor_ke_dasar, is_satuan_dasar, harga_jual,
          is_satuan_jual_default, is_satuan_beli_default
        ) VALUES (
          's-owa-legacy', 'o-owa-legacy', 'Tablet', 1, 1, 1200, 1, 1
        )
      ''');
    }

    Future<void> verifyV4TablesAndIdempotency(AppDatabase db) async {
      final tables = await db.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableNames = tables.map((r) => r['name'] as String).toSet();
      expect(
        tableNames,
        containsAll(<String>[
          'obat',
          'satuan_obat',
          'batch_obat',
          'mutasi_stok',
          'pengaturan_apotek',
          'transaksi',
          'transaksi_item',
          'transaksi_item_batch',
          'transaksi_info_farmasi',
          'retur_penjualan',
          'retur_penjualan_item',
          'supplier',
          'surat_pesanan',
          'surat_pesanan_item',
          'pembelian',
          'pembelian_item',
          'stok_opname',
          'stok_opname_item',
        ]),
      );

      final returCols = await db.db.rawQuery('PRAGMA table_info(retur_penjualan)');
      expect(
        returCols.map((r) => r['name']),
        contains('metode_refund'),
      );

      // Idempotensi saat applyV3Schema & applyV4Schema dipanggil ulang.
      await AppDatabase.applyV3Schema(db.db);
      await AppDatabase.applyV4Schema(db.db);

      // Data legacy OWA tetap terbaca utuh.
      final obatRepo = ObatRepository(db);
      final legacyOwa = await obatRepo.getObatWithSatuan('o-owa-legacy');
      expect(legacyOwa, isNotNull);
      expect(legacyOwa!.obat.isOwa, isTrue);
      expect(legacyOwa.obat.batasMaksOwa, isNull);

      // Trigger v1 tetap aktif.
      await expectLater(
        db.db.delete('obat', where: 'id = ?', whereArgs: const <Object?>['o-legacy']),
        throwsA(isA<DatabaseException>()),
      );
    }

    test('Migrasi nyata v1 -> v4, v2 -> v4, dan v3 -> v4 menjaga seluruh data & trigger lama', () async {
      for (final startVersion in <int>[1, 2, 3]) {
        final dbPath = p.join(tempDir.path, 'legacy_v$startVersion.db');
        final oldDb = await AppDatabase.openAtPath(
          dbPath,
          factory: databaseFactoryFfiNoIsolate,
          version: startVersion,
        );
        await seedBaseCatalogAndStock(oldDb);

        if (startVersion == 2) {
          // Sisipkan transaksi versi skema v2 asli (tanpa item_jumlah_sesuai_resep & tanpa metode_refund).
          await oldDb.db.rawInsert('''
            INSERT INTO transaksi (
              id, nomor_nota, waktu_transaksi, status_transaksi, subtotal,
              diskon_nota, pajak_nominal, pembulatan_nominal, total_bayar,
              metode_bayar, nominal_diterima, kembalian, nama_kasir, created_at
            ) VALUES (
              'trx-leg-v2', 'TRX-LEG-V2-01', '2026-12-02 09:00:00', 'retur_sebagian',
              2500, 0, 0, 0, 2500, 'tunai', 3000, 500, 'Owner', '2026-12-02T09:00:00Z'
            )
          ''');
          await oldDb.db.rawInsert('''
            INSERT INTO transaksi_info_farmasi (
              id, transaksi_id, kategori_kepatuhan, verifikasi_resep_asli,
              konfirmasi_usia_18_wajar, konfirmasi_edukasi_owa, konfirmasi_cek_lasa,
              peringatan_rantai_dingin_tampil, created_at
            ) VALUES (
              'info-leg-v2', 'trx-leg-v2', 'reguler', 0, 0, 0, 0, 0, '2026-12-02T09:00:00Z'
            )
          ''');
          final batches = await StokRepository(oldDb).listBatchSummaries('o-legacy');
          await oldDb.db.rawInsert('''
            INSERT INTO mutasi_stok (
              id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
              tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
              efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
              faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
              saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
            ) VALUES (
              'm-leg-v2-sale', '2026-12-02 09:00:00', 'o-legacy', ?,
              'B-LEG-01', '2028-12-31', 'penjualan_dispensing', 0, 5,
              -5, 0, 'Tablet', 5, 1, 500, 25, 25, 'transaksi', 'TRX-LEG-V2-01', 'Owner'
            )
          ''', <Object?>[batches.single.batch.id]);
          await oldDb.db.rawInsert('''
            INSERT INTO retur_penjualan (
              id, nomor_retur, transaksi_id, waktu_retur, alasan_retur,
              total_nilai_retur, petugas, created_at
            ) VALUES (
              'r-leg-$startVersion', 'RTR-LEG-01', 'trx-leg-v2', '2026-12-02 10:00:00',
              'Kemasan rusak', 500, 'Owner', '2026-12-02T10:00:00Z'
            )
          ''');
        } else if (startVersion >= 3) {
          // Sisipkan transaksi versi skema v3 asli (sudah punya item_jumlah_sesuai_resep, belum punya kolom v5/metode_refund).
          await oldDb.db.rawInsert('''
            INSERT INTO transaksi (
              id, nomor_nota, waktu_transaksi, status_transaksi, subtotal,
              diskon_nota, pajak_nominal, pembulatan_nominal, total_bayar,
              metode_bayar, nominal_diterima, kembalian, nama_kasir, created_at
            ) VALUES (
              'trx-leg-v3', 'TRX-LEG-V3-01', '2026-12-02 09:00:00', 'retur_sebagian',
              2500, 0, 0, 0, 2500, 'tunai', 3000, 500, 'Owner', '2026-12-02T09:00:00Z'
            )
          ''');
          await oldDb.db.rawInsert('''
            INSERT INTO transaksi_info_farmasi (
              id, transaksi_id, kategori_kepatuhan, verifikasi_resep_asli,
              konfirmasi_usia_18_wajar, konfirmasi_edukasi_owa, konfirmasi_cek_lasa,
              peringatan_rantai_dingin_tampil, item_jumlah_sesuai_resep, created_at
            ) VALUES (
              'info-leg-v3', 'trx-leg-v3', 'reguler', 0, 0, 0, 0, 0, 0, '2026-12-02T09:00:00Z'
            )
          ''');
          final batches = await StokRepository(oldDb).listBatchSummaries('o-legacy');
          await oldDb.db.rawInsert('''
            INSERT INTO mutasi_stok (
              id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
              tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
              efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
              faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
              saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
            ) VALUES (
              'm-leg-v3-sale', '2026-12-02 09:00:00', 'o-legacy', ?,
              'B-LEG-01', '2028-12-31', 'penjualan_dispensing', 0, 5,
              -5, 0, 'Tablet', 5, 1, 500, 25, 25, 'transaksi', 'TRX-LEG-V3-01', 'Owner'
            )
          ''', <Object?>[batches.single.batch.id]);
          // Insert retur penjualan tanpa metode_refund (simulasi v3).
          await oldDb.db.rawInsert('''
            INSERT INTO retur_penjualan (
              id, nomor_retur, transaksi_id, waktu_retur, alasan_retur,
              total_nilai_retur, petugas, created_at
            ) VALUES (
              'r-leg-$startVersion', 'RTR-LEG-01', 'trx-leg-v3', '2026-12-02 10:00:00',
              'Kemasan rusak', 500, 'Owner', '2026-12-02T10:00:00Z'
            )
          ''');
        }
        if (startVersion >= 2) {
          // Simulasi data legacy mode_pkp = 1 sebelum upgrade ke v4.
          await oldDb.db.execute(
            "UPDATE pengaturan_apotek SET mode_pkp = 1 WHERE id = 'default'",
          );
          final beforeMig = await oldDb.db.query(
            'pengaturan_apotek',
            where: 'id = ?',
            whereArgs: const <Object?>['default'],
          );
          expect(beforeMig.first['mode_pkp'], 1);
        }
        await oldDb.close();

        // Buka ulang pada versi terkini (v4).
        final migratedDb = await AppDatabase.openAtPath(
          dbPath,
          factory: databaseFactoryFfiNoIsolate,
        );
        await verifyV4TablesAndIdempotency(migratedDb);

        // Regresi QA #5: legacy mode_pkp = 1 wajib ter-reset ke 0 saat migrasi v4 dan dibaca false tanpa savePengaturan().
        final pengaturanRows = await migratedDb.db.query(
          'pengaturan_apotek',
          where: 'id = ?',
          whereArgs: const <Object?>['default'],
        );
        expect(pengaturanRows.first['mode_pkp'], 0);
        final pengaturanRepo = PengaturanRepository(migratedDb);
        final pengaturanAfterMig = await pengaturanRepo.getPengaturan();
        expect(pengaturanAfterMig.modePkp, isFalse);

        // Pastikan TransaksiRepository juga tidak membebankan pajak pasca migrasi v4.
        final legacyDetail =
            (await ObatRepository(migratedDb).getObatWithSatuan('o-legacy'))!;
        final trxNoTax = await TransaksiRepository(
          migratedDb,
          pengaturanRepository: pengaturanRepo,
        ).simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: legacyDetail.obat,
              satuan: legacyDetail.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          pajakNominal: 55,
          nominalDiterima: 1000,
        );
        expect(trxNoTax.transaksi.pajakNominal, 0);

        // Fase 5 (owner: apotek sudah PKP): gate mode_pkp dibuka. getPengaturan
        // kini membaca kolom apa adanya; penjualan membebankan pajak saat PKP.
        await migratedDb.db.execute(
          "UPDATE pengaturan_apotek SET mode_pkp = 1 WHERE id = 'default'",
        );
        expect((await pengaturanRepo.getPengaturan()).modePkp, isTrue);

        final obatSummary = await ObatRepository(migratedDb).getObatSummary('o-legacy');
        expect(obatSummary, isNotNull);
        expect(obatSummary!.totalStokLayakJual, startVersion == 1 ? 29 : 24);

        final trxPkp = await TransaksiRepository(
          migratedDb,
          pengaturanRepository: pengaturanRepo,
        ).simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: legacyDetail.obat,
              satuan: legacyDetail.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          pajakNominal: 55,
          nominalDiterima: 1055,
        );
        expect(trxPkp.transaksi.pajakNominal, 55);

        if (startVersion >= 2) {
          final returRows = await migratedDb.db.query(
            'retur_penjualan',
            where: 'id = ?',
            whereArgs: <Object?>['r-leg-$startVersion'],
          );
          expect(returRows.length, 1);
          expect(returRows.first['metode_refund'], isNull);

          // Trigger v2 masih aktif.
          await expectLater(
            migratedDb.db.delete(
              'retur_penjualan',
              where: 'id = ?',
              whereArgs: <Object?>['r-leg-$startVersion'],
            ),
            throwsA(isA<DatabaseException>()),
          );
        }

        await migratedDb.close();
      }
    });

    test('Trigger v4 menolak DELETE dan UPDATE ilegal pada 7 tabel baru (kecuali mutasi_reversal_id & transisi batal sah)', () async {
      final db = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(db.close);

      final fixedNow = DateTime(2026, 12, 6, 10, 0);
      final obatRepo = ObatRepository(db, clock: () => fixedNow);
      final supplierRepo = SupplierRepository(db, clock: () => fixedNow);
      final pembelianRepo = PembelianRepository(db, clock: () => fixedNow);
      final soRepo = StokOpnameRepository(db, clock: () => fixedNow);

      const obat = Obat(
        id: 'o-trg-v4',
        kodeSku: 'OBT-0001',
        namaObat: 'Paracetamol V4',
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
      const satuan = SatuanObat(
        id: 's-trg-v4',
        obatId: 'o-trg-v4',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
      );
      await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[satuan]);

      final sup = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-v4',
          kodeSupplier: 'SUP-0001',
          namaSupplier: 'PBF Uji Trigger',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-01',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );

      final spDraft = await pembelianRepo.saveDraftSuratPesanan(
        nomorSp: 'SP-REG-20261206-0001',
        jenisSp: JenisSp.reguler,
        supplierId: sup.id,
        tanggalSpInput: '2026-12-06',
        items: const <SuratPesananItemInput>[
          SuratPesananItemInput(obat: obat, satuan: satuan, qtyPesanInput: 10),
        ],
      );
      await pembelianRepo.kirimSuratPesanan(
        spDraft.suratPesanan.id,
        namaApoteker: 'apt. Uji',
        nomorSipa: 'SIPA-UJI-01',
      );

      // supplier & surat_pesanan tidak boleh di-delete.
      await expectLater(
        db.db.delete('supplier', where: 'id = ?', whereArgs: <Object?>[sup.id]),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.delete(
          'surat_pesanan',
          where: 'id = ?',
          whereArgs: <Object?>[spDraft.suratPesanan.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.delete(
          'surat_pesanan_item',
          where: 'id = ?',
          whereArgs: <Object?>[spDraft.items.first.id],
        ),
        throwsA(isA<DatabaseException>()),
      );

      // Faktur pembelian diposting -> immutable kecuali reversal sah & mutasi_reversal_id.
      final pbDraft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-TRG-01',
        supplierId: sup.id,
        suratPesananId: spDraft.suratPesanan.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        verifikasiFisikSesuai: true,
        items: const <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: satuan,
            nomorBatch: 'B-TRG-V4',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 10,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      final posted = await pembelianRepo.postingPembelian(pbDraft.pembelian.id);
      final pbItemId = posted.items.first.id;

      await expectLater(
        db.db.delete(
          'pembelian',
          where: 'id = ?',
          whereArgs: <Object?>[posted.pembelian.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'pembelian',
          <String, Object?>{'total_faktur': 999999},
          where: 'id = ?',
          whereArgs: <Object?>[posted.pembelian.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.delete(
          'pembelian_item',
          where: 'id = ?',
          whereArgs: <Object?>[pbItemId],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'pembelian_item',
          <String, Object?>{'qty_beli_input': 99},
          where: 'id = ?',
          whereArgs: <Object?>[pbItemId],
        ),
        throwsA(isA<DatabaseException>()),
      );

      // Reversal sah memperbarui mutasi_reversal_id lalu mengubah status ke dibatalkan -> pasca batal semua UPDATE ditolak.
      final reversed = await pembelianRepo.batalkanPembelian(
        pembelianId: posted.pembelian.id,
        alasanBatal: 'Uji trigger pasca batal',
      );
      expect(reversed.pembelian.statusFaktur, StatusFaktur.dibatalkan);
      expect(reversed.items.first.mutasiReversalId, isNotNull);

      await expectLater(
        db.db.update(
          'pembelian',
          <String, Object?>{'catatan': 'Coba ubah pasca batal'},
          where: 'id = ?',
          whereArgs: <Object?>[reversed.pembelian.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'pembelian_item',
          <String, Object?>{'mutasi_reversal_id': 'other'},
          where: 'id = ?',
          whereArgs: <Object?>[pbItemId],
        ),
        throwsA(isA<DatabaseException>()),
      );

      // Stok Opname pasca finalisasi bersifat 100% immutable.
      final soDraft = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.penuh,
        sertakanSaldoNol: true,
      );
      final soFinal = await soRepo.finalisasiStokOpname(
        stokOpnameId: soDraft.opname.id,
      );
      final soItemId = soFinal.items.first.id;

      await expectLater(
        db.db.delete(
          'stok_opname',
          where: 'id = ?',
          whereArgs: <Object?>[soFinal.opname.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'stok_opname',
          <String, Object?>{'catatan_berita_acara': 'Ubah'},
          where: 'id = ?',
          whereArgs: <Object?>[soFinal.opname.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.update(
          'stok_opname_item',
          <String, Object?>{'qty_fisik_layak': 999},
          where: 'id = ?',
          whereArgs: <Object?>[soItemId],
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        db.db.delete(
          'stok_opname_item',
          where: 'id = ?',
          whereArgs: <Object?>[soItemId],
        ),
        throwsA(isA<DatabaseException>()),
      );
    });
  });
}
