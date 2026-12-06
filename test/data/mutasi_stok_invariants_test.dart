import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  final fixedNow = DateTime(2026, 12, 6, 9, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting();
    obatRepo = ObatRepository(appDb, clock: () => fixedNow);
    stokRepo = StokRepository(appDb, clock: () => fixedNow);
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> createSampleObat() async {
    final obat = Obat(
      id: 'obat-inv-1',
      kodeSku: 'OBT-0001',
      namaObat: 'Amoxicillin 500 mg (Uji)',
      golonganObat: GolonganObat.keras,
      jenisSp: JenisSp.reguler,
      wajibResep: true,
      lemariKhususNpp: false,
      satuanDasar: 'Kapsul',
      hargaJualDasar: 1000,
      hargaBeliReferensi: 600,
      stokMinimal: 10,
      createdAt: fixedNow.toIso8601String(),
      updatedAt: fixedNow.toIso8601String(),
    );
    final satuanList = <SatuanObat>[
      const SatuanObat(
        id: 'sat-inv-1',
        obatId: 'obat-inv-1',
        namaSatuan: 'Kapsul',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
      ),
      const SatuanObat(
        id: 'sat-inv-2',
        obatId: 'obat-inv-1',
        namaSatuan: 'Strip',
        faktorKeDasar: 10,
        hargaJual: 9500,
        barcode: '89999990001',
      ),
    ];
    await obatRepo.saveObat(obat: obat, satuanList: satuanList);
    return (await obatRepo.getObatWithSatuan('obat-inv-1'))!;
  }

  group('Invarian SQLite Append-Only, Uang Integer, dan Stok', () {
    test('Trigger SQLite menolak UPDATE/DELETE mutasi_stok dan DELETE obat', () async {
      final detail = await createSampleObat();
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-INV-01',
        tanggalEdInput: '12/2027',
        satuan: detail.satuanList.first,
        qtyInput: 20,
        hargaBeliSatuanInput: 600,
      );

      final mutasiRows = await appDb.db.query('mutasi_stok');
      expect(mutasiRows.length, 1);
      final mutasiId = mutasiRows.first['id'] as String;

      await expectLater(
        appDb.db.update(
          'mutasi_stok',
          <String, Object?>{'qty_masuk': 999},
          where: 'id = ?',
          whereArgs: <Object?>[mutasiId],
        ),
        throwsA(isA<DatabaseException>()),
      );

      await expectLater(
        appDb.db.delete(
          'mutasi_stok',
          where: 'id = ?',
          whereArgs: <Object?>[mutasiId],
        ),
        throwsA(isA<DatabaseException>()),
      );

      await expectLater(
        appDb.db.delete(
          'obat',
          where: 'id = ?',
          whereArgs: <Object?>[detail.obat.id],
        ),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('Saldo batch dihitung dari SUM mutasi dan penolakan stok minus bersifat atomik', () async {
      final detail = await createSampleObat();
      final kapsul = detail.satuanList[0];
      final strip = detail.satuanList[1];

      final b1 = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-01',
        tanggalEdInput: '06/2027',
        satuan: strip,
        qtyInput: 2,
        hargaBeliSatuanInput: 6000,
      );
      expect(b1.saldoAktif, 20);

      await expectLater(
        stokRepo.catatKeluarFefo(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.pemakaianRacikan,
          satuan: kapsul,
          qtyInput: 25,
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      final batchesAfterFail = await stokRepo.listBatchSummaries(detail.obat.id);
      expect(batchesAfterFail.single.saldoAktif, 20);
      final mutasiAfterFail = await stokRepo.listMutasiStok(detail.obat.id);
      expect(mutasiAfterFail.length, 1);
    });

    test('obat arsip menolak stok masuk dan keluar FEFO, mutasi batch spesifik tetap tersedia', () async {
      final detail = await createSampleObat();
      final batch = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-ARCHIVE',
        tanggalEdInput: '12/2027',
        satuan: detail.satuanList.first,
        qtyInput: 20,
        hargaBeliSatuanInput: 600,
      );
      await obatRepo.arsipkanObat(detail.obat.id);

      await expectLater(
        stokRepo.catatStokMasuk(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-ARCHIVE-2',
          tanggalEdInput: '12/2027',
          satuan: detail.satuanList.first,
          qtyInput: 2,
          hargaBeliSatuanInput: 600,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        stokRepo.catatKeluarFefo(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.pemakaianRacikan,
          satuan: detail.satuanList.first,
          qtyInput: 1,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        obatRepo.saveObat(
          obat: detail.obat.copyWith(satuanDasar: 'Botol'),
          satuanList: detail.satuanList,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      final allowedQuarantine = await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: detail.satuanList.first,
        qtyInput: 1,
        catatan: 'Uji batch lama pada obat arsip',
      );
      expect(allowedQuarantine.efekStokAktif, -1);
    });

    test('edit satuan dapat menukar barcode dan nama atomik dengan ID tetap', () async {
      final detail = await createSampleObat();
      final updated = detail.satuanList.map((s) {
        if (s.id == 'sat-inv-2') {
          return s.copyWith(clearBarcode: true);
        }
        return s.copyWith(barcode: '89999990002');
      }).toList();
      await obatRepo.saveObat(obat: detail.obat, satuanList: updated);
      final reloaded = await obatRepo.getObatWithSatuan(detail.obat.id);
      expect(reloaded!.satuanList.map((s) => s.id).toSet(),
          <String>{'sat-inv-1', 'sat-inv-2'});
      expect(reloaded.satuanList.singleWhere((s) => s.id == 'sat-inv-1').barcode,
          '89999990002');
      expect(reloaded.satuanList.singleWhere((s) => s.id == 'sat-inv-2').barcode,
          isNull);
    });

    test('rekonsiliasi saldo aktif dan karantina cocok dengan ringkasan batch dan obat', () async {
      final detail = await createSampleObat();
      final unit = detail.satuanList.first;
      final batch = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-RECON',
        tanggalEdInput: '12/2027',
        satuan: unit,
        qtyInput: 9,
        hargaBeliSatuanInput: 600,
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: unit,
        qtyInput: 4,
        catatan: 'Rekonsiliasi uji',
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.returPbf,
        satuan: unit,
        qtyInput: 1,
        dariKarantina: true,
        noDokumenRef: 'RET-RECON-01',
      );

      final raw = await appDb.db.rawQuery('''
        SELECT COALESCE(SUM(efek_stok_aktif), 0) AS aktif,
               COALESCE(SUM(efek_stok_karantina), 0) AS karantina
        FROM mutasi_stok WHERE batch_id = ?
      ''', <Object?>[batch.batch.id]);
      final summary = (await stokRepo.listBatchSummaries(detail.obat.id)).single;
      expect(raw.single['aktif'], summary.saldoAktif);
      expect(raw.single['karantina'], summary.saldoKarantina);
      expect(summary.saldoAktif, 5);
      expect(summary.saldoKarantina, 3);
      final obatRaw = await appDb.db.rawQuery('''
        SELECT COALESCE(SUM(efek_stok_aktif), 0) AS aktif
        FROM mutasi_stok WHERE obat_id = ?
      ''', <Object?>[detail.obat.id]);
      final obatSummary = await obatRepo.getObatSummary(detail.obat.id);
      expect(obatRaw.single['aktif'], 5);
      expect(obatSummary!.totalStokLayakJual, 5);
    });

    test('Check constraint SQLite menolak harga jual negatif dan barcode duplikat antar obat', () async {
      await createSampleObat();

      await expectLater(
        appDb.db.rawInsert('''
          INSERT INTO obat (
            id, kode_sku, nama_obat, golongan_obat, jenis_sp, wajib_resep,
            lemari_khusus_npp, kondisi_suhu, satuan_dasar, harga_jual_dasar,
            harga_beli_referensi, stok_minimal, status_retur_pbf,
            status_dijual, is_aktif, created_at, updated_at
          ) VALUES (
            'obat-neg', 'OBT-0002', 'Negatif', 'bebas', 'reguler', 0,
            0, 'suhu_ruang', 'Tablet', -100, 0, 0, 'bebas', 1, 1,
            '2026-12-06', '2026-12-06'
          )
        '''),
        throwsA(isA<DatabaseException>()),
      );

      const obat2 = Obat(
        id: 'obat-inv-2',
        kodeSku: 'OBT-0002',
        namaObat: 'Obat Barcode Sama',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 500,
        createdAt: '2026-12-06T09:00:00Z',
        updatedAt: '2026-12-06T09:00:00Z',
      );
      await expectLater(
        obatRepo.saveObat(
          obat: obat2,
          satuanList: const <SatuanObat>[
            SatuanObat(
              id: 'sat-dup-1',
              obatId: 'obat-inv-2',
              namaSatuan: 'Tablet',
              faktorKeDasar: 1,
              isSatuanDasar: true,
              hargaJual: 500,
              barcode: '89999990001',
            ),
          ],
        ),
        throwsA(isA<DuplicateBarcodeException>()),
      );
    });
  });
}
