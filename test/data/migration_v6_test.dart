import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/retur_calculator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Migrasi SQLite v1/v2/v3/v4/v5 -> v6, backfill sync, & reversal sync-safe tanpa rowid', () {
    late Directory tempDir;
    final fixedNow = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v6_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'Upgrade nyata v1/v2/v3/v4/v5 -> v6 idempoten, backfill urutan_baris & HLC, serta aktifkan ulang seluruh trigger immutable',
      () async {
        for (final startVersion in <int>[1, 2, 3, 4, 5]) {
          final dbPath = p.join(tempDir.path, 'legacy_v$startVersion.db');
          final oldDb = await AppDatabase.openAtPath(
            dbPath,
            factory: databaseFactoryFfiNoIsolate,
            version: startVersion,
          );

          final oldObatRepo = ObatRepository(oldDb, clock: () => fixedNow);
          final oldStokRepo = StokRepository(oldDb, clock: () => fixedNow);

          const obat1 = Obat(
            id: 'o-mig-1',
            kodeSku: 'OBT-0001',
            namaObat: 'Paracetamol Migrasi',
            golonganObat: GolonganObat.bebas,
            jenisSp: JenisSp.reguler,
            wajibResep: false,
            lemariKhususNpp: false,
            satuanDasar: 'Tablet',
            hargaJualDasar: 1000,
            hargaBeliReferensi: 600,
            createdAt: '2026-12-01T00:00:00Z',
            updatedAt: '2026-12-01T00:00:00Z',
          );
          const sat1 = SatuanObat(
            id: 's-mig-1',
            obatId: 'o-mig-1',
            namaSatuan: 'Tablet',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 1000,
            isSatuanJualDefault: true,
          );
          const obat2 = Obat(
            id: 'o-mig-2',
            kodeSku: 'OBT-0002',
            namaObat: 'Ibuprofen Migrasi',
            golonganObat: GolonganObat.bebasTerbatas,
            jenisSp: JenisSp.reguler,
            wajibResep: false,
            lemariKhususNpp: false,
            satuanDasar: 'Tablet',
            hargaJualDasar: 1000,
            hargaBeliReferensi: 600,
            createdAt: '2026-12-01T00:00:00Z',
            updatedAt: '2026-12-01T00:00:00Z',
          );
          const sat2 = SatuanObat(
            id: 's-mig-2',
            obatId: 'o-mig-2',
            namaSatuan: 'Tablet',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 1000,
            isSatuanJualDefault: true,
          );

          await oldObatRepo.saveObat(obat: obat1, satuanList: const <SatuanObat>[sat1]);
          await oldObatRepo.saveObat(obat: obat2, satuanList: const <SatuanObat>[sat2]);

          final batch1 = await oldStokRepo.catatStokMasuk(
            obatId: obat1.id,
            jenisMutasi: JenisMutasi.saldoAwal,
            nomorBatch: 'B-M1',
            tanggalEdInput: '12/2028',
            satuan: sat1,
            qtyInput: 20,
            hargaBeliSatuanInput: 600,
          );
          final batch2 = await oldStokRepo.catatStokMasuk(
            obatId: obat2.id,
            jenisMutasi: JenisMutasi.saldoAwal,
            nomorBatch: 'B-M2',
            tanggalEdInput: '12/2028',
            satuan: sat2,
            qtyInput: 20,
            hargaBeliSatuanInput: 600,
          );

          if (startVersion >= 2) {
            // Sisipkan transaksi dengan ID anak yang urutan alfabetnya terbalik
            // ('z-item-pertama' di-insert dulu, lalu 'a-item-kedua') untuk
            // membuktikan backfill urutan_baris = rowid mempertahankan urutan lama
            // termasuk tie-breaker largest-remainder retur_calculator.
            await oldDb.db.rawInsert('''
              INSERT INTO transaksi (
                id, nomor_nota, waktu_transaksi, status_transaksi, subtotal,
                diskon_nota, pajak_nominal, pembulatan_nominal, total_bayar,
                metode_bayar, nominal_diterima, kembalian, nama_kasir, created_at
              ) VALUES (
                'trx-ord-1', 'TRX-20261202-0001', '2026-12-02 09:00:00', 'selesai',
                2000, 1, 0, 0, 1999, 'tunai', 2000, 1, 'Owner', '2026-12-02T09:00:00Z'
              )
            ''');
            await oldDb.db.rawInsert('''
              INSERT INTO transaksi_info_farmasi (
                id, transaksi_id, kategori_kepatuhan, verifikasi_resep_asli,
                konfirmasi_usia_18_wajar, konfirmasi_edukasi_owa, konfirmasi_cek_lasa,
                peringatan_rantai_dingin_tampil, created_at
              ) VALUES (
                'info-ord-1', 'trx-ord-1', 'reguler', 0, 0, 0, 0, 0, '2026-12-02T09:00:00Z'
              )
            ''');
            await oldDb.db.rawInsert('''
              INSERT INTO transaksi_item (
                id, transaksi_id, obat_id, satuan_id, nama_obat_snapshot,
                golongan_obat_snapshot, jenis_sp_snapshot, is_owa_snapshot,
                is_lasa_snapshot, kondisi_suhu_snapshot, satuan_nama_snapshot,
                faktor_konversi, qty_input, qty_dasar, harga_satuan,
                diskon_item, subtotal_item
              ) VALUES (
                'z-item-pertama', 'trx-ord-1', 'o-mig-1', 's-mig-1', 'Paracetamol Migrasi',
                'bebas', 'reguler', 0, 0, 'suhu_ruang', 'Tablet', 1, 1, 1, 1000, 0, 1000
              )
            ''');
            await oldDb.db.rawInsert('''
              INSERT INTO transaksi_item (
                id, transaksi_id, obat_id, satuan_id, nama_obat_snapshot,
                golongan_obat_snapshot, jenis_sp_snapshot, is_owa_snapshot,
                is_lasa_snapshot, kondisi_suhu_snapshot, satuan_nama_snapshot,
                faktor_konversi, qty_input, qty_dasar, harga_satuan,
                diskon_item, subtotal_item
              ) VALUES (
                'a-item-kedua', 'trx-ord-1', 'o-mig-2', 's-mig-2', 'Ibuprofen Migrasi',
                'bebas_terbatas', 'reguler', 0, 0, 'suhu_ruang', 'Tablet', 1, 1, 1, 1000, 0, 1000
              )
            ''');
            await oldDb.db.rawInsert('''
              INSERT INTO mutasi_stok (
                id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
                tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
                efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
                faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
                saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
              ) VALUES (
                'm-sale-1', '2026-12-02 09:00:00', 'o-mig-1', ?, 'B-M1',
                '2028-12-31', 'penjualan_dispensing', 0, 1, -1, 0, 'Tablet', 1, 1,
                1000, 19, 19, 'transaksi', 'TRX-20261202-0001', 'Owner'
              )
            ''', <Object?>[batch1.batch.id]);
            await oldDb.db.rawInsert('''
              INSERT INTO mutasi_stok (
                id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
                tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
                efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
                faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
                saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
              ) VALUES (
                'm-sale-2', '2026-12-02 09:00:00', 'o-mig-2', ?, 'B-M2',
                '2028-12-31', 'penjualan_dispensing', 0, 1, -1, 0, 'Tablet', 1, 1,
                1000, 19, 19, 'transaksi', 'TRX-20261202-0001', 'Owner'
              )
            ''', <Object?>[batch2.batch.id]);
            await oldDb.db.rawInsert('''
              INSERT INTO transaksi_item_batch (
                id, transaksi_item_id, batch_id, mutasi_stok_id,
                nomor_batch_snapshot, tanggal_ed_snapshot, qty_dasar
              ) VALUES (
                'tib-1', 'z-item-pertama', ?, 'm-sale-1', 'B-M1', '2028-12-31', 1
              )
            ''', <Object?>[batch1.batch.id]);
            await oldDb.db.rawInsert('''
              INSERT INTO transaksi_item_batch (
                id, transaksi_item_id, batch_id, mutasi_stok_id,
                nomor_batch_snapshot, tanggal_ed_snapshot, qty_dasar
              ) VALUES (
                'tib-2', 'a-item-kedua', ?, 'm-sale-2', 'B-M2', '2028-12-31', 1
              )
            ''', <Object?>[batch2.batch.id]);
          }

          await oldDb.close();

          // Upgrade nyata ke v6.
          final v5Db = await AppDatabase.openAtPath(
            dbPath,
            factory: databaseFactoryFfiNoIsolate,
          );
          expect(await v5Db.db.getVersion(), AppDatabase.schemaVersion);

          final tables = (await v5Db.db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type = 'table'",
          ))
              .map((r) => r['name'] as String)
              .toSet();
          expect(
            tables,
            containsAll(<String>[
              'sync_state',
              'sync_outbox',
              'sync_applied_events',
              'sync_id_alias',
              'sync_konflik',
              'sync_audit_log',
            ]),
          );

          final syncRepo = SyncRepository(v5Db, clock: () => fixedNow);
          final state = await syncRepo.getSyncState();
          expect(state.deviceCode, 'A');
          expect(state.deviceRole, DeviceRole.utama);
          expect(state.batasiTerkendaliUtama, isTrue);

          // Pastikan backfill HLC & source_device_id pada mutasi_stok selesai dan terurut.
          final mutRows = await v5Db.db.query(
            'mutasi_stok',
            orderBy: 'hlc_timestamp ASC',
          );
          expect(mutRows, isNotEmpty);
          for (final r in mutRows) {
            expect((r['hlc_timestamp'] as String?)?.isNotEmpty, isTrue);
            expect(r['source_device_id'], state.deviceId);
          }

          // Pastikan urutan_baris backfill sesuai rowid lama & tie-breaker retur_calculator tetap identik.
          if (startVersion >= 2) {
            final trxRepo = TransaksiRepository(
              v5Db,
              pengaturanRepository: PengaturanRepository(v5Db, clock: () => fixedNow),
              clock: () => fixedNow,
            );
            final detail = await trxRepo.getTransaksiDetail('trx-ord-1');
            expect(detail, isNotNull);
            expect(
              detail!.items.map((e) => e.item.id).toList(),
              <String>['z-item-pertama', 'a-item-kedua'],
            );
            expect(
              detail.items.map((e) => e.item.urutanBaris).toList(),
              <int>[1, 2],
            );

            // Total bayar 1999 dibagi rata bobot 1000 & 1000 -> remainder sama,
            // tie-breaker indeks baris terkecil memberi +1 Rp ke 'z-item-pertama' (1000) dan 'a-item-kedua' (999).
            final alloc = hitungAlokasiNetoPerItem(
              transaksi: detail.transaksi,
              items: detail.items.map((e) => e.item).toList(),
            );
            expect(alloc['z-item-pertama'], 1000);
            expect(alloc['a-item-kedua'], 999);
          }

          // Pastikan trigger immutable kembali aktif pascamigrasi.
          await expectLater(
            v5Db.db.rawUpdate(
              "UPDATE mutasi_stok SET catatan = 'ubah' WHERE id = ?",
              <Object?>[mutRows.first['id']],
            ),
            throwsA(isA<DatabaseException>()),
          );
          if (startVersion >= 2) {
            await expectLater(
              v5Db.db.rawUpdate(
                "UPDATE transaksi_item SET urutan_baris = 99 WHERE id = 'z-item-pertama'",
              ),
              throwsA(isA<DatabaseException>()),
            );
          }

          // Trigger sync_audit_log append-only aktif.
          await v5Db.db.insert('sync_audit_log', <String, Object?>{
            'id': 'audit-mig-$startVersion',
            'waktu_log': '2026-12-06 10:00:00',
            'device_id': state.deviceId,
            'aksi': 'test_audit',
            'petugas': 'Owner',
          });
          await expectLater(
            v5Db.db.rawUpdate(
              "UPDATE sync_audit_log SET catatan = 'ubah' WHERE id = ?",
              <Object?>['audit-mig-$startVersion'],
            ),
            throwsA(isA<DatabaseException>()),
          );
          await expectLater(
            v5Db.db.delete(
              'sync_audit_log',
              where: 'id = ?',
              whereArgs: <Object?>['audit-mig-$startVersion'],
            ),
            throwsA(isA<DatabaseException>()),
          );

          // Idempotensi: panggil ulang applyV5Schema tidak mengubah data atau urutan.
          await AppDatabase.applyV6Schema(v5Db.db, now: fixedNow);
          final stateAgain = await syncRepo.getSyncState();
          expect(stateAgain.deviceId, state.deviceId);
          expect(stateAgain.deviceCode, 'A');

          await v5Db.close();
        }
      },
    );

    test(
      'PembelianRepository.cekKelayakanReversal sync-safe berbasis hlc_timestamp (tanpa rowid)',
      () async {
        final appDb = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        addTearDown(appDb.close);

        var currentTime = DateTime(2026, 12, 6, 10, 0);
        DateTime clock() => currentTime;

        final obatRepo = ObatRepository(appDb, clock: clock);
        final supplierRepo = SupplierRepository(appDb, clock: clock);
        final pembelianRepo = PembelianRepository(appDb, clock: clock);
        final stokRepo = StokRepository(appDb, clock: clock);
        final trxRepo = TransaksiRepository(
          appDb,
          pengaturanRepository: PengaturanRepository(appDb, clock: clock),
          clock: clock,
        );

        const obat = Obat(
          id: 'o-rev-hlc',
          kodeSku: 'OBT-A-0100',
          namaObat: 'Amoxicillin Reversal',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Strip',
          hargaJualDasar: 10000,
          hargaBeliReferensi: 7000,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-rev-hlc',
          obatId: 'o-rev-hlc',
          namaSatuan: 'Strip',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 10000,
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        );
        await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);

        const supplier = Supplier(
          id: 'sup-rev-1',
          kodeSupplier: 'SUP-A-0001',
          namaSupplier: 'PBF Uji Reversal',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        await supplierRepo.saveSupplier(supplier);

        final draft = await pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: await pembelianRepo.generateNextNomorPenerimaan(),
          nomorFaktur: 'FKT-REV-001',
          supplierId: supplier.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          metodePembayaran: MetodePembayaranPembelian.tunai,
          verifikasiFisikSesuai: true,
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obat,
              satuan: sat,
              nomorBatch: 'B-REV-01',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 10,
              hargaBeliSatuan: 7000,
            ),
          ],
        );

        final posted = await pembelianRepo.postingPembelian(draft.pembelian.id);
        final layakAwal = await pembelianRepo.canBatalkanPembelian(posted.pembelian.id);
        expect(layakAwal.allowed, isTrue);

        // Catat transaksi penjualan pasca-posting (HLC lebih tinggi).
        currentTime = DateTime(2026, 12, 6, 10, 5);
        await trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(
              obat: obat,
              satuan: sat,
              qtyInput: 2,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        );

        final layakSetelahJual =
            await pembelianRepo.canBatalkanPembelian(posted.pembelian.id);
        expect(layakSetelahJual.allowed, isFalse);

        // Faktur kedua pada batch baru tanpa mutasi pasca-posting tetap bisa dibatalkan.
        currentTime = DateTime(2026, 12, 6, 10, 10);
        final draft2 = await pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: await pembelianRepo.generateNextNomorPenerimaan(),
          nomorFaktur: 'FKT-REV-002',
          supplierId: supplier.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          metodePembayaran: MetodePembayaranPembelian.tunai,
          verifikasiFisikSesuai: true,
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obat,
              satuan: sat,
              nomorBatch: 'B-REV-02',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 5,
              hargaBeliSatuan: 7000,
            ),
          ],
        );
        final posted2 = await pembelianRepo.postingPembelian(draft2.pembelian.id);
        final layak2 = await pembelianRepo.canBatalkanPembelian(posted2.pembelian.id);
        expect(layak2.allowed, isTrue);

        final reversed = await pembelianRepo.batalkanPembelian(
          pembelianId: posted2.pembelian.id,
          alasanBatal: 'Salah input nomor faktur uji',
        );
        expect(reversed.pembelian.statusFaktur, StatusFaktur.dibatalkan);

        final batchSummaries = await stokRepo.listBatchSummaries(obat.id);
        final b2 = batchSummaries.firstWhere((b) => b.batch.nomorBatch == 'B-REV-02');
        expect(b2.saldoAktif, 0);

        // Cek juga SP & SO urutan_baris terisi >= 1.
        final sp = await pembelianRepo.saveDraftSuratPesanan(
          nomorSp: await pembelianRepo.generateNextNomorSp(JenisSp.reguler),
          jenisSp: JenisSp.reguler,
          supplierId: supplier.id,
          tanggalSpInput: '2026-12-06',
          items: const <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: obat,
              satuan: sat,
              qtyPesanInput: 3,
            ),
          ],
        );
        expect(sp.items.single.urutanBaris, 1);

        final soRepo = StokOpnameRepository(
          appDb,
          pengaturanRepository: PengaturanRepository(appDb, clock: clock),
          clock: clock,
        );
        final so = await soRepo.mulaiSesiOpname(
          modeOpname: ModeOpname.penuh,
        );
        expect(so.items, isNotEmpty);
        expect(so.items.first.urutanBaris, 1);
      },
    );
  });
}
