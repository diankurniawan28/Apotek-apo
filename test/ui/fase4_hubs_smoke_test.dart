import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/ui/screens/keuangan/keuangan_hub_screen.dart';
import 'package:apotek_app/ui/screens/shift/shift_hub_screen.dart';
import 'package:apotek_app/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  final now = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets('Hub Shift & Pengguna tampil dengan tiga sub-tab', (tester) async {
    final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
    final shiftRepo = ShiftRepository(
      appDb,
      penggunaRepository: penggunaRepo,
      clock: () => now,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: ShiftHubScreen(
          shiftRepository: shiftRepo,
          penggunaRepository: penggunaRepo,
          pengaturanRepository: PengaturanRepository(appDb),
          documentPrinterService: FakeDocumentPrinterService(),
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Shift & Pengguna'), findsOneWidget);
    expect(find.text('Shift'), findsOneWidget);
    expect(find.text('Pengguna'), findsOneWidget);
    expect(find.text('Jejak Otorisasi'), findsOneWidget);
    expect(find.text('Belum ada shift berjalan'), findsOneWidget);

    await tester.tap(find.text('Pengguna'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Belum ada pengguna'), findsOneWidget);
  });

  testWidgets('Hub Keuangan membuka Utang, Piutang, dan Rekonsiliasi',
      (tester) async {
    final pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
    final trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => now,
    );
    final keuanganRepo = KeuanganRepository(appDb, clock: () => now);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: KeuanganHubScreen(
          keuanganRepository: keuanganRepo,
          transaksiRepository: trxRepo,
          syncRepository: SyncRepository(appDb, clock: () => now),
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Keuangan'), findsOneWidget);
    expect(find.text('Utang PBF'), findsOneWidget);
    expect(find.text('Piutang Pelanggan'), findsOneWidget);
    expect(find.textContaining('Tidak ada utang PBF tempo'), findsOneWidget);

    await tester.tap(find.text('Piutang Pelanggan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Belum ada piutang pelanggan'), findsOneWidget);

    await tester.tap(find.byTooltip('Rekonsiliasi Sync'));
    await tester.pumpAndSettle();
    expect(find.text('Rekonsiliasi Konflik Sync'), findsOneWidget);
    expect(find.text('Konflik Terbuka (0)'), findsOneWidget);
  });
}
