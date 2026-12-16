import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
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
    final transaksi = TransaksiRepository(db);
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
      nomorSipa: 'SIPA Uji', pinIterationsOverride: PinHasher.minIterations,
    );
    await pengguna.buatPengguna(
      nama: 'Kasir Uji', peran: PeranPengguna.kasir, pin: '123456',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final akses = await pengguna.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
    const id = 'uji-rujuk-lokal';
    await transaksi.swamedikasi.bukaPermintaan(akses, id);
    await transaksi.swamedikasi.simpanDraf(
      akses, await transaksi.swamedikasi.ambilUntukDitinjau(akses, id),
      const CatatanSwamedikasi(keluhan: 'Keluhan uji', durasi: 'Durasi uji'),
      kondisiRujukan: 'Kondisi uji',
    );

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
    await tester.tap(find.text('Buka permintaan'));
    await tester.pumpAndSettle();
    expect(find.text('Permintaan dibuka. Teruskan kepada petugas farmasi.'), findsOneWidget);
    await tester.tap(find.byTooltip('Kunci catatan'));
    await tester.pumpAndSettle();

    await masuk('APJ Uji');
    await tester.tap(find.text('Draf layanan'));
    await tester.pumpAndSettle();
    final hasil = find.text('Hasil: Dirujuk');
    final daftarPanjang = find.descendant(
      of: find.byType(ListView), matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(hasil, 240, scrollable: daftarPanjang);
    expect(hasil, findsOneWidget);
    expect(find.text('Simpan penyerahan dan penjualan'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
