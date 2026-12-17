import 'package:apotek_app/app.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late StokOpnameRepository stokOpnameRepo;
  late FakeThermalPrinterService printerService;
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
    stokOpnameRepo = StokOpnameRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => fixedToday,
    );
    printerService = FakeThermalPrinterService();
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets(
    'Smoke test 5 tab utama: Stok & Obat + Stok Opname, Pembelian (3 sub-tab), Pengaturan printer (Non-PKP), Kasir scan & checkout, & Riwayat',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<String?> fakeScanner(BuildContext context, {String title = ''}) async {
        // GS1 ber-kurung untuk Paracetamol dummy (barcode 8990000009011, batch DUM-PCT-KRT).
        return '(01)08990000009011(17)261224(10)DUM-PCT-KRT';
      }

      await tester.pumpWidget(
        ApotekApp(
          obatRepository: obatRepo,
          stokRepository: stokRepo,
          transaksiRepository: trxRepo,
          pengaturanRepository: pengaturanRepo,
          supplierRepository: supplierRepo,
          pembelianRepository: pembelianRepo,
          stokOpnameRepository: stokOpnameRepo,
          thermalPrinterService: printerService,
          barcodeScanner: fakeScanner,
          clock: () => fixedToday,
          initialTabIndex: 2, // Mulai dari Beranda
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tab Stok & Obat: muat dummy data, buka Stok Opname, lalu buka Detail 3 tab.
      expect(find.text('Apotek Pribadi'), findsOneWidget);
      await tester.tap(find.text('Lihat stok'));
      await tester.pumpAndSettle();
      final dummyBtn = find.text('Muat Contoh Data Dummy');
      await tester.ensureVisible(dummyBtn);
      await tester.pumpAndSettle();
      await tester.tap(dummyBtn);
      await tester.pumpAndSettle();

      final stokOpnameBtn = find.text('Stok Opname');
      await tester.scrollUntilVisible(
        stokOpnameBtn,
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(stokOpnameBtn, findsOneWidget);
      await tester.tap(stokOpnameBtn);
      await tester.pumpAndSettle();
      expect(find.text('Stok Opname & Karantina'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      final paracetamol = find.text('Paracetamol 500 mg (Dummy)');
      await tester.scrollUntilVisible(
        paracetamol,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(paracetamol, findsOneWidget);

      await tester.tap(paracetamol);
      await tester.pumpAndSettle();
      expect(find.text('Ringkasan'), findsOneWidget);
      expect(find.text('Batch & ED'), findsOneWidget);
      expect(find.text('Kartu Stok'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Tab Pembelian (3 sub-tab: Faktur PBF, Surat Pesanan, Supplier).
      // Pada lebar ini bilah bawah memakai mode ringkas, jadi tab dibuka
      // lewat lembar "Lainnya".
      await tester.tap(find.text('Lainnya'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pembelian').last);
      await tester.pumpAndSettle();
      expect(find.text('Pembelian PBF'), findsOneWidget);
      expect(find.text('Faktur PBF'), findsOneWidget);
      expect(find.text('Surat Pesanan'), findsOneWidget);
      expect(find.text('Supplier'), findsOneWidget);

      await tester.tap(find.text('Surat Pesanan'));
      await tester.pumpAndSettle();
      expect(find.text('Buat SP'), findsOneWidget);

      await tester.tap(find.text('Supplier'));
      await tester.pumpAndSettle();
      expect(find.text('Tambah Supplier'), findsOneWidget);

      // 3. Tab Pengaturan: tanpa saklar PKP, cari & simpan printer paired.
      await tester.tap(find.text('Lainnya'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pengaturan').last);
      await tester.pumpAndSettle();
      expect(find.text('Pengaturan Apotek & Struk'), findsOneWidget);
      expect(find.text('Mode Pengusaha Kena Pajak (PKP)'), findsNothing);

      final pengaturanScroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final cariPrinterBtn = find.text('Cari Printer Paired');
      await tester.scrollUntilVisible(
        cariPrinterBtn,
        250,
        scrollable: pengaturanScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(cariPrinterBtn);
      await tester.pumpAndSettle();
      final printerItem = find.text('RPP02N-Thermal');
      await tester.scrollUntilVisible(
        printerItem,
        200,
        scrollable: pengaturanScroll,
      );
      await tester.pumpAndSettle();
      expect(printerItem, findsOneWidget);
      await tester.tap(printerItem);
      await tester.pumpAndSettle();
      expect(find.textContaining('Printer aktif: RPP02N-Thermal'), findsOneWidget);

      // 4. Tab Kasir: scan barcode GS1, lanjut checkout, uji printer error tidak menggagalkan transaksi.
      await tester.tap(find.text('Kasir'));
      await tester.pumpAndSettle();
      expect(find.text('Kasir Apotek'), findsOneWidget);

      await tester.tap(find.text('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Keranjang Penjualan'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('kasir_bayar')));
      await tester.pumpAndSettle();
      expect(find.text('Cara bayar'), findsOneWidget);

      printerService.shouldFailPrint = true;
      await tester.tap(find.textContaining('Bayar & Simpan'));
      await tester.pumpAndSettle();

      expect(find.text('Transaksi Selesai'), findsOneWidget);
      expect(find.textContaining('TRX-A-20261206-0001'), findsWidgets);

      await tester.tap(find.text('Cetak Struk Bluetooth'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Transaksi tetap tersimpan aman.'), findsOneWidget);
      expect(find.text('Cetak Ulang'), findsOneWidget);

      await tester.tap(find.text('Transaksi Baru'));
      await tester.pumpAndSettle();

      // 5. Tab Riwayat: transaksi tampil & dapat dibuka detailnya.
      await tester.tap(find.text('Riwayat'));
      await tester.pumpAndSettle();
      expect(find.text('Riwayat Transaksi'), findsOneWidget);
      final notaItem = find.text('TRX-A-20261206-0001');
      await tester.scrollUntilVisible(
        notaItem,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(notaItem, findsOneWidget);

      await tester.tap(notaItem);
      await tester.pumpAndSettle();
      expect(find.text('Void (Belum Keluar)'), findsOneWidget);
      expect(find.text('Retur (Karantina)'), findsOneWidget);
    },
  );
}
