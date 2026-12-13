import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/transaksi_detail_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  final fixedToday = DateTime(2026, 12, 10, 10, 0);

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
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> seedObatDanStok({
    required String id,
    required String sku,
    required String nama,
    required int hargaJual,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: hargaJual ~/ 2,
      createdAt: fixedToday.toIso8601String(),
      updatedAt: fixedToday.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-tab',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaJual,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    await stokRepo.catatStokMasuk(
      obatId: id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'B-$sku',
      tanggalEdInput: '12/2028',
      satuan: sat,
      qtyInput: 20,
      hargaBeliSatuanInput: hargaJual ~/ 2,
    );
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  Finder detailListScrollable() => find
      .descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      )
      .first;

  testWidgets('Detail nota Tempo menampilkan status dan sisa setelah pelunasan',
      (tester) async {
    final obat = await seedObatDanStok(
      id: 'o-tempo-ui',
      sku: 'OBT-TEMPO-UI',
      nama: 'Obat Uji Tempo',
      hargaJual: 20000,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: [
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.single,
          qtyInput: 5,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
    );
    final repo = KeuanganRepository(appDb, clock: () => fixedToday);
    final tagihan = await repo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Contoh Uji',
      noHpDebitur: '080000000000',
      alamatDebitur: 'Alamat Dummy',
      jatuhTempoInput: '2026-12-31',
    );

    Future<void> bukaDetail() async {
      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiDetailScreen(
            transaksiId: trx.transaksi.id,
            transaksiRepository: trxRepo,
            pengaturanRepository: pengaturanRepo,
            thermalPrinterService: FakeThermalPrinterService(),
            clock: () => fixedToday,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final barisSisa = find.ancestor(
      of: find.text('Sisa Piutang'),
      matching: find.byType(Row),
    ).first;
    await bukaDetail();
    expect(find.text('Belum Lunas'), findsOneWidget);
    expect(find.descendant(of: barisSisa, matching: find.text('Rp 100.000')),
        findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await repo.catatPembayaranPiutang(
      piutangId: tagihan.piutang.id,
      tanggalInput: '2026-12-10',
      nominal: 100000,
      metode: MetodeBayar.tunai,
    );
    await bukaDetail();
    expect(find.text('Lunas'), findsOneWidget);
    expect(find.descendant(of: barisSisa, matching: find.text('Rp 0')),
        findsOneWidget);
  });

  group('Regresi UI Dialog Retur Pelanggan v0.3.1+4', () {
    testWidgets(
      '_ReturPelangganDialog menampilkan estimasi refund neto live sesuai diskon_nota saat Qty diubah',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ob = await seedObatDanStok(
          id: 'o-ui-ret1',
          sku: 'OBT-UIR1',
          nama: 'Paracetamol Diskon Nota',
          hargaJual: 2000,
        );
        final trx = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: ob.obat,
              satuan: ob.satuanList.first,
              qtyInput: 10,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          diskonNota: 5000,
          nominalDiterima: 15000,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: TransaksiDetailScreen(
              transaksiId: trx.transaksi.id,
              transaksiRepository: trxRepo,
              pengaturanRepository: pengaturanRepo,
              thermalPrinterService: FakeThermalPrinterService(),
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final returBtn = find.text('Retur (Karantina)');
        await tester.ensureVisible(returBtn);
        await tester.tap(returBtn);
        await tester.pumpAndSettle();

        final estimasiFinder = find.byKey(
          const Key('retur_estimasi_refund_value'),
        );
        expect(estimasiFinder, findsOneWidget);
        expect((tester.widget<Text>(estimasiFinder)).data, 'Rp 0');
        expect(
          find.textContaining('memperhitungkan diskon nota secara proporsional'),
          findsOneWidget,
        );

        final qtyField = find.widgetWithText(TextField, 'Qty').first;
        await tester.enterText(qtyField, '4');
        await tester.pumpAndSettle();
        expect((tester.widget<Text>(estimasiFinder)).data, 'Rp 6.000');

        await tester.enterText(qtyField, '10');
        await tester.pumpAndSettle();
        expect((tester.widget<Text>(estimasiFinder)).data, 'Rp 15.000');

        await tester.enterText(qtyField, '4');
        await tester.pumpAndSettle();
        expect((tester.widget<Text>(estimasiFinder)).data, 'Rp 6.000');

        final alasanField = find.widgetWithText(TextField, 'Alasan Retur *');
        await tester.ensureVisible(alasanField);
        await tester.enterText(alasanField, 'Kemasan rusak');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Simpan Retur'));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        final updated = await trxRepo.getTransaksiDetail(trx.transaksi.id);
        expect(updated!.returList.single.retur.totalNilaiRetur, 6000);
        expect(updated.transaksi.statusTransaksi, StatusTransaksi.returSebagian);

        final riwayatReturText = find.textContaining('Nilai retur: Rp 6.000');
        await tester.scrollUntilVisible(
          riwayatReturText,
          250,
          scrollable: detailListScrollable(),
        );
        expect(riwayatReturText, findsOneWidget);

        final statusText = find.text('Retur Sebagian');
        await tester.scrollUntilVisible(
          statusText,
          -250,
          scrollable: detailListScrollable(),
        );
        expect(statusText, findsOneWidget);
      },
    );

    testWidgets(
      '_ReturPelangganDialog menampilkan info batas refund Rp 0 pada nota lama over-refund dan tetap catat karantina',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ob = await seedObatDanStok(
          id: 'o-ui-ret2',
          sku: 'OBT-UIR2',
          nama: 'Amoxicillin Over Refund UI',
          hargaJual: 2000,
        );
        final trx = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: ob.obat,
              satuan: ob.satuanList.first,
              qtyInput: 10,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          diskonNota: 10000,
          nominalDiterima: 10000,
          waktuTransaksiOverride: DateTime(2026, 12, 10, 9, 45),
        );
        final item = trx.items.single.item;
        final batchId = trx.items.single.batches.single.batchId;

        await appDb.db.transaction((txn) async {
          await txn.rawInsert('''
            INSERT INTO mutasi_stok (
              id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot,
              tanggal_ed_snapshot, jenis_mutasi, qty_masuk, qty_keluar,
              efek_stok_aktif, efek_stok_karantina, satuan_input, qty_input,
              faktor_konversi_input, harga_satuan_dasar, saldo_akhir_batch,
              saldo_akhir_obat, jenis_ref, no_dokumen_ref, petugas
            ) VALUES (
              'm-ui-old', '2026-12-10 09:50:00', ?, ?, 'B-OBT-UIR2', '2028-12-31',
              'retur_pelanggan_karantina', 4, 0, 0, 4, 'Tablet', 4, 1, 1000, 10, 10,
              'retur_penjualan', 'RTR-UI-OLD', 'Owner'
            )
          ''', <Object?>[ob.obat.id, batchId]);
          await txn.rawInsert('''
            INSERT INTO retur_penjualan (
              id, nomor_retur, transaksi_id, waktu_retur, alasan_retur,
              total_nilai_retur, metode_refund, petugas, created_at
            ) VALUES (
              'ret-ui-old', 'RTR-UI-OLD', ?, '2026-12-10 09:50:00', 'Over refund lama',
              12000, 'tunai', 'Owner', '2026-12-10T09:50:00Z'
            )
          ''', <Object?>[trx.transaksi.id]);
          await txn.rawInsert('''
            INSERT INTO retur_penjualan_item (
              id, retur_penjualan_id, transaksi_item_id, batch_id,
              mutasi_stok_id, qty_dasar, nilai_retur_item
            ) VALUES (
              'ri-ui-old', 'ret-ui-old', ?, ?, 'm-ui-old', 4, 12000
            )
          ''', <Object?>[item.id, batchId]);
          await txn.update(
            'transaksi',
            <String, Object?>{
              'status_transaksi': StatusTransaksi.returSebagian.dbValue,
            },
            where: 'id = ?',
            whereArgs: <Object?>[trx.transaksi.id],
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: TransaksiDetailScreen(
              transaksiId: trx.transaksi.id,
              transaksiRepository: trxRepo,
              pengaturanRepository: pengaturanRepo,
              thermalPrinterService: FakeThermalPrinterService(),
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final returBtn = find.text('Retur (Karantina)');
        await tester.ensureVisible(returBtn);
        await tester.tap(returBtn);
        await tester.pumpAndSettle();

        final qtyField = find.widgetWithText(TextField, 'Qty').first;
        await tester.enterText(qtyField, '6');
        await tester.pumpAndSettle();

        final estimasiFinder = find.byKey(
          const Key('retur_estimasi_refund_value'),
        );
        expect((tester.widget<Text>(estimasiFinder)).data, 'Rp 0');
        expect(
          find.textContaining('batas pembayaran bersih nota sudah tercapai'),
          findsOneWidget,
        );

        final alasanField = find.widgetWithText(TextField, 'Alasan Retur *');
        await tester.ensureVisible(alasanField);
        await tester.enterText(alasanField, 'Retur sisa fisik');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Simpan Retur'));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        final updated = await trxRepo.getTransaksiDetail(trx.transaksi.id);
        expect(updated!.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
        expect(updated.returList.first.retur.totalNilaiRetur, 0);

        final riwayatReturText = find.textContaining('Nilai retur: Rp 0');
        await tester.scrollUntilVisible(
          riwayatReturText,
          250,
          scrollable: detailListScrollable(),
        );
        expect(riwayatReturText, findsOneWidget);

        final statusText = find.text('Retur Penuh');
        await tester.scrollUntilVisible(
          statusText,
          -250,
          scrollable: detailListScrollable(),
        );
        expect(statusText, findsOneWidget);
      },
    );
  });
}
