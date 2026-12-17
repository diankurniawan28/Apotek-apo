import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/analitik_pembelian_repository.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/konsinyasi_repository.dart';
import 'package:apotek_app/data/repositories/kpi_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/data/repositories/usul_belanja_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/ui/widgets/akses_laporan_prompt.dart';
import 'package:apotek_app/ui/screens/keuangan/keuangan_hub_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/konsinyasi_screen.dart';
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

  testWidgets('Formulir Konsinyasi menyimpan nomor bukti sama sebagai bukti menunggu APJ',
      (tester) async {
    final suppliers = SupplierRepository(db);
    final obatRepo = ObatRepository(db);
    final repo = KonsinyasiRepository(db, clock: () => sekarang);
    const supplierId = 'penitip-formulir';
    const obat = Obat(
      id: 'obat-formulir', kodeSku: 'UJI-FORMULIR', namaObat: 'Obat Uji Formulir',
      golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
      wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
      hargaJualDasar: 10000, hargaBeliReferensi: 7000,
      createdAt: '2026-12-01T10:00:00Z', updatedAt: '2026-12-01T10:00:00Z',
    );
    const tablet = SatuanObat(
      id: 'tablet-formulir', obatId: 'obat-formulir', namaSatuan: 'Tablet',
      faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 10000,
      isSatuanJualDefault: true,
    );
    final akses = (await tester.runAsync(() async {
      final akses = await pengguna.verifikasiAksesLaporan(penggunaId: apjId, pin: '123456');
      await suppliers.saveSupplier(Supplier(
        id: supplierId, kodeSupplier: 'TITIPAN', namaSupplier: 'Penitip Uji',
        jenisPemasok: JenisPemasok.nonPbfLainnya,
        createdAt: sekarang.toIso8601String(), updatedAt: sekarang.toIso8601String(),
      ));
      await obatRepo.saveObat(obat: obat, satuanList: [tablet]);
      await repo.terima(
        akses: akses, supplierId: supplierId, obatId: obat.id,
        satuanId: tablet.id, qty: 10, nomorBatch: 'LOT-UJI', ed: '12/2027',
        setoranSatuanDasar: 7000, bukti: 'TERIMA-UJI',
      );
      final shift = await ShiftRepository(db, penggunaRepository: pengguna, clock: () => sekarang)
          .bukaShift(penggunaId: apjId, modalAwal: 0);
      await TransaksiRepository(
        db, pengaturanRepository: PengaturanRepository(db), clock: () => sekarang,
      ).simpanPenjualan(
        items: const [CartItemRequest(obat: obat, satuan: tablet, qtyInput: 3)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 30000,
        shiftId: shift.id, petugasId: apjId,
      );
      await repo.setor(
        akses: akses, supplierId: supplierId, nominal: 10000,
        bukti: 'BANK-001', lewatBank: true,
      );
      return akses;
    }))!;

    await tester.pumpWidget(MaterialApp(
      home: KonsinyasiScreen(
        repository: repo, supplierRepository: suppliers,
        obatRepository: obatRepo, penggunaRepository: pengguna,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka Konsinyasi'));
    await tester.pumpAndSettle();
    await pilihDanKirim(tester, 'APJ Uji', '123456');
    await tester.tap(find.byType(DropdownButtonFormField<Supplier>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Penitip Uji · TITIPAN').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Catat Setoran'));
    await tester.pumpAndSettle();

    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '6000');
    await tester.enterText(fields.at(1), ' bank-001 ');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nomor bukti bank sudah tercatat'), findsOneWidget);
    expect((await tester.runAsync(() => repo.ringkasan(supplierId, akses)))!.buktiDitahan, 0);

    await tester.enterText(fields.at(1), 'BANK-001');
    await tester.pumpAndSettle();
    expect(find.text('Simpan untuk APJ'), findsNothing);
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simpan untuk APJ'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Sisa setoran Rp 11.000'), findsOneWidget);
    expect(find.textContaining('Menunggu rekonsiliasi'), findsOneWidget);
    expect(find.textContaining('Rp 6.000 masih ditahan'), findsOneWidget);
    final hasil = (await tester.runAsync(() => repo.ringkasan(supplierId, akses)))!;
    expect(hasil.totalSetor, 10000);
    expect(hasil.buktiDitahan, 1);
    expect(hasil.riwayat.singleWhere((r) => r['status_setoran'] == 'ditahan')['nominal'], 6000);
  });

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

  testWidgets('dialog PIN pada 360x640 dp teks 200% dapat digulir, diisi, dan disahkan tanpa memotong tombol',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    AksesLaporan? hasil;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(2.0),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: AksesLaporanPrompt(
          namaLaporan: 'Swamedikasi',
          repository: pengguna,
          onVerified: (akses) => hasil = akses,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Buka Swamedikasi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    final verifikasi = find.text('Verifikasi');
    expect(verifikasi, findsOneWidget);
    final kotakTombol = tester.getRect(verifikasi);
    expect(kotakTombol.bottom, lessThanOrEqualTo(640));

    final dropdown = find.descendant(
      of: dialog,
      matching: find.byType(DropdownButton<String>),
    );
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('APJ Uji').last);
    await tester.pumpAndSettle();

    final kolomPin = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(kolomPin);
    await tester.pumpAndSettle();
    await tester.enterText(kolomPin, '123456');
    await tester.pumpAndSettle();

    await tester.ensureVisible(verifikasi);
    await tester.pumpAndSettle();
    expect(verifikasi.hitTestable(), findsOneWidget);
    await tester.tap(verifikasi);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(hasil, isNotNull);
  });
}
