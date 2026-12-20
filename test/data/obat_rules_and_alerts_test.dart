import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/ai_review.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/seed/dummy_data_seeder.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/alert_evaluator.dart';
import 'package:apotek_app/domain/utils/obat_rules.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  final today = DateTime(2026, 12, 6, 8, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting();
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
  });

  tearDown(() async {
    await appDb.close();
  });

  const obat = Obat(
      id: 'foto-uji',
      kodeSku: 'OBT-0060',
      namaObat: 'Contoh',
      nieBpom: 'ABC1234567890A1',
      bentukSediaan: 'Tablet',
      kekuatan: '5 mg',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: 500,
      createdAt: '2026-12-06T00:00:00Z',
      updatedAt: '2026-12-06T00:00:00Z',
    );
  const units = [
      SatuanObat(
        id: 'foto-satuan',
        obatId: 'foto-uji',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 500,
      ),
    ];

  for (final sell in [false, true]) {
    test('Foto obat statusDijual=$sell mengikat status dan stok minimal sebelum simpan', () async {
      final users = obatRepo.reviewers;
      final apj = await users.buatPengguna(
        nama: 'APJ Uji', peran: PeranPengguna.apj, nomorSipa: 'SIPA-UJI',
        sipaKadaluarsa: '2099-12-31', pin: '123456', pinIterationsOverride: PinHasher.minIterations,
      );
      final access = await users.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
      final drug = obat.copyWith(statusDijual: sell, stokMinimal: 7);
      const source = AiDraft({'namaObat': 'Contoh'}, [], captureId: 'sesi-status');
      final values = AiReview.productValues(drug, units);
      final label = sell ? 'Dijual' : 'Tidak Dijual';
      expect(values['Status Penjualan'], label);
      expect(values['Stok Minimal'], '7');

      Future<List<Object>> snapshot() async => [
        for (final table in ['obat', 'satuan_obat', 'batch_obat', 'mutasi_stok', 'audit_apotek', 'sync_outbox'])
          await appDb.db.query(table, orderBy: 'id'),
      ];
      final before = await snapshot();
      Future<void> save(Obat item, Fields checked) => obatRepo.saveObat(
        obat: item, satuanList: units, photoSource: source, review: AiReview(access, source, checked),
      );
      for (final attempt in [
        () => save(drug, {...values}..remove('Status Penjualan')),
        () => save(drug.copyWith(statusDijual: !sell), values),
        () => save(drug, {...values}..remove('Stok Minimal')),
        () => save(drug.copyWith(stokMinimal: 8), values),
      ]) {
        await expectLater(attempt(), throwsA(isA<AuthorizationException>()));
        expect(await snapshot(), before);
      }
      await save(drug, values);
      final saved = (await appDb.db.query('obat')).single;
      expect(saved['status_dijual'], sell ? 1 : 0);
      expect(saved['stok_minimal'], 7);
      final audit = (await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'")).single;
      expect(audit['entitas_id'], saved['id']);
      expect(jsonDecode(audit['detail_json'] as String)['konfirmasi'], values);
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
      expect(await appDb.db.query('batch_obat'), isEmpty);
    });
  }

  test('Kemasan beli Dus 100 dan Blister 10 terpisah, kemasan identik ditolak', () async {
    final users = obatRepo.reviewers;
    final apj = await users.buatPengguna(nama: 'APJ Uji', peran: PeranPengguna.apj,
      nomorSipa: 'SIPA-UJI', sipaKadaluarsa: '2099-12-31',
      pin: '123456', pinIterationsOverride: PinHasher.minIterations);
    final access = await users.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
    Future<void> save(String id, String pack, int count) {
      final drug = obat.copyWith(id: id, kodeSku: 'OBT-$id');
      final packs = [
        units.single.copyWith(id: '$id-base', obatId: id),
        SatuanObat(id: '$id-pack', obatId: id, namaSatuan: pack,
          faktorKeDasar: count, isSatuanDasar: false, isSatuanBeliDefault: true, hargaJual: count * 500),
      ];
      final draft = AiDraft({'kemasan': pack}, const [], captureId: 'sesi-$id');
      final review = AiReview(access, draft, AiReview.productValues(drug, packs));
      expect(identical(draft, review.source), isFalse);
      return obatRepo.saveObat(obat: drug, satuanList: packs, photoSource: draft, review: review);
    }

    final source = AiDraft.parse(AiDraftKind.produk, {'kemasan': 'Tablet'}, captureId: 'produk-A');
    final values = AiReview.productValues(obat, units);
    final confirmed = AiReview(access, source, values);
    final queue = await appDb.db.query('sync_outbox');
    final audit = await appDb.db.query('audit_apotek');
    Future<void> reject(AiDraft? draft, AiReview? review, {Obat? changed}) async {
      await expectLater(obatRepo.saveObat(
        obat: changed ?? obat, satuanList: units, photoSource: draft, review: review,
      ), throwsA(isA<AuthorizationException>()));
    }

    await reject(null, confirmed);
    await reject(source, null);
    for (final id in <String?>[null, '', '  ']) {
      final missing = AiDraft(source.fields, const [], captureId: id);
      await reject(missing, AiReview(access, missing, values));
    }
    await reject(AiDraft(source.fields, const [], captureId: 'produk-B'), confirmed);
    await reject(source, AiReview(access, source, const {'Kemasan': 'Tablet'}));
    for (final key in values.keys) {
      await reject(source, AiReview(access, source, {...values}..remove(key)));
    }
    await reject(source, confirmed, changed: obat.copyWith(kekuatan: '10 mg'));
    await reject(source, confirmed, changed: obat.copyWith(hargaBeliReferensi: 123));
    await reject(source, AiReview(access, source, {...values, 'Kemasan Tablet': '10 Tablet, Rp500'}));
    await expectLater(obatRepo.saveObat(
      obat: obat, satuanList: const [], photoSource: source, review: confirmed,
    ), throwsA(isA<DomainValidationException>()
        .having((e) => e.message, 'satuan kosong', contains('minimal satu satuan'))));
    await expectLater(obatRepo.saveObat(
      obat: obat, satuanList: units, photoSource: source,
      review: AiReview(access, source, const {}),
    ), throwsA(isA<AuthorizationException>()));
    for (final table in ['obat', 'satuan_obat', 'mutasi_stok']) {
      expect(await appDb.db.query(table), isEmpty);
    }
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), isEmpty);
    expect(await appDb.db.query('sync_outbox'), queue);
    expect(await appDb.db.query('audit_apotek'), audit);
    await save('0061', 'Dus', 100);
    await save('0062', 'Blister', 10);
    await expectLater(save('0061', 'Botol', 30), throwsA(isA<AuthorizationException>()));
    final conflict = obat.copyWith(id: 'conflict', kodeSku: 'OBT-0061');
    final conflictUnits = [units.single.copyWith(obatId: 'conflict')];
    await expectLater(obatRepo.saveObat(
      obat: conflict,
      satuanList: conflictUnits,
      photoSource: source,
      review: AiReview(access, source, AiReview.productValues(conflict, conflictUnits)),
    ), throwsA(isA<DomainValidationException>()
        .having((e) => e.message, 'konflik sesudah audit', contains('Kode SKU'))));
    expect(await appDb.db.query('audit_apotek', where: "entitas_id = 'conflict'"), isEmpty);
    expect(await appDb.db.query('satuan_obat', where: "obat_id = 'conflict'"), isEmpty);
    await expectLater(save('0063', 'dus', 100), throwsA(isA<DomainValidationException>()
      .having((e) => e.message, 'alasan', contains('Produk sudah ada'))));
    expect(await appDb.db.query('obat'), hasLength(2));
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), hasLength(2));
  });

  test('Draf kasir ditolak untuk obat baru dan ID lama dengan NIE berbeda', () async {
    final users = obatRepo.reviewers;
    const pin = '123456';
    final cashier = await users.buatPengguna(
      nama: 'Kasir sintetis',
      peran: PeranPengguna.kasir,
      pin: pin,
      pinIterationsOverride: PinHasher.minIterations,
    );
    final access = await users.verifikasiAksesLaporan(penggunaId: cashier.id, pin: pin);
    const draft = AiDraft({'namaObat': 'Contoh'}, [], captureId: 'kasir-A');
    const obat = Obat(
      id: 'foto-uji',
      kodeSku: 'OBT-0060',
      namaObat: 'Contoh',
      nieBpom: 'ABC1234567890A1',
      bentukSediaan: 'Tablet',
      kekuatan: '5 mg',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: 500,
      createdAt: '2026-12-06T00:00:00Z',
      updatedAt: '2026-12-06T00:00:00Z',
    );
    const units = [
      SatuanObat(
        id: 'foto-satuan',
        obatId: 'foto-uji',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 500,
      ),
    ];
    final review = AiReview(access, draft, AiReview.productValues(obat, units));
    await expectLater(
      obatRepo.saveObat(obat: obat, satuanList: units, photoSource: review.source, review: null),
      throwsA(isA<AuthorizationException>()),
    );
    await expectLater(
      obatRepo.saveObat(obat: obat, satuanList: units, photoSource: draft, review: review),
      throwsA(isA<AuthorizationException>()),
    );
    expect(await appDb.db.query('obat'), isEmpty);
    expect(await appDb.db.query('satuan_obat'), isEmpty);

    await obatRepo.saveObat(obat: obat, satuanList: units);
    final before = await appDb.db.query('obat');
    expect(before.single['status_dijual'], 1);
    final changed = obat.copyWith(nieBpom: 'ABC1234567890A2');
    await expectLater(
      obatRepo.saveObat(
        obat: changed,
        satuanList: units,
        photoSource: draft,
        review: AiReview(access, draft, AiReview.productValues(changed, units)),
      ),
      throwsA(isA<AuthorizationException>()),
    );
    expect(await appDb.db.query('obat'), before);
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), isEmpty);
  });

  group('Aturan Golongan/SP/NPP, Soft-Archive, dan Alert ED/Stok', () {
    test('arsip menolak stok masuk/keluar FEFO dan kunci satuan dasar pascamutasi', () async {
      const obat = Obat(
        id: 'obat-archive-1',
        kodeSku: 'OBT-0060',
        namaObat: 'Obat Arsip Uji',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 500,
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      await obatRepo.saveObat(
        obat: obat,
        satuanList: const <SatuanObat>[
          SatuanObat(
            id: 'sat-archive-1',
            obatId: 'obat-archive-1',
            namaSatuan: 'Tablet',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 500,
          ),
        ],
      );
      await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-ARC',
        tanggalEdInput: '12/2027',
        satuan: const SatuanObat(
          id: 'sat-archive-1',
          obatId: 'obat-archive-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 500,
        ),
        qtyInput: 10,
        hargaBeliSatuanInput: 300,
      );

      await expectLater(
        obatRepo.saveObat(
          obat: obat.copyWith(satuanDasar: 'Botol'),
          satuanList: const <SatuanObat>[
            SatuanObat(
              id: 'sat-archive-1',
              obatId: 'obat-archive-1',
              namaSatuan: 'Tablet',
              faktorKeDasar: 1,
              isSatuanDasar: true,
              hargaJual: 500,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(await obatRepo.hasStockMutations(obat.id), isTrue);

      await obatRepo.arsipkanObat(obat.id);
      await expectLater(
        stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-ARC-2',
          tanggalEdInput: '12/2027',
          satuan: const SatuanObat(
            id: 'sat-archive-1',
            obatId: 'obat-archive-1',
            namaSatuan: 'Tablet',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 500,
          ),
          qtyInput: 1,
          hargaBeliSatuanInput: 300,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        stokRepo.catatKeluarFefo(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.pemakaianRacikan,
          satuan: const SatuanObat(
            id: 'sat-archive-1',
            obatId: 'obat-archive-1',
            namaSatuan: 'Tablet',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 500,
          ),
          qtyInput: 1,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Narkotika/Psikotropika mengunci wajib_resep, lemari_khusus_npp, dan jenis_sp di domain & SQLite', () async {
      const invalidNpp = Obat(
        id: 'npp-bad',
        kodeSku: 'OBT-0050',
        namaObat: 'Alprazolam Uji',
        golonganObat: GolonganObat.psikotropika,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );

      await expectLater(
        obatRepo.saveObat(
          obat: invalidNpp,
          satuanList: const <SatuanObat>[
            SatuanObat(
              id: 's-npp-1',
              obatId: 'npp-bad',
              namaSatuan: 'Tablet',
              faktorKeDasar: 1,
              isSatuanDasar: true,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // SQLite CHECK constraint harus menolak insert langsung bila wajib_resep=0 untuk NPP.
      await expectLater(
        appDb.db.rawInsert('''
          INSERT INTO obat (
            id, kode_sku, nama_obat, golongan_obat, jenis_sp, wajib_resep,
            lemari_khusus_npp, kondisi_suhu, satuan_dasar, harga_jual_dasar,
            harga_beli_referensi, stok_minimal, status_retur_pbf,
            status_dijual, is_aktif, created_at, updated_at
          ) VALUES (
            'npp-sql', 'OBT-0051', 'Morphin Uji', 'narkotika', 'narkotika', 0,
            1, 'suhu_ruang', 'Ampul', 0, 0, 0, 'tidak_bisa', 1, 1,
            '2026-12-06', '2026-12-06'
          )
        '''),
        throwsA(isA<DatabaseException>()),
      );

      // Pemisahan golongan_obat vs jenis_sp: Bebas Terbatas + Prekursor diizinkan; Keras + OOT tanpa resep memicu flag warning.
      const kerasOotOverride = Obat(
        id: 'oot-1',
        kodeSku: 'OBT-0052',
        namaObat: 'Tramadol Override Uji',
        golonganObat: GolonganObat.keras,
        jenisSp: JenisSp.oot,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Kapsul',
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      expect(isKerasOotOverrideWarning(kerasOotOverride), isTrue);
    });

    test('Evaluator alert ED dan stok menipis bekerja sesuai ambang dan mengabaikan stok ED/karantina', () async {
      expect(
        evaluasiStatusEdDariSisaHari(
          sisaHari: 0,
          statusReturPbf: StatusReturPbf.bebas,
        ),
        StatusEdBatch.edBlokirJual,
      );
      expect(
        evaluasiStatusEdDariSisaHari(
          sisaHari: 30,
          statusReturPbf: StatusReturPbf.bebas,
        ),
        StatusEdBatch.kritis,
      );
      expect(
        evaluasiStatusEdDariSisaHari(
          sisaHari: 90,
          statusReturPbf: StatusReturPbf.bebas,
        ),
        StatusEdBatch.waspada,
      );
      expect(
        evaluasiStatusEdDariSisaHari(
          sisaHari: 150,
          statusReturPbf: StatusReturPbf.bebas,
        ),
        StatusEdBatch.praReturPbf,
      );
      expect(
        evaluasiStatusEdDariSisaHari(
          sisaHari: 150,
          statusReturPbf: StatusReturPbf.tidakBisa,
        ),
        StatusEdBatch.aman,
      );
      expect(
        evaluasiStatusEdDariSisaHari(
          sisaHari: 110,
          statusReturPbf: StatusReturPbf.batasHari,
          batasReturEdHari: 100,
        ),
        StatusEdBatch.aman,
      );

      const obat = Obat(
        id: 'alert-1',
        kodeSku: 'OBT-0060',
        namaObat: 'Obat Alert Uji',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        stokMinimal: 10,
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      const tablet = SatuanObat(
        id: 'sat-al-1',
        obatId: 'alert-1',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[tablet]);

      // 20 tablet sudah ED + 8 tablet layak jual -> stok layak jual 8 <= stok_minimal 10 => stok menipis.
      await stokRepo.catatStokMasuk(
        obatId: 'alert-1',
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-AL-ED',
        tanggalEdInput: '2026-11-30',
        satuan: tablet,
        qtyInput: 20,
        hargaBeliSatuanInput: 100,
      );
      await stokRepo.catatStokMasuk(
        obatId: 'alert-1',
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-AL-OK',
        tanggalEdInput: '12/2027',
        satuan: tablet,
        qtyInput: 8,
        hargaBeliSatuanInput: 100,
      );

      final summary = await obatRepo.getObatSummary('alert-1', hariIni: today);
      expect(summary!.totalStokLayakJual, 8);
      expect(summary.totalStokEdAktif, 20);
      expect(summary.isStokMenipis, isTrue);
      expect(summary.hasEdKritisAtauLewat, isTrue);

      // Soft-archive menyembunyikan obat dari daftar aktif namun kartu stok tetap utuh.
      await obatRepo.arsipkanObat('alert-1');
      final activeOnly = await obatRepo.listObatSummaries(hariIni: today);
      expect(activeOnly.items, isEmpty);
      final withArchived = await obatRepo.listObatSummaries(
        hariIni: today,
        includeArchived: true,
      );
      expect(withArchived.items.length, 1);
      expect((await stokRepo.listMutasiStok('alert-1')).length, 2);
    });

    test('DummyDataSeeder menyisipkan 6 obat dummy dan idempoten saat dipanggil ulang', () async {
      final seeder = DummyDataSeeder(
        obatRepository: obatRepo,
        stokRepository: stokRepo,
        clock: () => today,
      );

      final firstRun = await seeder.seedSampleCatalog();
      expect(firstRun, 6);

      final secondRun = await seeder.seedSampleCatalog();
      expect(secondRun, 0);

      final beranda = await obatRepo.listObatSummaries(hariIni: today);
      expect(beranda.ringkasan.totalObatAktif, 6);
      expect(beranda.ringkasan.jumlahStokMenipis, greaterThanOrEqualTo(2));
      expect(beranda.ringkasan.jumlahEdKritisAtauLewat, greaterThanOrEqualTo(2));
    });
  });
}
