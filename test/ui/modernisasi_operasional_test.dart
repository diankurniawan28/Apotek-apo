import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/data/repositories/buku_kas_repository.dart';
import 'package:apotek_app/data/repositories/tutup_buku_repository.dart';
import 'package:apotek_app/ui/screens/keuangan/buku_kas_screen.dart';
import 'package:apotek_app/ui/screens/keuangan/jurnal_manual_screen.dart';
import 'package:apotek_app/ui/screens/keuangan/tutup_buku_screen.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/services/register_npp_export_service.dart';
import 'package:apotek_app/ui/screens/keuangan/laporan_screen.dart';
import 'package:apotek_app/ui/screens/sync_reconciliation_screen.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/laporan_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/ui/screens/keuangan/keuangan_hub_screen.dart';
import 'package:apotek_app/ui/screens/pengaturan_screen.dart';
import 'package:apotek_app/ui/screens/shift/shift_hub_screen.dart';
import 'package:apotek_app/ui/screens/sync_screen.dart';
import 'package:apotek_app/data/repositories/konsinyasi_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/resep_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/beranda_screen.dart';
import 'package:apotek_app/ui/screens/home_shell_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_hub_screen.dart';
import 'package:apotek_app/ui/screens/resep/resep_list_screen.dart';
import 'package:apotek_app/ui/screens/riwayat_screen.dart';
import 'package:apotek_app/ui/screens/swamedikasi_screen.dart';
import 'package:apotek_app/ui/theme/app_theme.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _kanvas = ValueKey<String>('tangkapan_modernisasi');
final _now = DateTime(2026, 12, 16, 10);

Future<void> _siapkan(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final fontUi = Platform.environment['APOTEK_FONT_UI'];
  final fontIkon = Platform.environment['APOTEK_FONT_IKON'];
  if (fontUi != null && fontIkon != null) {
    await tester.runAsync(() async {
      final teks = FontLoader('Roboto')
        ..addFont(File(fontUi).readAsBytes().then(ByteData.sublistView));
      final ikon = FontLoader('MaterialIcons')
        ..addFont(File(fontIkon).readAsBytes().then(ByteData.sublistView));
      await Future.wait([teks.load(), ikon.load()]);
    });
  }
}

Future<void> _tampilkan(WidgetTester tester, Widget layar) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: _kanvas,
      child: MaterialApp(
        theme: AppTheme.buildLightTheme(),
        debugShowCheckedModeBanner: false,
        home: layar,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tangkap(WidgetTester tester, String nama) async {
  final folder = Platform.environment['APOTEK_TANGKAP_LAYAR'];
  if (folder == null || folder.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_kanvas),
  );
  await tester.runAsync(() async {
    final gambar = await boundary.toImage(pixelRatio: 2);
    try {
      final data = (await gambar.toByteData(format: ui.ImageByteFormat.png))!;
      await Directory(folder).create(recursive: true);
      await File('$folder/$nama.png').writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      gambar.dispose();
    }
  });
}

Future<void> _keyboard(WidgetTester tester, Finder field) async {
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.showKeyboard(field);
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(tester.element(field), alignment: 0.2);
  await tester.pumpAndSettle();
  expect(field.hitTestable(), findsOneWidget);
  expect(tester.getRect(field).bottom, lessThanOrEqualTo(340));
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
}

Future<void> _tutupKeyboard(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.view.resetViewInsets();
  await tester.pumpAndSettle();
}

Finder _daftar() => find
    .descendant(
      of: find.byType(ListView),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    )
    .first;

Future<void> _gulirDi(WidgetTester tester, Finder area, Finder target) async {
  final viewport = find.descendant(
    of: area,
    matching: find.byWidgetPredicate(
      (widget) => widget is Scrollable &&
          widget.axisDirection == AxisDirection.down,
    ),
  ).first;
  final position = tester.state<ScrollableState>(viewport).position;
  if (target.evaluate().isEmpty) {
    position.jumpTo(0);
    await tester.pumpAndSettle();
  }
  while (target.evaluate().isEmpty &&
      position.pixels < position.maxScrollExtent) {
    final next = (position.pixels + 160).clamp(0.0, position.maxScrollExtent);
    position.jumpTo(next.toDouble());
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
  if (target.hitTestable().evaluate().isEmpty) {
    final bar = find.ancestor(of: target, matching: find.byType(TabBar));
    if (bar.evaluate().isNotEmpty) {
      await tester.drag(bar.first, const Offset(-120, 0));
      await tester.pumpAndSettle();
    }
  }
}

Future<void> _tunggu(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 20 && target.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }
  expect(target, findsWidgets);
}

Future<void> _cari(WidgetTester tester, Finder field, String teks) async {
  await _gulir(tester, field);
  await _keyboard(tester, field);
  await tester.enterText(field, teks);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  await _tutupKeyboard(tester);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

Future<void> _gulir(WidgetTester tester, Finder target) async {
  if (target.evaluate().isNotEmpty) {
    await tester.ensureVisible(target.first);
    await tester.pumpAndSettle();
    return;
  }
  final daftar = _daftar();
  if (daftar.evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(target, 220, scrollable: daftar);
  } else {
    final gulir = find.byType(Scrollable);
    for (var i = 0; i < 20 && target.evaluate().isEmpty; i++) {
      await tester.drag(gulir.first, const Offset(0, -240));
      await tester.pumpAndSettle();
    }
  }
  await tester.pumpAndSettle();
}

Future<ObatWithSatuan> _obat(AppDatabase db) async {
  final repo = ObatRepository(db, clock: () => _now);
  final obat = Obat(
    id: 'obat-uji',
    kodeSku: 'UJI-001',
    namaObat: 'Obat Sintetis',
    golonganObat: GolonganObat.bebas,
    jenisSp: JenisSp.reguler,
    wajibResep: false,
    lemariKhususNpp: false,
    satuanDasar: 'Tablet',
    hargaJualDasar: 5000,
    createdAt: _now.toIso8601String(),
    updatedAt: _now.toIso8601String(),
  );
  const satuan = SatuanObat(
    id: 'satuan-uji',
    obatId: 'obat-uji',
    namaSatuan: 'Tablet',
    faktorKeDasar: 1,
    isSatuanDasar: true,
    isSatuanJualDefault: true,
    hargaJual: 5000,
    barcode: '8990000080001',
  );
  await repo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
  await StokRepository(db, clock: () => _now).catatStokMasuk(
    obatId: obat.id,
    jenisMutasi: JenisMutasi.saldoAwal,
    nomorBatch: 'BATCH-UJI',
    tanggalEdInput: '12/2028',
    satuan: satuan,
    qtyInput: 20,
    hargaBeliSatuanInput: 2000,
  );
  return (await repo.getObatWithSatuan(obat.id))!;
}

class _CsvTiruan implements RegisterNppExporter {
  final hasil = <({String nama, String isi})>[];

  @override
  Future<String?> saveCsv({required String fileName, required String csv}) async {
    hasil.add((nama: fileName, isi: csv));
    return 'uji/$fileName';
  }
}

Future<PenggunaRepository> _siapkanAkuntansi(AppDatabase db) async {
  final pengguna = PenggunaRepository(db, clock: () => _now);
  final apj = await pengguna.buatPengguna(
    nama: 'APJ Sintetis',
    peran: PeranPengguna.apj,
    pin: '123456',
    nomorSipa: 'SIPA-UJI',
    sipaKadaluarsa: '2028-12-31',
    pinIterationsOverride: PinHasher.minIterations,
  );
  final akuntansi = AkuntansiRepository(db, clock: () => _now);
  for (final (kode, nominal) in const [
    ('1-1000', 100000),
    ('1-1300', 40000),
    ('3-1000', 140000),
  ]) {
    final akun = await db.db.query(
      'akun', columns: ['id'], where: 'kode = ?', whereArgs: [kode],
    );
    await akuntansi.simpanSaldoAwalDraft(
      akunId: akun.single['id'] as String,
      tanggalBukti: '2026-12-01',
      nominal: nominal,
      noBukti: 'BA-$kode',
      aktorId: apj.id,
      aktorPeran: PeranPengguna.apj,
    );
  }
  await akuntansi.finalisasiSaldoAwal(
    aktorId: apj.id,
    aktorPeran: PeranPengguna.apj,
    namaApoteker: apj.nama,
    nomorSipa: 'SIPA-UJI',
  );
  return pengguna;
}

void main() {
  sqfliteFfiInit();

  testWidgets('Stok dan master obat offline 360x640 teks 130%', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    await _obat(db);
    var scan = 0;
    await _tampilkan(
      tester,
      BerandaScreen(
        obatRepository: ObatRepository(db, clock: () => _now),
        stokRepository: StokRepository(db, clock: () => _now),
        clock: () => _now,
        barcodeScanner: (context, {String title = ''}) async {
          scan++;
          return '8990000080001';
        },
      ),
    );
    expect(find.text('Stok & Obat'), findsOneWidget);
    expect(find.byKey(const Key('summary_card_total')), findsOneWidget);
    await _tangkap(tester, 'stok-obat');

    final scanBarcode = find.text('Scan Barcode');
    await _gulir(tester, scanBarcode);
    await tester.tap(scanBarcode);
    await tester.pumpAndSettle();
    expect(scan, 1);

    final cari = find.widgetWithText(TextField, 'Cari obat');
    await _cari(tester, cari, 'UJI-001');
    final kartu = find.text('Obat Sintetis');
    await _gulir(tester, kartu);
    expect(kartu.hitTestable(), findsOneWidget);

    await tester.tap(kartu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batch & ED'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Batch BATCH-UJI'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    final tambah = find.byKey(const Key('beranda_tambah_obat_btn'));
    for (var i = 0; i < 6 && tambah.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();
    }
    expect(tambah.hitTestable(), findsOneWidget);
    await tester.tap(tambah);
    await tester.pumpAndSettle();
    final nama = find.widgetWithText(TextFormField, 'Nama Obat *');
    await _keyboard(tester, nama);
    await _tutupKeyboard(tester);
    expect(await db.db.query('obat'), hasLength(1));
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Faktur pembelian dan konsinyasi offline', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final obat = await _obat(db);
    final supplier = SupplierRepository(db, clock: () => _now);
    await supplier.saveSupplier(
      Supplier(
        id: 'supplier-uji',
        kodeSupplier: 'SUP-UJI',
        namaSupplier: 'PBF Sintetis',
        jenisPemasok: JenisPemasok.pbfResmi,
        noIzinPbf: 'PBF-UJI-001',
        createdAt: _now.toIso8601String(),
        updatedAt: _now.toIso8601String(),
      ),
    );
    final pembelian = PembelianRepository(db, clock: () => _now);
    await pembelian.saveDraftPembelian(
      nomorFaktur: 'FAKTUR-UJI',
      supplierId: 'supplier-uji',
      tanggalFakturInput: '2026-12-16',
      tanggalTerimaInput: '2026-12-16',
      items: <PembelianItemInput>[
        PembelianItemInput(
          obat: obat.obat,
          satuan: obat.satuanList.single,
          nomorBatch: 'BELI-UJI',
          tanggalEdInput: '12/2028',
          qtyBeliInput: 2,
          hargaBeliSatuan: 2000,
        ),
      ],
    );
    await _tampilkan(
      tester,
      PembelianHubScreen(
        pembelianRepository: pembelian,
        supplierRepository: supplier,
        obatRepository: ObatRepository(db, clock: () => _now),
        pengaturanRepository: PengaturanRepository(db, clock: () => _now),
        konsinyasiRepository: KonsinyasiRepository(db, clock: () => _now),
        penggunaRepository: PenggunaRepository(db, clock: () => _now),
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );
    expect(find.textContaining('FAKTUR-UJI'), findsWidgets);
    await _tangkap(tester, 'pembelian-konsinyasi');

    final cari = find.widgetWithText(
      TextField,
      'Cari nomor faktur, nomor SP, atau nama supplier',
    );
    await _cari(tester, cari, 'FAKTUR-UJI');
    await _gulir(tester, find.textContaining('FAKTUR-UJI'));

    await tester.tap(find.byTooltip('Konsinyasi'));
    await tester.pumpAndSettle();
    expect(find.text('Buka Konsinyasi'), findsOneWidget);
    expect(await db.db.query('pembelian'), hasLength(1));
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Resep racikan dan skrining offline', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final obat = await _obat(db);
    final pengguna = PenggunaRepository(db, clock: () => _now);
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA Uji',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final resep = ResepRepository(db, clock: () => _now);
    final draft = await resep.simpanDraftResep(
      tanggalResepInput: '2026-12-16',
      jenisResep: JenisResep.racikan,
      namaPasien: 'Pasien Sintetis',
      namaDokter: 'dr. Uji',
      aktorId: apj.id,
      items: <ResepItemInput>[
        ResepItemInput(
          obatId: obat.obat.id,
          satuanId: obat.satuanList.single.id,
          qtyInput: 2,
          isRacikan: true,
          signa: '2x1',
        ),
      ],
    );
    await resep.konfirmasiRsp(
      versiDiperiksa: (await resep.getResepDetail(draft.resep.id))!.versiDiperiksa,
      resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
      apotekerId: apj.id, pin: '123456',
    );
    await _tampilkan(
      tester,
      ResepListScreen(
        resepRepository: resep,
        obatRepository: ObatRepository(db, clock: () => _now),
        stokRepository: StokRepository(db, clock: () => _now),
        penggunaRepository: pengguna,
        pengaturanRepository: PengaturanRepository(db, clock: () => _now),
        thermalPrinterService: FakeThermalPrinterService(),
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );
    expect(find.text('Resep & Racikan'), findsOneWidget);
    expect(find.byKey(const Key('resep_baru_btn')).hitTestable(), findsOneWidget);
    await _tangkap(tester, 'resep-racikan');

    final cari = find.widgetWithText(TextField, 'Cari resep');
    await _cari(tester, cari, draft.resep.nomorResep);
    final nomor = find.byKey(ValueKey('resep_card_${draft.resep.id}'));
    await _gulir(tester, nomor);
    await tester.tap(nomor);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, draft.resep.nomorResep), findsOneWidget);
    final skrining = find.text('Skrining Resep 3 Aspek');
    await _gulir(tester, skrining);
    expect(skrining.hitTestable(), findsOneWidget);
    for (final aspek in ['admin', 'farm', 'klin']) {
      final status = find.byKey(Key('skr_${aspek}_belum'));
      await _gulir(tester, status);
      await tester.tap(status);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sesuai').last);
      await tester.pumpAndSettle();
    }
    final simpan = find.byKey(const Key('resep_simpan_terskrin_btn'));
    await _gulir(tester, simpan);
    await tester.tap(simpan);
    await tester.pumpAndSettle();
    expect(
      (await resep.getResepDetail(draft.resep.id))!.resep.status,
      StatusResep.terskrin,
    );
    final racik = find.byKey(Key('racik_btn_${draft.items.single.item.id}'));
    await _gulir(tester, racik);
    await tester.tap(racik);
    await tester.pumpAndSettle();
    final bud = find.textContaining('Pratinjau BUD:');
    await tester.ensureVisible(bud);
    await tester.pumpAndSettle();
    expect(bud.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Serahkan resep terskrin dari detail ke keranjang Kasir', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final obat = await _obat(db);
    final pengguna = PenggunaRepository(db, clock: () => _now);
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA Uji',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final resep = ResepRepository(db, clock: () => _now);
    final draft = await resep.simpanDraftResep(
      tanggalResepInput: '2026-12-16',
      jenisResep: JenisResep.biasa,
      namaPasien: 'Pasien Sintetis',
      namaDokter: 'dr. Uji',
      aktorId: apj.id,
      items: <ResepItemInput>[
        ResepItemInput(
          obatId: obat.obat.id,
          satuanId: obat.satuanList.single.id,
          qtyInput: 2,
          signa: '2x1',
        ),
      ],
    );
    await resep.konfirmasiRsp(
      versiDiperiksa: (await resep.getResepDetail(draft.resep.id))!.versiDiperiksa,
      resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
      apotekerId: apj.id, pin: '123456',
    );
    await resep.simpanSkriningResep(
      versiDiperiksa: (await resep.getResepDetail(draft.resep.id))!.versiDiperiksa,
      resepId: draft.resep.id,
      administratif: StatusSkrining.sesuai,
      farmasetik: StatusSkrining.sesuai,
      klinis: StatusSkrining.sesuai,
      catatanKlinis: 'Catatan klinis sintetis privat',
      statusTujuan: StatusResep.terskrin,
      apotekerId: apj.id,
    );
    await _tampilkan(
      tester,
      HomeShellScreen(
        initialTabIndex: 1,
        obatRepository: ObatRepository(db, clock: () => _now),
        stokRepository: StokRepository(db, clock: () => _now),
        transaksiRepository: TransaksiRepository(db, clock: () => _now),
        pengaturanRepository: PengaturanRepository(db, clock: () => _now),
        supplierRepository: SupplierRepository(db, clock: () => _now),
        pembelianRepository: PembelianRepository(db, clock: () => _now),
        stokOpnameRepository: StokOpnameRepository(db, clock: () => _now),
        penggunaRepository: pengguna,
        resepRepository: resep,
        thermalPrinterService: FakeThermalPrinterService(),
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );
    final kartu = find.byKey(ValueKey('resep_card_${draft.resep.id}'));
    await _gulir(tester, kartu);
    await tester.tap(kartu);
    await tester.pumpAndSettle();
    final serahkan = find.byKey(const Key('resep_serahkan_kasir_btn'));
    await _gulir(tester, serahkan);
    expect(serahkan.hitTestable(), findsOneWidget);
    await tester.tap(serahkan);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('identitas-sesuai')));
    await tester.pumpAndSettle();

    final bar = find.byType(NavigationBar);
    final nav = tester.widget<NavigationBar>(bar);
    expect(
      (nav.destinations[nav.selectedIndex] as NavigationDestination).label,
      'Kasir',
      reason: 'Serahkan ke Kasir wajib berpindah tab tanpa ketuk manual',
    );
    expect(find.byType(ResepListScreen), findsNothing);
    final hapus = find.byTooltip('Hapus item');
    await _gulir(tester, hapus);
    expect(hapus.hitTestable(), findsOneWidget);
    expect(find.text('Keranjang Penjualan'), findsOneWidget);
    expect(find.text('Obat Sintetis'), findsWidgets);
    expect(find.text('Subtotal · 2 item'), findsOneWidget);
    expect(find.text('Catatan klinis sintetis privat'), findsNothing);
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Swamedikasi PIN, permintaan dan draf offline', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final pengguna = PenggunaRepository(db, clock: () => _now);
    await pengguna.buatPengguna(
      nama: 'APJ Uji',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA Uji',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final transaksi = TransaksiRepository(db, clock: () => _now);
    await _tampilkan(
      tester,
      SwamedikasiScreen(
        repository: transaksi.swamedikasi,
        penggunaRepository: pengguna,
        transaksiRepository: transaksi,
        obatRepository: ObatRepository(db, clock: () => _now),
        onPenjualan: () {},
      ),
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka Swamedikasi'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    await tester.tap(
      find.descendant(
        of: dialog,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('APJ Uji').last);
    await tester.pumpAndSettle();
    final pinField = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(pinField, '123456');
    final verifikasi = find.text('Verifikasi');
    expect(verifikasi.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    await tester.pumpAndSettle();
    await tester.tap(verifikasi);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Buka permintaan'));
    await tester.pumpAndSettle();
    expect(find.text('Permintaan dibuka'), findsOneWidget);
    await _tangkap(tester, 'swamedikasi');
    final rows = await db.db.query('swamedikasi_lokal');
    expect(rows, hasLength(1));
    final kode = (rows.single['id'] as String).split('-').first;
    final baris = find.ancestor(
      of: find.text('Kode $kode'),
      matching: find.byType(ListTile),
    );
    await _gulir(tester, baris);
    await tester.tap(baris);
    await tester.pumpAndSettle();

    final keluhan = find.widgetWithText(TextField, 'Keluhan');
    await _gulir(tester, keluhan);
    await _keyboard(tester, keluhan);
    await tester.enterText(keluhan, 'Keluhan sintetis');
    await _tutupKeyboard(tester);
    final durasi = find.widgetWithText(TextField, 'Durasi');
    await _gulir(tester, durasi);
    await tester.enterText(durasi, 'Dua hari');
    await tester.pumpAndSettle();

    final simpan = find.text('Simpan draf');
    await _gulir(tester, simpan);
    await tester.tap(simpan);
    await tester.pumpAndSettle();
    final tersimpan = await db.db.query('swamedikasi_lokal');
    expect(tersimpan.single['keluhan'], 'Keluhan sintetis');
    expect(tersimpan.single['durasi'], 'Dua hari');
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Riwayat, detail dan retur offline', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final obat = await _obat(db);
    final pengaturan = PengaturanRepository(db, clock: () => _now);
    final printer = FakeThermalPrinterService();
    final konfigurasi = await pengaturan.getPengaturan();
    await pengaturan.savePengaturan(
      konfigurasi.copyWith(
        printerMacAddress: printer.pairedDevices.single.address,
      ),
    );
    final transaksi = TransaksiRepository(
      db,
      pengaturanRepository: pengaturan,
      clock: () => _now,
    );
    final nota = await transaksi.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.single,
          qtyInput: 2,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 10000,
    );
    await _tampilkan(
      tester,
      RiwayatScreen(
        transaksiRepository: transaksi,
        pengaturanRepository: pengaturan,
        thermalPrinterService: printer,
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );
    expect(find.text('Riwayat Transaksi'), findsOneWidget);
    await _tangkap(tester, 'riwayat-transaksi');

    final cari = find.widgetWithText(TextField, 'Cari transaksi');
    await _cari(tester, cari, nota.transaksi.nomorNota);
    final nomor = find.byWidgetPredicate(
      (widget) => widget is Text && widget.data == nota.transaksi.nomorNota,
    );
    await _gulir(tester, nomor);
    await tester.tap(nomor);
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(AppBar, nota.transaksi.nomorNota),
      findsOneWidget,
    );
    final cetak = find.text('Cetak Struk Bluetooth');
    await _gulir(tester, cetak);
    await tester.tap(cetak);
    await tester.pumpAndSettle();
    expect(printer.printedJobs, hasLength(1));
    final retur = find.text('Retur (Karantina)');
    await _gulir(tester, retur);
    await tester.tap(retur);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('retur_estimasi_refund_value')),
      findsOneWidget,
    );
    expect(find.text('Retur Pelanggan (Karantina)'), findsOneWidget);
    expect(await db.db.query('transaksi'), hasLength(1));
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Keuangan: nilai, saldo berimbang, dan ekspor laporan', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final obat = await _obat(db);
    final pengguna = await _siapkanAkuntansi(db);
    final apj = (await pengguna.listPengguna(hanyaAktif: true)).single;
    final kasir = await pengguna.buatPengguna(
      nama: 'Kasir Sintetis',
      peran: PeranPengguna.kasir,
      pin: '123456',
      aktorId: apj.id,
      pinIterationsOverride: PinHasher.minIterations,
    );
    final shift = await ShiftRepository(db, clock: () => _now).bukaShift(
      penggunaId: kasir.id,
      modalAwal: 0,
    );
    final transaksi = TransaksiRepository(db, clock: () => _now);
    await transaksi.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.single,
          qtyInput: 2,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 10000,
      shiftId: shift.id,
      petugasId: kasir.id,
    );
    final stok = await StokRepository(db, clock: () => _now)
        .listBatchSummaries(obat.obat.id);
    expect(stok.single.saldoAktif, 18);
    final laporan = LaporanRepository(db);
    await _tampilkan(
      tester,
      KeuanganHubScreen(
        keuanganRepository: KeuanganRepository(db, clock: () => _now),
        transaksiRepository: transaksi,
        laporanRepository: laporan,
        penggunaRepository: pengguna,
        clock: () => _now,
      ),
    );
    expect(find.text('Keuangan'), findsOneWidget);
    await _tangkap(tester, 'keuangan-hub');
    final tabLaporan = find.widgetWithText(Tab, 'Laporan');
    await tester.ensureVisible(tabLaporan);
    await tester.pumpAndSettle();
    expect(tabLaporan.hitTestable(), findsOneWidget);
    await tester.tap(tabLaporan);
    await tester.pumpAndSettle();
    expect(find.byType(LaporanScreen), findsOneWidget);

    final eksportir = _CsvTiruan();
    await _tampilkan(
      tester,
      Scaffold(
        body: LaporanScreen(
          laporanRepository: laporan,
          penggunaRepository: pengguna,
          csvExporter: eksportir,
          clock: () => _now,
        ),
      ),
    );
    final daftar = find.byKey(const ValueKey('laporan-scroll'));
    final dari = find.widgetWithText(TextField, 'Dari (YYYY-MM-DD)');
    final csv = find.text('Ekspor CSV');
    Future<void> jangkau(Finder target) async {
      await _gulirDi(tester, daftar, target);
      expect(target.hitTestable(), findsOneWidget);
    }

    await _tunggu(tester, dari);
    expect(find.byType(LaporanScreen), findsOneWidget);
    await _keyboard(tester, dari);
    await jangkau(csv);
    await _tutupKeyboard(tester);
    await _gulirDi(tester, daftar, find.text('Rp 6.000'));
    expect(find.text('Rp 6.000').hitTestable(), findsWidgets);
    await _tangkap(tester, 'laporan-laba-rugi');

    final arusKas = find.widgetWithText(Tab, 'Arus Kas');
    await jangkau(arusKas);
    await tester.tap(arusKas);
    await tester.pumpAndSettle();
    await jangkau(find.text('Rp 100.000'));
    await jangkau(find.text('Rp 110.000'));
    await jangkau(find.text('+Rp 10.000'));
    await jangkau(csv);
    await _tangkap(tester, 'laporan-arus-kas');
    await _gulirDi(tester, daftar, dari);
    await _keyboard(tester, dari);
    await jangkau(csv);
    await tester.tap(csv);
    await tester.pumpAndSettle();
    await _tutupKeyboard(tester);
    expect(eksportir.hasil.single.nama, 'arus_kas_2026-12-01_2026-12-31.csv');
    expect(eksportir.hasil.single.isi, '\uFEFFArus Kas,2026-12-01,2026-12-31\n'
        'Kategori,Arah,Kas (Rp),Bank (Rp),Total (Rp)\n'
        'Saldo awal,,100000,0,100000\n'
        'operasi,Masuk,10000,0,10000\n'
        'Saldo akhir,,110000,0,110000\n');

    final neraca = find.widgetWithText(Tab, 'Neraca');
    await jangkau(neraca);
    await tester.tap(neraca);
    await tester.pumpAndSettle();
    await jangkau(find.text('Neraca seimbang'));
    await jangkau(find.text('Total aset Rp 146.000 = kewajiban + ekuitas.'));
    await jangkau(find.text('Rp 36.000'));
    await _tangkap(tester, 'laporan-neraca');
    final posisi = find.widgetWithText(TextField, 'Posisi per tanggal (YYYY-MM-DD)');
    await _gulirDi(tester, daftar, posisi);
    await _keyboard(tester, posisi);
    await jangkau(find.text('Muat neraca'));
    await jangkau(csv);
    await tester.tap(csv);
    await tester.pumpAndSettle();
    await _tutupKeyboard(tester);
    expect(eksportir.hasil, hasLength(2));
    expect(eksportir.hasil.last.nama, 'neraca_2026-12-16.csv');
    expect(eksportir.hasil.last.isi.split('\n'), containsAllInOrder([
      '\uFEFFNeraca,2026-12-16',
      'Kelompok,Kode,Nama,Saldo (Rp)',
      'Aset,1-1000,Kas,110000',
      'Aset,1-1300,Persediaan Obat,36000',
      'Ekuitas,3-1000,Modal Pemilik,140000',
      'Ekuitas,LR,Laba berjalan,6000',
      'Total aset,,,146000',
      'Total kewajiban,,,0',
      'Total ekuitas,,,146000',
      'Selisih neraca,,,0',
    ]));
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Tutup buku: buka dan tutup periode saat keyboard terbuka', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final pengguna = await _siapkanAkuntansi(db);
    final apj = (await pengguna.listPengguna(hanyaAktif: true)).single;
    final repo = TutupBukuRepository(db, clock: () => _now);
    await _tampilkan(
      tester,
      Scaffold(
        body: TutupBukuScreen(
          tutupBukuRepository: repo,
          penggunaRepository: pengguna,
          clock: () => _now,
        ),
      ),
    );
    final bukaPeriode = find.text('Buka periode baru');
    await _tunggu(tester, bukaPeriode);
    await tester.tap(bukaPeriode);
    await tester.pumpAndSettle();
    final kode = find.widgetWithText(TextField, 'Kode periode (YYYY-MM)');
    await _keyboard(tester, kode);
    await tester.enterText(kode, '2027-01');
    final buka = find.widgetWithText(FilledButton, 'Buka');
    expect(buka.hitTestable(), findsOneWidget);
    expect(tester.view.viewInsets.bottom, 300);
    await tester.tap(buka);
    await tester.pumpAndSettle();
    final periode = (await repo.listPeriode()).singleWhere(
      (p) => p.kode == '2027-01',
    );
    expect(periode.status, 'terbuka');
    await _tutupKeyboard(tester);

    final daftar = find.byKey(const ValueKey('tutup-buku-scroll'));
    await _tunggu(tester, daftar);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    Finder aksiPeriode(String label) => find.descendant(
      of: find.widgetWithText(Card, 'Periode 2027-01'),
      matching: find.text(label),
    );
    // Tidak ada server di fixture ini; kosongkan outbox seolah sudah terkirim.
    for (final (label, berikutnya) in const [
      ('Minta Tutup', 'Setuju'),
      ('Setuju', 'Tutup Periode'),
      ('Tutup Periode', 'Ditutup'),
    ]) {
      await db.db.delete('sync_outbox');
      final aksi = aksiPeriode(label);
      await _gulirDi(tester, daftar, aksi);
      expect(aksi.hitTestable(), findsOneWidget);
      expect(tester.view.viewInsets.bottom, 300);
      await tester.tap(aksi);
      await tester.pumpAndSettle();
      await _tunggu(tester, daftar);
      await _gulirDi(tester, daftar, aksiPeriode(berikutnya));
      expect(aksiPeriode(berikutnya), findsWidgets);
      expect(aksiPeriode(berikutnya).hitTestable(), findsWidgets);
    }
    final ditutup = (await repo.listPeriode()).singleWhere(
      (p) => p.id == periode.id,
    );
    expect(ditutup.status, 'ditutup');
    expect(ditutup.ditutupOleh, apj.id);
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
  }, tags: ['pratinjau-android']);

  testWidgets('Jurnal manual: simpan draf saat keyboard terbuka', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final pengguna = await _siapkanAkuntansi(db);
    final repo = AkuntansiRepository(db, clock: () => _now);
    await _tampilkan(
      tester,
      Scaffold(
        body: JurnalManualScreen(
          akuntansiRepository: repo,
          penggunaRepository: pengguna,
          clock: () => _now,
        ),
      ),
    );
    final daftar = find.byKey(const ValueKey('jurnal-manual-scroll'));
    await _tunggu(tester, daftar);
    final kredit = find.ancestor(
      of: find.text('Akun kredit'),
      matching: find.byType(DropdownButtonFormField<String>),
    );
    await _gulirDi(tester, daftar, kredit);
    final menuKredit = find.descendant(
      of: kredit,
      matching: find.byType(DropdownButton<String>),
    );
    await tester.tap(menuKredit.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('1-1000 - Kas').hitTestable().last);
    await tester.pumpAndSettle();
    final nominal = find.widgetWithText(TextFormField, 'Nominal (Rupiah)');
    await _gulirDi(tester, daftar, nominal);
    await _keyboard(tester, nominal);
    await tester.enterText(nominal, '25000');
    await tester.pumpAndSettle();
    final simpan = find.text('Simpan Draf');
    await _gulirDi(tester, daftar, simpan);
    expect(simpan.hitTestable(), findsOneWidget);
    expect(tester.view.viewInsets.bottom, 300);
    await tester.tap(simpan);
    await tester.pumpAndSettle();
    final draf = await repo.listJurnalManualDraf();
    expect(draf, hasLength(1));
    expect(draf.single.nominal, 25000);
    expect(draf.single.status, StatusJurnalManualDraf.menungguOtorisasi);
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
  }, tags: ['pratinjau-android']);

  testWidgets('Buku kas: tampilkan dan ekspor saat keyboard terbuka', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final pengguna = await _siapkanAkuntansi(db);
    final eksportir = _CsvTiruan();
    await _tampilkan(
      tester,
      Scaffold(
        body: BukuKasScreen(
          bukuKasRepository: BukuKasRepository(db),
          penggunaRepository: pengguna,
          csvExporter: eksportir,
          clock: () => _now,
        ),
      ),
    );
    final dari = find.widgetWithText(TextField, 'Dari (YYYY-MM-DD)');
    await _tunggu(tester, find.text('Saldo akhir'));
    await _keyboard(tester, dari);
    await tester.enterText(dari, '2027-01-01');
    await tester.enterText(
      find.widgetWithText(TextField, 'Sampai (YYYY-MM-DD)'),
      '2027-01-31',
    );
    await tester.pumpAndSettle();
    final daftar = find.byKey(const ValueKey('buku-kas-scroll'));
    final tampilkan = find.text('Tampilkan');
    await _gulirDi(tester, daftar, tampilkan);
    expect(tampilkan.hitTestable(), findsOneWidget);
    expect(tester.view.viewInsets.bottom, 300);
    await tester.tap(tampilkan);
    await tester.pumpAndSettle();
    final kosong = find.text('Tidak ada mutasi pada rentang ini.');
    final ekspor = find.text('Ekspor CSV');
    final eksporAktif = find.ancestor(
      of: ekspor,
      matching: find.byWidgetPredicate(
        (widget) => widget is FilledButton && widget.onPressed != null,
      ),
    );
    await _tunggu(tester, eksporAktif);
    await _gulirDi(tester, daftar, kosong);
    expect(kosong.hitTestable(), findsOneWidget);
    await _gulirDi(tester, daftar, ekspor);
    expect(ekspor.hitTestable(), findsOneWidget);
    expect(tester.view.viewInsets.bottom, 300);
    await tester.tap(ekspor);
    await tester.pumpAndSettle();
    expect(eksportir.hasil, hasLength(1));
    expect(
      eksportir.hasil.single.nama,
      'buku-kas-KAS-01-2027-01-01-2027-01-31.csv',
    );
    expect(eksportir.hasil.single.isi, contains('2027-01-01,2027-01-31'));
    expect(eksportir.hasil.single.isi, contains('Saldo awal,100000'));
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
  }, tags: ['pratinjau-android']);

  testWidgets('Pengguna dan PIN dapat dijangkau di layar sempit', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final pengguna = PenggunaRepository(db, clock: () => _now);
    await _tampilkan(
      tester,
      ShiftHubScreen(
        shiftRepository: ShiftRepository(db, penggunaRepository: pengguna),
        penggunaRepository: pengguna,
        pengaturanRepository: PengaturanRepository(db),
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );
    final tab = find.widgetWithText(Tab, 'Pengguna');
    await tester.tap(tab);
    await tester.pumpAndSettle();
    final tambah = find.byKey(const Key('pengguna_tambah_btn'));
    await _gulir(tester, tambah);
    expect(tambah.hitTestable(), findsOneWidget);
    await _tangkap(tester, 'sdm-pengguna');
    await tester.tap(tambah);
    await tester.pumpAndSettle();
    final pin = find.widgetWithText(TextField, 'PIN 6 digit');
    final simpan = find.widgetWithText(FilledButton, 'Simpan');
    await _keyboard(tester, pin);
    expect(simpan.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pumpAndSettle();
    await _gulir(tester, pin);
    expect(pin.hitTestable(), findsOneWidget);
    expect(simpan, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);

  testWidgets('Buka dan tutup shift dengan keyboard 300 dp', (tester) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final pengguna = PenggunaRepository(db, clock: () => _now);
    await pengguna.buatPengguna(
      nama: 'APJ Shift Sintetis',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA-UJI',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final shift = ShiftRepository(db, penggunaRepository: pengguna, clock: () => _now);
    await _tampilkan(
      tester,
      ShiftHubScreen(
        shiftRepository: shift,
        penggunaRepository: pengguna,
        pengaturanRepository: PengaturanRepository(db),
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );
    final buka = find.byKey(const Key('shift_buka_btn'));
    await _gulir(tester, buka);
    await tester.tap(buka.hitTestable());
    await tester.pumpAndSettle();
    final pin = find.widgetWithText(TextField, 'PIN 6 digit kasir');
    await _keyboard(tester, pin);
    await tester.enterText(pin, '123456');
    final dialog = find.byType(AlertDialog);
    Finder aksi(String label) => find.descendant(
          of: dialog,
          matching: find.widgetWithText(FilledButton, label),
        );
    final bukaDialog = aksi('Buka Shift');
    expect(bukaDialog.hitTestable(), findsOneWidget);
    await tester.tap(bukaDialog);
    await tester.pumpAndSettle();
    expect(await shift.getShiftAktif(), isNotNull);
    await _tutupKeyboard(tester);

    final tutup = find.byKey(const Key('shift_tutup_btn'));
    await _gulir(tester, tutup);
    await tester.tap(tutup.hitTestable());
    await tester.pumpAndSettle();
    await _keyboard(tester, find.widgetWithText(TextField, 'Kas fisik dihitung (Rupiah)'));
    expect(aksi('Tutup Shift').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
  }, tags: ['pratinjau-android']);

  testWidgets('Rekonsiliasi stok: tombol simpan di atas keyboard 300 dp', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final obat = await _obat(db);
    final stok = StokRepository(db, clock: () => _now);
    final batch = (await stok.listBatchSummaries(obat.obat.id)).single.batch;
    await db.db.insert('sync_konflik', <String, Object?>{
      'id': 'konflik-stok-uji',
      'tipe_konflik': TipeKonflikSync.stokNegatifGabungan.dbValue,
      'tingkat': TingkatKonflikSync.sedang.dbValue,
      'status': StatusKonflikSync.terbuka.dbValue,
      'obat_id': obat.obat.id,
      'batch_id': batch.id,
      'saldo_gabungan': -2,
      'ringkasan': 'Selisih batch sintetis dari sinkronisasi offline.',
      'created_at': _now.toUtc().toIso8601String(),
    });
    final sync = SyncRepository(db, clock: () => _now);
    await _tampilkan(tester, SyncReconciliationScreen(syncRepository: sync));
    final buat = find.text('Buat Berita Acara Rekonsiliasi');
    await _gulirDi(tester, find.byKey(const Key('reconcile_scroll')), buat);
    await tester.tap(buat.hitTestable());
    await tester.pumpAndSettle();
    await _keyboard(tester, find.byKey(const Key('reconcile_alasan')));
    final simpan = find.widgetWithText(ElevatedButton, 'Simpan Berita Acara');
    expect(simpan.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
  }, tags: ['pratinjau-android']);

  testWidgets('Pengaturan perangkat dan status Sync tanpa jaringan', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    final sync = SyncRepository(db, clock: () => _now);
    await _tampilkan(
      tester,
      PengaturanScreen(
        pengaturanRepository: PengaturanRepository(db, clock: () => _now),
        syncRepository: sync,
        thermalPrinterService: FakeThermalPrinterService(),
      ),
    );
    await _tangkap(tester, 'pengaturan-apotek');
    final daftarPengaturan = find.byKey(const Key('pengaturan_form_scroll'));
    final nama = find.widgetWithText(TextFormField, 'Nama Apotek *');
    await _gulirDi(tester, daftarPengaturan, nama);
    await _keyboard(tester, nama);
    expect(find.text('Simpan Pengaturan').hitTestable(), findsOneWidget);
    await _tutupKeyboard(tester);
    final kelola = find.byKey(const Key('pengaturan_kelola_sync'));
    await _gulirDi(tester, daftarPengaturan, kelola);
    expect(kelola.hitTestable(), findsOneWidget);
    await tester.tap(kelola);
    await tester.pumpAndSettle();
    expect(find.byType(SyncScreen), findsOneWidget);
    await _tangkap(tester, 'sinkronisasi-perangkat');
    final daftarSync = find
        .descendant(of: find.byType(SyncScreen), matching: find.byType(ListView))
        .first;
    final perangkat = find.byKey(const Key('sync_nama_perangkat'));
    await _gulirDi(tester, daftarSync, perangkat);
    await _keyboard(tester, perangkat);
    final simpan = find.text('Simpan URL');
    await _gulirDi(tester, daftarSync, simpan);
    expect(simpan.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tutupKeyboard(tester);
  }, tags: ['pratinjau-android']);

  testWidgets('navigasi adaptif pada 360, 384, 450, dan 800 dp', (
    tester,
  ) async {
    await _siapkan(tester);
    final db = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    addTearDown(db.close);
    await _tampilkan(
      tester,
      HomeShellScreen(
        obatRepository: ObatRepository(db, clock: () => _now),
        stokRepository: StokRepository(db, clock: () => _now),
        transaksiRepository: TransaksiRepository(db, clock: () => _now),
        pengaturanRepository: PengaturanRepository(db, clock: () => _now),
        supplierRepository: SupplierRepository(db, clock: () => _now),
        pembelianRepository: PembelianRepository(db, clock: () => _now),
        stokOpnameRepository: StokOpnameRepository(db, clock: () => _now),
        penggunaRepository: PenggunaRepository(db, clock: () => _now),
        resepRepository: ResepRepository(db, clock: () => _now),
        keuanganRepository: KeuanganRepository(db, clock: () => _now),
        thermalPrinterService: FakeThermalPrinterService(),
        documentPrinterService: FakeDocumentPrinterService(),
        clock: () => _now,
      ),
    );

    const ringkas = ['Beranda', 'Kasir', 'Riwayat', 'Lainnya'];
    const lainnya = ['Resep', 'Pembelian', 'Keuangan', 'SDM', 'Pengaturan'];
    const lengkap = [
      'Kasir',
      'Resep',
      'Beranda',
      'Pembelian',
      'Keuangan',
      'SDM',
      'Riwayat',
      'Pengaturan',
    ];
    final bar = find.byType(NavigationBar);
    Finder labelNav(String label) =>
        find.descendant(of: bar, matching: find.text(label));

    for (final (lebar, skala, semua) in const [
      (360.0, 1.0, false),
      (384.0, 1.0, false),
      (450.0, 1.0, false),
      (360.0, 1.3, false),
      (360.0, 2.0, false),
      (800.0, 1.0, true),
    ]) {
      tester.view.physicalSize = Size(lebar, 640);
      tester.platformDispatcher.textScaleFactorTestValue = skala;
      await tester.pumpAndSettle();
      final label = semua ? lengkap : ringkas;
      final navigationBar = tester.widget<NavigationBar>(bar);
      expect(
        navigationBar.destinations.cast<NavigationDestination>().map(
          (tujuan) => tujuan.label,
        ),
        orderedEquals(label),
        reason: '$lebar dp, skala $skala',
      );
      expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
      for (final nama in label) {
        expect(labelNav(nama).hitTestable(), findsOneWidget);
      }
      for (final nama in semua ? ['Lainnya'] : lainnya) {
        expect(find.text(nama), findsNothing);
      }
      expect(tester.takeException(), isNull);
      if (lebar == 360 && skala == 1.3) {
        await _tangkap(tester, 'navigasi-360');
      }
    }

    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    await tester.tap(labelNav('Lainnya'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    Finder tujuanLain(String label) => find.descendant(
      of: sheet,
      matching: find.widgetWithText(ListTile, label),
    );
    for (final nama in lainnya) {
      expect(tujuanLain(nama).hitTestable(), findsOneWidget);
    }
    await tester.tap(tujuanLain('Keuangan'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(
      find.widgetWithText(AppBar, 'Keuangan').hitTestable(),
      findsOneWidget,
    );
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 3);
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);
}
