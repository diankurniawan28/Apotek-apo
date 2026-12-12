import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/analitik_pembelian_repository.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/kpi_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/data/repositories/usul_belanja_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/ui/screens/keuangan/keuangan_hub_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_hub_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase db;
  late PenggunaRepository pengguna;
  late String apjId;
  final sekarang = DateTime(2026, 12, 12, 12);

  setUp(() async {
    db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    pengguna = PenggunaRepository(db, clock: () => sekarang);
    for (final (nama, peran) in [
      ('APJ Uji', PeranPengguna.apj),
      ('Pendamping Uji', PeranPengguna.apotekerPendamping),
      ('TTK Uji', PeranPengguna.ttk),
      ('Kasir Uji', PeranPengguna.kasir),
      ('Kasir Nonaktif', PeranPengguna.kasir),
    ]) {
      final akun = await pengguna.buatPengguna(
        nama: nama, peran: peran, pin: '123456',
        nomorSipa: peran.isApoteker ? 'SIPA Uji' : null,
        sipaKadaluarsa: peran.isApoteker ? '2028-12-31' : null,
        pinIterationsOverride: PinHasher.minIterations,
      );
      if (peran == PeranPengguna.apj) apjId = akun.id;
      if (nama == 'Kasir Nonaktif') {
        await db.db.update('pengguna', {'is_aktif': 0},
            where: 'id = ?', whereArgs: [akun.id]);
      }
    }
  });

  tearDown(() => db.close());

  Future<void> buka(WidgetTester tester, String laporan) async {
    final pengaturan = PengaturanRepository(db);
    final obat = ObatRepository(db);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: laporan == 'KPI'
          ? KeuanganHubScreen(
              keuanganRepository: KeuanganRepository(db),
              transaksiRepository: TransaksiRepository(
                db, pengaturanRepository: pengaturan,
              ),
              penggunaRepository: pengguna,
              kpiRepository: KpiRepository(db, clock: () => sekarang),
            )
          : PembelianHubScreen(
              pembelianRepository: PembelianRepository(db),
              supplierRepository: SupplierRepository(db),
              obatRepository: obat,
              pengaturanRepository: pengaturan,
              penggunaRepository: pengguna,
              analitikPembelianRepository: AnalitikPembelianRepository(db),
              usulBelanjaRepository: UsulBelanjaRepository(db),
              clock: () => sekarang,
            ),
    ));
    await tester.pumpAndSettle();
    final tab = find.text(laporan == 'Analitik Pembelian' ? 'Analitik' : laporan);
    await tester.ensureVisible(tab);
    await tester.pumpAndSettle();
    await tester.tap(tab);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka $laporan'));
    await tester.pumpAndSettle();
    expect(find.text('PIN untuk $laporan'), findsOneWidget);
  }

  Future<void> pilihDanKirim(WidgetTester tester, String siapa, String pin) async {
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(DropdownButton<String>),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Kasir Nonaktif'), findsNothing);
    await tester.tap(find.text(siapa).last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
      pin,
    );
    await tester.tap(find.text('Verifikasi'));
    await tester.pumpAndSettle();
  }

  const laporanList = [
    ('Analitik Pembelian', 'Ringkasan 2026'),
    ('Usul Belanja', 'Periode acuan:'),
    ('KPI', 'Margin kotor bulan'),
  ];

  for (final (laporan, isi) in laporanList) {
    testWidgets('$laporan memeriksa PIN dan peran dari tab normal', (tester) async {
      for (final (nama, boleh) in [
        ('Kasir Uji', false),
        ('TTK Uji', laporan == 'Usul Belanja'),
        ('APJ Uji', true),
        ('Pendamping Uji', true),
      ]) {
        await buka(tester, laporan);
        await pilihDanKirim(tester, nama, '123456');
        expect(find.text('PIN untuk $laporan'), findsNothing);
        expect(find.textContaining(isi), boleh ? findsOneWidget : findsNothing);
        expect(find.textContaining('tidak berwenang'),
            boleh ? findsNothing : findsOneWidget);
      }
    });
  }

  testWidgets('PIN salah, batal, dan tanpa petugas aktif tidak membuka KPI',
      (tester) async {
    await buka(tester, 'KPI');
    await pilihDanKirim(tester, 'APJ Uji', '654321');
    expect(find.textContaining('PIN salah'), findsOneWidget);
    expect(find.text('Margin kotor bulan'), findsNothing);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(find.text('Buka KPI'), findsOneWidget);
    expect(find.text('Margin kotor bulan'), findsNothing);

    await tester.runAsync(() => db.db.update('pengguna', {'is_aktif': 0}));
    await tester.tap(find.text('Buka KPI'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada petugas aktif.'), findsOneWidget);
    expect(find.text('Margin kotor bulan'), findsNothing);
  });

  testWidgets('pindah tab mengunci kembali laporan', (tester) async {
    await buka(tester, 'Usul Belanja');
    await pilihDanKirim(tester, 'TTK Uji', '123456');
    expect(find.text('Periode acuan:'), findsOneWidget);
    await tester.tap(find.text('Analitik'));
    await tester.pumpAndSettle();
    expect(find.text('Buka Analitik Pembelian'), findsOneWidget);
    await tester.tap(find.text('Usul Belanja').first);
    await tester.pumpAndSettle();
    expect(find.text('Buka Usul Belanja'), findsOneWidget);
    expect(find.text('Periode acuan:'), findsNothing);
  });

  testWidgets('akun yang dinonaktifkan setelah PIN tidak dapat memuat ulang',
      (tester) async {
    await buka(tester, 'KPI');
    await pilihDanKirim(tester, 'APJ Uji', '123456');
    expect(find.text('Margin kotor bulan'), findsOneWidget);
    await tester.runAsync(() => db.db.update('pengguna', {'is_aktif': 0},
        where: 'id = ?', whereArgs: [apjId]));
    await tester.tap(find.byTooltip('Muat Ulang').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('sedang nonaktif'), findsOneWidget);
    expect(find.text('Margin kotor bulan'), findsNothing);
  });
}
