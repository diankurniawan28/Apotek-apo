import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/resep_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/utils/bud_calculator.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PenggunaRepository penggunaRepo;
  late ResepRepository resepRepo;
  final now = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => now);
    stokRepo = StokRepository(appDb, clock: () => now);
    penggunaRepo = PenggunaRepository(appDb, clock: () => now);
    resepRepo = ResepRepository(appDb, clock: () => now);
  });

  tearDown(() async {
    await appDb.close();
  });

  group('Kalkulator BUD racikan', () {
    final tanggalRacik = DateTime(2026, 12, 6);

    test('Batasan praktik per bentuk sediaan dan flag etiket', () {
      final puyer = BudCalculator.hitung(
        bentuk: BentukRacikan.puyer,
        tanggalRacik: tanggalRacik,
      );
      expect(puyer.budHari, 180);
      expect(
        puyer.budTanggalIso,
        '2027-06-04',
      );
      expect(puyer.warnaEtiketOtomatis, WarnaEtiket.putih);
      expect(puyer.kocokDahuluOtomatis, isFalse);

      final salep = BudCalculator.hitung(
        bentuk: BentukRacikan.salep,
        tanggalRacik: tanggalRacik,
      );
      expect(salep.budHari, 30);
      expect(salep.warnaEtiketOtomatis, WarnaEtiket.biru);

      final air = BudCalculator.hitung(
        bentuk: BentukRacikan.sirup,
        subtipeCairan: SubtipeCairanRacikan.airTanpaPengawet,
        tanggalRacik: tanggalRacik,
      );
      expect(air.budHari, 7);

      final suspensi = BudCalculator.hitung(
        bentuk: BentukRacikan.sirup,
        subtipeCairan: SubtipeCairanRacikan.suspensi,
        tanggalRacik: tanggalRacik,
      );
      expect(suspensi.budHari, 35);
      expect(suspensi.kocokDahuluOtomatis, isTrue);
    });

    test('Batas produksi awal dan ED terpendek memotong BUD', () {
      final produksi = BudCalculator.hitung(
        bentuk: BentukRacikan.kapsul,
        tanggalRacik: tanggalRacik,
        batasProduksiAwalHari: 30,
      );
      expect(produksi.budHari, 30);

      final ed = BudCalculator.hitung(
        bentuk: BentukRacikan.puyer,
        tanggalRacik: tanggalRacik,
        earliestBatchEd: DateTime(2027, 1, 1),
      );
      expect(ed.budHari, 26);
      expect(ed.budTanggalIso, '2027-01-01');
      expect(ed.earliestBatchEdIso, '2027-01-01');
    });

    test('Sediaan steril ditolak dan ED hari ini ditolak', () {
      expect(
        () => BudCalculator.hitung(
          bentuk: BentukRacikan.steril,
          tanggalRacik: tanggalRacik,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => BudCalculator.hitung(
          bentuk: BentukRacikan.puyer,
          tanggalRacik: tanggalRacik,
          earliestBatchEd: tanggalRacik,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('Alur resep, skrining, dan peracikan', () {
    late Pengguna apj;
    late ObatWithSatuan obat;

    setUp(() async {
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Nadia',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-RSP-1',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );

      const data = Obat(
        id: 'obat-racik-1',
        kodeSku: 'OBT-RACIK-1',
        namaObat: 'Amoxicillin Racikan (Uji)',
        golonganObat: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: true,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1200,
        hargaBeliReferensi: 700,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'obat-racik-1-s1',
        obatId: 'obat-racik-1',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1200,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: data, satuanList: const <SatuanObat>[satuan]);
      obat = (await obatRepo.getObatWithSatuan(data.id))!;

      await stokRepo.catatStokMasuk(
        obatId: data.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-RACIK-1',
        tanggalEdInput: '06/2027',
        satuan: satuan,
        qtyInput: 20,
        hargaBeliSatuanInput: 700,
      );
    });

    test('Catatan mirip bukti tetap utuh, PIN salah dan edit draf menahan skrining', () async {
      const note = 'Uji\n[RSP:v1:00000000-0000-0000-0000-000000000000]';
      Future<ResepDetail> simpan(String? id, int qty) => resepRepo.simpanDraftResep(
        resepId: id, tanggalResepInput: '2026-12-05', jenisResep: JenisResep.racikan,
        namaPasien: 'Pasien Uji', namaDokter: 'Dokter Uji', catatan: note,
        items: [ResepItemInput(obatId: obat.obat.id, satuanId: obat.satuanList.first.id,
            qtyInput: qty, isRacikan: true, signa: '3x1', aturanPakai: 'Uji')],
        aktorId: apj.id,
      );
      final awal = (await simpan(null, 2)).resep;
      expect(await resepRepo.sudahDicatat(awal), isFalse);
      Future<void> catat(String pin) async => resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(awal.id))!.versiDiperiksa,
        resepId: awal.id, nomorPenanda: awal.nomorResep, apotekerId: apj.id, pin: pin,
      );
      await expectLater(catat('000000'), throwsA(isA<DomainValidationException>()));
      expect((await resepRepo.getResepDetail(awal.id))!.resep.catatan, note);
      await catat('123456');
      final sah = (await resepRepo.getResepDetail(awal.id))!.resep;
      expect(await resepRepo.sudahDicatat(sah), isTrue);
      expect(await resepRepo.catatanForm(sah), note);
      final edit = (await simpan(awal.id, 3)).resep;
      expect(edit.nomorResep, awal.nomorResep);
      expect(await resepRepo.catatanForm(edit), note);
      expect(await resepRepo.sudahDicatat(edit), isFalse);
      await expectLater(resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(awal.id))!.versiDiperiksa,
        resepId: awal.id, administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin, apotekerId: apj.id,
      ), throwsA(isA<DomainValidationException>()));
    });

    for (final kasus in ['tanpa bukti', 'bukti silang', 'isi berubah']) {
      test('Peracikan terskrin menolak $kasus tanpa efek, pulih sekali', () async {
        Future<ResepDetail> buat() => resepRepo.simpanDraftResep(
          tanggalResepInput: '2026-12-05', jenisResep: JenisResep.racikan,
          namaPasien: 'Pasien Uji', namaDokter: 'Dokter Uji', aktorId: apj.id,
          items: [ResepItemInput(obatId: obat.obat.id, satuanId: obat.satuanList.first.id,
              qtyInput: 6, isRacikan: true, signa: '3x1', aturanPakai: 'Uji')],
        );
        final r1 = await buat();
        final id = r1.resep.id;
        Future<void> catat(Resep r) async => resepRepo.konfirmasiRsp(
          versiDiperiksa: (await resepRepo.getResepDetail(r.id))!.versiDiperiksa,
          resepId: r.id, nomorPenanda: r.nomorResep, apotekerId: apj.id, pin: '123456',
        );
        final db = appDb.db;
        await db.update('resep', {'status': 'terskrin'}, where: 'id = ?', whereArgs: [id]);
        if (kasus == 'bukti silang') {
          final r2 = await buat();
          await catat(r2.resep);
          final lain = (await resepRepo.getResepDetail(r2.resep.id))!.resep;
          await db.update('resep', {'catatan': lain.catatan}, where: 'id = ?', whereArgs: [id]);
        } else if (kasus == 'isi berubah') {
          await catat(r1.resep);
          await db.update('resep_item', {'signa': '2x1'}, where: 'resep_id = ?', whereArgs: [id]);
        }
        Future<List<Object>> keadaan() async => [
          for (final table in ['resep', 'resep_item', 'racikan', 'racikan_bahan',
              'batch_obat', 'mutasi_stok', 'audit_apotek', 'sync_outbox', 'transaksi', 'jurnal'])
            await db.query(table, orderBy: 'id'),
        ];
        Future<Racikan> racik([String? versi]) async => resepRepo.catatPeracikan(
          versiDiperiksa: versi ?? (await resepRepo.getResepDetail(id))!.versiDiperiksa,
          resepId: id, resepItemId: r1.items.single.item.id, bentuk: BentukRacikan.puyer,
          jumlahSediaan: 6, satuanSediaan: 'Bungkus', aturanPakai: 'Uji', aktorId: apj.id,
        );
        Future<int> saldo() async => (await db.rawQuery(
          'SELECT SUM(efek_stok_aktif) AS s FROM mutasi_stok WHERE obat_id = ?', [obat.obat.id],
        )).single['s'] as int;
        final awal = await keadaan();
        expect(await saldo(), 20);
        String? pesan;
        try {
          await racik();
        } on DomainValidationException catch (e) {
          pesan = e.message;
        }
        expect(await saldo(), 20, reason: 'Stok sebelum pemulihan RSP');
        expect(pesan, contains('konfirmasi RSP'));
        expect(await keadaan(), awal);
        final lama = (await resepRepo.getResepDetail(id))!.versiDiperiksa;
        await catat(r1.resep);
        final pulih = await keadaan();
        await expectLater(racik(lama), throwsA(isA<DomainValidationException>().having(
            (e) => e.message, 'alasan', contains('Muat ulang'))));
        expect(await keadaan(), pulih);
        await racik();
        expect(await saldo(), 14);
        expect(await db.query('racikan'), hasLength(1));
        final selesai = await keadaan();
        await expectLater(racik(), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'alasan', contains('sudah memiliki'))));
        expect(await keadaan(), selesai);
      });
    }

    test('Draft resep, skrining APJ, dan peracikan FEFO', () async {
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.racikan,
        namaPasien: 'Pasien Racikan',
        usiaTahun: 30,
        jenisKelamin: 'P',
        namaDokter: 'dr. Uji',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 6,
            aturanPakai: '3x sehari 1 bungkus',
            signa: '3x1',
            isRacikan: true,
          ),
        ],
        aktorId: apj.id,
      );

      expect(draft.resep.nomorResep, startsWith('RSP'));
      expect(draft.resep.status, StatusResep.draft);
      expect(draft.items, hasLength(1));
      expect(draft.items.first.item.qtyDasar, 6);

      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      final terskrin = await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );
      expect(terskrin.resep.status, StatusResep.terskrin);
      expect(terskrin.resep.apotekerSkriningId, apj.id);

      final racikan = await resepRepo.catatPeracikan(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        resepItemId: draft.items.first.item.id,
        bentuk: BentukRacikan.puyer,
        jumlahSediaan: 10,
        satuanSediaan: 'Bungkus',
        aturanPakai: '3x sehari 1 bungkus',
        bahanInputs: <RacikanBahanInput>[
          RacikanBahanInput(obatId: obat.obat.id, qtyDasar: 6),
        ],
        aktorId: apj.id,
      );

      expect(racikan.bentuk, BentukRacikan.puyer);
      expect(racikan.warnaEtiket, WarnaEtiket.putih);
      expect(racikan.budHari, lessThanOrEqualTo(180));
      expect(racikan.budTanggal, '2027-06-04');

      final saldoRows = await appDb.db.rawQuery(
        'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS s '
        'FROM mutasi_stok WHERE obat_id = ?',
        <Object?>[obat.obat.id],
      );
      expect(saldoRows.first['s'], 14);

      final detail = await resepRepo.getResepDetail(draft.resep.id);
      expect(detail!.items.first.racikan, isNotNull);
      expect(detail.items.first.bahanList.single.qtyDasar, 6);
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.ditangguhkan, apotekerId: apj.id,
      );
      Future<List<Object>> riwayat() async => [
        for (final t in ['resep', 'resep_item', 'racikan', 'racikan_bahan',
            'mutasi_stok', 'batch_obat', 'audit_apotek', 'sync_outbox'])
          await appDb.db.query(t, orderBy: 'id'),
      ];
      final sebelum = await riwayat();
      await expectLater(resepRepo.simpanDraftResep(
        resepId: draft.resep.id, tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.racikan, namaPasien: 'Pasien Racikan', namaDokter: 'dr. Uji',
        items: [ResepItemInput(obatId: obat.obat.id, satuanId: obat.satuanList.first.id,
            qtyInput: 3, aturanPakai: 'Uji', isRacikan: true)], aktorId: apj.id,
      ), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'alasan', contains('Riwayat racikan'))));
      expect(await riwayat(), sebelum);
    });

    test('Skrining tidak sesuai wajib catatan dan log komunikasi dokter',
        () async {
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.racikan,
        namaPasien: 'Pasien Dua',
        namaDokter: 'dr. Uji',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 2,
            isRacikan: true,
          ),
        ],
        aktorId: apj.id,
      );

      await expectLater(
        resepRepo.simpanSkriningResep(
          versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id,
          administratif: StatusSkrining.tidakSesuai,
          farmasetik: StatusSkrining.sesuai,
          klinis: StatusSkrining.sesuai,
          catatanAdministratif: 'Nama pasien tidak lengkap',
          statusTujuan: StatusResep.terskrin,
          apotekerId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('Log Komunikasi'),
          ),
        ),
      );

      await resepRepo.catatKomunikasiDokter(
        resepId: draft.resep.id,
        kanal: KanalKomunikasiDokter.telepon,
        lawanBicara: 'dr. Uji',
        hasil: 'Dokter mengonfirmasi identitas pasien dan dosis.',
        apotekerId: apj.id,
      );

      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.tidakSesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        catatanAdministratif: 'Nama pasien tidak lengkap, dikonfirmasi dokter',
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );

      await expectLater(
        resepRepo.catatPeracikan(
          versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id,
          resepItemId: draft.items.first.item.id,
          bentuk: BentukRacikan.puyer,
          jumlahSediaan: 5,
          satuanSediaan: 'Bungkus',
          aturanPakai: '2x sehari 1 bungkus',
          bahanInputs: <RacikanBahanInput>[
            RacikanBahanInput(obatId: obat.obat.id, qtyDasar: 99),
          ],
          aktorId: apj.id,
        ),
        throwsA(isA<InsufficientStockException>()),
      );
    });

    test('Salinan resep hanya oleh APJ dan bernomor SLR', () async {
      final pendamping = await penggunaRepo.buatPengguna(
        nama: 'Apt. Pendamping',
        peran: PeranPengguna.apotekerPendamping,
        pin: '123456',
        nomorSipa: 'SIPA-RSP-2',
        sipaKadaluarsa: '2028-12-31',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );

      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Salinan',
        namaDokter: 'dr. Uji',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 3,
            aturanPakai: '3x sehari 1 tablet',
          ),
        ],
        aktorId: apj.id,
      );

      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );

      await expectLater(
        resepRepo.buatSalinanResep(
          resepId: draft.resep.id,
          jenis: JenisSalinanResep.salinan,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: pendamping.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final salinan = await resepRepo.buatSalinanResep(
        resepId: draft.resep.id,
        jenis: JenisSalinanResep.salinan,
        statusPenyerahan: StatusPenyerahanSalinan.det,
        apotekerId: apj.id,
      );
      expect(salinan.nomorSalinan, startsWith('SLR'));
      expect(salinan.jenis, JenisSalinanResep.salinan);
      expect(salinan.apotekerId, apj.id);
    });
  });
}
