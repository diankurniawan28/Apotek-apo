import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/defecta_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/rak_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/rak.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.7.1 kelompok 5: penanda lemari terkunci di master rak, peringatan NPP
/// di rak biasa, dan daftar kerja "obat perlu dirapikan".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime(2026, 12, 10, 9, 0);

  group('Rak lemari terkunci untuk NPP', () {
    late AppDatabase appDb;
    late RakRepository rakRepo;
    late ObatRepository obatRepo;
    late DefectaRepository defectaRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      rakRepo = RakRepository(appDb, clock: () => now);
      obatRepo = ObatRepository(appDb, clock: () => now);
      defectaRepo = DefectaRepository(
        appDb,
        obatRepository: obatRepo,
        clock: () => now,
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<Rak> buatRak({
      required String id,
      required String nama,
      bool terkunci = false,
    }) {
      return rakRepo.saveRak(
        Rak(
          id: id,
          kode: 'RAK-$id',
          nama: nama,
          isAktif: true,
          isLemariTerkunci: terkunci,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    }

    Future<ObatWithSatuan> buatObatNpp({
      required String id,
      required String nama,
      String? rakId,
    }) async {
      final obat = Obat(
        id: id,
        kodeSku: 'SKU-$id',
        namaObat: nama,
        bentukSediaan: 'Tablet',
        kekuatan: '0.5 mg',
        golonganObat: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        wajibResep: true,
        lemariKhususNpp: true,
        satuanDasar: 'Tablet',
        hargaJualDasar: 5000,
        hargaBeliReferensi: 2500,
        stokMinimal: 6,
        rakId: rakId,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      final satuan = SatuanObat(
        id: '$id-s1',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 5000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(id))!;
    }

    test('Skema v12 punya kolom is_lemari_terkunci dan idempoten', () async {
      final cols = await appDb.db.rawQuery('PRAGMA table_info(rak)');
      expect(cols.map((r) => r['name']), contains('is_lemari_terkunci'));
      await AppDatabase.applyV12Schema(appDb.db);
      final cols2 = await appDb.db.rawQuery('PRAGMA table_info(rak)');
      expect(
        cols2.where((r) => r['name'] == 'is_lemari_terkunci').length,
        1,
      );
    });

    test('Obat NPP di rak biasa masuk daftar perlu dirapikan, pindah hilang',
        () async {
      final rakBiasa = await buatRak(id: 'r1', nama: 'Rak Depan');
      final rakTerkunci = await buatRak(
        id: 'r2',
        nama: 'Lemari Besi NPP',
        terkunci: true,
      );
      expect(rakBiasa.isLemariTerkunci, isFalse);
      expect(rakTerkunci.isLemariTerkunci, isTrue);

      final obat = await buatObatNpp(
        id: 'o-npp-1',
        nama: 'Alprazolam Rak',
        rakId: rakBiasa.id,
      );

      var temuan = await rakRepo.listObatPerluDirapikan();
      expect(temuan.single.obat.id, 'o-npp-1');
      expect(temuan.single.alasan, contains('bukan lemari terkunci'));

      final defecta = await defectaRepo.listDefecta(hariIni: now);
      final item = defecta.firstWhere((e) => e.obat.id == 'o-npp-1');
      expect(item.rakTerkunci, isFalse);
      expect(item.namaRak, 'Rak Depan');

      // Pindah ke lemari terkunci: temuan hilang dan defecta tidak lagi
      // menandai perlu dirapikan.
      final updated = obat.obat.copyWith(rakId: rakTerkunci.id);
      await obatRepo.saveObat(
        obat: updated,
        satuanList: obat.satuanList,
      );
      temuan = await rakRepo.listObatPerluDirapikan();
      expect(temuan, isEmpty);
      final defecta2 = await defectaRepo.listDefecta(hariIni: now);
      expect(
        defecta2.firstWhere((e) => e.obat.id == 'o-npp-1').rakTerkunci,
        isTrue,
      );
    });

    test('Obat NPP tanpa rak juga masuk daftar perlu dirapikan', () async {
      await buatObatNpp(id: 'o-npp-2', nama: 'Narkotika Tanpa Rak');
      final temuan = await rakRepo.listObatPerluDirapikan();
      expect(temuan.single.obat.id, 'o-npp-2');
      expect(temuan.single.alasan, contains('Belum ditentukan raknya'));
    });
  });
}
