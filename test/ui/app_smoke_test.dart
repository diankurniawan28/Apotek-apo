import 'package:apotek_app/app.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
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
    printerService = FakeThermalPrinterService();
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets(
    'Smoke test 4 tab utama: Stok & Obat dummy, Pengaturan printer, Kasir scan & checkout (printer gagal tak batalkan nota), & Riwayat',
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
          thermalPrinterService: printerService,
          barcodeScanner: fakeScanner,
          clock: () => fixedToday,
          initialTabIndex: 1, // Mulai dari tab Stok & Obat
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tab Stok & Obat: muat dummy data, filter, & buka Detail 3 tab + Form.
      expect(find.text('Apotek Pribadi'), findsOneWidget);
      final dummyBtn = find.text('Muat Contoh Data Dummy');
      await tester.ensureVisible(dummyBtn);
      await tester.pumpAndSettle();
      await tester.tap(dummyBtn);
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

      // 2. Tab Pengaturan: cari & simpan printer paired, lalu simpan profil.
      await tester.tap(find.text('Pengaturan'));
      await tester.pumpAndSettle();
      expect(find.text('Pengaturan Apotek & Struk'), findsOneWidget);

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

      // 3. Tab Kasir: scan barcode GS1, lanjut checkout, uji printer error tidak menggagalkan transaksi.
      await tester.tap(find.text('Kasir'));
      await tester.pumpAndSettle();
      expect(find.text('Kasir Apotek'), findsOneWidget);

      await tester.tap(find.text('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Keranjang Penjualan'), findsOneWidget);

      await tester.tap(find.textContaining('Checkout (1 item'));
      await tester.pumpAndSettle();
      expect(find.text('Checkout & Kepatuhan'), findsOneWidget);

      printerService.shouldFailPrint = true;
      await tester.tap(find.textContaining('Bayar & Simpan'));
      await tester.pumpAndSettle();

      expect(find.text('Transaksi Selesai'), findsOneWidget);
      expect(find.textContaining('TRX-20261206-0001'), findsWidgets);

      await tester.tap(find.text('Cetak Struk Bluetooth'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Transaksi tetap tersimpan aman.'), findsOneWidget);
      expect(find.text('Cetak Ulang'), findsOneWidget);

      await tester.tap(find.text('Transaksi Baru'));
      await tester.pumpAndSettle();

      // 4. Tab Riwayat: transaksi tampil & dapat dibuka detailnya.
      await tester.tap(find.text('Riwayat'));
      await tester.pumpAndSettle();
      expect(find.text('Riwayat Transaksi'), findsOneWidget);
      final notaItem = find.text('TRX-20261206-0001');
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
