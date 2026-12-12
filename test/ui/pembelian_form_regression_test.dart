import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/ui/screens/opname/stok_opname_list_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_form_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/surat_pesanan_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late PengaturanRepository pengaturanRepo;
  late StokOpnameRepository soRepo;
  final fixedToday = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => fixedToday);
    supplierRepo = SupplierRepository(appDb, clock: () => fixedToday);
    pembelianRepo = PembelianRepository(appDb, clock: () => fixedToday);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => fixedToday);
    soRepo = StokOpnameRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => fixedToday,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> seedObat({
    required String id,
    required String sku,
    required String nama,
    required GolonganObat golongan,
    required JenisSp jenisSp,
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
      hargaJualDasar: 2000,
      hargaBeliReferensi: 1000,
      createdAt: fixedToday.toIso8601String(),
      updatedAt: fixedToday.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-tab',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: 2000,
      isSatuanJualDefault: true,
      isSatuanBeliDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Regresi UI PR #3 (Lockout UNIQUE Form Faktur/SP, Filter Obat SP Terkendali, & SO Pilih Obat > 25)', () {
    testWidgets(
      'Regresi QA #4a: PembelianFormScreen submit gagal validasi pertama lalu retry sukses tanpa lockout UNIQUE',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await supplierRepo.saveSupplier(
          const Supplier(
            id: 'sup-ui-1',
            kodeSupplier: 'SUP-UI01',
            namaSupplier: 'PBF Uji Form',
            jenisPemasok: JenisPemasok.pbfResmi,
            noIzinPbf: 'PBF-UI-01',
            createdAt: '2026-12-06T00:00:00Z',
            updatedAt: '2026-12-06T00:00:00Z',
          ),
        );
        await seedObat(
          id: 'o-ui-1',
          sku: 'OBT-UI01',
          nama: 'Paracetamol Uji Form',
          golongan: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PembelianFormScreen(
              pembelianRepository: pembelianRepo,
              supplierRepository: supplierRepo,
              obatRepository: obatRepo,
              pengaturanRepository: pengaturanRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Isi nomor faktur.
        final fakturField = find.widgetWithText(TextField, 'Nomor Faktur PBF *');
        await tester.enterText(fakturField, 'FAK-RETRY-001');
        await tester.pumpAndSettle();

        // Tambah 1 item via dialog.
        final tambahItemBtn = find.text('Tambah Item');
        await tester.scrollUntilVisible(
          tambahItemBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(tambahItemBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, 'No. Batch *'),
          'B-UI-01',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'ED (MM/YYYY / ISO) *'),
          '12/2028',
        );
        await tester.tap(find.text('Tambahkan'));
        await tester.pumpAndSettle();

        // Percobaan 1: tekan Posting ke Stok TANPA centang verifikasi fisik -> gagal validasi (draft tersimpan).
        await tester.tap(find.text('Posting ke Stok'));
        await tester.pumpAndSettle();
        expect(find.textContaining('verifikasi fisik'), findsOneWidget);
        expect(find.text('Ubah Draft Faktur PBF'), findsOneWidget);

        // Centang verifikasi fisik lalu tekan Posting ke Stok lagi -> sukses tanpa error UNIQUE.
        final verifikasiCheckbox = find.textContaining('Fisik kemasan utuh');
        await tester.scrollUntilVisible(
          verifikasiCheckbox,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(verifikasiCheckbox);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Posting ke Stok'));
        await tester.pumpAndSettle();

        final list = await pembelianRepo.listPembelian();
        expect(list.length, 1);
        expect(list.single.pembelian.nomorFaktur, 'FAK-RETRY-001');
        expect(list.single.pembelian.statusFaktur, StatusFaktur.diposting);
      },
    );

    testWidgets(
      'Regresi QA #4b: SuratPesananFormScreen SP OOT gagal tanpa APJ/SIPA lalu retry sukses tanpa lockout UNIQUE',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await supplierRepo.saveSupplier(
          const Supplier(
            id: 'sup-sp-ui',
            kodeSupplier: 'SUP-SP01',
            namaSupplier: 'PBF Uji SP',
            jenisPemasok: JenisPemasok.pbfResmi,
            noIzinPbf: 'PBF-SP-01',
            createdAt: '2026-12-06T00:00:00Z',
            updatedAt: '2026-12-06T00:00:00Z',
          ),
        );
        await seedObat(
          id: 'o-oot-ui',
          sku: 'OBT-OOT1',
          nama: 'Tramadol Uji SP',
          golongan: GolonganObat.keras,
          jenisSp: JenisSp.oot,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: SuratPesananFormScreen(
              pembelianRepository: pembelianRepo,
              supplierRepository: supplierRepo,
              obatRepository: obatRepo,
              pengaturanRepository: pengaturanRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ganti Jenis SP ke OOT.
        await tester.tap(find.byType(DropdownButtonFormField<JenisSp>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(JenisSp.oot.label).last);
        await tester.pumpAndSettle();

        // Kosongkan APJ & SIPA jika ada pre-fill.
        await tester.enterText(
          find.widgetWithText(TextField, 'Nama Apoteker *'),
          '',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Nomor SIPA *'),
          '',
        );

        // Tambah 1 item OOT.
        final tambahItemBtn = find.text('Tambah Item');
        await tester.scrollUntilVisible(
          tambahItemBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(tambahItemBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tambahkan'));
        await tester.pumpAndSettle();

        // Percobaan 1: Simpan & Kirim SP tanpa APJ/SIPA -> gagal validasi (draft tersimpan).
        await tester.tap(find.text('Simpan & Kirim SP'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Nama Apoteker dan Nomor SIPA'), findsOneWidget);
        expect(find.text('Ubah Draft SP'), findsOneWidget);

        // Isi APJ & SIPA -> klik Simpan & Kirim SP lagi -> sukses tanpa error UNIQUE.
        await tester.enterText(
          find.widgetWithText(TextField, 'Nama Apoteker *'),
          'apt. Dian',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Nomor SIPA *'),
          'SIPA-UI-01',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Simpan & Kirim SP'));
        await tester.pumpAndSettle();

        final sps = await pembelianRepo.listSuratPesanan();
        expect(sps.length, 1);
        expect(sps.single.suratPesanan.statusSp, StatusSp.dikirim);
        expect(sps.single.suratPesanan.namaApoteker, 'apt. Dian');
      },
    );

    testWidgets(
      'Regresi QA #2 UI: PembelianFormScreen membatasi dropdown obat ke item pada SP Terkendali tertaut',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pbfNar = await supplierRepo.saveSupplier(
          const Supplier(
            id: 'sup-nar-ui',
            kodeSupplier: 'SUP-NARU',
            namaSupplier: 'PBF Narkotika UI',
            jenisPemasok: JenisPemasok.pbfNarkotika,
            noIzinPbf: 'PBF-NAR-U',
            noIzinKhususNarkotika: 'KHUSUS-U',
            createdAt: '2026-12-06T00:00:00Z',
            updatedAt: '2026-12-06T00:00:00Z',
          ),
        );
        final kodein = await seedObat(
          id: 'o-kod-ui',
          sku: 'OBT-KOD1',
          nama: 'Kodein UI 10 mg',
          golongan: GolonganObat.narkotika,
          jenisSp: JenisSp.narkotika,
        );
        await seedObat(
          id: 'o-mor-ui',
          sku: 'OBT-MOR1',
          nama: 'Morfin UI 10 mg',
          golongan: GolonganObat.narkotika,
          jenisSp: JenisSp.narkotika,
        );

        final spDraft = await pembelianRepo.saveDraftSuratPesanan(
          nomorSp: 'SP-NAR-UI-01',
          jenisSp: JenisSp.narkotika,
          supplierId: pbfNar.id,
          tanggalSpInput: '2026-12-06',
          namaApoteker: 'apt. Dian',
          nomorSipa: 'SIPA-NAR-UI',
          items: <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: kodein.obat,
              satuan: kodein.satuanList.first,
              qtyPesanInput: 10,
            ),
          ],
        );
        final spSent = await pembelianRepo.kirimSuratPesanan(
          spDraft.suratPesanan.id,
          namaApoteker: 'apt. Uji',
          nomorSipa: 'SIPA-UJI-01',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PembelianFormScreen(
              pembelianRepository: pembelianRepo,
              supplierRepository: supplierRepo,
              obatRepository: obatRepo,
              pengaturanRepository: pengaturanRepo,
              initialSp: spSent,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tambahItemBtn = find.text('Tambah Item');
        await tester.scrollUntilVisible(
          tambahItemBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(tambahItemBtn);
        await tester.pumpAndSettle();

        // Buka dropdown Obat di dalam AlertDialog: hanya Kodein UI 10 mg yang boleh tampil, bukan Morfin UI 10 mg.
        await tester.tap(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(DropdownButtonFormField<String>),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Kodein UI 10 mg'), findsWidgets);
        expect(find.textContaining('Morfin UI 10 mg'), findsNothing);
      },
    );

    testWidgets(
      'Non-blocking: SO Pilih Obat di StokOpnameListScreen menampilkan & mencari obat ke-30 tanpa batas 25',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (var i = 1; i <= 30; i++) {
          final pad = i.toString().padLeft(2, '0');
          await seedObat(
            id: 'o-so-$pad',
            sku: 'OBT-$pad',
            nama: 'Obat Daftar $pad',
            golongan: GolonganObat.bebas,
            jenisSp: JenisSp.reguler,
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            home: StokOpnameListScreen(
              stokOpnameRepository: soRepo,
              obatRepository: obatRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mulai Opname'));
        await tester.pumpAndSettle();

        // Pilih mode SO Pilih Obat dari dropdown.
        await tester.tap(find.byType(DropdownButtonFormField<ModeOpname>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(ModeOpname.parsialPilih.label).last);
        await tester.pumpAndSettle();

        // Cari obat ke-30 lewat kotak pencarian -> ditemukan dan bisa dicentang.
        await tester.enterText(
          find.byWidgetPredicate(
            (w) =>
                w is TextField &&
                w.decoration?.hintText == 'Cari nama / SKU / zat aktif...',
          ),
          'Obat Daftar 30',
        );
        await tester.pumpAndSettle();

        final obat30Tile = find.widgetWithText(
          CheckboxListTile,
          'Obat Daftar 30',
        );
        expect(obat30Tile, findsOneWidget);
        await tester.tap(obat30Tile);
        await tester.pumpAndSettle();
        expect(find.text('Pilih Obat (1 dipilih):'), findsOneWidget);
      },
    );
  });
}
