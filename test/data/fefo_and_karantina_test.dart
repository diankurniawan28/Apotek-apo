import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  final today = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting();
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> createObat() async {
    const obat = Obat(
      id: 'obat-fefo-1',
      kodeSku: 'OBT-0010',
      namaObat: 'Cefadroxil 500 mg (Uji)',
      golonganObat: GolonganObat.keras,
      jenisSp: JenisSp.reguler,
      wajibResep: true,
      lemariKhususNpp: false,
      satuanDasar: 'Kapsul',
      hargaJualDasar: 1500,
      createdAt: '2026-12-06T00:00:00Z',
      updatedAt: '2026-12-06T00:00:00Z',
    );
    const satuan = SatuanObat(
      id: 'sat-fefo-1',
      obatId: 'obat-fefo-1',
      namaSatuan: 'Kapsul',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: 1500,
    );
    await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[satuan]);
    return (await obatRepo.getObatWithSatuan('obat-fefo-1'))!;
  }

  group('Aturan FEFO, Blokir ED, Karantina, dan Pemusnahan', () {
    test('FEFO memblokir ED < hari_ini & ED == hari_ini, memakai tie-breaker FIFO dan memecah lintas batch atomik', () async {
      final detail = await createObat();
      final kapsul = detail.satuanList.single;

      // Batch ED lewat (-5 hari) dan tepat hari-H (2026-12-06): keduanya wajib diblokir jual.
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-PAST',
        tanggalEdInput: '2026-12-01',
        satuan: kapsul,
        qtyInput: 10,
        hargaBeliSatuanInput: 1000,
        waktuMutasiOverride: today.subtract(const Duration(days: 20)),
      );
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-TODAY',
        tanggalEdInput: '2026-12-06',
        satuan: kapsul,
        qtyInput: 10,
        hargaBeliSatuanInput: 1000,
        waktuMutasiOverride: today.subtract(const Duration(days: 15)),
      );

      // Dua batch dengan ED sama (2027-01-31): FIFO tanggal_masuk lebih awal keluar dulu.
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-SAME-ED-2',
        tanggalEdInput: '01/2027',
        satuan: kapsul,
        qtyInput: 6,
        hargaBeliSatuanInput: 1000,
        waktuMutasiOverride: today.subtract(const Duration(days: 3)),
      );
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-SAME-ED-1',
        tanggalEdInput: '01/2027',
        satuan: kapsul,
        qtyInput: 5,
        hargaBeliSatuanInput: 1000,
        waktuMutasiOverride: today.subtract(const Duration(days: 10)),
      );
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-LATER',
        tanggalEdInput: '06/2027',
        satuan: kapsul,
        qtyInput: 10,
        hargaBeliSatuanInput: 1000,
        waktuMutasiOverride: today.subtract(const Duration(days: 1)),
      );

      final preview = await stokRepo.previewKeluarFefo(
        obatId: detail.obat.id,
        satuan: kapsul,
        qtyInput: 12,
      );
      expect(preview.blockedExpiredBatches.length, 2);
      expect(preview.totalTersediaLayakJual, 21);
      expect(preview.cukup, isTrue);
      expect(preview.items.length, 3);
      expect(preview.items[0].batchSummary.batch.nomorBatch, 'B-SAME-ED-1');
      expect(preview.items[0].qtyDasarDiambil, 5);
      expect(preview.items[1].batchSummary.batch.nomorBatch, 'B-SAME-ED-2');
      expect(preview.items[1].qtyDasarDiambil, 6);
      expect(preview.items[2].batchSummary.batch.nomorBatch, 'B-LATER');
      expect(preview.items[2].qtyDasarDiambil, 1);

      final mutasiList = await stokRepo.catatKeluarFefo(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.pemakaianRacikan,
        satuan: kapsul,
        qtyInput: 12,
      );
      expect(mutasiList.length, 3);
      expect(mutasiList.last.saldoAkhirObat, 29);
      for (final m in mutasiList) {
        expect(m.qtyKeluar, m.qtyInput * m.faktorKonversiInput);
      }
      expect(
        mutasiList.fold<int>(0, (sum, m) => sum + m.qtyKeluar),
        12,
      );

      // Uji split lintas batch menggunakan satuan bertingkat (Strip = 10 Kapsul):
      // batch B-LATER sisa 9 kapsul + batch baru B-PACK 15 kapsul -> keluar 2 Strip (20 kapsul)
      // harus menghasilkan 9 kapsul (faktor 1) dan 11 kapsul (faktor 1) atau kelipatan tepat.
      const strip = SatuanObat(
        id: 'sat-fefo-strip',
        obatId: 'obat-fefo-1',
        namaSatuan: 'Strip',
        faktorKeDasar: 10,
        hargaJual: 14000,
      );
      await obatRepo.saveObat(
        obat: detail.obat,
        satuanList: <SatuanObat>[kapsul, strip],
      );
      await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-PACK',
        tanggalEdInput: '12/2027',
        satuan: kapsul,
        qtyInput: 15,
        hargaBeliSatuanInput: 1000,
        waktuMutasiOverride: today,
      );
      final packSplitMutasi = await stokRepo.catatKeluarFefo(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.pemakaianRacikan,
        satuan: strip,
        qtyInput: 2,
      );
      expect(packSplitMutasi.length, 2);
      for (final m in packSplitMutasi) {
        expect(m.qtyKeluar, m.qtyInput * m.faktorKonversiInput);
      }
      expect(
        packSplitMutasi.fold<int>(0, (sum, m) => sum + m.qtyKeluar),
        20,
      );

      // Permintaan 5 lagi harus ditolak karena sisa layak jual tinggal 4 (20 unit ED/hari-H tidak boleh diambil).
      await expectLater(
        stokRepo.catatKeluarFefo(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.pemakaianRacikan,
          satuan: kapsul,
          qtyInput: 5,
        ),
        throwsA(isA<InsufficientStockException>()),
      );
    });

    test('retur PBF dan recall pada batch ED, karantina/retur/pemusnahan wajib saldo & catatan, dan stok masuk batch non-aktif ditolak', () async {
      final detail = await createObat();
      final kapsul = detail.satuanList.single;

      final expiredBatch = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-ED-RETUR',
        tanggalEdInput: '2026-11-30',
        satuan: kapsul,
        qtyInput: 8,
        hargaBeliSatuanInput: 1000,
      );
      final todayBatch = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-ED-TODAY',
        tanggalEdInput: '2026-12-06',
        satuan: kapsul,
        qtyInput: 4,
        hargaBeliSatuanInput: 1000,
      );

      final retur = await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        jenisMutasi: JenisMutasi.returPbf,
        satuan: kapsul,
        qtyInput: 2,
        noDokumenRef: 'RET-01',
      );
      expect(retur.efekStokAktif, -2);
      final recall = await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: todayBatch.batch.id,
        jenisMutasi: JenisMutasi.penarikanRecall,
        satuan: kapsul,
        qtyInput: 1,
        noDokumenRef: 'RCL-01',
        perlakuanRecall: PerlakuanRecall.tanpaGanti,
      );
      expect(recall.efekStokAktif, -1);

      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: detail.obat.id,
          batchId: expiredBatch.batch.id,
          jenisMutasi: JenisMutasi.karantinaMasuk,
          satuan: kapsul,
          qtyInput: 99,
          catatan: 'Melebihi saldo',
        ),
        throwsA(isA<InsufficientStockException>()),
      );
      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: detail.obat.id,
          batchId: expiredBatch.batch.id,
          jenisMutasi: JenisMutasi.returPbf,
          satuan: kapsul,
          qtyInput: 99,
          noDokumenRef: 'RET-02',
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: kapsul,
        qtyInput: 6,
        catatan: 'ED lewat',
      );
      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: detail.obat.id,
          batchId: expiredBatch.batch.id,
          jenisMutasi: JenisMutasi.pemusnahan,
          satuan: kapsul,
          qtyInput: 2,
          noDokumenRef: 'BAP-X',
          catatan: '  ',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: detail.obat.id,
          batchId: expiredBatch.batch.id,
          jenisMutasi: JenisMutasi.pemusnahan,
          satuan: kapsul,
          qtyInput: 99,
          noDokumenRef: 'BAP-Y',
          catatan: 'Melebihi karantina',
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      // R3 (P1-18): mutasi unit karantinaMasuk tidak otomatis mengunci lot; ubah status lot eksplisit ke karantinaLot -> blokir stok masuk.
      await stokRepo.ubahStatusLotBatch(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        statusBaru: StatusBatch.karantinaLot,
      );
      await expectLater(
        stokRepo.catatStokMasuk(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-ED-RETUR',
          tanggalEdInput: '2026-11-30',
          satuan: kapsul,
          qtyInput: 1,
          hargaBeliSatuanInput: 1000,
        ),
        throwsA(isA<BatchStatusException>()),
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: kapsul,
        qtyInput: 6,
        noDokumenRef: 'BAP-Z',
        catatan: 'Pemusnahan penuh',
      );
      await stokRepo.ubahStatusLotBatch(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        statusBaru: StatusBatch.dimusnahkanLot,
      );
      await expectLater(
        stokRepo.catatStokMasuk(
          obatId: detail.obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-ED-RETUR',
          tanggalEdInput: '2026-11-30',
          satuan: kapsul,
          qtyInput: 1,
          hargaBeliSatuanInput: 1000,
        ),
        throwsA(isA<BatchStatusException>()),
      );
    });

    test('Alur karantina batch ED, pemusnahan wajib BAP, dan penutupan lot eksplisit ke dimusnahkanLot', () async {
      final detail = await createObat();
      final kapsul = detail.satuanList.single;

      final expiredBatch = await stokRepo.catatStokMasuk(
        obatId: detail.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-EXP-KAR',
        tanggalEdInput: '2026-11-30',
        satuan: kapsul,
        qtyInput: 8,
        hargaBeliSatuanInput: 1000,
      );

      // Pindahkan 8 unit ED ke karantina.
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: kapsul,
        qtyInput: 8,
        noDokumenRef: 'KAR-001',
        catatan: 'Kedaluwarsa akhir Nov 2026',
      );

      // P1-15: returPelangganKarantina manual di StokRepository ditolak (wajib via Riwayat Transaksi).
      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: detail.obat.id,
          batchId: expiredBatch.batch.id,
          jenisMutasi: JenisMutasi.returPelangganKarantina,
          satuan: kapsul,
          qtyInput: 2,
          catatan: 'Retur kemasan terbuka dari pasien',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final summaryBeforeDestroy = await obatRepo.getObatSummary(detail.obat.id);
      expect(summaryBeforeDestroy!.totalStokLayakJual, 0);
      expect(summaryBeforeDestroy.totalStokEdAktif, 0);
      expect(summaryBeforeDestroy.totalStokKarantina, 8);

      // Pemusnahan tanpa No. BAP wajib ditolak.
      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: detail.obat.id,
          batchId: expiredBatch.batch.id,
          jenisMutasi: JenisMutasi.pemusnahan,
          satuan: kapsul,
          qtyInput: 8,
          noDokumenRef: '',
          catatan: 'Pemusnahan obat ED',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Pemusnahan dengan BAP valid mengurangi karantina menjadi 0 (R3: status lot tetap aktif sampai diubah eksplisit).
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: kapsul,
        qtyInput: 8,
        noDokumenRef: 'BAP-2026-12-01',
        catatan: 'Pemusnahan sesuai BAP SIPA',
      );

      var batches = await stokRepo.listBatchSummaries(detail.obat.id);
      expect(batches.single.batch.statusBatch, StatusBatch.aktif);
      expect(batches.single.saldoAktif, 0);
      expect(batches.single.saldoKarantina, 0);

      await stokRepo.ubahStatusLotBatch(
        obatId: detail.obat.id,
        batchId: expiredBatch.batch.id,
        statusBaru: StatusBatch.dimusnahkanLot,
      );
      batches = await stokRepo.listBatchSummaries(detail.obat.id);
      expect(batches.single.batch.statusBatch, StatusBatch.dimusnahkanLot);
    });
  });
}
