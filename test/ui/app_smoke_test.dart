import 'package:apotek_app/app.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

  testWidgets(
    'Beranda muat dummy data, filter, dan navigasi ke Form & Detail 3 tab',
    (tester) async {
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
      final dummyBtn = find.text('Muat Contoh Data Dummy');
      await tester.ensureVisible(dummyBtn);
      await tester.pumpAndSettle();
      await tester.tap(dummyBtn);
      await tester.pumpAndSettle();

      // Scroll agar item ke-4 dalam daftar terlihat di viewport layar HP.
      final paracetamol = find.text('Paracetamol 500 mg (Dummy)');
      await tester.scrollUntilVisible(
        paracetamol,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(paracetamol, findsOneWidget);

      // Kembali ke atas lalu filter menggunakan kartu ringkasan "Stok Menipis".
      final stokMenipisCard =
          find.byKey(const ValueKey<String>('summary_card_stok_menipis'));
      await tester.scrollUntilVisible(
        stokMenipisCard,
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(stokMenipisCard);
      await tester.pumpAndSettle();

      expect(find.text('Asam Mefenamat 500 mg (Dummy)'), findsOneWidget);
      expect(find.text('Paracetamol 500 mg (Dummy)'), findsNothing);

      // Reset filter dengan mengetuk kartu "Total Obat Aktif" lalu buka Detail Obat.
      await tester.tap(find.byKey(const ValueKey<String>('summary_card_total')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        paracetamol,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(paracetamol);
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
    },
  );
}
