import 'package:apotek_app/app.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  final fixedToday = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => fixedToday);
    stokRepo = StokRepository(appDb, clock: () => fixedToday);
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets('Beranda muat dummy data, filter, dan navigasi ke Form & Detail 3 tab', (tester) async {
    tester.view.physicalSize = const Size(1080, 2220);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ApotekApp(
        obatRepository: obatRepo,
        stokRepository: stokRepo,
        clock: () => fixedToday,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Apotek Pribadi'), findsOneWidget);
    expect(find.text('Muat Contoh Data Dummy'), findsOneWidget);

    await tester.tap(find.text('Muat Contoh Data Dummy'));
    await tester.pumpAndSettle();

    expect(find.text('Paracetamol 500 mg (Dummy)'), findsOneWidget);
    expect(find.text('6'), findsWidgets);

    // Filter menggunakan kartu ringkasan "Stok Menipis".
    await tester.tap(find.text('Stok Menipis'));
    await tester.pumpAndSettle();
    expect(find.text('Asam Mefenamat 500 mg (Dummy)'), findsOneWidget);
    expect(find.text('Paracetamol 500 mg (Dummy)'), findsNothing);

    // Reset filter dan buka Detail Obat -> cek 3 tab.
    await tester.tap(find.text('Total Obat Aktif'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Paracetamol 500 mg (Dummy)'));
    await tester.pumpAndSettle();

    expect(find.text('Ringkasan'), findsOneWidget);
    expect(find.text('Batch & ED'), findsOneWidget);
    expect(find.text('Kartu Stok'), findsOneWidget);

    await tester.tap(find.text('Batch & ED'));
    await tester.pumpAndSettle();
    expect(find.textContaining('DUM-PCT-ED'), findsOneWidget);

    await tester.tap(find.text('Kartu Stok'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saldo Awal'), findsWidgets);

    // Kembali ke Beranda dan buka Form Tambah Obat.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tambah Obat'));
    await tester.pumpAndSettle();

    expect(find.text('Tambah Obat'), findsOneWidget);
    expect(find.text('Simpan'), findsOneWidget);
  });
}
