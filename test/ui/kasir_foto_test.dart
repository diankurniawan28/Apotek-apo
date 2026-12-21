import 'package:apotek_app/data/repositories/konsinyasi_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/ui/screens/kasir_checkout_screen.dart';
import 'package:apotek_app/ui/widgets/kasir_action_bar.dart';
import 'package:apotek_app/ui/screens/resep/resep_list_screen.dart';
import 'package:apotek_app/ui/screens/resep/resep_detail_screen.dart';
import 'package:apotek_app/ui/screens/transaksi_detail_screen.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/data/repositories/resep_repository.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/kasir_foto.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/ui/screens/kasir_screen.dart';
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'galeri_sintetis.dart';

void main() {
  for (final skenario in ['K2-Bone tanpa barcode, konflik, izin dan batas penjualan',
      'Strip senama', 'titipan dan milik satu batch', 'tunai', 'QRIS', 'isi', 'pembulatan', 'ketik dan scan', 'hapus Strip', 'hapus Strip bersama Tablet',
      'diskon bentrok', 'diskon tunggal', 'diskon minus',
      'resep identik beda tanggal R2 tolak R1 lalu struk',
      'resep identik beda tanggal kontrol R1',
      'resep identik R2 terkonfirmasi', 'resep identik R2 silang', 'resep identik R1',
      'resep identik pemulihan nota', 'resep identik pemulihan commit',
      'resep batal detail', 'resep batal gagal simpan', 'resep batal setelah serah',
      'resep layar lama jumlah', 'resep layar lama siklus', 'resep layar lama skrining',
      'resep jumlah', 'resep ganda', 'resep strip', 'resep faktor',
      'resep tambahan', 'resep berubah', 'resep pasangan', 'resep racikan',
      'resep racikan campuran', 'resep racikan konversi', 'resep racikan batal keranjang',
      'resep racikan batal bayar', 'resep racikan persiapan', 'resep racikan persiapan silang',
      'resep racikan persiapan simpan', 'resep racikan persiapan konflik', 'resep racikan persiapan berubah', 'resep racikan senama']) {
    testWidgets('Foto Kasir: $skenario', (tester) async {
      await ujiKasir(tester, skenario);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}

Future<void> ujiKasir(WidgetTester tester, String skenario) async {
  final simpanRacik = skenario == 'resep racikan persiapan simpan';
  final racik = skenario.startsWith('resep racikan');
  final konversi = skenario == 'resep racikan konversi';
  final campuran = konversi || skenario == 'resep racikan campuran';
  final resep = skenario.startsWith('resep');
  final denganStrip = skenario == 'resep strip' || skenario == 'resep faktor';
  final bersama = skenario == 'hapus Strip bersama Tablet';
  final hapus = bersama || skenario == 'hapus Strip';
  final diskon = skenario.startsWith('diskon');
  final senama = skenario == 'Strip senama';
  final isi = senama || denganStrip || diskon || hapus || skenario == 'isi';
  final manual = skenario == 'ketik dan scan';
  final titipan = skenario == 'titipan dan milik satu batch';
  final pembayaran = titipan || resep || hapus || manual || isi || ['tunai', 'QRIS', 'pembulatan'].contains(skenario);
  const strip = SatuanObat(id: 'strip', obatId: 'A', namaSatuan: 'Strip',
      faktorKeDasar: 2, hargaJual: 5250);
  final original = FileSelectorPlatform.instance;
  FileSelectorPlatform.instance = GaleriSintetis();
  addTearDown(() => FileSelectorPlatform.instance = original);
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final pemulihan = skenario.contains('pemulihan') ||
      skenario.startsWith('resep batal gagal') || skenario == 'resep batal setelah serah';
  final folder = pemulihan ? Directory.systemTemp.createTempSync('kasir-uji-') : null;
  if (folder != null) addTearDown(() => folder.deleteSync(recursive: true));
  Future<AppDatabase> bukaBerkas() async => (await tester.runAsync(() =>
      AppDatabase.openAtPath('${folder!.path}/profil.db',
          factory: databaseFactoryFfiNoIsolate,
          ruangPerangkat: Directory('${folder.path}/perangkat'))))!;
  var db = pemulihan ? await bukaBerkas()
      : await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
  addTearDown(() => db.close());
  final now = DateTime(2026, 12, 16, 10);
  final obat = ObatRepository(db, clock: () => now);
  final stok = StokRepository(db, clock: () => now);
  final pengguna = PenggunaRepository(db, clock: () => now);
  final shift = ShiftRepository(db, clock: () => now);
  final pengaturan = PengaturanRepository(db, clock: () => now);
  final kasir = await pengguna.buatPengguna(
    nama: 'Kasir Uji', peran: resep ? PeranPengguna.apj : PeranPengguna.kasir,
    nomorSipa: resep ? 'SIPA-UJI' : null,
    sipaKadaluarsa: resep ? '2028-12-31' : null,
    pin: '123456', pinIterationsOverride: PinHasher.minIterations,
  );
  final aktif = await shift.bukaShift(penggunaId: kasir.id, modalAwal: 0);
  for (final id in ['A', 'B', 'ED', 'RX', 'STOP', if (resep) 'C']) {
    final harga = (hapus || diskon) && id == 'A' ? 3000 :
        diskon && id == 'B' ? 10000 : 5250;
    final unit = SatuanObat(barcode: manual && id == 'A' ? '8990000080001' : null, id: 'u$id', obatId: id, namaSatuan: 'Tablet',
        faktorKeDasar: 1, isSatuanDasar: true, isSatuanJualDefault: true,
        hargaJual: harga);
    await obat.saveObat(obat: Obat(
      id: id, kodeSku: 'UJI-$id', namaObat: ['A', 'B'].contains(id) ? 'K2 Bone' : id,
      kekuatan: id == 'B' ? '20 mg' : '10 mg', bentukSediaan: 'Tablet',
      nieBpom: 'UJI$id', statusDijual: id != 'STOP',
      golonganObat: id == 'RX' ? GolonganObat.keras : GolonganObat.bebas,
      jenisSp: JenisSp.reguler, wajibResep: id == 'RX', lemariKhususNpp: false,
      satuanDasar: 'Tablet', hargaJualDasar: harga,
      createdAt: now.toIso8601String(), updatedAt: now.toIso8601String(),
    ), satuanList: [unit,
      if (konversi && id == 'RX')
        for (final n in [2, 3])
          SatuanObat(id: 'rx$n', obatId: 'RX', namaSatuan: n == 2 ? 'Strip' : 'Box',
              faktorKeDasar: n, hargaJual: 5250 * n),
      if (senama && id == 'B') const SatuanObat(id: 'stripB', obatId: 'B', namaSatuan: 'Strip',
          faktorKeDasar: 3, hargaJual: 7500),
      if (isi && id == 'A') strip.copyWith(faktorKeDasar: denganStrip ? 10 : 2)]);
    await stok.catatStokMasuk(obatId: id, jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-$id', tanggalEdInput: id == 'ED' ? '10/2026' : '10/2028',
        satuan: unit, qtyInput: konversi || simpanRacik ? 20 : racik ? 6 : resep ? 12 : 1, hargaBeliSatuanInput: 2000);
  }
  late final Future<void> Function() cekTitipan;
  if (titipan) {
    final apj = await pengguna.buatPengguna(
      nama: 'APJ Uji', peran: PeranPengguna.apj, nomorSipa: 'SIPA-UJI',
      sipaKadaluarsa: '2028-12-31', pin: '654321', pinIterationsOverride: PinHasher.minIterations,
    );
    final akses = await pengguna.verifikasiAksesLaporan(penggunaId: apj.id, pin: '654321');
    const penitip = 'penitip-foto';
    await SupplierRepository(db, clock: () => now).saveSupplier(Supplier(
      id: penitip, kodeSupplier: 'TITIP-UJI', namaSupplier: 'Penitip Foto',
      jenisPemasok: JenisPemasok.nonPbfLainnya,
      createdAt: now.toIso8601String(), updatedAt: now.toIso8601String(),
    ));
    final konsinyasi = KonsinyasiRepository(db, clock: () => now);
    final masuk = await konsinyasi.terima(
      akses: akses, supplierId: penitip, obatId: 'A', satuanId: 'uA',
      qty: 2, nomorBatch: 'B-A', ed: '10/2028',
      setoranSatuanDasar: 3500, bukti: 'TERIMA-FOTO',
    );
    final rows = await db.db.query('batch_obat', where: "obat_id = 'A'");
    final milik = rows.singleWhere((r) => r['supplier_konsinyasi_id'] == null);
    final lain = rows.singleWhere((r) => r['id'] == masuk);
    expect(lain['supplier_konsinyasi_id'], penitip);
    for (final kolom in ['obat_id', 'nomor_batch', 'tanggal_ed']) {
      expect(lain[kolom], milik[kolom]);
    }
    final sendiri = milik['id'] as String;
    Future<Map<String, int>> saldo() async => {
      for (final b in await stok.listBatchSummaries('A')) b.batch.id: b.saldoAktif,
    };
    expect(await saldo(), {sendiri: 1, masuk: 2});
    cekTitipan = () async {
      expect((await db.db.query('transaksi')).single['total_bayar'], 15750);
      final item = (await db.db.query('transaksi_item')).single;
      expect(item['qty_dasar'], 3);
      final links = await db.db.query('transaksi_item_batch');
      expect(links.map((r) => (r['transaksi_item_id'], r['batch_id'],
          r['qty_dasar'], r['setoran_satuan_dasar'])), unorderedEquals([
        (item['id'], sendiri, 1, null), (item['id'], masuk, 2, 3500),
      ]));
      expect(await saldo(), {sendiri: 0, masuk: 0});
      final hasil = await konsinyasi.ringkasan(penitip, akses);
      expect(hasil.batch.single['terjual'], 2);
      expect(hasil.nilaiTerjual, 7000);
      expect(hasil.totalSetor, 0);
      Future<String> setor(int nominal) => konsinyasi.setor(akses: akses,
          supplierId: penitip, nominal: nominal, bukti: 'SETOR-FOTO', lewatBank: false);
      await expectLater(setor(7001), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'batas', contains('sisa setoran'))));
      await setor(7000);
      expect((await konsinyasi.ringkasan(penitip, akses)).totalSetor, 7000);
      expect((await shift.hitungRingkasanShift(aktif.id)).totalSetoranKonsinyasiTunai, 7000);
      expect(await saldo(), {sendiri: 0, masuk: 0});
    };
  }
  final printer = FakeThermalPrinterService();
  if (pembayaran) {
    if (campuran) {
      await stok.catatStokMasuk(obatId: 'RX', jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'RX-A', tanggalEdInput: '10/2027',
          satuan: (await obat.getObatWithSatuan('RX'))!.satuanList.firstWhere((s) => s.isSatuanDasar),
          qtyInput: 2, hargaBeliSatuanInput: 2000);
    }
    await pengaturan.savePengaturan((await pengaturan.getPengaturan()).copyWith(
      tampilkanBatchEdStruk: racik,
      printerMacAddress: printer.pairedDevices.single.address,
    ));
    if (!titipan) {
      await stok.catatStokMasuk(obatId: 'A', jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'AWAL', tanggalEdInput: '10/2027',
          satuan: (await obat.getObatWithSatuan('A'))!.satuanList.firstWhere((s) => s.isSatuanDasar),
          qtyInput: isi && !hapus && !diskon ? 6 : 2, hargaBeliSatuanInput: 2000);
    }
  }
  final items = (await obat.listObatSummaries()).items;
  const nama = {'namaObat': 'K2-Bone'};
  const cocok = {...nama, 'nieBpom': 'UJIA', 'kekuatan': '10mg',
      'bentukSediaan': 'Tablet', 'kemasan': 'Tablet'};
  if (!manual) expect(cocokkanFoto(cocok, items).single.satuan.barcode, isNull);
  expect(cocokkanFoto(nama, items), hasLength(senama ? 4 : isi ? 3 : 2));
  if (!isi) expect(cocokkanFoto({'nieBpom': 'UJIA'}, items).single.produk.obat.id, 'A');
  for (final field in cocok.keys) {
    expect(cocokkanFoto({...cocok, field: 'konflik'}, items), isEmpty, reason: field);
  }
  expect(cocokkanFoto({'kemasan': 'Tablet'}, items), isEmpty);
  expect(cocokkanFoto({'namaObat': 'STOP'}, items), isEmpty);

  Future<List<Object>> snapshot() async => [
    for (final table in ['obat', 'satuan_obat', 'batch_obat', 'mutasi_stok'])
      await db.db.query(table, orderBy: 'id'),
  ];
  final before = await snapshot();
  final pending = ValueNotifier<ResepDetail?>(null);
  addTearDown(pending.dispose);
  final repo = ResepRepository(db, clock: () => now);
  final transaksi = TransaksiRepository(db, clock: () => now, pengaturanRepository: pengaturan);
  await tester.pumpWidget(MaterialApp(home: KasirScreen(
    obatRepository: obat, stokRepository: stok, penggunaRepository: pengguna,
    shiftRepository: shift, pengaturanRepository: pengaturan,
    transaksiRepository: transaksi, resepRepository: repo, pendingResepIdNotifier: pending,
    barcodeScanner: (context, {String title = ''}) async => '8990000080001',
    thermalPrinterService: printer, clock: () => now,
  )));
  await tester.pumpAndSettle();
  final add = find.widgetWithText(FilledButton, 'Tambah');
  Future<void> tap(Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  http.Response response(Map<String, Object> fields) => http.Response(jsonEncode({
    'candidates': [{'finishReason': 'STOP', 'content': {'parts': [{'text': jsonEncode(fields)}]}}],
  }), 200);

  Future<void> foto(Map<String, Object> fields, {String? error, Completer<http.Response>? delayed}) async {
    FlutterSecureStorage.setMockInitialValues(error == 'key' ? {} : {'gemini.free.v1': 'uji'});
    var calls = 0;
    await http.runWithClient(() async {
      await tester.tap(find.text('Foto'));
      await tester.pumpAndSettle();
    }, () => MockClient((request) async {
      calls++;
      if (error == 'offline') throw http.ClientException('offline');
      if (error == 'quota') return http.Response('', 429);
      if (delayed != null) return delayed.future;
      return response(fields);
    }));
    await tester.tap(find.text('Pilih gambar'));
    final check = find.byType(CheckboxListTile);
    for (var i = 0; i < 100 && check.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final send = find.widgetWithText(FilledButton, 'Kirim ke Gemini');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tap(check);
    expect(calls, 0);
    await tester.tap(send);
    if (delayed == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
    expect(calls, error == 'key' ? 0 : 1);
  }

  if (resep) {
    final ganda = skenario == 'resep ganda';
    ResepItemInput baris(String id, int qty) => ResepItemInput(
      obatId: id, satuanId: denganStrip ? 'strip' : 'u$id',
      qtyInput: qty, aturanPakai: 'Uji',
    );
    final identik = skenario.startsWith('resep identik');
    final bedaTanggal = skenario.contains('beda tanggal');
    Future<ResepDetail> siapkan({String tanggal = '2026-12-16'}) async {
      final draft = await repo.simpanDraftResep(
        tanggalResepInput: tanggal, jenisResep: racik ? JenisResep.racikan : JenisResep.biasa,
        sipDokter: 'SIP-UJI',
        namaPasien: 'Sintetis', namaDokter: 'Uji', aktorId: kasir.id,
        items: identik ? [baris('RX', 2)] : racik ? [const ResepItemInput(
          obatId: 'RX', satuanId: 'uRX', qtyInput: 6,
          aturanPakai: 'Uji', isRacikan: true,
        ), if (campuran) baris('RX', 2)] : denganStrip ? [baris('A', 1)] : ganda
            ? [baris('A', 1), baris('A', 1)] : [baris('A', 2), baris('B', 3)],
      );
      final id = draft.resep.id;
      await repo.konfirmasiRsp(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        resepId: id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: kasir.id, pin: '123456',
      );
      await repo.simpanSkriningResep(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        resepId: id, administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin, apotekerId: kasir.id,
      );
      return (await repo.getResepDetail(id))!;
    }
    final draft = await siapkan();
    final id = draft.resep.id;
    const tabelResep = ['resep', 'resep_item', 'racikan', 'racikan_bahan',
          'sync_konflik', 'batch_obat', 'audit_apotek', 'sync_outbox', 'mutasi_stok', 'jurnal', 'jurnal_baris', 'transaksi', 'transaksi_item',
          'transaksi_item_batch', 'transaksi_info_farmasi', 'retur_penjualan', 'retur_penjualan_item'];
    Future<List<Object>> keadaan() async => [
      for (final table in tabelResep) await db.db.query(table, orderBy: 'id'),
    ];
    Future<Map<String, (int, int)>> saldoBatch() async {
      final penyimpanan = StokRepository(db, clock: () => now);
      return {
        for (final item in draft.items)
          for (final b in await penyimpanan.listBatchSummaries(item.item.obatId))
            b.batch.id: (b.saldoAktif, b.saldoKarantina),
      };
    }
    final stokAwal = skenario.startsWith('resep batal ') ? await saldoBatch() : null;
    Future<void> cekSetelahBuka(List<CartItemRequest> items, {TransaksiDetail? nota}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final akhir = await keadaan();
      final shiftAkhir = await db.db.query('shift_kasir', orderBy: 'id');
      for (var i = 0; i < 2; i++) {
        await tester.runAsync(db.close);
        db = await bukaBerkas();
        final resepBaru = ResepRepository(db, clock: () => now);
        final detail = (await resepBaru.getResepDetail(id))!;
        expect(detail.resep.status, nota == null ? StatusResep.dibatalkan : StatusResep.diserahkan);
        expect(db.hakSerahTersedia(id), isFalse);
        expect(await keadaan(), akhir);
        expect(await saldoBatch(), stokAwal);
        for (final aksi in ['skrining_resep_dibatalkan', 'penyerahan_resep']) {
          final ada = nota == null ? aksi == 'skrining_resep_dibatalkan' : aksi == 'penyerahan_resep';
          expect(await db.db.query('audit_apotek',
              where: 'entitas_id = ? AND aksi = ?', whereArgs: [id, aksi]), hasLength(ada ? 1 : 0));
        }
        final kas = await ShiftRepository(db, clock: () => now).hitungRingkasanShift(aktif.id);
        expect(kas.totalTunai, 0);
        expect(kas.ekspektasiKas, 0);
        expect(kas.jumlahTransaksi, nota == null ? 0 : 1);
        final total = items.fold<int>(0, (n, item) => n + item.qtyInput * item.satuan.hargaJual);
        expect(kas.totalVoid, nota == null ? 0 : total);
        if (nota == null) {
          expect(await db.db.query('transaksi'), isEmpty);
        } else {
          final row = (await db.db.query('transaksi')).single;
          expect(row['id'], nota.transaksi.id);
          expect(row['status_transaksi'], 'dibatalkan');
          final jurnal = await db.db.query('jurnal', where: 'sumber_id = ?', whereArgs: [nota.transaksi.id]);
          expect(jurnal, hasLength(4));
          for (final jenis in ['void_penjualan', 'void_hpp']) {
            final balik = jurnal.singleWhere((j) => j['tipe_sumber'] == jenis);
            final sumber = jenis == 'void_penjualan' ? 'penjualan' : 'hpp_penjualan';
            final asli = jurnal.singleWhere((j) => j['tipe_sumber'] == sumber);
            expect(balik['id'], isNot(asli['id']));
            Future<List<Map<String, Object?>>> rincian(Object? jurnalId) => db.db.rawQuery('''
              SELECT a.kode, SUM(b.debit) AS masuk, SUM(b.kredit) AS keluar
              FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
              WHERE b.jurnal_id = ? GROUP BY a.kode
            ''', [jurnalId]);
            final baris = await rincian(balik['id']);
            expect(await rincian(asli['id']), unorderedEquals([
              for (final b in baris) {'kode': b['kode'], 'masuk': b['keluar'], 'keluar': b['masuk']},
            ]));
            final hpp = items.fold<int>(0, (n, item) => n + item.qtyInput * 2000);
            final nilai = jenis == 'void_penjualan' ? total : hpp;
            expect(baris, unorderedEquals([
              {'kode': jenis == 'void_penjualan' ? AkunKode.penjualanObat : AkunKode.persediaan,
                'masuk': nilai, 'keluar': 0},
              {'kode': jenis == 'void_penjualan' ? AkunKode.kas : AkunKode.hppPenjualan,
                'masuk': 0, 'keluar': nilai},
            ]));
          }
        }
        final ditolak = throwsA(isA<DomainValidationException>().having(
            (e) => e.message, 'status', contains(detail.resep.status.label)));
        await expectLater(resepBaru.validasiSiapSerahKeKasir(id), ditolak);
        final transaksiBaru = TransaksiRepository(db, clock: () => now,
            pengaturanRepository: PengaturanRepository(db, clock: () => now));
        await expectLater(transaksiBaru.simpanPenjualan(
          versiDiperiksa: detail.versiDiperiksa, items: items,
          infoFarmasi: InfoFarmasiInput(noResep: draft.resep.nomorResep, resepId: id,
              itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
          metodeBayar: MetodeBayar.tunai, nominalDiterima: total,
          shiftId: aktif.id, petugasId: kasir.id, resepId: id,
        ), ditolak);
        expect(await keadaan(), akhir);
        expect(await db.db.query('shift_kasir', orderBy: 'id'), shiftAkhir);
        expect(db.hakSerahTersedia(id), isFalse);
      }
    }

    Future<void> ujiPembatalan({List<Object>? keadaanAwal, ResepRepository? repoAktif}) async {
      final repoBatal = repoAktif ?? repo;
      final awal = keadaanAwal ?? await keadaan();
      final tombol = find.byKey(const Key('batal-resep'));
      await tap(tombol);
      await tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Kembali')));
      expect(await keadaan(), awal);
      Future<void> kirim(String alasan, String pin) async {
        await tap(tombol);
        await tester.enterText(find.byKey(const Key('alasan-batal-resep')), alasan);
        await tester.enterText(find.byKey(const Key('pin-batal-resep')), pin);
        await tap(find.byKey(const Key('konfirmasi-batal-resep')));
      }
      const alasan = 'Dokter membatalkan resep uji';
      await kirim('   ', '123456');
      expect(await keadaan(), awal);
      await kirim(alasan, '000000');
      expect(await keadaan(), awal);
      expect((await db.db.query('pengguna', where: 'id = ?', whereArgs: [kasir.id]))
          .single['pin_failed_count'], 1);
      await kirim(alasan, '123456');
      expect((await repoBatal.getResepDetail(id))!.resep.status, StatusResep.dibatalkan);
      expect(tombol, findsNothing);
      final audit = (await db.db.query('audit_apotek',
          where: "entitas_id = ? AND aksi = 'skrining_resep_dibatalkan'", whereArgs: [id])).single;
      expect(audit['aktor_id'], kasir.id);
      expect(audit['waktu'], isNotEmpty);
      expect(jsonDecode(audit['detail_json'] as String)['alasan'], alasan);
      final akhir = await keadaan();
      // Dari 17 tabel, 14 harus identik. Pembatalan mengubah status resep,
      // mencatat audit dan dapat mengantrekan perubahan di sync_outbox.
      for (final (i, tabel) in tabelResep.indexed) {
        if (!const {'resep', 'audit_apotek', 'sync_outbox'}.contains(tabel)) {
          expect(akhir[i], awal[i], reason: tabel);
        }
      }
      await expectLater(repoBatal.validasiSiapSerahKeKasir(id),
          throwsA(isA<DomainValidationException>().having(
              (e) => e.message, 'status', contains('Dibatalkan'))));
      expect(await keadaan(), akhir);
      expect(printer.printedJobs, isEmpty);
    }

    if (skenario == 'resep batal detail') {
      tester.view.physicalSize = const Size(800, 3600);
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: ResepDetailScreen(
        resepId: id, resepRepository: repo, obatRepository: obat, stokRepository: stok,
        penggunaRepository: pengguna, pengaturanRepository: pengaturan,
        shiftRepository: shift, clock: () => now,
      )));
      await tester.pumpAndSettle();
      await ujiPembatalan();
      return;
    }
    if (skenario == 'resep batal gagal simpan') {
      // Gagal COMMIT setelah hak serah dipakai: nota tidak jadi, izin habis.
      await db.db.execute('CREATE TABLE uji_gagal (ref TEXT REFERENCES transaksi(id) DEFERRABLE INITIALLY DEFERRED)');
      await db.db.execute('''CREATE TRIGGER uji_tolak AFTER INSERT ON transaksi
          BEGIN INSERT INTO uji_gagal VALUES ('tidak-ada'); END''');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      db = await bukaBerkas();
      final transaksiGagal = TransaksiRepository(db, clock: () => now,
          pengaturanRepository: PengaturanRepository(db, clock: () => now));
      final obatBaru = ObatRepository(db, clock: () => now);
      final items = <CartItemRequest>[
        for (final baris in draft.items)
          CartItemRequest(
            obat: (await obatBaru.getObatWithSatuan(baris.item.obatId))!.obat,
            satuan: (await obatBaru.getObatWithSatuan(baris.item.obatId))!
                .satuanList.singleWhere((s) => s.id == baris.item.satuanId),
            qtyInput: baris.item.qtyInput,
          ),
      ];
      await expectLater(transaksiGagal.simpanPenjualan(
        versiDiperiksa: draft.versiDiperiksa,
        items: items,
        infoFarmasi: InfoFarmasiInput(noResep: draft.resep.nomorResep, resepId: id,
            itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 105000,
        shiftId: aktif.id, petugasId: kasir.id, resepId: id,
      ), throwsA(isA<DatabaseException>().having(
          (e) => e.toString().toLowerCase(), 'commit', contains('foreign key'))));
      await db.db.execute('DROP TRIGGER uji_tolak');
      expect(await db.db.query('transaksi'), isEmpty);
      expect(db.hakSerahTersedia(id), isFalse);
      final keadaanGagal = await keadaan();
      tester.view.physicalSize = const Size(800, 3600);
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: ResepDetailScreen(
        resepId: id, resepRepository: ResepRepository(db, clock: () => now),
        obatRepository: ObatRepository(db, clock: () => now),
        stokRepository: StokRepository(db, clock: () => now),
        penggunaRepository: PenggunaRepository(db, clock: () => now),
        pengaturanRepository: PengaturanRepository(db, clock: () => now),
        shiftRepository: ShiftRepository(db, clock: () => now), clock: () => now,
      )));
      await tester.pumpAndSettle();
      await ujiPembatalan(keadaanAwal: keadaanGagal,
          repoAktif: ResepRepository(db, clock: () => now));
      expect(db.hakSerahTersedia(id), isFalse,
          reason: 'pembatalan tidak menghidupkan kembali hak serah');
      await cekSetelahBuka(items);
      return;
    }
    if (skenario == 'resep batal setelah serah') {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      db = await bukaBerkas();
      final repoBuka = ResepRepository(db, clock: () => now);
      final transaksi = TransaksiRepository(db, clock: () => now,
          pengaturanRepository: PengaturanRepository(db, clock: () => now));
      final obatBuka = ObatRepository(db, clock: () => now);
      final items = <CartItemRequest>[
        for (final baris in draft.items)
          CartItemRequest(
            obat: (await obatBuka.getObatWithSatuan(baris.item.obatId))!.obat,
            satuan: (await obatBuka.getObatWithSatuan(baris.item.obatId))!
                .satuanList.singleWhere((s) => s.id == baris.item.satuanId),
            qtyInput: baris.item.qtyInput,
          ),
      ];
      final totalBayar = items.fold<int>(0, (total, e) =>
          total + e.qtyInput * e.satuan.hargaJual - e.diskonItem);
      final sah = await transaksi.simpanPenjualan(
        versiDiperiksa: draft.versiDiperiksa,
        items: items,
        infoFarmasi: InfoFarmasiInput(noResep: draft.resep.nomorResep, resepId: id,
            itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: totalBayar,
        shiftId: aktif.id, petugasId: kasir.id, resepId: id,
      );
      final kasLunas = await ShiftRepository(db, clock: () => now).hitungRingkasanShift(aktif.id);
      expect(kasLunas.totalTunai, totalBayar);
      expect(kasLunas.ekspektasiKas, totalBayar);
      expect(kasLunas.totalVoid, 0);
      expect(db.hakSerahTersedia(id), isFalse);
      tester.view.physicalSize = const Size(800, 3600);
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: ResepDetailScreen(
        resepId: id, resepRepository: repoBuka, obatRepository: obatBuka,
        stokRepository: StokRepository(db, clock: () => now),
        penggunaRepository: PenggunaRepository(db, clock: () => now),
        pengaturanRepository: PengaturanRepository(db, clock: () => now),
        shiftRepository: ShiftRepository(db, clock: () => now), clock: () => now,
      )));
      await tester.pumpAndSettle();
      // Resep berstatus Diserahkan bersifat final: tombol batal hilang dan
      // skrining ulang ditolak tanpa jejak audit baru.
      expect(find.byKey(const Key('batal-resep')), findsNothing);
      final auditSebelum = await db.db.query('audit_apotek',
          where: "entitas_id = ? AND aksi = 'skrining_resep_dibatalkan'", whereArgs: [id]);
      await expectLater(repoBuka.simpanSkriningResep(
        versiDiperiksa: (await repoBuka.getResepDetail(id))!.versiDiperiksa,
        resepId: id, administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.dibatalkan, apotekerId: kasir.id,
        alasanBatal: 'Dicoba batal setelah diserahkan', pinBatal: '123456',
      ), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'status', contains('final'))));
      expect(await db.db.query('audit_apotek',
          where: "entitas_id = ? AND aksi = 'skrining_resep_dibatalkan'", whereArgs: [id]),
          auditSebelum);
      // Nota tetap satu. Void tunai diperbolehkan: jurnal terbalik penuh,
      // stok kembali, dan resep tetap tidak bisa dibatalkan ulang.
      expect((await db.db.query('transaksi')).single['id'], sah.transaksi.id);
      final mutasiSebelumVoid = await db.db.query('mutasi_stok', orderBy: 'id');
      await transaksi.batalkanTransaksi(
        transaksiId: sah.transaksi.id,
        alasanBatal: 'Salah input setelah serah',
        konfirmasiFisikBelumKeluar: true,
        petugas: kasir.nama, aktorId: kasir.id,
      );
      expect((await db.db.query('transaksi')).single['status_transaksi'], 'dibatalkan');
      final voidPend = (await db.db.query('jurnal',
          where: 'tipe_sumber = ?', whereArgs: ['void_penjualan'])).single;
      expect(voidPend['kunci_idempoten'], 'void_penjualan:${sah.transaksi.id}:pendapatan');
      final voidHpp = (await db.db.query('jurnal',
          where: 'tipe_sumber = ?', whereArgs: ['void_hpp'])).single;
      expect(voidHpp['kunci_idempoten'], 'void_hpp:${sah.transaksi.id}:hpp');
      expect((await db.db.query('mutasi_stok',
          where: "jenis_ref = 'void_transaksi' AND no_dokumen_ref = ?",
          whereArgs: [sah.transaksi.nomorNota])), hasLength(items.length));
      expect((await db.db.query('mutasi_stok', orderBy: 'id')).length,
          mutasiSebelumVoid.length + items.length);
      await expectLater(repoBuka.simpanSkriningResep(
        versiDiperiksa: (await repoBuka.getResepDetail(id))!.versiDiperiksa,
        resepId: id, administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.dibatalkan, apotekerId: kasir.id,
        alasanBatal: 'Dicoba batal setelah void', pinBatal: '123456',
      ), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'status', contains('final'))));
      await cekSetelahBuka(items, nota: sah);
      return;
    }
    if (pemulihan) {
      final gagal = skenario.endsWith('commit');
      final rx = (await obat.getObatWithSatuan('RX'))!;
      final file = File(db.db.path);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      final salinan = file.copySync('${file.path}.awal');
      db = await bukaBerkas();
      TransaksiRepository kasirAktif() => TransaksiRepository(db, clock: () => now,
          pengaturanRepository: PengaturanRepository(db, clock: () => now));
      Future<TransaksiDetail> bayar() => kasirAktif().simpanPenjualan(
        versiDiperiksa: draft.versiDiperiksa,
        items: [CartItemRequest(obat: rx.obat, satuan: rx.satuanList.single, qtyInput: 2)],
        infoFarmasi: InfoFarmasiInput(noResep: draft.resep.nomorResep, resepId: id,
            itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 10500,
        shiftId: aktif.id, petugasId: kasir.id, resepId: id,
      );
      Future<void> nota(String transaksiId) async {
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: TransaksiDetailScreen(
          transaksiId: transaksiId, transaksiRepository: kasirAktif(),
          pengaturanRepository: PengaturanRepository(db, clock: () => now),
          thermalPrinterService: printer, clock: () => now,
        )));
        await tester.pumpAndSettle();
      }
      final awal = await keadaan();
      String? nomor;
      if (gagal) {
        await db.db.execute('CREATE TABLE uji_gagal (ref TEXT REFERENCES transaksi(id) DEFERRABLE INITIALLY DEFERRED)');
        await db.db.execute('''CREATE TRIGGER uji_tolak AFTER INSERT ON transaksi
            BEGIN INSERT INTO uji_gagal VALUES ('tidak-ada'); END''');
        await expectLater(bayar(), throwsA(isA<DatabaseException>().having(
            (e) => e.toString().toLowerCase(), 'commit', contains('foreign key'))));
        await db.db.execute('DROP TRIGGER uji_tolak');
      } else {
        final sah = (await bayar()).transaksi;
        nomor = sah.id;
        final lunas = await keadaan();
        await nota(sah.id);
        await tap(find.text('Cetak Struk Bluetooth'));
        expect(latin1.decode(printer.printedJobs.single.bytes), contains(sah.nomorNota));
        expect((await db.db.query('transaksi')).single['id'], sah.id);
        expect(await keadaan(), lunas);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(db.close);
        salinan.copySync(file.path);
        db = await bukaBerkas();
      }
      tester.view.physicalSize = const Size(800, 3600);
      for (var i = 0; i < 2; i++) {
        if (i == 1) {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(db.close);
          db = await bukaBerkas();
        }
        expect(await keadaan(), awal);
        if (nomor != null) {
          await nota(nomor);
          expect(find.textContaining('Data transaksi tidak ditemukan'), findsOneWidget);
          expect(find.text('Cetak Struk Bluetooth'), findsNothing);
        }
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: ResepDetailScreen(
          resepId: id, resepRepository: ResepRepository(db, clock: () => now),
          obatRepository: ObatRepository(db, clock: () => now),
          stokRepository: StokRepository(db, clock: () => now),
          penggunaRepository: PenggunaRepository(db, clock: () => now),
          pengaturanRepository: PengaturanRepository(db, clock: () => now),
          shiftRepository: ShiftRepository(db, clock: () => now), clock: () => now,
          onSerahkanKeKasir: (_) => fail('Tidak boleh masuk kasir'),
        )));
        await tester.pumpAndSettle();
        expect(find.textContaining('Minta apoteker'), findsWidgets);
        expect(find.byKey(const Key('resep_serahkan_kasir_btn')), findsNothing);
        expect(find.byKey(const ValueKey('bayar_simpan')), findsNothing);
        await expectLater(bayar(), throwsA(isA<DomainValidationException>().having(
            (e) => e.message, 'penolakan', contains('hak serah'))));
        expect(await keadaan(), awal);
        expect(printer.printedJobs, hasLength(gagal ? 0 : 1));
      }
      return;
    }
    if (skenario.startsWith('resep layar lama')) {
      final skrining = skenario.endsWith('skrining');
      final jumlah = skenario.endsWith('jumlah');
      Future<void> tunda() async {
        await repo.simpanSkriningResep(
          versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
          resepId: id, administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.ditangguhkan, apotekerId: kasir.id,
        );
      }
      Future<void> tampil() async {
        tester.view.physicalSize = const Size(800, 3600);
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: ResepDetailScreen(
          resepId: id, resepRepository: repo, obatRepository: obat, stokRepository: stok,
          penggunaRepository: pengguna, pengaturanRepository: pengaturan,
          shiftRepository: shift, clock: () => now,
        )));
        await tester.pumpAndSettle();
      }
      Future<void> buka() async {
        await tap(find.byKey(const Key('pulihkan-rsp')));
        await tester.enterText(find.byKey(const Key('rsp-penanda')), draft.resep.nomorResep);
        await tester.enterText(find.byKey(const Key('rsp-pin')), '123456');
      }
      await tunda();
      await tampil();
      if (!skrining) await buka();
      if (jumlah) {
        await repo.simpanDraftResep(
          resepId: id, tanggalResepInput: draft.resep.tanggalResep,
          jenisResep: JenisResep.biasa, namaPasien: 'Sintetis', namaDokter: 'Uji',
          sipDokter: 'SIP-UJI', aktorId: kasir.id, items: [baris('A', 3), baris('B', 3)],
        );
      } else {
        await tunda();
      }
      if (skrining) {
        await repo.konfirmasiRsp(
          versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
          resepId: id, nomorPenanda: draft.resep.nomorResep, apotekerId: kasir.id, pin: '123456',
        );
      }
      final sebelum = await keadaan();
      final simpan = find.byKey(const Key('resep_simpan_terskrin_btn'));
      final konfirmasi = find.byKey(const Key('rsp-konfirmasi'));
      await tap(skrining ? simpan : konfirmasi);
      expect(find.textContaining('Muat ulang dan cocokkan'), findsOneWidget);
      expect(await keadaan(), sebelum);
      expect(printer.printedJobs, isEmpty);
      if (!skrining) await tap(find.text('Batal').last);
      await tampil();
      if (!skrining) {
        await buka();
        await tap(konfirmasi);
      }
      await tap(simpan);
      final hasil = await repo.validasiSiapSerahKeKasir(id);
      expect(hasil.items.first.item.qtyInput, jumlah ? 3 : 2);
      expect(await db.db.query('audit_apotek',
          where: "entitas_id = ? AND aksi = 'konfirmasi_rsp'", whereArgs: [id]), hasLength(2));
      expect(await db.db.query('audit_apotek',
          where: "entitas_id = ? AND aksi = 'skrining_resep_terskrin'", whereArgs: [id]), hasLength(2));
      return;
    }
    if (identik) {
      final r1 = draft.resep;
      final r2 = (await siapkan(tanggal: bedaTanggal ? '2026-12-15' : r1.tanggalResep)).resep;
      expect(r2.tanggalResep == r1.tanggalResep, !bedaTanggal);
      expect([r2.namaPasien, r2.namaDokter, r2.sipDokter], [r1.namaPasien, r1.namaDokter, r1.sipDokter]);
      expect(r2.id, isNot(r1.id));
      expect(r2.nomorResep, isNot(r1.nomorResep));
      expect([r1.status, r2.status], everyElement(StatusResep.terskrin));
      final awal = await keadaan();
      Future<void> tanpaEfek() async {
        expect(await keadaan(), awal);
        expect(printer.printedJobs, isEmpty);
      }

      final rx = (await obat.getObatWithSatuan('RX'))!;
      Future<void> tanpaBukti(String? catatan) async {
        await db.db.update('resep', {'catatan': catatan}, where: 'id = ?', whereArgs: [r1.id]);
        final sebelum = await keadaan();
        await expectLater(transaksi.simpanPenjualan(
          items: [CartItemRequest(obat: rx.obat, satuan: rx.satuanList.single, qtyInput: 2)],
          infoFarmasi: InfoFarmasiInput(noResep: r1.nomorResep, resepId: r1.id,
              itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
          metodeBayar: MetodeBayar.tunai, nominalDiterima: 10500,
          shiftId: aktif.id, petugasId: kasir.id, resepId: r1.id,
        ), throwsA(isA<DomainValidationException>().having(
            (e) => e.message, 'alasan', contains('konfirmasi RSP'))));
        expect(await keadaan(), sebelum);
        expect(printer.printedJobs, isEmpty);
      }
      await tanpaBukti(null);
      await tanpaBukti(r2.catatan);
      await db.db.update('resep', {'catatan': r1.catatan}, where: 'id = ?', whereArgs: [r1.id]);
      await tanpaEfek();
      await expectLater(transaksi.simpanPenjualan(
        items: [CartItemRequest(obat: rx.obat, satuan: rx.satuanList.single, qtyInput: 2)],
        infoFarmasi: InfoFarmasiInput(noResep: r2.nomorResep, resepId: r1.id,
            itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 10500,
        shiftId: aktif.id, petugasId: kasir.id, resepId: r1.id,
      ), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'alasan', contains('Nomor tidak cocok'))));
      await tanpaEfek();

      final benar = skenario.endsWith('R1');
      final pilihan = benar ? r1 : r2;
      final lain = benar ? r2 : r1;
      tester.view.physicalSize = const Size(800, 3600);
      await foto({'nieBpom': 'UJIC'});
      await tap(find.byKey(const ValueKey('kemasan-uC')));
      await tap(add);
      List<Object?> keranjang() {
        final kasir = find.byType(KasirScreen, skipOffstage: false);
        Finder bagian(Type tipe) => find.descendant(
          of: kasir,
          matching: find.byType(tipe, skipOffstage: false),
          skipOffstage: false,
        );
        final bar = tester.widget<KasirActionBar>(bagian(KasirActionBar));
        final checkout = find.byType(KasirCheckoutScreen, skipOffstage: false);
        final bayar = checkout.evaluate().isEmpty ? null : tester.widget<KasirCheckoutScreen>(checkout);
        return [
          bar.caption, bar.amount,
          for (final teks in tester.widgetList<Text>(bagian(Text))) teks.data,
          for (final unit in tester.widgetList<DropdownButtonFormField<String>>(
              bagian(DropdownButtonFormField<String>))) unit.initialValue,
          bayar?.resepDetail?.resep.id, bayar?.resepDetail?.resep.nomorResep,
          if (bayar != null)
            for (final item in bayar.items)
              (item.obat.id, item.satuan.id, item.qtyInput, item.satuan.hargaJual,
               item.diskonItem, item.qtyInput * item.satuan.hargaJual - item.diskonItem),
        ];
      }
      final lama = keranjang();
      expect(lama, containsAll(['C', 'uC', '1', 'Subtotal · 1 item']));
      String? diteruskan;
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(nav.push<void>(MaterialPageRoute(builder: (_) => ResepListScreen(
        resepRepository: repo, obatRepository: obat, stokRepository: stok,
        penggunaRepository: pengguna, pengaturanRepository: pengaturan,
        shiftRepository: shift, clock: () => now,
        onSerahkanKeKasir: (nilai) {
          diteruskan = nilai.resep.id;
          pending.value = nilai;
        },
      ))));
      await tester.pumpAndSettle();
      for (final r in [r1, r2]) {
        final kartu = find.byKey(ValueKey('resep_card_${r.id}'));
        expect(kartu, findsOneWidget);
        expect(find.descendant(of: kartu, matching: find.text(r.nomorResep)), findsOneWidget);
        expect(find.descendant(of: kartu, matching: find.text('2 resep senama')), findsOneWidget);
      }
      if (bedaTanggal) {
        final cari = find.descendant(of: find.byType(ResepListScreen), matching: find.byType(TextField));
        await tester.enterText(cari, pilihan.nomorResep);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('resep_card_${lain.id}')), findsNothing);
        expect(find.text('2 resep senama'), findsOneWidget);
      }
      await tap(find.byKey(ValueKey('resep_card_${pilihan.id}')));
      final serah = find.byKey(const Key('resep_serahkan_kasir_btn'));
      final batal = find.byKey(const Key('identitas-batal'));
      final sesuai = find.byKey(const Key('identitas-sesuai'));
      final sumber = find.byKey(const Key('nomor-sumber'));
      final periksa = find.byKey(const Key('periksa-rsp'));
      void cekTertutup() {
        expect(find.textContaining(pilihan.nomorResep), findsNothing);
        expect(find.byKey(const ValueKey('nomor-resep')), findsNothing);
        expect(find.textContaining('tidak terbaca'), findsOneWidget);
        expect(find.textContaining('hubungi apoteker'), findsOneWidget);
        expect(sesuai, findsNothing);
        expect(ModalRoute.of(tester.element(sumber))!.opaque, isTrue);
      }

      Future<void> ujiPenolakan(Finder buka, List<Object?> sebelum) async {
        Future<void> tetapUtuh() async {
          expect(keranjang(), sebelum);
          if (buka == serah) expect(diteruskan, isNull);
          await tanpaEfek();
        }
        await tap(buka);
        cekTertutup();
        expect(tester.widget<TextFormField>(sumber).initialValue, isEmpty);
        await tap(periksa);
        expect(find.text('Masukkan RSP dari penanda penerimaan'), findsOneWidget);
        cekTertutup();
        await tetapUtuh();
        await tester.enterText(sumber, lain.nomorResep);
        await tap(periksa);
        expect(find.text('Nomor tidak cocok'), findsOneWidget);
        cekTertutup();
        await tetapUtuh();
        await tap(batal);
        await tetapUtuh();
      }

      Future<void> cocokkan(Finder buka) async {
        await tap(buka);
        cekTertutup();
        expect(tester.widget<TextFormField>(sumber).initialValue, isEmpty);
        await tester.enterText(sumber, pilihan.nomorResep);
        await tap(periksa);
        expect(sumber, findsNothing);
        for (final teks in [
          pilihan.nomorResep, 'Pasien: Sintetis', 'Dokter: Uji',
          bedaTanggal && !benar ? 'Tanggal resep: 15 Des 2026' : 'Tanggal resep: 16 Des 2026',
        ]) {
          expect(find.descendant(of: find.byType(AlertDialog),
              matching: find.textContaining(teks)), findsOneWidget);
        }
        await tanpaEfek();
      }

      await ujiPenolakan(serah, lama);
      await cocokkan(serah);
      await tap(batal);
      expect(diteruskan, isNull);
      expect(keranjang(), lama);
      await tanpaEfek();
      await cocokkan(serah);
      await tap(sesuai);
      expect(diteruskan, pilihan.id);
      nav.pop();
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('kasir_bayar')));
      final nomor = find.byKey(const ValueKey('nomor-resep'));
      expect(tester.widget<TextField>(nomor).controller!.text, pilihan.nomorResep);
      final asli = find.widgetWithText(CheckboxListTile, 'Resep asli diterima & diverifikasi Apoteker *');
      if (tester.widget<CheckboxListTile>(asli).value == true) await tap(asli);
      await tap(asli);
      await tap(find.byKey(const ValueKey('konfirmasi-resep')));
      final simpan = find.byKey(const ValueKey('bayar_simpan'));
      final terpilih = keranjang();
      expect(terpilih, containsAll([
        pilihan.id, pilihan.nomorResep, ('RX', 'uRX', 2, 5250, 0, 10500),
      ]));
      if (skenario.endsWith('silang')) {
        await tester.enterText(nomor, r1.nomorResep);
        await tap(simpan);
        expect(find.textContaining('Nomor tidak cocok'), findsOneWidget);
        expect(keranjang(), terpilih);
        await tanpaEfek();
        return;
      }
      await ujiPenolakan(simpan, terpilih);
      await cocokkan(simpan);
      await tap(batal);
      expect(keranjang(), terpilih);
      await tanpaEfek();
      await cocokkan(simpan);
      await tap(sesuai);
      expect(find.text('Transaksi Selesai'), findsOneWidget);
      await tap(find.text('Cetak Struk Bluetooth'));
      final struk = latin1.decode(printer.printedJobs.single.bytes);
      expect(struk, contains(pilihan.nomorResep));
      expect(struk, isNot(contains(lain.nomorResep)));
      final selesai = (await repo.getResepDetail(pilihan.id))!;
      final tersisa = (await repo.getResepDetail(lain.id))!;
      expect(selesai.resep.status, StatusResep.diserahkan);
      expect(selesai.items.single.item.qtyDiserahkanDasar, 2);
      expect(tersisa.resep.status, StatusResep.terskrin);
      expect(tersisa.items.single.item.qtyDiserahkanDasar, 0);
      expect((await db.db.query('transaksi')).single['resep_id'], pilihan.id);
      return;
    }
    if (skenario.startsWith('resep racikan persiapan')) {
      final konflik = skenario.endsWith('konflik');
      if (konflik) {
        await db.db.insert('sync_konflik', {
          'id': 'rsp:uji', 'entitas_id': id, 'tipe_konflik': 'konflik_kode_unik',
          'tingkat': 'sedang', 'status': 'terbuka', 'created_at': now.toIso8601String(),
          'ringkasan': 'Konflik resep', 'detail_json': '{}', 'source_device_id': 'B',
        });
      } else if (skenario.endsWith('silang')) {
        final lain = await siapkan();
        await db.db.update('resep', {'catatan': lain.resep.catatan},
            where: 'id = ?', whereArgs: [id]);
      } else if (skenario.endsWith('berubah')) {
        await db.db.update('resep_item', {'signa': 'Perubahan sintetis'},
            where: 'resep_id = ?', whereArgs: [id]);
      } else {
        await db.db.update('resep', {'catatan': null}, where: 'id = ?', whereArgs: [id]);
      }
      final awal = await keadaan();
      tester.view.physicalSize = const Size(800, 3600);
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: ResepDetailScreen(
        resepId: id, resepRepository: repo, obatRepository: obat, stokRepository: stok,
        penggunaRepository: pengguna, pengaturanRepository: pengaturan,
        shiftRepository: shift, clock: () => now,
      )));
      await tester.pumpAndSettle();
      final tombol = find.byKey(Key('racik_btn_${draft.items.first.item.id}'));
      expect(tester.widget<ElevatedButton>(tombol).onPressed, isNull);
      expect(find.byKey(const Key('racikan_simpan_btn')), findsNothing);
      expect(await keadaan(), awal);
      await tap(find.byKey(const Key('pulihkan-rsp')));
      expect(find.text(draft.resep.nomorResep), findsNothing);
      if (konflik) {
        await tap(find.text('Batal'));
        expect(await keadaan(), awal);
        await tap(find.byKey(const Key('pulihkan-rsp')));
        await tester.enterText(find.byKey(const Key('alasan-konflik')), 'Sesuai resep asli');
      }
      await tester.enterText(find.byKey(const Key('rsp-penanda')), draft.resep.nomorResep);
      if (konflik) {
        await tester.enterText(find.byKey(const Key('rsp-pin')), '000000');
        await tap(find.byKey(const Key('rsp-konfirmasi')));
        expect(find.textContaining('PIN salah'), findsOneWidget);
        expect(await keadaan(), awal);
        expect((await db.db.query('pengguna', where: 'id = ?', whereArgs: [kasir.id]))
            .single['pin_failed_count'], 1);
      }
      await tester.enterText(find.byKey(const Key('rsp-pin')), '123456');
      await tap(find.byKey(const Key('rsp-konfirmasi')));
      if (konflik) {
        expect((await db.db.query('sync_konflik')).single['status'], 'selesai');
        expect(find.textContaining('memilih isi lokal'), findsOneWidget);
        expect(tester.widget<ElevatedButton>(tombol).onPressed, isNull);
        await ujiPembatalan();
        expect((await db.db.query('sync_konflik')).single['status'], 'selesai');
        return;
      }
      final pulih = await keadaan();
      expect(tester.widget<ElevatedButton>(tombol).onPressed, isNotNull);
      await tap(find.byKey(Key('racik_btn_${draft.items.first.item.id}')));
      expect(find.byKey(const Key('racikan_simpan_btn')), findsOneWidget);
      if (simpanRacik) {
        Future<int> saldo() async => (await db.db.rawQuery(
          "SELECT SUM(efek_stok_aktif) AS jumlah FROM mutasi_stok WHERE obat_id = 'RX'",
        )).single['jumlah'] as int;
        expect(await saldo(), 20);
        await tester.enterText(find.byKey(const Key('racikan_jumlah_field')), '6');
        await tester.enterText(find.byKey(const Key('racikan_aturan_field')), 'Uji');
        final simpan = find.byKey(const Key('racikan_simpan_btn'));
        await tester.ensureVisible(simpan);
        await tester.tap(simpan);
        await tester.tap(simpan);
        await tester.pumpAndSettle();
        expect(simpan, findsNothing);
        expect(await saldo(), 14);
        expect(await db.db.query('racikan'), hasLength(1));
        expect(await db.db.query('mutasi_stok',
            where: "obat_id = 'RX' AND qty_keluar > 0"), hasLength(1));
        expect(printer.printedJobs, isEmpty);
        return;
      }
      await tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Batal')));
      expect(find.byType(AlertDialog), findsNothing);
      expect(await keadaan(), pulih);
      expect(printer.printedJobs, isEmpty);
      return;
    }
    if (racik) {
      if (skenario == 'resep racikan') {
        await db.db.update('resep', {'catatan': null}, where: 'id = ?', whereArgs: [id]);
        await repo.konfirmasiRsp(
          versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
          resepId: id, nomorPenanda: draft.resep.nomorResep,
            apotekerId: kasir.id, pin: '123456');
      }
      await repo.catatPeracikan(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        resepId: id, resepItemId: draft.items.first.item.id,
        bentuk: BentukRacikan.puyer, jumlahSediaan: 6,
        satuanSediaan: 'Bungkus', aturanPakai: 'Uji', aktorId: kasir.id,
      );
    }
    if (skenario == 'resep faktor') {
      final a = items.singleWhere((e) => e.obat.id == 'A');
      await obat.saveObat(obat: a.obat, satuanList: [
        a.satuanList.firstWhere((s) => s.isSatuanDasar),
        strip.copyWith(faktorKeDasar: 6),
      ]);
    }
    Future<void> muat() async {
      pending.value = await repo.getResepDetail(id);
      await tester.pumpAndSettle();
      expect(find.textContaining('Resep Terskrin:'), findsOneWidget);
    }
    final mutasiAwal = await db.db.query('mutasi_stok', orderBy: 'id');
    final jurnalAwal = await db.db.query('jurnal', orderBy: 'id');
    await muat();
    final bayar = find.byKey(const ValueKey('kasir_bayar'));
    final simpan = find.byKey(const ValueKey('bayar_simpan'));
    const pesan = 'nota terpisah';
    Future<void> tetap() async {
      final detail = (await repo.getResepDetail(id))!;
      expect(detail.resep.status, StatusResep.terskrin);
      expect(detail.items.map((r) => r.item.qtyDiserahkanDasar), everyElement(0));
      expect(await db.db.query('transaksi'), isEmpty);
      expect(await db.db.query('transaksi_item'), isEmpty);
      expect(await db.db.query('mutasi_stok', orderBy: 'id'), mutasiAwal);
      expect(await db.db.query('jurnal', orderBy: 'id'), jurnalAwal);
      expect(printer.printedJobs, isEmpty);
    }
    Future<void> tolak(Map<String, int> jumlah) async {
      final total = jumlah.values.reduce((a, b) => a + b);
      await tap(bayar);
      expect(find.textContaining(pesan), findsOneWidget);
      expect(find.text('Subtotal · $total item'), findsOneWidget);
      expect(simpan, findsNothing);
      await tetap();
      final requests = <CartItemRequest>[];
      for (final entry in jumlah.entries) {
        final data = (await obat.getObatWithSatuan(entry.key))!;
        requests.add(CartItemRequest(
          obat: data.obat, qtyInput: entry.value,
          satuan: data.satuanList.firstWhere((s) => s.isSatuanDasar != denganStrip),
        ));
      }
      await expectLater(transaksi.simpanPenjualan(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        items: requests, infoFarmasi: const InfoFarmasiInput(itemJumlahSesuaiResep: true),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 5250 * total,
        shiftId: aktif.id, petugasId: kasir.id, resepId: id,
      ), throwsA(isA<DomainValidationException>().having((e) => e.message, 'pesan', contains(pesan))));
      await tetap();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }
    if (skenario == 'resep faktor') {
      expect(draft.items.single.item.qtyDasar, 10);
      await tolak({'A': 1});
      return;
    }
    final centang = find.byKey(const ValueKey('konfirmasi-resep'));
    if (racik && !skenario.contains('batal')) {
      final awal = await keadaan();
      await tap(bayar);
      await tap(centang);
      await tap(find.byTooltip('Back'));
      expect(simpan, findsNothing);
      await tetap();
      expect(await keadaan(), awal);
    }
    if (konversi) {
      final rx = (await obat.getObatWithSatuan('RX'))!;
      Future<void> susun(int isi) async {
        for (var i = 0; i < isi; i++) {
          await tap(find.byTooltip('Kurangi'));
        }
        await foto({'nieBpom': 'UJIRX'});
        await tap(find.byKey(ValueKey('kemasan-rx$isi')));
        await tap(add);
      }
      await susun(3);
      await tap(bayar);
      expect(find.textContaining('Jumlah atau satuan racikan'), findsOneWidget);
      await tetap();
      CartItemRequest bagian(String unit, int qty) => CartItemRequest(
        obat: rx.obat, satuan: rx.satuanList.singleWhere((s) => s.id == unit), qtyInput: qty,
      );
      await expectLater(transaksi.simpanPenjualan(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        items: [bagian('uRX', 5), bagian('rx3', 1)],
        infoFarmasi: InfoFarmasiInput(noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 42000,
        shiftId: aktif.id, petugasId: kasir.id, resepId: id,
      ), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'pesan', contains('Jumlah atau satuan racikan'))));
      await tetap();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await muat();
      await susun(2);
    }
    if (skenario.startsWith('resep racikan batal')) {
      final checkout = skenario.endsWith('bayar');
      if (checkout) {
        await tap(bayar);
        await tap(centang);
      }
      await db.db.update('racikan', {'status_racikan': 'dibatalkan'});
      await tap(checkout ? simpan : bayar);
      if (checkout) await tap(find.byKey(const Key('identitas-sesuai')));
      expect(find.textContaining(checkout ? 'Jejak bahan' : 'Racikan belum'), findsWidgets);
      await tetap();
      return;
    }
    if (skenario == 'resep pasangan') {
      await db.db.update('resep_item', {'satuan_id': 'uB'},
          where: 'obat_id = ?', whereArgs: ['A']);
      await expectLater(repo.validasiSiapSerahKeKasir(id),
          throwsA(isA<DomainValidationException>().having(
              (e) => e.message, 'alasan', contains('konfirmasi RSP'))));
      await repo.konfirmasiRsp(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        resepId: id, nomorPenanda: draft.resep.nomorResep,
          apotekerId: kasir.id, pin: '123456');
      pending.value = await repo.getResepDetail(id);
      await tester.pumpAndSettle();
      expect(find.textContaining('Satuan resep tidak cocok'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tap(bayar);
      expect(find.textContaining('Muat ulang dan cocokkan'), findsWidgets);
      expect(find.byKey(const ValueKey('bayar_simpan')), findsNothing);
      final permintaan = <CartItemRequest>[];
      for (final item in draft.items) {
        final data = (await obat.getObatWithSatuan(item.item.obatId))!;
        permintaan.add(CartItemRequest(obat: data.obat, qtyInput: item.item.qtyInput,
            satuan: data.satuanList.firstWhere((s) => s.isSatuanDasar)));
      }
      await expectLater(transaksi.simpanPenjualan(
        versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
        items: permintaan, infoFarmasi: InfoFarmasiInput(
            itemJumlahSesuaiResep: true, noResep: draft.resep.nomorResep),
        shiftId: aktif.id, petugasId: kasir.id, resepId: id,
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 100000,
      ), throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'alasan', contains('Satuan resep tidak cocok'))));
      await tetap();
      return;
    }
    if (skenario == 'resep berubah') {
      await tap(bayar);
      await tap(centang);
      await db.db.update('resep_item', {'qty_input': 4, 'qty_dasar': 4},
          where: 'obat_id = ?', whereArgs: ['B']);
      await tap(simpan);
      await tap(find.byKey(const Key('identitas-sesuai')));
      expect(find.textContaining(pesan), findsWidgets);
      await tetap();
      return;
    }
    if (skenario == 'resep tambahan') {
      for (final extra in ['C', 'RX']) {
        await foto({'nieBpom': 'UJI$extra'});
        await tap(find.byKey(ValueKey('kemasan-u$extra')));
        await tap(add);
        await tolak({'A': 2, 'B': 3, extra: 1});
        await muat();
      }
      await tap(find.byTooltip('Hapus item').last);
      await foto({'nieBpom': 'UJIC'});
      await tap(find.byKey(const ValueKey('kemasan-uC')));
      await tap(add);
      await tap(find.byTooltip('Tambah').last);
      await tap(find.byTooltip('Tambah').last);
      await tolak({'A': 2, 'C': 3});
      return;
    }
    if (ganda) {
      expect(find.text('Subtotal · 2 item'), findsOneWidget);
      await tap(find.byTooltip('Kurangi'));
      await tolak({'A': 1});
      await tap(find.byTooltip('Tambah').first);
    } else if (!denganStrip && !racik) {
      await tap(find.byTooltip('Kurangi').last);
      await tap(find.byTooltip('Kurangi').last);
      await tolak({'A': 2, 'B': 1});
      await tap(find.byTooltip('Hapus item').last);
      await tolak({'A': 2});
      await muat();
      await tap(find.byTooltip('Tambah').last);
      await tolak({'A': 2, 'B': 4});
      await tap(find.byTooltip('Kurangi').last);
    }
    await tap(bayar);
    expect(tester.widget<CheckboxListTile>(centang).value, isFalse);
    await tap(centang);
    final senama = skenario == 'resep racikan senama';
    Future<void> Function()? cekKedua;
    if (ganda || racik) {
      final lain = await repo.simpanDraftResep(
        tanggalResepInput: '2026-12-15', jenisResep: JenisResep.biasa,
        namaPasien: senama ? 'Sintetis' : 'Kedua', namaDokter: 'Dokter Dua', aktorId: kasir.id,
        items: [baris('A', 1)],
      );
      await repo.konfirmasiRsp(
        versiDiperiksa: (await repo.getResepDetail(lain.resep.id))!.versiDiperiksa,
        resepId: lain.resep.id, nomorPenanda: lain.resep.nomorResep,
        apotekerId: kasir.id, pin: '123456',
      );
      await repo.simpanSkriningResep(
        versiDiperiksa: (await repo.getResepDetail(lain.resep.id))!.versiDiperiksa,
        resepId: lain.resep.id, administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin, apotekerId: kasir.id,
      );
      expect(lain.resep.id, isNot(id));
      expect(lain.resep.nomorResep, isNot(draft.resep.nomorResep));
      Future<List<Object>> kedua() async => [
        await db.db.query('resep', where: 'id = ?', whereArgs: [lain.resep.id]),
        await db.db.query('resep_item', where: 'resep_id = ?', whereArgs: [lain.resep.id]),
      ];
      final arsip = await kedua();
      final awal = await keadaan();
      cekKedua = () async {
        expect(await kedua(), arsip);
        final cetak = latin1.decode(printer.printedJobs.single.bytes);
        expect(cetak, isNot(contains(lain.resep.nomorResep)));
        expect(cetak, isNot(contains('Dokter Dua')));
      };
      await tap(centang);
      await tap(simpan);
      expect(find.textContaining('Konfirmasi kesesuaian'), findsWidgets);
      await tetap();
      await tap(centang);
      final nomor = find.byKey(const ValueKey('nomor-resep'));
      Future<void> periksaNomor(String salah, String pesan) async {
        await tester.ensureVisible(nomor);
        await tester.enterText(nomor, salah);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(nomor).controller!.text, salah);
        await tap(simpan);
        await tetap();
        expect(await keadaan(), awal);
        if (senama) {
          final rx = (await obat.getObatWithSatuan('RX'))!;
          await expectLater(transaksi.simpanPenjualan(
            versiDiperiksa: (await repo.getResepDetail(id))!.versiDiperiksa,
            items: [CartItemRequest(obat: rx.obat, qtyInput: 6,
                satuan: rx.satuanList.singleWhere((s) => s.id == 'uRX'))],
            infoFarmasi: InfoFarmasiInput(noResep: salah, resepId: id,
                itemJumlahSesuaiResep: true, namaPasien: 'Sintetis'),
            metodeBayar: MetodeBayar.tunai, nominalDiterima: 50000,
            shiftId: aktif.id, petugasId: kasir.id, resepId: id,
          ), throwsA(isA<DomainValidationException>().having(
              (e) => e.message, 'alasan', contains('Nomor tidak cocok'))));
          expect(await keadaan(), awal);
          await tetap();
        }
        expect(find.textContaining(pesan), findsOneWidget,
            reason: tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).join(' | '));
      }
      await periksaNomor('', 'Nomor resep wajib diisi');
      await periksaNomor(lain.resep.nomorResep, 'Nomor tidak cocok');
      await tester.enterText(nomor, draft.resep.nomorResep);
      await tester.pumpAndSettle();
    }
    await tap(simpan);
    if (senama) {
      final sumber = find.byKey(const Key('nomor-sumber'));
      expect(find.textContaining(draft.resep.nomorResep), findsNothing);
      await tester.enterText(sumber, draft.resep.nomorResep);
      await tap(find.byKey(const Key('periksa-rsp')));
      expect(find.textContaining('Tanggal resep: 16 Des 2026'), findsOneWidget);
    }
    await tap(find.byKey(const Key('identitas-sesuai')));
    expect(find.text('Transaksi Selesai'), findsOneWidget);
    await tap(find.text('Cetak Struk Bluetooth'));
    expect(latin1.decode(printer.printedJobs.single.bytes), contains(draft.resep.nomorResep));
    final detail = (await repo.getResepDetail(id))!;
    expect(detail.resep.status, StatusResep.diserahkan);
    if (cekKedua != null) await cekKedua();
    if (racik) {
      final notaId = (await db.db.query('transaksi')).single['id'] as String;
      final notaTersimpan = (await transaksi.getTransaksiDetail(notaId))!;
      expect(notaTersimpan.transaksi.resepId, id);
      final info = notaTersimpan.infoFarmasi;
      expect(info.resepId, id);
      expect(info.noResep, draft.resep.nomorResep);
      expect(info.namaPasien, draft.resep.namaPasien);
      expect(info.namaDokter, draft.resep.namaDokter);
      expect(info.tanggalResep, draft.resep.tanggalResep);
      final struk = latin1.decode(printer.printedJobs.single.bytes);
      expect(struk, contains('Pasien: Sintetis'));
      expect(struk, contains('Dokter: Uji'));
      expect(struk, contains('6 Tablet x 5.250'));
      expect(struk, contains('Batch B-RX'));
      if (campuran) {
        expect(struk, contains('Batch RX-A'));
        expect(struk, contains('Racikan'));
        expect(struk, contains(konversi ? '1 Strip x 10.500' : '2 Tablet x 5.250'));
        expect(struk, contains('42.000'));
        final links = await db.db.rawQuery('''
          SELECT i.qty_input, b.nomor_batch_snapshot, b.qty_dasar, m.jenis_mutasi
          FROM transaksi_item_batch b JOIN transaksi_item i ON i.id = b.transaksi_item_id
          JOIN mutasi_stok m ON m.id = b.mutasi_stok_id
          ORDER BY i.urutan_baris, b.urutan_baris
        ''');
        expect(links.map((r) => r['qty_input']), [6, 6, konversi ? 1 : 2]);
        expect(links.map((r) => r['nomor_batch_snapshot']), ['RX-A', 'B-RX', 'B-RX']);
        expect(links.map((r) => r['qty_dasar']), [2, 4, 2]);
        expect(links.map((r) => r['jenis_mutasi']), [
          'pemakaian_racikan', 'pemakaian_racikan', JenisMutasi.penjualanDispensing.dbValue,
        ]);
        final nota = (await db.db.query('transaksi')).single['id'] as String;
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: TransaksiDetailScreen(
          transaksiId: nota, transaksiRepository: transaksi, pengaturanRepository: pengaturan,
          thermalPrinterService: printer, clock: () => now,
        )));
        await tester.pumpAndSettle();
        expect(find.textContaining('Nota ini tidak bisa dibatalkan'), findsOneWidget);
        expect(find.text('Void (Belum Keluar)'), findsNothing);
        await tap(find.text('Retur (Karantina)'));
        expect(find.textContaining('Maks:'), findsOneWidget);
        expect(find.textContaining('Maks: 2 unit dasar'), findsOneWidget);
        return;
      }
      expect(detail.items.single.item.qtyDiserahkanDasar, 6);
      expect((await db.db.query('transaksi')).single['total_bayar'], 31500);
      expect(latin1.decode(printer.printedJobs.single.bytes), contains('31.500'));
      final keluar = await db.db.query('mutasi_stok', where: 'qty_keluar > 0');
      expect(keluar.single['qty_keluar'], 6);
      expect((await db.db.query('transaksi_item_batch')).single['mutasi_stok_id'],
          keluar.single['id']);
      return;
    }
    expect(detail.items.map((e) => e.item.qtyDiserahkanDasar),
        denganStrip ? [10] : ganda ? [1, 1] : [2, 3]);
    final nilai = denganStrip ? 5250 : ganda ? 10500 : 26250;
    expect((await db.db.query('transaksi')).single['total_bayar'], nilai);
    expect(latin1.decode(printer.printedJobs.single.bytes),
        contains(denganStrip ? '5.250' : ganda ? '10.500' : '26.250'));
    final keluar = await db.db.query('mutasi_stok', where: 'qty_keluar > 0');
    final jumlah = <String, int>{};
    for (final row in keluar) {
      final key = row['obat_id'] as String;
      jumlah[key] = (jumlah[key] ?? 0) + (row['qty_keluar'] as int);
    }
    expect(jumlah, {'A': denganStrip ? 10 : 2, if (!ganda && !denganStrip) 'B': 3});
    final links = await db.db.query('transaksi_item_batch');
    expect(links.singleWhere((r) => r['nomor_batch_snapshot'] == 'AWAL')['qty_dasar'],
        denganStrip ? 6 : 2);
    return;
  }

  if (senama) {
    await foto({...nama, 'kemasan': 'Strip'});
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    for (final (id, jumlah) in [('strip', 2), ('stripB', 3)]) {
      final tile = find.byKey(ValueKey('kemasan-$id'));
      expect(find.descendant(of: tile, matching: find.textContaining('isi $jumlah Tablet')), findsOneWidget);
      await tap(tile);
      expect(tester.widget<ListTile>(tile).selected, isTrue);
    }
    await tap(find.text('Batal'));
    expect(await snapshot(), before);
    expect(await db.db.query('transaksi'), isEmpty);
    return;
  }
  final kemasan = {...cocok, if (isi) 'kemasan': 'Strip'};
  final pilih = find.byKey(ValueKey(isi ? 'kemasan-strip' : 'kemasan-uA'));
  if (manual) {
    await tester.enterText(find.widgetWithText(TextField, 'Cari obat'), 'UJI-A');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tap(find.text('+ Tambah'));
  } else {
    await foto({...kemasan, 'hargaJual': 1, 'stok': 999});
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    expect(find.textContaining('Rp 5.250'), findsOneWidget);
    await tap(pilih);
    await tester.tap(add);
    await tester.tap(add, warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  final one = find.text('Subtotal · 1 item');
  expect(one, findsOneWidget);

  if (pembayaran) {
    final a = items.singleWhere((item) => item.obat.id == 'A');
    final dasar = a.satuanList.firstWhere((s) => s.isSatuanDasar);
    Future<void> ubah(int nilai) => obat.saveObat(
      obat: a.obat.copyWith(hargaJualDasar: isi ? 5250 : nilai),
      satuanList: isi ? [dasar, strip.copyWith(faktorKeDasar: nilai)] :
          [dasar.copyWith(hargaJual: nilai)],
    );
    final bayar = find.byKey(const ValueKey('kasir_bayar'));
    final simpan = find.byKey(const ValueKey('bayar_simpan'));
    final setuju = find.text('Setujui perubahan');
    final qris = skenario == 'QRIS';
    Future<void> metode() async {
      if (qris) await tap(find.widgetWithText(ChoiceChip, 'QRIS'));
    }
    Future<void> tanpaNota() async {
      expect(await db.db.query('transaksi'), isEmpty);
      expect(await db.db.query('transaksi_item'), isEmpty);
      expect(await db.db.query('mutasi_stok', orderBy: 'id'), before.last);
      expect(printer.printedJobs, isEmpty);
    }

    if (diskon) {
      final labelStrip = find.text('Strip (Rp 5.250)');
      Future<void> beriDiskon(String label, int nilai) async {
        await tap(find.text(label));
        await tester.enterText(find.widgetWithText(TextField, 'Diskon Item (Rp)'), '$nilai');
        await tap(find.text('Terapkan'));
      }
      Future<void> bukaPilihan() async {
        await Scrollable.ensureVisible(tester.element(labelStrip.first), alignment: 0.4);
        await tester.pumpAndSettle();
        await tester.tap(labelStrip.hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('Tablet (Rp 3.000)').last.hitTestable(), findsOneWidget);
      }
      Future<void> tablet() async {
        await bukaPilihan();
        await tester.tap(find.text('Tablet (Rp 3.000)').last);
        await tester.pumpAndSettle();
      }
      Future<void> tutupPesan() async {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      Future<void> cekStrip(String total, String potongan) async {
        await Scrollable.ensureVisible(tester.element(labelStrip.first), alignment: 0.4);
        await tester.pumpAndSettle();
        expect(labelStrip.hitTestable(), findsOneWidget);
        expect(find.text('Diskon -Rp $potongan'), findsOneWidget);
        expect(find.text('Rp $total'), findsWidgets);
        expect(setuju, findsNothing);
        await tanpaNota();
      }
      Future<void> lunasi(int nilai, String teks) async {
        await tap(bayar);
        expect(find.text('Rp $teks'), findsWidgets);
        await tap(simpan);
        expect(find.text('Transaksi Selesai'), findsOneWidget);
        await tap(find.text('Cetak Struk Bluetooth'));
        final nota = (await db.db.query('transaksi')).single;
        expect(nota['total_bayar'], nilai);
        expect(nota['nominal_diterima'], nilai);
        expect(latin1.decode(printer.printedJobs.single.bytes), contains(teks));
      }
      if (skenario == 'diskon minus') {
        await tablet();
        await tap(setuju);
        await tap(find.byTooltip('Tambah').first);
        await beriDiskon('+ Diskon', 4000);
        await tap(find.byTooltip('Kurangi'));
        expect(find.textContaining('Sesuaikan diskon item'), findsOneWidget);
        expect(find.text('Diskon -Rp 4.000'), findsOneWidget);
        expect(find.text('Subtotal · 2 item'), findsOneWidget);
        expect(find.text('Rp 2.000'), findsWidgets);
        await tanpaNota();
        await tutupPesan();
        await beriDiskon('Diskon -Rp 4.000', 1000);
        await tap(find.byTooltip('Kurangi'));
        expect(one, findsOneWidget);
        expect(find.text('Diskon -Rp 1.000'), findsOneWidget);
        return;
      }
      await beriDiskon('+ Diskon', 4000);
      if (skenario == 'diskon tunggal') {
        await tablet();
        expect(find.textContaining('Sesuaikan diskon item'), findsOneWidget);
        expect(one, findsOneWidget);
        await cekStrip('1.250', '4.000');
        await tutupPesan();
        await beriDiskon('Diskon -Rp 4.000', 1000);
        await tablet();
        expect(find.textContaining('Jumlah dasar: 2 → 1 Tablet'), findsOneWidget);
        expect(find.textContaining('Diskon item: Rp 1.000'), findsOneWidget);
        expect(find.textContaining('Subtotal setelah diskon: Rp 2.000'), findsOneWidget);
        await tap(find.text('Batal'));
        await cekStrip('4.250', '1.000');
        await tablet();
        await tap(setuju);
        await lunasi(2000, '2.000');
        final item = (await db.db.query('transaksi_item')).single;
        expect(item['satuan_id'], dasar.id);
        expect(item['diskon_item'], 1000);
        expect(item['qty_dasar'], 1);
        expect((await db.db.query('transaksi_item_batch')).single['nomor_batch_snapshot'], 'AWAL');
        return;
      }
      await foto(cocok);
      await tap(find.byKey(const ValueKey('kemasan-uA')));
      await tap(add);
      await beriDiskon('+ Diskon', 2500);
      await foto({'nieBpom': 'UJIB'});
      await tap(find.byKey(const ValueKey('kemasan-uB')));
      await tap(add);
      expect(find.text('Rp 11.750'), findsOneWidget);
      await tablet();
      expect(find.textContaining('Satuan sudah ada'), findsOneWidget);
      expect(find.byTooltip('Hapus item'), findsNWidgets(3));
      expect(find.text('Diskon -Rp 2.500'), findsOneWidget);
      await cekStrip('11.750', '4.000');
      await tutupPesan();
      await beriDiskon('Diskon -Rp 4.000', 1000);
      await tablet();
      expect(find.textContaining('Satuan sudah ada'), findsOneWidget);
      expect(find.byTooltip('Hapus item'), findsNWidgets(3));
      await cekStrip('14.750', '1.000');
      await tutupPesan();
      await beriDiskon('Diskon -Rp 1.000', 4000);
      await bukaPilihan();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await cekStrip('11.750', '4.000');
      await lunasi(11750, '11.750');
      final rows = await db.db.query('transaksi_item');
      expect(rows, hasLength(3));
      final links = await db.db.query('transaksi_item_batch');
      expect(links, hasLength(3));
      for (final (id, jumlah, potongan, batch) in [
        ('strip', 2, 4000, 'AWAL'),
        ('uA', 1, 2500, 'B-A'),
        ('uB', 1, 0, 'B-B'),
      ]) {
        final item = rows.singleWhere((r) => r['satuan_id'] == id);
        expect(item['diskon_item'], potongan);
        expect(item['qty_input'], 1);
        expect(item['qty_dasar'], jumlah);
        final link = links.singleWhere((r) => r['transaksi_item_id'] == item['id']);
        expect(link['nomor_batch_snapshot'], batch);
        expect(link['qty_dasar'], jumlah);
      }
      return;
    }
    if (hapus) {
      expect(find.text('Rp 5.250'), findsWidgets);
      if (bersama) {
        await foto(cocok);
        await tap(find.byKey(const ValueKey('kemasan-uA')));
        await tap(add);
        expect(find.text('Subtotal · 2 item'), findsOneWidget);
      }
      await obat.saveObat(obat: a.obat, satuanList: [dasar]);
      final peringatan = find.textContaining('Strip (isi 2 Tablet, Rp 5.250) tidak tersedia');
      final pengganti = find.textContaining('Pilih Tablet (isi 1 Tablet)');
      void terkunci() {
        expect(peringatan, findsOneWidget);
        expect(find.text(bersama ? 'Rp 8.250' : 'Rp 5.250'), findsWidgets);
        expect(tester.widget<FilledButton>(bayar).onPressed, isNull);
        expect(simpan, findsNothing);
      }

      if (!bersama) {
        await tap(bayar);
        terkunci();
        await tanpaNota();
        await tester.pump(const Duration(seconds: 5));
      }
      await tester.enterText(find.widgetWithText(TextField, 'Cari obat'), 'UJI-A');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      terkunci();
      await tap(pengganti);
      if (bersama) {
        expect(find.byTooltip('Hapus item'), findsNWidgets(2));
        expect(find.textContaining('Satuan sudah ada'), findsOneWidget);
        terkunci();
        await tanpaNota();
        return;
      }
      expect(find.text('Konfirmasi penggantian satuan'), findsOneWidget);
      await tap(find.text('Batal'));
      terkunci();
      await tanpaNota();
      await tap(pengganti);
      await tap(setuju);
      expect(peringatan, findsNothing);
      expect(find.text('Rp 3.000'), findsWidgets);
      await tap(bayar);
      expect(find.text('Rp 3.000'), findsWidgets);
      await tap(simpan);
      expect(find.text('Transaksi Selesai'), findsOneWidget);
      await tap(find.text('Cetak Struk Bluetooth'));
      expect((await db.db.query('transaksi')).single['total_bayar'], 3000);
      final baris = (await db.db.query('transaksi_item')).single;
      expect(baris['qty_dasar'], 1);
      expect(baris['satuan_id'], dasar.id);
      expect((await db.db.query('transaksi_item_batch')).single['nomor_batch_snapshot'], 'AWAL');
      expect(latin1.decode(printer.printedJobs.single.bytes), contains('3.000'));
      return;
    }
    if (titipan) {
      for (var n = 0; n < 2; n++) {
        await foto(kemasan);
        await tap(pilih);
        await tap(add);
      }
      expect(find.text('Subtotal · 3 item'), findsOneWidget);
      await tap(bayar);
      expect(find.text('Rp 15.750'), findsWidgets);
      await tap(simpan);
      expect(find.text('Transaksi Selesai'), findsOneWidget);
      await cekTitipan();
      return;
    }
    if (skenario == 'pembulatan') {
      await tap(bayar);
      expect(find.text('Rp 5.250'), findsWidgets);
      await pengaturan.savePengaturan((await pengaturan.getPengaturan()).copyWith(
        pembulatanTunaiKelipatan: 500,
      ));
      await tap(simpan);
      expect(find.textContaining('Tagihan berubah'), findsOneWidget);
      await tanpaNota();
      return;
    }
    await ubah(isi ? 3 : 6000);
    for (final batal in [true, false]) {
      if (manual) {
        await tap(find.text('Scan'));
      } else {
        await foto(kemasan);
        expect(find.textContaining(isi ? 'isi 3 Tablet' : 'Rp 6.000'), findsOneWidget);
        await tap(pilih);
        await tap(add);
      }
      expect(find.text('Harga atau isi berubah'), findsOneWidget);
      expect(find.textContaining(isi ? 'isi 2 Tablet' : 'Rp 5.250'), findsWidgets);
      expect(find.textContaining(isi ? 'isi 3 Tablet' : 'Rp 6.000'), findsWidgets);
      if (batal) {
        await tap(find.text('Batal'));
        expect(one, findsOneWidget);
        expect(find.text('Rp 5.250'), findsWidgets);
        await tanpaNota();
      } else {
        await tester.tap(setuju);
        await tester.tap(setuju, warnIfMissed: false);
        await tester.pumpAndSettle();
      }
    }
    final total = isi ? '10.500' : '12.000';
    expect(find.text('Subtotal · 2 item'), findsOneWidget);
    expect(find.text('Rp $total'), findsWidgets);
    await tap(bayar);
    await metode();
    expect(find.text('Rp $total'), findsWidgets);
    await ubah(isi ? 2 : 5500);
    await tap(simpan);
    expect(find.textContaining('Tagihan berubah'), findsOneWidget);
    await tanpaNota();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tap(bayar);
    await tap(find.text('Batal'));
    await tanpaNota();
    if (!manual) await ubah(isi ? 3 : 6000);
    await tap(bayar);
    if (manual) await tap(setuju);
    await metode();
    final akhir = manual ? '11.000' : total;
    expect(find.text('Rp $akhir'), findsWidgets);
    await tap(simpan);
    expect(find.text('Transaksi Selesai'), findsOneWidget);
    await tap(find.text('Cetak Struk Bluetooth'));
    final nota = (await db.db.query('transaksi')).single;
    expect(nota['metode_bayar'], qris ? 'qris' : 'tunai');
    expect(nota['total_bayar'], manual ? 11000 : isi ? 10500 : 12000);
    expect(nota['nominal_diterima'], nota['total_bayar']);
    final item = (await db.db.query('transaksi_item')).single;
    expect(item['harga_satuan'], manual ? 5500 : isi ? 5250 : 6000);
    expect(item['qty_dasar'], isi ? 6 : 2);
    final batch = (await db.db.query('transaksi_item_batch')).single;
    expect(batch['nomor_batch_snapshot'], 'AWAL');
    expect(batch['qty_dasar'], item['qty_dasar']);
    expect(latin1.decode(printer.printedJobs.single.bytes), contains(akhir));
    return;
  }
  await foto(nama);
  expect(find.byType(ListTile), findsNWidgets(2));
  expect(tester.widget<FilledButton>(add).onPressed, isNull);
  await tap(find.text('Batal'));
  expect(one, findsOneWidget);
  for (final id in ['RX', 'ED', 'A']) {
    await foto({'nieBpom': 'UJI$id', 'wajibResep': false, 'stok': 999});
    await tap(find.byKey(ValueKey('kemasan-u$id')));
    await tap(add);
    expect(find.textContaining(id == 'RX' ? 'tidak berwenang' : 'tidak cukup'), findsOneWidget);
    expect(one, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }
  await foto({'namaObat': 'Tidak Ada'});
  expect(find.textContaining('Kemasan tidak cocok'), findsOneWidget);
  for (final (error, pesan) in [
    ('key', 'Isi kunci'),
    ('offline', 'Koneksi gagal'),
    ('quota', 'Kuota gratis habis'),
    ('kosong', 'Foto tidak terbaca'),
  ]) {
    await foto({}, error: error);
    expect(find.textContaining(pesan), findsOneWidget);
    await tap(find.text('Kembali ke input manual'));
    expect(one, findsOneWidget);
  }
  final delayed = Completer<http.Response>();
  await foto(cocok, delayed: delayed);
  await tester.tap(find.text('Kembali ke input manual'));
  delayed.complete(response(cocok));
  await tester.pumpAndSettle();
  expect(one, findsOneWidget);
  await tester.enterText(find.widgetWithText(TextField, 'Cari obat'), 'UJI-B');
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
  expect(find.text('+ Tambah'), findsOneWidget);
  expect(await snapshot(), before);

  await foto({'nieBpom': 'UJIB'});
  await tap(find.byKey(const ValueKey('kemasan-uB')));
  final b = items.singleWhere((item) => item.obat.id == 'B');
  await obat.saveObat(
    obat: b.obat.copyWith(statusDijual: false),
    satuanList: b.satuanList,
  );
  await tap(add);
  expect(find.textContaining('Katalog berubah'), findsOneWidget);
  expect(one, findsOneWidget);
}
