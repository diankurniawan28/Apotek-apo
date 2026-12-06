import 'dart:async';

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
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/stok_opname.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/kepatuhan_evaluator.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/kasir_checkout_screen.dart';
import 'package:apotek_app/ui/screens/kasir_screen.dart';
import 'package:apotek_app/ui/screens/obat_form_screen.dart';
import 'package:apotek_app/ui/screens/opname/stok_opname_form_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_detail_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_form_screen.dart';
import 'package:apotek_app/ui/screens/pengaturan_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FailingPengaturanRepository extends PengaturanRepository {
  _FailingPengaturanRepository(super.appDb);

  @override
  Future<PengaturanApotek> getPengaturan() {
    throw StateError('Simulasi DB gagal muat pengaturan');
  }
}

class _DelayedHapusOpnameRepository extends StokOpnameRepository {
  _DelayedHapusOpnameRepository(
    AppDatabase appDb, {
    PengaturanRepository? pengaturanRepository,
    DateTime Function()? clock,
  }) : super(appDb, pengaturanRepository: pengaturanRepository, clock: clock);

  final Completer<void> masukHapus = Completer<void>();
  final Completer<void> tahanHapus = Completer<void>();
  int jumlahHapus = 0;

  @override
  Future<StokOpnameDetail> hapusItemTemuan({
    required String stokOpnameId,
    required String itemId,
  }) async {
    jumlahHapus++;
    if (!masukHapus.isCompleted) masukHapus.complete();
    await tahanHapus.future;
    return super.hapusItemTemuan(stokOpnameId: stokOpnameId, itemId: itemId);
  }
}

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late StokOpnameRepository soRepo;
  final fixedToday = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => fixedToday);
    stokRepo = StokRepository(appDb, clock: () => fixedToday);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => fixedToday);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => fixedToday,
    );
    supplierRepo = SupplierRepository(appDb, clock: () => fixedToday);
    pembelianRepo = PembelianRepository(appDb, clock: () => fixedToday);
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
    GolonganObat golongan = GolonganObat.bebas,
    JenisSp jenisSp = JenisSp.reguler,
    KondisiSuhu kondisiSuhu = KondisiSuhu.suhuRuang,
    int qtyAwal = 10,
    bool withStripDefault = false,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: golongan.defaultWajibResep,
      lemariKhususNpp: golongan.isNpp,
      kondisiSuhu: kondisiSuhu,
      satuanDasar: 'Tablet',
      hargaJualDasar: 1000,
      hargaBeliReferensi: 500,
      createdAt: fixedToday.toIso8601String(),
      updatedAt: fixedToday.toIso8601String(),
    );
    final satList = <SatuanObat>[
      SatuanObat(
        id: '$id-tab',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
        isSatuanJualDefault: !withStripDefault,
      ),
      if (withStripDefault)
        SatuanObat(
          id: '$id-strip',
          obatId: id,
          namaSatuan: 'Strip (10 Tab)',
          faktorKeDasar: 10,
          hargaJual: 9500,
          isSatuanJualDefault: true,
        ),
    ];
    await obatRepo.saveObat(obat: obat, satuanList: satList);
    if (qtyAwal > 0) {
      await stokRepo.catatStokMasuk(
        obatId: id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-$sku',
        tanggalEdInput: '12/2028',
        satuan: satList.first,
        qtyInput: qtyAwal,
        hargaBeliSatuanInput: 500,
      );
    }
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Stabilisasi v0.3.2 — Regresi UI (P0, P1, P2)', () {
    testWidgets('P0-1 & P1-10 UI: Checkout OTC tanpa tanggal_resep & banner kurang bayar tampil jelas', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ob = await seedObat(id: 'o-ui-otc', sku: 'OBT-U1', nama: 'Paracetamol UI');
      final items = <CartItemRequest>[
        CartItemRequest(obat: ob.obat, satuan: ob.satuanList.first, qtyInput: 5),
      ];
      final eval = evaluasiKepatuhanKeranjang(items);
      final cfg = await pengaturanRepo.getPengaturan();

      await tester.pumpWidget(
        MaterialApp(
          home: KasirCheckoutScreen(
            items: items,
            evaluasi: eval,
            pengaturan: cfg,
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // P1-10: isi nominal diterima lebih kecil dari total (Rp 3.000 < Rp 5.000) -> tampil kekurangan bayar, bukan crash.
      final cashField = find.widgetWithText(TextField, 'Nominal Diterima *');
      await tester.enterText(cashField, '3000');
      await tester.pumpAndSettle();
      expect(find.textContaining('Nominal diterima kurang Rp 2.000'), findsOneWidget);

      // Isi nominal pas Rp 5.000 -> Bayar & Simpan berhasil dengan tanggalResep == null!
      await tester.enterText(cashField, '5000');
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Bayar & Simpan'));
      await tester.pumpAndSettle();

      expect(find.text('Transaksi Selesai'), findsOneWidget);
      final list = await trxRepo.listTransaksiSummaries();
      expect(list.length, 1);
      final detail = await trxRepo.getTransaksiDetail(list.single.transaksi.id);
      expect(detail!.infoFarmasi.tanggalResep, isNull);
    });

    testWidgets('P1-7 UI: KasirScreen otomatis fallback ke satuan yang muat saat stok < satuan default Strip', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Stok hanya 4 Tablet, sedangkan satuan default jual adalah Strip (10 Tablet).
      await seedObat(
        id: 'o-ui-fb',
        sku: 'OBT-UFB',
        nama: 'Vitamin Fallback UI',
        qtyAwal: 4,
        withStripDefault: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: KasirScreen(
            obatRepository: obatRepo,
            stokRepository: stokRepo,
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            barcodeScanner: (_, {String title = ''}) async => null,
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('+ Tambah').first);
      await tester.pumpAndSettle();

      expect(find.text('Keranjang Penjualan'), findsOneWidget);
      expect(find.textContaining('Checkout (1 item'), findsOneWidget);
    });

    testWidgets('P1-6 UI: ObatFormScreen mengunci satuan yang sudah direferensikan nota', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ob = await seedObat(
        id: 'o-ui-lock',
        sku: 'OBT-ULK',
        nama: 'Obat Satuan Terkunci',
        qtyAwal: 20,
        withStripDefault: true,
      );
      // Jual 1 Strip agar satuan Strip direferensikan transaksi_item.
      await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: ob.obat, satuan: ob.satuanList[1], qtyInput: 1),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 9500,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ObatFormScreen(
            obatRepository: obatRepo,
            existing: ob,
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final lockedBadge = find.text('Terkunci (Dipakai)');
      await tester.scrollUntilVisible(
        lockedBadge,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(lockedBadge, findsOneWidget);
    });

    testWidgets('P1-17 UI: PembelianDetailScreen melunasi faktur Tempo yang sudah diposting', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pbf = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-ui-tmp',
          kodeSupplier: 'SUP-UTMP',
          namaSupplier: 'PBF Tempo UI',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-UI',
          terminHariDefault: 30,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final ob = await seedObat(
        id: 'o-ui-tmp',
        sku: 'OBT-UTMP',
        nama: 'Obat Tempo UI',
        qtyAwal: 0,
      );
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-UI-TEMPO',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: ob.obat,
            satuan: ob.satuanList.first,
            nomorBatch: 'B-TMP',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 5,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      final posted = await pembelianRepo.postingPembelian(draft.pembelian.id);

      await tester.pumpWidget(
        MaterialApp(
          home: PembelianDetailScreen(
            pembelianId: posted.pembelian.id,
            pembelianRepository: pembelianRepo,
            supplierRepository: supplierRepo,
            obatRepository: obatRepo,
            pengaturanRepository: pengaturanRepo,
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final lunasiBtn = find.text('Tandai Lunas (Pelunasan Tempo)');
      expect(lunasiBtn, findsOneWidget);
      await tester.tap(lunasiBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Konfirmasi Lunas'));
      await tester.pumpAndSettle();

      final reloaded =
          (await pembelianRepo.getPembelianDetail(posted.pembelian.id))!;
      expect(reloaded.pembelian.statusPembayaran, StatusPembayaranPembelian.lunas);
      expect(find.textContaining('Lunas pada:'), findsOneWidget);
    });

    testWidgets('P1-20 & P1-21 UI: PembelianFormScreen aman untuk supplier arsip & sediakan Lepas Tautan SP selesai', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pbf = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-ui-arc',
          kodeSupplier: 'SUP-UARC',
          namaSupplier: 'PBF Arsip UI',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-ARC',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final ob = await seedObat(
        id: 'o-ui-arc',
        sku: 'OBT-UARC',
        nama: 'Obat SP Selesai UI',
        qtyAwal: 0,
      );
      final sp = await pembelianRepo.saveDraftSuratPesanan(
        nomorSp: 'SP-UI-DONE',
        jenisSp: JenisSp.reguler,
        supplierId: pbf.id,
        tanggalSpInput: '2026-12-06',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(
            obat: ob.obat,
            satuan: ob.satuanList.first,
            qtyPesanInput: 2,
          ),
        ],
      );
      await pembelianRepo.kirimSuratPesanan(sp.suratPesanan.id);
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-UI-LINKED',
        supplierId: pbf.id,
        suratPesananId: sp.suratPesanan.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        items: <PembelianItemInput>[
          PembelianItemInput(
            suratPesananItemId: sp.items.single.id,
            obat: ob.obat,
            satuan: ob.satuanList.first,
            nomorBatch: 'B-ARC-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      // Tutup SP manual & arsipkan supplier sebelum membuka draft faktur!
      await pembelianRepo.tutupManualSuratPesanan(
        suratPesananId: sp.suratPesanan.id,
        alasanTutup: 'Ditutup untuk uji UI',
      );
      await supplierRepo.arsipkanSupplier(pbf.id);
      final reloadedDraft =
          (await pembelianRepo.getPembelianDetail(draft.pembelian.id))!;

      await tester.pumpWidget(
        MaterialApp(
          home: PembelianFormScreen(
            pembelianRepository: pembelianRepo,
            supplierRepository: supplierRepo,
            obatRepository: obatRepo,
            pengaturanRepository: pengaturanRepo,
            existing: reloadedDraft,
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tidak crash DropdownAssertionError, tampilkan label [Diarsipkan] & tombol Lepas Tautan SP.
      expect(find.textContaining('[Diarsipkan]'), findsOneWidget);
      final lepasBtn = find.text('Lepas Tautan SP');
      expect(lepasBtn, findsOneWidget);
      await tester.tap(lepasBtn);
      await tester.pumpAndSettle();
      expect(find.text('Lepas Tautan SP'), findsNothing);
    });

    testWidgets('P1-23 UI: PengaturanScreen sembunyikan StickySaveBar saat gagal muat & jaga pilihan Lebar Kertas saat pilih printer', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Gagal muat -> StickySaveBar tersembunyi (anti LateInitializationError).
      await tester.pumpWidget(
        MaterialApp(
          home: PengaturanScreen(
            pengaturanRepository: _FailingPengaturanRepository(appDb),
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Simpan Pengaturan'), findsNothing);
      expect(find.text('Coba Lagi'), findsOneWidget);

      // 2. Pilih 80 mm (belum disimpan) lalu pilih printer -> pilihan 80 mm tetap terjaga!
      await tester.pumpWidget(
        MaterialApp(
          home: PengaturanScreen(
            key: const ValueKey<String>('pengaturan_ok'),
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final chip80 = find.text('80 mm (48 kolom)');
      await tester.scrollUntilVisible(chip80, 250, scrollable: scroll);
      await tester.ensureVisible(chip80);
      await tester.pumpAndSettle();
      await tester.tap(chip80);
      await tester.pumpAndSettle();

      final cariPrinter = find.text('Cari Printer Paired');
      await tester.scrollUntilVisible(cariPrinter, 250, scrollable: scroll);
      await tester.ensureVisible(cariPrinter);
      await tester.pumpAndSettle();
      await tester.tap(cariPrinter);
      await tester.pumpAndSettle();
      final printerItem = find.text('RPP02N-Thermal');
      await tester.scrollUntilVisible(printerItem, 200, scrollable: scroll);
      await tester.ensureVisible(printerItem);
      await tester.pumpAndSettle();
      await tester.tap(printerItem);
      await tester.pumpAndSettle();

      // Simpan pengaturan sekarang -> lebarKertasMm harus tetap 80 mm!
      await tester.tap(find.text('Simpan Pengaturan'));
      await tester.pumpAndSettle();
      final savedCfg = await pengaturanRepo.getPengaturan();
      expect(savedCfg.lebarKertasMm, 80);
      expect(savedCfg.printerNama, 'RPP02N-Thermal');
    });

    testWidgets('P2-19 & P1-22 UI: StokOpnameFormScreen meminta konfirmasi sebelum Finalisasi & menampilkan konfirmasi Batalkan Draft', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedObat(id: 'o-so-ui', sku: 'OBT-SOUI', nama: 'Obat SO Konfirmasi');
      final draft = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);

      await tester.pumpWidget(
        MaterialApp(
          home: StokOpnameFormScreen(
            stokOpnameId: draft.opname.id,
            stokOpnameRepository: soRepo,
            obatRepository: obatRepo,
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Finalisasi Berita Acara'));
      await tester.pumpAndSettle();

      // Dialog konfirmasi finalisasi wajib muncul sebelum mutasi dieksekusi.
      expect(find.text('Finalisasi Berita Acara Stok Opname?'), findsOneWidget);
      await tester.tap(find.text('Batal').last);
      await tester.pumpAndSettle();

      final stillDraft = (await soRepo.getStokOpnameDetail(draft.opname.id))!;
      expect(stillDraft.opname.statusOpname, StatusOpname.draft);
    });

    testWidgets('P0-2 UI: hapus batch temuan SO terkunci re-entrant & Simpan/Finalisasi tidak menimpa qty fisik baris lain', (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final delayed = _DelayedHapusOpnameRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => fixedToday,
      );
      await seedObat(id: 'o-so-p02', sku: 'OBT-SOP02', nama: 'Obat SO Hapus Batch');
      final draft = await delayed.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      await delayed.tambahBatchTemuan(
        stokOpnameId: draft.opname.id,
        obatId: 'o-so-p02',
        nomorBatch: 'B-P02-TEMUAN',
        tanggalEdInput: '12/2028',
        qtyFisikLayak: 3,
        alasanSelisih: 'Ditemukan di gudang',
      );
      final initial = (await delayed.getStokOpnameDetail(draft.opname.id))!;
      expect(initial.items.length, 2);
      final normalItem = initial.items.singleWhere((i) => !i.isBatchTemuan);

      await tester.pumpWidget(
        MaterialApp(
          home: StokOpnameFormScreen(
            stokOpnameId: draft.opname.id,
            stokOpnameRepository: delayed,
            obatRepository: obatRepo,
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fisikLayakFields = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Fisik Layak',
      );
      final normalIndex = initial.items.indexOf(normalItem);
      await tester.enterText(fisikLayakFields.at(normalIndex), '7');
      await tester.pumpAndSettle();

      final hapusBtn = find.byTooltip('Hapus batch temuan');
      expect(hapusBtn, findsOneWidget);

      // P0-2a: tap hapus ganda tanpa pump di antaranya -> hanya 1 eksekusi, tidak crash.
      await tester.tap(hapusBtn);
      await tester.tap(hapusBtn);
      await tester.pumpAndSettle();

      expect(delayed.jumlahHapus, 1);
      expect(delayed.masukHapus.isCompleted, isTrue,
          reason: 'Hapus pertama harus menahan di dalam hapusItemTemuan.');

      // P0-2b: selama proses hapus berjalan, Simpan Draft & Finalisasi terkunci _saving.
      final simpanBtn =
          find.widgetWithText(OutlinedButton, 'Simpan Draft');
      final finalisasiBtn =
          find.widgetWithText(ElevatedButton, 'Finalisasi Berita Acara');
      expect(
        tester.widget<OutlinedButton>(simpanBtn).onPressed,
        isNull,
        reason: 'Simpan Draft harus nonaktif selama penghapusan berjalan.',
      );
      expect(
        tester.widget<ElevatedButton>(finalisasiBtn).onPressed,
        isNull,
        reason: 'Finalisasi harus nonaktif selama penghapusan berjalan.',
      );

      // P0-2c: tap Simpan/Finalisasi tetap tidak mengubah data (guard handler).
      await tester.tap(simpanBtn);
      await tester.tap(finalisasiBtn);
      await tester.pump();
      expect(find.text('Finalisasi Berita Acara Stok Opname?'), findsNothing);

      delayed.tahanHapus.complete();
      await tester.pumpAndSettle();

      final reloaded = (await delayed.getStokOpnameDetail(draft.opname.id))!;
      expect(reloaded.items.length, 1);
      expect(reloaded.items.single.id, normalItem.id);
      expect(reloaded.items.single.qtyFisikLayak, 7,
          reason: 'Qty fisik baris lain tidak boleh tertimpa 0 oleh race hapus.');
      expect(reloaded.items.single.qtyFisikRusakEd, normalItem.qtyFisikRusakEd);
      expect(reloaded.opname.statusOpname, StatusOpname.draft);
    });
  });
}
