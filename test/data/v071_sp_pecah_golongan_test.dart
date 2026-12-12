import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/defecta_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.7.1 kelompok 3: tombol "Jadikan SP" memecah item defecta menjadi
/// beberapa draf SP per golongan, narkotika satu item per SP.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime(2026, 12, 10, 9, 0);

  group('SP pecah per golongan', () {
    late AppDatabase appDb;
    late DefectaRepository defectaRepo;
    late PembelianRepository pembelianRepo;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      final supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      defectaRepo = DefectaRepository(
        appDb,
        obatRepository: obatRepo,
        pembelianRepository: pembelianRepo,
        clock: () => now,
      );
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-def',
          kodeSupplier: 'SUP-DEF',
          namaSupplier: 'PT PBF Defecta',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat({
      required String id,
      required String nama,
      required int stokMinimal,
      JenisSp jenisSp = JenisSp.reguler,
    }) async {
      final obat = Obat(
        id: id,
        kodeSku: 'SKU-$id',
        namaObat: nama,
        bentukSediaan: 'Tablet',
        kekuatan: '500 mg',
        golonganObat: GolonganObat.bebas,
        jenisSp: jenisSp,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1500,
        hargaBeliReferensi: 800,
        stokMinimal: stokMinimal,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      final satuan = SatuanObat(
        id: '$id-s1',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1500,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(id))!;
    }

    Future<void> stokMasuk(ObatWithSatuan obat, int qty) async {
      await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-${obat.obat.id}',
        tanggalEdInput: '12/2028',
        satuan: obat.satuanList.first,
        qtyInput: qty,
        hargaBeliSatuanInput: 800,
      );
    }

    test('Defecta campuran reguler + psikotropika + narkotika jadi 3 draf',
        () async {
      final reguler = await buatObat(
        id: 'o-mix-1',
        nama: 'Paracetamol Mix',
        stokMinimal: 20,
      );
      final psiko = await buatObat(
        id: 'o-mix-2',
        nama: 'Alprazolam Mix',
        stokMinimal: 10,
        jenisSp: JenisSp.psikotropika,
      );
      final narko = await buatObat(
        id: 'o-mix-3',
        nama: 'Morfin Mix',
        stokMinimal: 5,
        jenisSp: JenisSp.narkotika,
      );
      for (final o in <ObatWithSatuan>[reguler, psiko, narko]) {
        await stokMasuk(o, 0);
      }

      final items = await defectaRepo.listDefecta(hariIni: now);
      expect(items.map((e) => e.obat.id).toSet(), <String>{
        'o-mix-1',
        'o-mix-2',
        'o-mix-3',
      });

      final hasil = await defectaRepo.jadikanSpPerGolongan(
        items: items,
        supplierId: 'sup-def',
        tanggal: now,
      );
      expect(hasil.length, 3, reason: 'satu SP per golongan');
      final byJenis = <JenisSp, int>{};
      for (final h in hasil) {
        byJenis[h.suratPesanan.jenisSp] =
            (byJenis[h.suratPesanan.jenisSp] ?? 0) + 1;
        expect(h.suratPesanan.statusSp, StatusSp.draft);
      }
      expect(byJenis[JenisSp.reguler], 1);
      expect(byJenis[JenisSp.psikotropika], 1);
      expect(byJenis[JenisSp.narkotika], 1);
      expect(byJenis[JenisSp.oot], isNull);

      final narkoSp =
          hasil.firstWhere((h) => h.suratPesanan.jenisSp == JenisSp.narkotika);
      expect(narkoSp.items.length, 1, reason: 'narkotika satu item per SP');
      expect(narkoSp.items.single.obatId, 'o-mix-3');
      expect(narkoSp.items.single.qtyPesanInput, 5);

      final nomor = hasil.map((h) => h.suratPesanan.nomorSp).toSet();
      expect(nomor.length, 3, reason: 'nomor SP unik dari counter');

      // Tekan ulang: tidak menambah SP, kunci per golongan dipakai.
      final ulang = await defectaRepo.jadikanSpPerGolongan(
        items: items,
        supplierId: 'sup-def',
        tanggal: now,
      );
      expect(ulang.length, 3);
      expect(
        ulang.map((h) => h.suratPesanan.id).toSet(),
        hasil.map((h) => h.suratPesanan.id).toSet(),
      );
      expect((await appDb.db.query('surat_pesanan')).length, 3);
    });

    test('Dua obat narkotika menjadi dua SP berbeda', () async {
      await buatObat(
        id: 'o-nark-1',
        nama: 'Fentanil A',
        stokMinimal: 4,
        jenisSp: JenisSp.narkotika,
      );
      await buatObat(
        id: 'o-nark-2',
        nama: 'Petidin B',
        stokMinimal: 6,
        jenisSp: JenisSp.narkotika,
      );
      final items = await defectaRepo.listDefecta(hariIni: now);
      final hasil = await defectaRepo.jadikanSpPerGolongan(
        items: items,
        supplierId: 'sup-def',
        tanggal: now,
      );
      expect(hasil.length, 2);
      expect(
        hasil.every((h) => h.suratPesanan.jenisSp == JenisSp.narkotika),
        isTrue,
      );
      expect(
        hasil.map((h) => h.items.single.obatId).toSet(),
        <String>{'o-nark-1', 'o-nark-2'},
      );
    });

    test('Tekan ulang tidak menggandakan SP dan nomor tetap dari counter',
        () async {
      await buatObat(
        id: 'o-idem-1',
        nama: 'Cetirizine Idem',
        stokMinimal: 8,
      );
      final items = await defectaRepo.listDefecta(hariIni: now);
      final pertama = await defectaRepo.jadikanSpPerGolongan(
        items: items,
        supplierId: 'sup-def',
        tanggal: now,
      );
      final kedua = await defectaRepo.jadikanSpPerGolongan(
        items: items,
        supplierId: 'sup-def',
        tanggal: now,
      );
      expect(
        kedua.single.suratPesanan.id,
        pertama.single.suratPesanan.id,
      );
      expect((await appDb.db.query('surat_pesanan')).length, 1);
      expect(kedua.single.suratPesanan.nomorSp, pertama.single.suratPesanan.nomorSp);
    });

    test('TTK tidak dapat menerbitkan SP golongan NPP', () async {
      await buatObat(
        id: 'o-rbac-1',
        nama: 'Psikotropika RBAC',
        stokMinimal: 3,
        jenisSp: JenisSp.psikotropika,
      );
      await buatObat(
        id: 'o-rbac-2',
        nama: 'Reguler RBAC',
        stokMinimal: 3,
      );
      final ttk = await penggunaRepo.buatPengguna(
        nama: 'TTK SP',
        peran: PeranPengguna.ttk,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final items = await defectaRepo.listDefecta(hariIni: now);
      await expectLater(
        defectaRepo.jadikanSpPerGolongan(
          items: items,
          supplierId: 'sup-def',
          tanggal: now,
          aktorId: ttk.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      expect((await appDb.db.query('surat_pesanan')).length, 0);
    });

    test('SP tetap draft; keluar draft wajib nama apoteker + SIPA', () async {
      await buatObat(
        id: 'o-ttd-1',
        nama: 'Reguler TTD',
        stokMinimal: 7,
      );
      final items = await defectaRepo.listDefecta(hariIni: now);
      final hasil = await defectaRepo.jadikanSpPerGolongan(
        items: items,
        supplierId: 'sup-def',
        tanggal: now,
      );
      final spId = hasil.single.suratPesanan.id;
      await expectLater(
        pembelianRepo.kirimSuratPesanan(spId),
        throwsA(isA<DomainValidationException>()),
      );
      final terkirim = await pembelianRepo.kirimSuratPesanan(
        spId,
        namaApoteker: 'Apt. Uji SP',
        nomorSipa: 'SIPA-SP-01',
      );
      expect(terkirim.suratPesanan.statusSp, StatusSp.dikirim);
      expect(terkirim.suratPesanan.namaApoteker, 'Apt. Uji SP');
    });
  });
}
