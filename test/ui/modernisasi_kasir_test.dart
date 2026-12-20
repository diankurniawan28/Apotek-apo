import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:apotek_app/app.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('Beranda ke struk offline pada 360×640 dp, teks 130% dan 20 baris', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final folderTangkapan = Platform.environment['APOTEK_TANGKAP_LAYAR'];
    const kanvas = ValueKey<String>('tangkapan_modernisasi');
    final fontUi = Platform.environment['APOTEK_FONT_UI'];
    if (fontUi != null) {
      await tester.runAsync(() async {
        final fontTeks = FontLoader('Roboto')
          ..addFont(File(fontUi).readAsBytes().then(ByteData.sublistView));
        final fontIkon = FontLoader('MaterialIcons')
          ..addFont(File(Platform.environment['APOTEK_FONT_IKON']!)
              .readAsBytes().then(ByteData.sublistView));
        await Future.wait([fontTeks.load(), fontIkon.load()]);
      });
    }

    void terlihatDiAtasKeyboard(Finder kontrol) {
      expect(kontrol.hitTestable(), findsOneWidget);
      final luarKeyboard = (tester.view.physicalSize.height -
              tester.view.viewInsets.bottom) / tester.view.devicePixelRatio;
      final posisi = tester.getRect(kontrol);
      expect(posisi.top, greaterThan(0), reason: '$kontrol');
      expect(posisi.bottom, lessThanOrEqualTo(luarKeyboard), reason: '$kontrol');
    }

    Future<void> bukaKeyboard(Finder kolom) async {
      await tester.showKeyboard(kolom);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final teks = find.descendant(of: kolom, matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(teks).focusNode.hasFocus, isTrue);
    }

    Future<void> tangkap(String nama) async {
      if (folderTangkapan == null || folderTangkapan.isEmpty) return;
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(kanvas));
      await tester.runAsync(() async {
        final gambar = await boundary.toImage(pixelRatio: 2);
        try {
          final data = (await gambar.toByteData(format: ui.ImageByteFormat.png))!;
          await Directory(folderTangkapan).create(recursive: true);
          await File('$folderTangkapan/$nama.png').writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } finally {
          gambar.dispose();
        }
      });
    }

    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final now = DateTime(2026, 12, 16, 10);
    final obat = ObatRepository(db, clock: () => now);
    final stok = StokRepository(db, clock: () => now);
    final pengguna = PenggunaRepository(db, clock: () => now);
    final shift = ShiftRepository(db, clock: () => now);
    final pengaturan = PengaturanRepository(db, clock: () => now);
    final transaksi = TransaksiRepository(db, clock: () => now, pengaturanRepository: pengaturan);
    final printer = FakeThermalPrinterService();
    final kasir = await pengguna.buatPengguna(
      nama: 'Kasir Uji',
      peran: PeranPengguna.kasir,
      pin: '123456',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final aktif = await shift.bukaShift(penggunaId: kasir.id, modalAwal: 0);
    await pengaturan.savePengaturan((await pengaturan.getPengaturan()).copyWith(
      pembulatanTunaiKelipatan: 500,
      printerMacAddress: printer.pairedDevices.single.address,
    ));

    for (var index = 1; index <= 20; index++) {
      final nomor = index.toString().padLeft(2, '0');
      final id = 'obat-$nomor';
      final harga = index == 1 ? 5250 : 5000;
      final satuan = SatuanObat(
        id: '$id-unit',
        obatId: id,
        namaSatuan: 'Unit',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        isSatuanJualDefault: true,
        hargaJual: harga,
        barcode: '89900000800$nomor',
      );
      await obat.saveObat(
        obat: Obat(
          id: id,
          kodeSku: 'UJI-$nomor',
          namaObat: 'Obat Uji $nomor',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Unit',
          hargaJualDasar: harga,
          createdAt: now.toIso8601String(),
          updatedAt: now.toIso8601String(),
        ),
        satuanList: [satuan],
      );
      for (final (label, ed) in [('CADANGAN', '12/2028'), ('AWAL', '12/2027')]) {
        await stok.catatStokMasuk(
          obatId: id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: '$label-$nomor',
          tanggalEdInput: ed,
          satuan: satuan,
          qtyInput: 2,
          hargaBeliSatuanInput: 2000,
        );
      }
    }

    var scan = 0;
    await tester.pumpWidget(RepaintBoundary(
      key: kanvas,
      child: ApotekApp(
        obatRepository: obat,
        stokRepository: stok,
        transaksiRepository: transaksi,
        pengaturanRepository: pengaturan,
        supplierRepository: SupplierRepository(db),
        pembelianRepository: PembelianRepository(db),
        stokOpnameRepository: StokOpnameRepository(db, pengaturanRepository: pengaturan),
        penggunaRepository: pengguna,
        shiftRepository: shift,
        thermalPrinterService: printer,
        clock: () => now,
        barcodeScanner: (context, {String title = ''}) async {
          scan++;
          return '8990000080001';
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('${aktif.nomorShift} aktif'), findsOneWidget);
    expect(find.text('Mode lokal'), findsOneWidget);
    expect(find.text('Lihat stok').hitTestable(), findsOneWidget);
    await tangkap('beranda');

    await tester.tap(find.text('Buka Kasir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Swamedikasi'));
    await tester.pumpAndSettle();
    expect(find.text('Buka Swamedikasi'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    expect(scan, 1);

    final cari = find.widgetWithText(TextField, 'Cari obat');
    for (var index = 2; index <= 20; index++) {
      await tester.enterText(cari, 'UJI-${index.toString().padLeft(2, '0')}');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      final tambah = find.widgetWithText(ElevatedButton, '+ Tambah');
      await tester.ensureVisible(tambah);
      await tester.pumpAndSettle();
      expect(tambah.hitTestable(), findsOneWidget, reason: 'Obat Uji $index');
      await tester.tap(tambah);
      await tester.pumpAndSettle();
      expect(find.text('Subtotal · $index item'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Hapus pencarian'));
    await tester.pumpAndSettle();
    final bayar = find.byKey(const ValueKey<String>('kasir_bayar'));
    final subtotal = find.text('Rp 100.250');
    await bukaKeyboard(cari);
    for (final kontrol in [cari, find.text('Foto'), find.text('Scan'), subtotal, bayar]) {
      terlihatDiAtasKeyboard(kontrol);
    }
    await tangkap('kasir-keyboard');
    FocusManager.instance.primaryFocus?.unfocus();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    terlihatDiAtasKeyboard(subtotal);
    terlihatDiAtasKeyboard(bayar);
    final yBayar = tester.getTopLeft(bayar).dy;
    expect(find.text('Subtotal · 20 item'), findsOneWidget);
    await tangkap('kasir');
    final daftar = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.drag(daftar, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(bayar.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(bayar).dy, yBayar);
    expect(cari.hitTestable(), findsOneWidget);

    await tester.tap(bayar);
    await tester.pumpAndSettle();
    expect(find.text('Cara bayar'), findsOneWidget);
    expect(find.text('Pembulatan tunai'), findsOneWidget);
    expect(find.text('Rp 100.500').hitTestable(), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'QRIS'));
    await tester.pumpAndSettle();
    expect(find.text('Rp 100.250').hitTestable(), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Tunai'));
    await tester.pumpAndSettle();
    expect(find.text('Rp 100.500').hitTestable(), findsOneWidget);
    final uang = find.widgetWithText(TextField, 'Nominal Diterima *');
    await tester.ensureVisible(uang);
    await tester.pumpAndSettle();
    await bukaKeyboard(uang);
    await tester.enterText(uang, '110000');
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(uang), alignment: 0.35);
    await tester.pumpAndSettle();
    final total = find.text('Rp 100.500');
    final kembalian = find.text('Kembalian Rp 9.500');
    final simpan = find.byKey(const ValueKey<String>('bayar_simpan'));
    for (final kontrol in [uang, total, kembalian, simpan]) {
      terlihatDiAtasKeyboard(kontrol);
    }
    expect(tester.getRect(uang).bottom, lessThan(tester.getRect(total).top));
    await tangkap('bayar-keyboard');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(find.text('Pembayaran')));
    await tester.pumpAndSettle();
    for (final kontrol in [total, kembalian, simpan]) {
      terlihatDiAtasKeyboard(kontrol);
    }
    expect(await db.db.query('transaksi'), isEmpty);
    await tangkap('bayar');
    await tester.tap(simpan);
    await tester.pumpAndSettle();
    expect(find.text('Transaksi Selesai'), findsOneWidget);
    final cetak = find.text('Cetak Struk Bluetooth');
    await tester.ensureVisible(cetak);
    await tester.tap(cetak);
    await tester.pumpAndSettle();
    expect(printer.printedJobs, hasLength(1));

    final nota = (await db.db.query('transaksi')).single;
    expect(nota['petugas_id'], kasir.id);
    expect(nota['total_bayar'], 100500);
    expect(nota['nominal_diterima'], 110000);
    expect(nota['kembalian'], 9500);
    final alokasi = await db.db.query('transaksi_item_batch');
    expect(alokasi, hasLength(20));
    expect(alokasi.every((a) =>
        (a['nomor_batch_snapshot'] as String).startsWith('AWAL-') &&
        a['qty_dasar'] == 1), isTrue);
    expect(tester.takeException(), isNull);
  }, tags: ['pratinjau-android']);
}
