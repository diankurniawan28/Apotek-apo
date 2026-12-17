import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/swamedikasi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/ui/screens/swamedikasi_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('Teks 200 persen, kasir tanpa catatan, apoteker hanya bisa menutup rujukan', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final pengguna = PenggunaRepository(db);
    final now = DateTime(2026, 12, 16, 12);
    final transaksi = TransaksiRepository(db, clock: () => now);
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
      nomorSipa: 'SIPA Uji', pinIterationsOverride: PinHasher.minIterations,
    );
    await pengguna.buatPengguna(
      nama: 'Kasir Uji', peran: PeranPengguna.kasir, pin: '123456',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final akses = await pengguna.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
    const idA = 'a4a74c59-68e9-4544-a755-71429144427f';
    const idB = 'a4a74c59-6991-42b9-9d69-be22cb63c9b8';
    await transaksi.swamedikasi.bukaPermintaan(akses, idA);
    await transaksi.swamedikasi.simpanDraf(
      akses, await transaksi.swamedikasi.ambilUntukDitinjau(akses, idA),
      const CatatanSwamedikasi(keluhan: 'Keluhan uji', durasi: 'Durasi uji'),
      kondisiRujukan: 'Kondisi uji',
    );
    final waktuLama = now.toUtc().toIso8601String();
    await db.db.insert('swamedikasi_lokal', {
      'id': idB,
      'status': StatusSwamedikasi.draf.name,
      'waktu_buka': waktuLama,
      'waktu_ubah': waktuLama,
      'pembuka_id': apj.id,
      'keluhan': 'Keluhan lama kedua',
      'durasi': 'Durasi uji',
    });

    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      home: SwamedikasiScreen(
        repository: transaksi.swamedikasi, penggunaRepository: pengguna,
        transaksiRepository: transaksi, obatRepository: ObatRepository(db),
        onPenjualan: () => fail('Rujukan tidak boleh mencatat penjualan'),
      ),
    ));

    Future<void> masuk(String nama) async {
      await tester.tap(find.text('Buka Swamedikasi'));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      await tester.tap(find.descendant(of: dialog, matching: find.byType(DropdownButton<String>)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(nama).last);
      await tester.pumpAndSettle();
      await tester.enterText(find.descendant(of: dialog, matching: find.byType(TextField)), '123456');
      await tester.tap(find.text('Verifikasi'));
      await tester.pumpAndSettle();
    }

    await masuk('Kasir Uji');
    expect(find.text('Buka permintaan'), findsOneWidget);
    expect(find.text('Draf layanan'), findsNothing);
    expect(find.text('Keluhan uji'), findsNothing);
    expect(find.text('Keluhan lama kedua'), findsNothing);
    expect(find.text('Kode $idA'), findsNothing);
    expect(find.text('Kode $idB'), findsNothing);
    Future<String> bukaPermintaan() async {
      await tester.tap(find.text('Buka permintaan'));
      await tester.pumpAndSettle();
      expect(find.text('Permintaan dibuka'), findsOneWidget);
      final kode = find.textContaining(RegExp(r'^Kode [a-f0-9]{8}$'));
      expect(kode, findsOneWidget);
      expect(tester.getRect(kode).bottom, lessThan(800));
      return tester.widget<Text>(kode).data!;
    }

    final pertama = await bukaPermintaan();
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(pertama), findsOneWidget);
    final kedua = await bukaPermintaan();
    expect(kedua, isNot(pertama));
    expect(find.text(pertama), findsNothing);
    expect(find.text('Draf layanan'), findsNothing);
    expect(find.text('Keluhan uji'), findsNothing);

    final antrean = await db.db.query(
      'swamedikasi_lokal', columns: ['waktu_buka'], where: 'status = ?',
      whereArgs: ['permintaan'],
    );
    expect(antrean.map((row) => row['waktu_buka']), List.filled(2, now.toUtc().toIso8601String()));
    await tester.tap(find.byTooltip('Kunci catatan'));
    await tester.pumpAndSettle();

    await masuk('APJ Uji');
    for (final kode in [pertama, kedua]) {
      final baris = find.ancestor(of: find.text(kode), matching: find.byType(ListTile));
      expect(baris, findsOneWidget);
      expect(find.descendant(of: baris, matching: find.text('Permintaan baru')), findsOneWidget);
    }
    Future<void> bukaDraf(String id) async {
      final baris = find.widgetWithText(ListTile, 'Kode $id');
      expect(baris, findsOneWidget);
      expect(find.descendant(of: baris, matching: find.text('Draf layanan')), findsOneWidget);
      await tester.ensureVisible(baris);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(baris);
      await tester.pumpAndSettle();
    }

    await bukaDraf(idB);
    expect(find.text('Keluhan lama kedua'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await bukaDraf(idA);
    expect(find.text('Keluhan uji'), findsOneWidget);
    final hasil = find.text('Hasil: Dirujuk');
    final daftarPanjang = find.descendant(
      of: find.byType(ListView), matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(hasil, 240, scrollable: daftarPanjang);
    expect(hasil, findsOneWidget);
    expect(find.text('Simpan penyerahan dan penjualan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pembulatan, uang kurang, total akhir dan kembalian tampil sesuai nota', (tester) async {
    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final now = DateTime(2026, 12, 16, 12);
    final pengguna = PenggunaRepository(db, clock: () => now);
    final obat = ObatRepository(db, clock: () => now);
    final transaksi = TransaksiRepository(db, clock: () => now);
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456', nomorSipa: 'SIPA Uji',
      pinIterationsOverride: PinHasher.minIterations,
    );
    await ShiftRepository(db, clock: () => now).bukaShift(penggunaId: apj.id, modalAwal: 0);
    final cfg = PengaturanRepository(db, clock: () => now);
    await cfg.savePengaturan((await cfg.getPengaturan()).copyWith(pembulatanTunaiKelipatan: 500));
    const satuan = SatuanObat(id: 's1', obatId: 'o1', namaSatuan: 'Unit',
      faktorKeDasar: 1, isSatuanDasar: true, isSatuanJualDefault: true, hargaJual: 5250);
    await obat.saveObat(obat: Obat(
      id: 'o1', kodeSku: 'UJI-1', namaObat: 'Obat Uji Bulat', golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler, wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Unit',
      hargaJualDasar: 5250, createdAt: now.toIso8601String(), updatedAt: now.toIso8601String(),
    ), satuanList: [satuan]);
    await StokRepository(db, clock: () => now).catatStokMasuk(
      obatId: 'o1', jenisMutasi: JenisMutasi.saldoAwal, nomorBatch: 'LOT-UJI', tanggalEdInput: '12/2027',
      satuan: satuan, qtyInput: 2, hargaBeliSatuanInput: 2000,
    );
    final akses = await pengguna.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
    const id = 'uji-bayar-lokal';
    await transaksi.swamedikasi.bukaPermintaan(akses, id);
    await transaksi.swamedikasi.simpanDraf(akses, await transaksi.swamedikasi.ambilUntukDitinjau(akses, id),
      const CatatanSwamedikasi(keluhan: 'Keluhan uji', durasi: 'Durasi uji'));
    await tester.pumpWidget(MaterialApp(home: SwamedikasiScreen(
      repository: transaksi.swamedikasi, penggunaRepository: pengguna, transaksiRepository: transaksi,
      obatRepository: obat, onPenjualan: () {},
    )));
    await tester.tap(find.text('Buka Swamedikasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('APJ Uji').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Verifikasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draf layanan'));
    await tester.pumpAndSettle();

    final gulir = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    Future<void> tapTeks(String label) async {
      final target = find.text(label);
      await tester.scrollUntilVisible(target, 80, scrollable: gulir);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    Future<void> isi(String label, String teks) async {
      final target = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
      await tester.scrollUntilVisible(target, 80, scrollable: gulir);
      await tester.enterText(target, teks);
      await tester.pumpAndSettle();
    }

    await isi('Edukasi yang diberikan', 'Edukasi uji');
    await tapTeks('Cari obat');
    await tapTeks('Obat Uji Bulat');
    await tapTeks('Tambahkan obat');
    await tapTeks('Periksa total');
    final total = find.text('Total bayar Rp 5.500');
    await tester.scrollUntilVisible(total, 80, scrollable: gulir);
    expect(total, findsOneWidget);
    await isi('Tunai diterima (Rp)', '5250');
    expect(find.text('Kurang Rp 250'), findsOneWidget);
    await isi('Tunai diterima (Rp)', '6000');
    expect(find.text('Kembalian Rp 500'), findsOneWidget);
    await tapTeks('Simpan penyerahan dan penjualan');
    expect(find.text('Diserahkan'), findsOneWidget);
    expect(find.text('Total bayar Rp 5.500'), findsOneWidget);
    expect(find.text('Kembalian Rp 500'), findsOneWidget);
    expect((await db.db.query('transaksi')).single['total_bayar'], 5500);
  });

  testWidgets('PIN tetap dapat diverifikasi pada 360×640 dp dan teks 200 persen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final now = DateTime(2026, 12, 16, 12);
    final pengguna = PenggunaRepository(db, clock: () => now);
    final transaksi = TransaksiRepository(db, clock: () => now);
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
      nomorSipa: 'SIPA Uji', pinIterationsOverride: PinHasher.minIterations,
    );
    await pengguna.buatPengguna(
      nama: 'Kasir Uji', peran: PeranPengguna.kasir, pin: '123456',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final akses = await pengguna.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
    const id = 'a4a74c59-68e9-4544-a755-71429144427f';
    await transaksi.swamedikasi.bukaPermintaan(akses, id);
    await transaksi.swamedikasi.simpanDraf(
      akses, await transaksi.swamedikasi.ambilUntukDitinjau(akses, id),
      const CatatanSwamedikasi(keluhan: 'Catatan uji APJ', durasi: 'Durasi uji'),
    );
    const idLama = 'a4a74c59-6991-42b9-9d69-be22cb63c9b8';
    final waktu = now.toUtc().toIso8601String();
    await db.db.insert('swamedikasi_lokal', {
      'id': idLama,
      'status': StatusSwamedikasi.draf.name,
      'waktu_buka': waktu,
      'waktu_ubah': waktu,
      'pembuka_id': apj.id,
      'keluhan': 'Catatan sintetis kedua',
    });
    await tester.pumpWidget(MaterialApp(home: SwamedikasiScreen(
      repository: transaksi.swamedikasi, penggunaRepository: pengguna,
      transaksiRepository: transaksi, obatRepository: ObatRepository(db),
      onPenjualan: () => fail('Verifikasi tidak boleh mencatat penjualan'),
    )));

    final dialog = find.byType(AlertDialog);
    final verifikasi = find.widgetWithText(FilledButton, 'Verifikasi');
    for (final nama in ['Kasir Uji', 'APJ Uji']) {
      await tester.tap(find.text('Buka Swamedikasi'));
      await tester.pumpAndSettle();
      final petugas = find.descendant(of: dialog, matching: find.byType(DropdownButton<String>));
      expect(tester.widget<FilledButton>(verifikasi).onPressed, isNull);
      await tester.tap(petugas);
      await tester.pumpAndSettle();
      await tester.tap(find.text(nama).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final pin = find.descendant(of: dialog, matching: find.byType(TextField));
      await tester.showKeyboard(pin);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      await tester.ensureVisible(pin);
      await tester.pumpAndSettle();
      expect(pin.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(pin).obscureText, isTrue);
      expect(verifikasi.hitTestable(), findsOneWidget);
      expect(tester.getRect(verifikasi).bottom, lessThanOrEqualTo(340));
      expect(tester.takeException(), isNull);

      await tester.enterText(pin, '123');
      await tester.tap(verifikasi);
      await tester.pumpAndSettle();
      expect(find.text('Masukkan PIN 6 digit.'), findsOneWidget);
      expect(dialog, findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(pin);
      await tester.enterText(pin, '123456');
      await tester.tap(verifikasi);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.text('Petugas: $nama'), findsOneWidget);
      expect(tester.takeException(), isNull);

      if (nama == 'Kasir Uji') {
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Draf layanan'), findsNothing);
        expect(find.text('Catatan uji APJ'), findsNothing);
        await tester.tap(find.byTooltip('Kunci catatan'));
        await tester.pumpAndSettle();
      }
    }

    final kodeAntrean = [find.text('Kode $id'), find.text('Kode $idLama')];
    for (final teks in kodeAntrean) {
      expect(teks, findsOneWidget);
    }
    final kodeTerbawah = kodeAntrean.reduce((a, b) =>
        tester.getRect(a).bottom > tester.getRect(b).bottom ? a : b);
    await Scrollable.ensureVisible(
      tester.element(kodeTerbawah),
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(ListView));
    for (final teks in kodeAntrean) {
      expect(teks.hitTestable(), findsOneWidget);
      final batas = tester.getRect(teks);
      expect(batas.left, greaterThanOrEqualTo(viewport.left));
      expect(batas.right, lessThanOrEqualTo(viewport.right));
      expect(batas.top, greaterThanOrEqualTo(viewport.top));
      expect(batas.bottom, lessThanOrEqualTo(viewport.bottom));
      final widget = tester.widget<Text>(teks);
      expect(widget.maxLines, isNull);
      expect(widget.overflow, isNot(TextOverflow.ellipsis));
    }
    expect(tester.takeException(), isNull);

    final draf = find.widgetWithText(ListTile, 'Kode $id');
    await tester.ensureVisible(draf);
    await tester.pumpAndSettle();
    expect(draf.hitTestable(), findsOneWidget);
    await tester.tap(draf);
    await tester.pumpAndSettle();
    final keluhan = find.widgetWithText(TextField, 'Keluhan');
    expect(tester.widget<TextField>(keluhan).controller!.text, 'Catatan uji APJ');
    expect(tester.takeException(), isNull);
  });
}
