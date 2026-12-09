import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  late StokOpnameRepository soRepo;
  final today = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => today);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => today,
    );
    soRepo = StokOpnameRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => today,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> createObat({
    required String id,
    required String sku,
    required String nama,
    required GolonganObat golongan,
    required JenisSp jenisSp,
    String? lokasiRak,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      bentukSediaan: 'Tablet',
      kekuatan: '500 mg',
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: golongan.defaultWajibResep,
      lemariKhususNpp: golongan.isNpp,
      satuanDasar: 'Tablet',
      hargaJualDasar: 1500,
      hargaBeliReferensi: 800,
      lokasiRak: lokasiRak,
      createdAt: today.toIso8601String(),
      updatedAt: today.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-s1',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: 1500,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Modul Stok Opname (SO) & Pengamanan Terkendali', () {
    test('Anti-stale finalisasi memakai stok_sistem_final real-time, pisahkan karantina_masuk vs opname, & batch tetap aktif bila ada layak > 0', () async {
      final d = await createObat(
        id: 'o-so-1',
        sku: 'OBT-0001',
        nama: 'Paracetamol SO',
        golongan: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        lokasiRak: 'Rak A1',
      );
      final sat = d.satuanList.first;
      await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-SO-01',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 20,
        hargaBeliSatuanInput: 800,
      );

      // Mulai SO Penuh (stok_sistem_awal = 20).
      final draft = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      expect(draft.items.single.stokSistemAwal, 20);

      // Di tengah sesi SO draft, kasir menjual 4 unit (stok riil menjadi 16).
      await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: d.obat, satuan: sat, qtyInput: 4),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 6000,
      );

      // Petugas menghitung fisik: 12 layak + 3 rusak/ED (total fisik 15 vs real-time 16 -> selisih -1, + 3 karantina_masuk).
      await soRepo.updateItemHitung(
        stokOpnameId: draft.opname.id,
        itemId: draft.items.single.id,
        qtyFisikLayak: 12,
        qtyFisikRusakEd: 3,
        alasanSelisih: '1 hilang dan 3 blister rusak',
      );

      final finalized = await soRepo.finalisasiStokOpname(
        stokOpnameId: draft.opname.id,
      );
      final item = finalized.items.single;
      expect(item.stokSistemAwal, 20);
      expect(item.stokSistemFinal, 16);
      expect(item.selisihQty, -1);
      expect(item.mutasiOpnameId, isNotNull);
      expect(item.mutasiKarantinaId, isNotNull);

      // Saldo real batch wajib tepat 12 aktif dan 3 karantina; status_batch wajib tetap aktif!
      final batches = await stokRepo.listBatchSummaries(d.obat.id, hariIni: today);
      expect(batches.single.saldoAktif, 12);
      expect(batches.single.saldoKarantina, 3);
      expect(batches.single.batch.statusBatch, StatusBatch.aktif);

      // Rekonsiliasi eksplisit SUM(efek_stok_*) di tabel mutasi_stok.
      final recon = await appDb.db.rawQuery(
        'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS akt, COALESCE(SUM(efek_stok_karantina), 0) AS kar FROM mutasi_stok WHERE batch_id = ?',
        <Object?>[batches.single.batch.id],
      );
      expect(recon.first['akt'], 12);
      expect(recon.first['kar'], 3);
    });

    test('Tambah batch temuan layak vs batch temuan sudah ED (layak > 0 ditolak; rusak/ED masuk karantina dengan saldoAktif == 0)', () async {
      final d = await createObat(
        id: 'o-tem',
        sku: 'OBT-0002',
        nama: 'Antasida Temuan',
        golongan: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
      );
      final draft = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);

      // Batch temuan sudah ED dengan qtyFisikLayak > 0 ditolak!
      await expectLater(
        soRepo.tambahBatchTemuan(
          stokOpnameId: draft.opname.id,
          obatId: d.obat.id,
          nomorBatch: 'B-TEM-ED',
          tanggalEdInput: '2026-12-01',
          qtyFisikLayak: 2,
          qtyFisikRusakEd: 0,
          hppSatuanDasar: 500,
          alasanSelisih: 'Temuan gudang belakang',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Batch temuan sudah ED dimasukkan sebagai qtyFisikRusakEd -> diterima.
      await soRepo.tambahBatchTemuan(
        stokOpnameId: draft.opname.id,
        obatId: d.obat.id,
        nomorBatch: 'B-TEM-ED',
        tanggalEdInput: '2026-12-01',
        qtyFisikLayak: 0,
        qtyFisikRusakEd: 5,
        hppSatuanDasar: 500,
        alasanSelisih: 'Temuan barang ED di pojok rak',
      );
      // Batch temuan masih layak jual -> diterima.
      await soRepo.tambahBatchTemuan(
        stokOpnameId: draft.opname.id,
        obatId: d.obat.id,
        nomorBatch: 'B-TEM-OK',
        tanggalEdInput: '12/2028',
        qtyFisikLayak: 7,
        qtyFisikRusakEd: 0,
        hppSatuanDasar: 600,
        alasanSelisih: 'Selipan stok masuk lama',
      );

      await soRepo.finalisasiStokOpname(stokOpnameId: draft.opname.id);
      final batches = await stokRepo.listBatchSummaries(d.obat.id, hariIni: today);
      final edBatch = batches.firstWhere((b) => b.batch.nomorBatch == 'B-TEM-ED');
      final okBatch = batches.firstWhere((b) => b.batch.nomorBatch == 'B-TEM-OK');

      expect(edBatch.saldoAktif, 0);
      expect(edBatch.saldoKarantina, 5);
      // R3 (P1-18): mutasi unit karantina hasil SO tidak pernah mengubah status_batch tingkat lot.
      expect(edBatch.batch.statusBatch, StatusBatch.aktif);

      expect(okBatch.saldoAktif, 7);
      expect(okBatch.saldoKarantina, 0);
      expect(okBatch.batch.statusBatch, StatusBatch.aktif);
    });

    test('Mode Cek Fisik Karantina tidak ubah stok aktif & selisih NPP/OOT/Prekursor hard-block tanpa investigasi + APJ/SIPA', () async {
      final npp = await createObat(
        id: 'o-so-npp',
        sku: 'OBT-0003',
        nama: 'Alprazolam 0.5 mg',
        golongan: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        lokasiRak: 'Lemari NPP',
      );
      final oot = await createObat(
        id: 'o-so-oot',
        sku: 'OBT-0004',
        nama: 'Tramadol SO',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.oot,
        lokasiRak: 'Rak OOT',
      );

      final bNpp = await stokRepo.catatStokMasuk(
        obatId: npp.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-NPP-SO',
        tanggalEdInput: '12/2028',
        satuan: npp.satuanList.first,
        qtyInput: 10,
        hargaBeliSatuanInput: 800,
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: npp.obat.id,
        batchId: bNpp.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: npp.satuanList.first,
        qtyInput: 2,
        catatan: 'Tablet pecah',
      );
      await stokRepo.catatStokMasuk(
        obatId: oot.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-OOT-SO',
        tanggalEdInput: '12/2028',
        satuan: oot.satuanList.first,
        qtyInput: 15,
        hargaBeliSatuanInput: 800,
      );

      // Uji 6 mode filter cakupan.
      final soNpp = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.parsialNpp);
      expect(soNpp.items.length, 1);
      expect(soNpp.items.single.obatId, npp.obat.id);

      final soOot = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.parsialOotPrekursor,
      );
      expect(soOot.items.length, 1);
      expect(soOot.items.single.obatId, oot.obat.id);

      final soRak = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.parsialRak,
        lokasiRak: 'Lemari NPP',
      );
      expect(soRak.items.single.obatId, npp.obat.id);

      final soPilih = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.parsialPilih,
        selectedObatIds: <String>[oot.obat.id],
      );
      expect(soPilih.items.single.obatId, oot.obat.id);

      // Mode cek_karantina: tidak ubah stok aktif walau ada selisih fisik karantina.
      final soKar = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.cekKarantina,
      );
      expect(soKar.items.single.stokSistemAwal, 2);
      await soRepo.updateItemHitung(
        stokOpnameId: soKar.opname.id,
        itemId: soKar.items.single.id,
        qtyFisikLayak: 0,
        qtyFisikRusakEd: 1,
        alasanSelisih: '1 tablet hilang dari kotak karantina',
        hasilInvestigasi: 'Ditinjau ulang CCTV rak karantina',
      );
      final finalKar = await soRepo.finalisasiStokOpname(
        stokOpnameId: soKar.opname.id,
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-01',
      );
      expect(finalKar.opname.adaSelisihTerkendali, isTrue);
      // Saldo aktif & karantina di mutasi_stok TIDAK berubah oleh cek_karantina.
      final batchAfterKar =
          (await stokRepo.listBatchSummaries(npp.obat.id)).single;
      expect(batchAfterKar.saldoAktif, 8);
      expect(batchAfterKar.saldoKarantina, 2);

      // Hard-block selisih NPP tanpa alasan/investigasi atau tanpa APJ+SIPA.
      await soRepo.updateItemHitung(
        stokOpnameId: soNpp.opname.id,
        itemId: soNpp.items.single.id,
        qtyFisikLayak: 7,
        qtyFisikRusakEd: 0,
      );
      await expectLater(
        soRepo.finalisasiStokOpname(
          stokOpnameId: soNpp.opname.id,
          namaApoteker: 'apt. Dian',
          nomorSipa: 'SIPA-01',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      await soRepo.updateItemHitung(
        stokOpnameId: soNpp.opname.id,
        itemId: soNpp.items.single.id,
        qtyFisikLayak: 7,
        qtyFisikRusakEd: 0,
        alasanSelisih: 'Selisih 1 tablet saat dispensing',
        hasilInvestigasi: 'Resep tanggal 5 terlewat input, disusulkan catatan',
      );
      await expectLater(
        soRepo.finalisasiStokOpname(
          stokOpnameId: soNpp.opname.id,
          namaApoteker: '',
          nomorSipa: '',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final finalNpp = await soRepo.finalisasiStokOpname(
        stokOpnameId: soNpp.opname.id,
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-01',
      );
      expect(finalNpp.opname.adaSelisihTerkendali, isTrue);
      expect(
        (await stokRepo.listBatchSummaries(npp.obat.id)).single.saldoAktif,
        7,
      );
    });

    test('Regresi QA #1: batch karantina ditolak di tambahBatchTemuan, batch dimusnahkan di tengah draft ditolak saat finalisasi, & cek ED terhadap tanggal finalisasi', () async {
      final obat = await createObat(
        id: 'o-so-reg1',
        sku: 'OBT-0091',
        nama: 'Amoxicillin Regresi SO',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
      );
      final sat = obat.satuanList.first;

      // Reproduksi A: batch B-KAR berstatus karantinaLot eksplisit (saldo_aktif=0, saldo_karantina=10).
      final bKar = await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-KAR',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 10,
        hargaBeliSatuanInput: 800,
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: bKar.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: sat,
        qtyInput: 10,
        catatan: 'Karantina penuh untuk uji regresi',
      );
      await stokRepo.ubahStatusLotBatch(
        obatId: obat.obat.id,
        batchId: bKar.batch.id,
        statusBaru: StatusBatch.karantinaLot,
      );
      final karSummary = (await stokRepo.listBatchSummaries(obat.obat.id))
          .firstWhere((b) => b.batch.id == bKar.batch.id);
      expect(karSummary.batch.statusBatch, StatusBatch.karantinaLot);
      expect(karSummary.saldoAktif, 0);
      expect(karSummary.saldoKarantina, 10);

      final draftA = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      await expectLater(
        soRepo.tambahBatchTemuan(
          stokOpnameId: draftA.opname.id,
          obatId: obat.obat.id,
          nomorBatch: 'B-KAR',
          tanggalEdInput: '12/2028',
          qtyFisikLayak: 5,
          qtyFisikRusakEd: 0,
          alasanSelisih: 'Coba hidupkan batch karantina',
        ),
        throwsA(isA<BatchStatusException>()),
      );
      final karAfterA = (await stokRepo.listBatchSummaries(obat.obat.id))
          .firstWhere((b) => b.batch.id == bKar.batch.id);
      expect(karAfterA.saldoAktif, 0);
      expect(karAfterA.saldoKarantina, 10);

      // Reproduksi B: batch B-MUS aktif saat mulai draft SO (batchId != null), lalu dimusnahkan & ditutup lot-nya sebelum finalisasi.
      final bMus = await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-MUS',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 10,
        hargaBeliSatuanInput: 800,
      );
      final draftB = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      expect(
        draftB.items.any((i) => i.batchId == bMus.batch.id),
        isTrue,
      );

      // Karantina penuh, musnahkan B-MUS, lalu tandai status lot dimusnahkanLot sebelum finalisasi.
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: bMus.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: sat,
        qtyInput: 10,
        catatan: 'Pindah ke karantina',
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: bMus.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: sat,
        qtyInput: 10,
        noDokumenRef: 'BA-MUS-01',
        catatan: 'Dimusnahkan sebelum finalisasi SO',
      );
      await stokRepo.ubahStatusLotBatch(
        obatId: obat.obat.id,
        batchId: bMus.batch.id,
        statusBaru: StatusBatch.dimusnahkanLot,
      );

      final mutasiCountBefore = (await appDb.db.rawQuery(
        'SELECT COUNT(*) AS c FROM mutasi_stok WHERE batch_id = ?',
        <Object?>[bMus.batch.id],
      ))
          .first['c'] as int;

      await expectLater(
        soRepo.finalisasiStokOpname(stokOpnameId: draftB.opname.id),
        throwsA(isA<BatchStatusException>()),
      );

      final mutasiCountAfter = (await appDb.db.rawQuery(
        'SELECT COUNT(*) AS c FROM mutasi_stok WHERE batch_id = ?',
        <Object?>[bMus.batch.id],
      ))
          .first['c'] as int;
      expect(mutasiCountAfter, mutasiCountBefore);
      final draftBReload = (await soRepo.getStokOpnameDetail(draftB.opname.id))!;
      expect(draftBReload.opname.statusOpname, StatusOpname.draft);

      // Reproduksi C: batch melewati ED pada tanggal finalisasi (clock maju ke tanggal ED).
      var currentClock = DateTime(2026, 12, 6, 10, 0);
      final dynamicSoRepo = StokOpnameRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => currentClock,
      );
      await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-ED-MID',
        tanggalEdInput: '2026-12-10',
        satuan: sat,
        qtyInput: 6,
        hargaBeliSatuanInput: 800,
      );
      final draftC = await dynamicSoRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.penuh,
      );
      final itemEd = draftC.items.firstWhere(
        (i) => i.nomorBatchSnapshot == 'B-ED-MID',
      );

      // Maju waktu ke tanggal ED (2026-12-10): qtyFisikLayak > 0 wajib ditolak saat finalisasi.
      currentClock = DateTime(2026, 12, 10, 9, 0);
      await expectLater(
        dynamicSoRepo.finalisasiStokOpname(stokOpnameId: draftC.opname.id),
        throwsA(isA<DomainValidationException>()),
      );

      // Pindahkan seluruh qty ke rusak/ED -> finalisasi diterima dan masuk karantina dengan saldoAktif == 0.
      await dynamicSoRepo.updateItemHitung(
        stokOpnameId: draftC.opname.id,
        itemId: itemEd.id,
        qtyFisikLayak: 0,
        qtyFisikRusakEd: 6,
        alasanSelisih: 'Sudah melewati ED saat finalisasi SO',
      );
      await dynamicSoRepo.finalisasiStokOpname(stokOpnameId: draftC.opname.id);
      final edAfter = (await stokRepo.listBatchSummaries(
        obat.obat.id,
        hariIni: currentClock,
      ))
          .firstWhere((b) => b.batch.nomorBatch == 'B-ED-MID');
      expect(edAfter.saldoAktif, 0);
      expect(edAfter.saldoKarantina, 6);
      expect(edAfter.batch.statusBatch, StatusBatch.aktif);
    });
  });
}
