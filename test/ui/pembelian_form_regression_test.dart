import 'dart:io';

import 'package:apotek_app/data/repositories/ai_review.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_detail_screen.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/services/gemini_foto_service.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/ui/screens/opname/stok_opname_list_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/pembelian_form_screen.dart';
import 'package:apotek_app/ui/screens/pembelian/surat_pesanan_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late PengaturanRepository pengaturanRepo;
  late StokOpnameRepository soRepo;
  final fixedToday = DateTime(2026, 12, 6, 10, 0);

  Directory? folder;

  void bindRepositories() {
    obatRepo = ObatRepository(appDb, clock: () => fixedToday);
    supplierRepo = SupplierRepository(appDb, clock: () => fixedToday);
    pembelianRepo = PembelianRepository(appDb, clock: () => fixedToday);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => fixedToday);
    soRepo = StokOpnameRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => fixedToday,
    );
  }

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    bindRepositories();
    folder = null;
  });

  tearDown(() async {
    await appDb.close();
    folder?.deleteSync(recursive: true);
  });

  Future<ObatWithSatuan> seedObat({
    required String id,
    required String sku,
    String? nie,
    required String nama,
    required GolonganObat golongan,
    required JenisSp jenisSp,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      nieBpom: nie,
      namaObat: nama,
      bentukSediaan: 'Tablet',
      kekuatan: '500 mg',
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: golongan.defaultWajibResep,
      lemariKhususNpp: golongan.isNpp,
      satuanDasar: 'Tablet',
      hargaJualDasar: 2000,
      hargaBeliReferensi: 1000,
      createdAt: fixedToday.toIso8601String(),
      updatedAt: fixedToday.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-tab',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: 2000,
      isSatuanJualDefault: true,
      isSatuanBeliDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  Future<void> runPhotoInvoice(WidgetTester tester, {
    required bool retryPosting,
    bool reopen = false,
    bool background = false,
    bool lintasTanggal = false,
  }) async {
    Future<void> connectFile() async {
      final old = appDb.db;
      await tester.runAsync(() async {
        await appDb.close();
        folder ??= Directory.systemTemp.createTempSync('faktur-');
        appDb = await AppDatabase.openAtPath(
          folder!.uri.resolve('uji.db').toFilePath(),
          factory: databaseFactoryFfiNoIsolate,
        );
      });
      expect(old.isOpen, isFalse);
      expect(appDb.db.isOpen, isTrue);
      bindRepositories();
    }

    if (reopen || background) await connectFile();
    tester.view.physicalSize = const Size(1100, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const nie = 'ABC1234567890A1';
    await supplierRepo.saveSupplier(const Supplier(id: 'sup', kodeSupplier: 'SUP-01',
      namaSupplier: 'PBF Sintetis', jenisPemasok: JenisPemasok.pbfResmi,
      noIzinPbf: 'PBF-UJI', createdAt: '2026-12-06T00:00:00Z', updatedAt: '2026-12-06T00:00:00Z'));
    final product = await seedObat(id: 'uji', sku: 'OBT-0067', nama: 'Produk Uji', nie: nie,
      golongan: GolonganObat.bebas, jenisSp: JenisSp.reguler);
    final apj = await obatRepo.reviewers.buatPengguna(nama: 'APJ Uji', peran: PeranPengguna.apj,
      nomorSipa: 'SIPA-UJI', pin: '123456', pinIterationsOverride: PinHasher.minIterations);
    var photoReads = 0;
    final draft = AiDraft.parse(AiDraftKind.faktur, {
      'supplierNama': 'PBF Sintetis', 'nomorFaktur': 'FV-1', 'tanggalFaktur': '2026-12-06',
      'jumlahBaris': '2', 'totalFaktur': '3999',
      'items': [for (final batch in ['A1', 'B2']) {
        'nieBpom': nie, 'kekuatan': '500 mg', 'bentukSediaan': 'Tablet', 'kemasan': 'Tablet',
        'nomorBatch': batch, 'qtyBeli': '2', 'qtyBonus': '1', 'hargaSatuan': '1000',
      }],
    }, captureId: 'sesi-A');
    if (lintasTanggal) {
      await pembelianRepo.saveDraftPembelian(
        supplierId: 'sup', nomorFaktur: 'FV-1', tanggalFakturInput: '2026-12-05',
        tanggalTerimaInput: '2026-12-06', items: [PembelianItemInput(
          obat: product.obat, satuan: product.satuanList.single, nomorBatch: 'C3',
          tanggalEdInput: '2030-01-01', qtyBeliInput: 2, hargaBeliSatuan: 1000,
        )],
      );
    }
    await tester.pumpWidget(MaterialApp(home: PembelianFormScreen(
      pembelianRepository: pembelianRepo, supplierRepository: supplierRepo,
      obatRepository: obatRepo, pengaturanRepository: pengaturanRepo,
      clock: () => fixedToday, readInvoice: () async {
        photoReads++;
        return draft;
      })));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tap(find.text('Isi dari foto faktur'));
    expect(find.text('Draf AI, belum diverifikasi'), findsOneWidget);
    await tap(find.text('Simpan Draft'));
    if (lintasTanggal) {
      await tap(find.text('Batal').last);
      expect(await appDb.db.query('pembelian'), hasLength(1));
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
    } else {
      expect(find.textContaining('Jumlah baris atau total berbeda'), findsOneWidget);
      expect(await appDb.db.query('pembelian'), isEmpty);
    }
    await tester.enterText(find.widgetWithText(TextField, 'Total tercetak (Rp)'), '4000');
    for (final n in [1, 2]) {
      await tap(find.textContaining('Pilih ED $n ·'));
      if (retryPosting || reopen || background) {
        for (var month = 0; month < 7; month++) {
          await tap(find.byTooltip('Next month'));
        }
        await tap(find.text('7'));
      }
      await tap(find.text('OK'));
    }
    Future<void> confirm(String action, String pin) async {
      await tap(find.text(action));
      if (lintasTanggal) await tap(find.text('Tanggal sudah sesuai'));
      expect(find.text('Batch 1: A1'), findsOneWidget);
      expect(find.text('Batch 2: B2'), findsOneWidget);
      final checks = find.descendant(of: find.byType(AlertDialog), matching: find.byType(CheckboxListTile));
      final count = checks.evaluate().length;
      expect(tester.widgetList<CheckboxListTile>(checks).every((tile) => tile.value == false), isTrue);
      expect(count, greaterThan(20));
      for (var i = 0; i < count - 1; i++) {
        await tap(checks.at(i));
      }
      await tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(DropdownButtonFormField<String>)));
      await tap(find.text('APJ Uji').last);
      await tester.enterText(find.widgetWithText(TextField, 'PIN apoteker'), pin);
      await tester.pumpAndSettle();
      final verify = find.widgetWithText(FilledButton, 'Verifikasi PIN');
      expect(tester.widget<FilledButton>(verify).onPressed, isNull);
      await tap(checks.last);
      await tap(verify);
    }

    if (lintasTanggal) {
      await confirm('Simpan Draft', '123456');
      expect(await appDb.db.query('pembelian'), hasLength(2));
      expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), hasLength(1));
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
      return;
    }

    Future<void> showDetail(String id) async {
      await tester.pumpWidget(MaterialApp(
        key: const ValueKey('detail-foto'),
        home: PembelianDetailScreen(
          pembelianId: id,
          pembelianRepository: pembelianRepo,
          supplierRepository: supplierRepo,
          obatRepository: obatRepo,
          pengaturanRepository: pengaturanRepo,
          clock: () => fixedToday,
        ),
      ));
      await tester.pumpAndSettle();
    }

    if (reopen || background) {
      await tap(find.textContaining('Fisik kemasan utuh'));
      await confirm('Simpan Draft', '123456');
      final id = (await appDb.db.query('pembelian')).single['id'] as String;
      final audit = (await appDb.db.query('audit_apotek',
          where: "aksi = 'verifikasi_foto'")).single;

      Future<void> restartDetail() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await connectFile();
        await showDetail(id);
      }

      if (background) {
        await showDetail(id);
        final state = tester.state(find.byType(PembelianDetailScreen));
        for (final event in [
          AppLifecycleState.inactive, AppLifecycleState.hidden,
          AppLifecycleState.paused, AppLifecycleState.hidden,
          AppLifecycleState.inactive, AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(event);
        }
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PembelianDetailScreen)), same(state));
      } else {
        await restartDetail();
      }
      expect(find.text('Draf AI, belum diverifikasi'), findsNothing);
      final saved = (await pembelianRepo.getPembelianDetail(id))!;
      expect(saved.pembelian.totalFaktur, 4000);
      expect(saved.pembelian.verifikasiFisikSesuai, isTrue);
      expect(saved.items.map((i) => i.nomorBatch), unorderedEquals(['A1', 'B2']));
      await expectLater(pembelianRepo.postingPembelian(id, aktorId: apj.id),
          throwsA(isA<AuthorizationException>()));
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
      expect(await appDb.db.query('audit_apotek',
          where: "aksi = 'posting_faktur_pbf'"), isEmpty);
      expect(audit['entitas_id'], id);
      expect(audit['aktor_id'], apj.id);
      await confirm('Posting ke Stok', '654321');
      expect(find.textContaining('PIN salah untuk APJ Uji'), findsOneWidget);
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
      expect(await appDb.db.query('audit_apotek', where: "aksi = 'posting_faktur_pbf'"), isEmpty);
      expect((await pembelianRepo.getPembelianDetail(id))!.pembelian.statusFaktur, StatusFaktur.draft);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await confirm('Posting ke Stok', '123456');

      Future<List<Map<String, Object?>>> balances() => appDb.db.rawQuery(
        'SELECT b.nomor_batch, SUM(m.efek_stok_aktif) AS saldo '
        'FROM mutasi_stok m JOIN batch_obat b ON m.batch_id = b.id '
        'GROUP BY b.nomor_batch ORDER BY b.nomor_batch',
      );
      final movements = await appDb.db.query('mutasi_stok', orderBy: 'id');
      expect(movements, hasLength(2));
      final logs = await appDb.db.query('audit_apotek', orderBy: 'id');
      expect(logs.where((l) => l['aksi'] == 'verifikasi_foto'), [audit]);
      expect(logs.where((l) => l['aksi'] == 'posting_faktur_pbf').single['aktor_id'], apj.id);
      final stock = await balances();
      expect(stock, [
        {'nomor_batch': 'A1', 'saldo': 3},
        {'nomor_batch': 'B2', 'saldo': 3},
      ]);
      expect(photoReads, 1);
      if (background) return;

      await restartDetail();
      expect(find.text('Posting ke Stok'), findsNothing);
      expect((await pembelianRepo.getPembelianDetail(id))!.pembelian.statusFaktur, StatusFaktur.diposting);
      await expectLater(pembelianRepo.postingPembelian(id, aktorId: apj.id),
          throwsA(isA<DomainValidationException>().having(
              (e) => e.message, 'status', contains('sudah diposting'))));
      expect(await appDb.db.query('audit_apotek', orderBy: 'id'), logs);
      expect(await appDb.db.query('mutasi_stok', orderBy: 'id'), movements);
      expect(await balances(), stock);
      return;
    }

    if (retryPosting) {
      final item = find.textContaining('Batch A1 | ED');
      await tap(item);
      final qty = find.widgetWithText(TextField, 'Qty Beli');
      expect(tester.widget<TextField>(qty).controller!.text, '2');
      await tester.enterText(qty, '3');
      await tap(find.text('Batal'));
      await tap(item);
      expect(tester.widget<TextField>(qty).controller!.text, '2');
      await tap(find.text('Batal'));

      final form = tester.state(find.byType(PembelianFormScreen));
      await confirm('Posting ke Stok', '123456');
      expect(find.textContaining('Checklist verifikasi fisik'), findsOneWidget);
      final id = (await appDb.db.query('pembelian')).single['id'] as String;
      final audit = (await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'")).single;
      expect(audit['entitas_id'], id);
      expect((await pembelianRepo.getPembelianDetail(id))!.pembelian.statusFaktur, StatusFaktur.draft);
      expect(await appDb.db.query('mutasi_stok'), isEmpty);
      expect(tester.state(find.byType(PembelianFormScreen)), same(form));
      await tap(find.textContaining('Fisik kemasan utuh'));
      await confirm('Posting ke Stok', '123456');
      expect((await appDb.db.query('pembelian')).single['id'], id);
      final posted = (await pembelianRepo.getPembelianDetail(id))!.pembelian;
      expect(posted.statusFaktur, StatusFaktur.diposting);
      expect(posted.totalFaktur, 4000);
      expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), [audit]);
      expect(await appDb.db.query('audit_apotek', where: "aksi = 'posting_faktur_pbf'"), hasLength(1));
      expect(await appDb.db.query('mutasi_stok'), hasLength(2));
      return;
    }

    await confirm('Simpan Draft', '654321');
    expect(find.textContaining('PIN salah untuk APJ Uji'), findsOneWidget);
    expect(await appDb.db.query('pembelian'), isEmpty);
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), isEmpty);
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    await confirm('Simpan Draft', '123456');
    final header = (await appDb.db.query('pembelian')).single;
    expect(header['total_faktur'], 4000);
    final audit = (await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'")).single;
    expect(audit['aktor_id'], apj.id);
    expect(audit['detail_json'], contains('3999'));
    expect(audit['detail_json'], contains('4000'));
    expect(await pembelianRepo.matchPhoto('sup', 'FV-1', '2026-12-05'), contains('tanggal berbeda'));
    expect(await pembelianRepo.matchPhoto('sup', 'FV-1', '2026-12-06'), 'Faktur sudah ada.');
    Future<PembelianDetail> attempt(String number, AiReview? review) =>
        pembelianRepo.saveDraftPembelian(
          photoSource: draft,
          review: review,
          supplierId: 'sup',
          nomorFaktur: number,
          tanggalFakturInput: number == 'FV-1' ? '2026-12-06' : '2026-12-05',
          tanggalTerimaInput: '2026-12-06',
          items: [PembelianItemInput(
            obat: product.obat, satuan: product.satuanList.single, nomorBatch: 'C3',
            tanggalEdInput: '2030-01-01', qtyBeliInput: 2, hargaBeliSatuan: 1000,
          )],
        );
    await expectLater(attempt('FV-2', null), throwsA(isA<AuthorizationException>()));
    final access = await obatRepo.reviewers.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
    final review = AiReview(access, draft, const {'Jumlah baris': '2', 'Total cetak': '4000'});
    expect(identical(review.source, draft), isFalse);
    for (final wrong in [
      AiReview(access, draft, const {}),
      AiReview(access, AiDraft(draft.fields, draft.items, captureId: 'sesi-B'), review.checked),
      AiReview(access, AiDraft(draft.fields, draft.items.reversed.toList(), captureId: draft.captureId), review.checked),
      AiReview(access, AiDraft({...draft.fields, 'totalFaktur': '4000'}, draft.items,
          captureId: draft.captureId), review.checked),
    ]) {
      await expectLater(attempt('FV-2', wrong), throwsA(isA<AuthorizationException>()));
    }
    await expectLater(attempt('FV-1', review), throwsA(isA<DomainValidationException>()
        .having((e) => e.message, 'duplikat tiga unsur', contains('sudah terdaftar aktif'))));
    await expectLater(attempt('FV-2', review), throwsA(isA<DomainValidationException>()
        .having((e) => e.message, 'baris hilang', contains('Jumlah baris atau total berbeda'))));
    expect(await appDb.db.query('pembelian'), hasLength(1));
    expect(await appDb.db.query('pembelian_item'), hasLength(2));
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), [audit]);
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    final id = header['id'] as String;
    await appDb.db.update('pembelian', {'total_faktur': 3999, 'verifikasi_fisik_sesuai': 1});
    await expectLater(pembelianRepo.postingPembelian(id), throwsA(isA<DomainValidationException>()
      .having((e) => e.message, 'alasan', contains('Jumlah baris atau total berbeda'))));
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    await appDb.db.update('pembelian', {'total_faktur': 4000});
    await expectLater(pembelianRepo.postingPembelian(id), throwsA(isA<DomainValidationException>()
      .having((e) => e.message, 'alasan', contains('ED dekat'))));
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    await appDb.db.update('pembelian_item', {'konfirmasi_ed_dekat': 1});
    await expectLater(pembelianRepo.postingPembelian(id, aktorId: apj.id), throwsA(isA<AuthorizationException>()));
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    await showDetail(id);
    await confirm('Posting ke Stok', '654321');
    expect(find.textContaining('PIN salah untuk APJ Uji'), findsOneWidget);
    expect(await appDb.db.query('mutasi_stok'), isEmpty);
    expect((await pembelianRepo.getPembelianDetail(id))!.pembelian.statusFaktur, StatusFaktur.draft);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await confirm('Posting ke Stok', '123456');
    expect((await pembelianRepo.getPembelianDetail(id))!.pembelian.statusFaktur, StatusFaktur.diposting);
    expect((await obatRepo.reviewers.getPenggunaById(apj.id))!.pinFailedCount, 0);
    expect(await appDb.db.query('audit_apotek', where: "aksi = 'posting_faktur_pbf' AND aktor_id = ?", whereArgs: [apj.id]), hasLength(1));
    expect(await appDb.db.query('mutasi_stok'), hasLength(2));
  }

  testWidgets('SQLite berkas: buka ulang draf dan tolak posting kedua setelah koneksi baru',
      (tester) => runPhotoInvoice(tester, retryPosting: false, reopen: true));
  testWidgets('SQLite berkas: kembali dari latar pada detail tetap perlu konfirmasi dan PIN',
      (tester) => runPhotoInvoice(tester, retryPosting: false, background: true));

  testWidgets('Foto faktur: nomor sama beda tanggal perlu persetujuan',
      (tester) => runPhotoInvoice(tester, retryPosting: false, lintasTanggal: true));
  testWidgets('Foto faktur: koreksi, ED, konfirmasi per baris, duplikat dan kontrol sebelum mutasi',
      (tester) => runPhotoInvoice(tester, retryPosting: false));
  testWidgets('Foto faktur: Batal menjaga jumlah dan ulang posting di formulir yang sama setelah cek fisik',
      (tester) => runPhotoInvoice(tester, retryPosting: true));

  group('Regresi UI PR #3 (Lockout UNIQUE Form Faktur/SP, Filter Obat SP Terkendali, & SO Pilih Obat > 25)', () {
    for (final lintas in [false, true]) {
    testWidgets(
      lintas ? 'Manual: konfirmasi tanggal berbeda sebelum simpan' :
      'Regresi QA #4a: PembelianFormScreen submit gagal validasi pertama lalu retry sukses tanpa lockout UNIQUE',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await supplierRepo.saveSupplier(
          const Supplier(
            id: 'sup-ui-1',
            kodeSupplier: 'SUP-UI01',
            namaSupplier: 'PBF Uji Form',
            jenisPemasok: JenisPemasok.pbfResmi,
            noIzinPbf: 'PBF-UI-01',
            createdAt: '2026-12-06T00:00:00Z',
            updatedAt: '2026-12-06T00:00:00Z',
          ),
        );
        final produk = await seedObat(
          id: 'o-ui-1',
          sku: 'OBT-UI01',
          nama: 'Paracetamol Uji Form',
          golongan: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
        );

        if (lintas) {
          await pembelianRepo.saveDraftPembelian(
            supplierId: 'sup-ui-1', nomorFaktur: 'FAK-RETRY-001',
            tanggalFakturInput: '2026-12-05', tanggalTerimaInput: '2026-12-06',
            items: [PembelianItemInput(obat: produk.obat, satuan: produk.satuanList.single,
              nomorBatch: 'LAMA', tanggalEdInput: '12/2028', qtyBeliInput: 2, hargaBeliSatuan: 1000)],
          );
        }
        await tester.pumpWidget(
          MaterialApp(
            home: PembelianFormScreen(
              pembelianRepository: pembelianRepo,
              supplierRepository: supplierRepo,
              obatRepository: obatRepo,
              pengaturanRepository: pengaturanRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final antrean = await appDb.db.query('sync_outbox', orderBy: 'id');
        await tester.tap(find.text('Isi dari foto faktur'));
        await tester.pumpAndSettle();
        expect(find.text(GeminiFotoService.blokir), findsOneWidget);
        final manual = find.text('Kembali ke input manual');
        await tester.ensureVisible(manual);
        await tester.tap(manual);
        await tester.pumpAndSettle();
        expect(await appDb.db.query('sync_outbox', orderBy: 'id'), antrean);
        expect(await appDb.db.query('audit_apotek', where: "aksi = 'verifikasi_foto'"), isEmpty);

        // Isi nomor faktur.
        final fakturField = find.widgetWithText(TextField, 'Nomor Faktur PBF *');
        await tester.enterText(fakturField, 'FAK-RETRY-001');
        await tester.pumpAndSettle();

        // Tambah 1 item via dialog.
        final tambahItemBtn = find.text('Tambah Item');
        await tester.scrollUntilVisible(
          tambahItemBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(tambahItemBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, 'No. Batch *'),
          'B-UI-01',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'ED (MM/YYYY / ISO) *'),
          '12/2028',
        );
        await tester.tap(find.text('Tambahkan'));
        await tester.pumpAndSettle();

        if (lintas) {
          await tester.tap(find.text('Simpan Draft'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Batal').last);
          await tester.pumpAndSettle();
          expect(await appDb.db.query('pembelian'), hasLength(1));
          await tester.tap(find.text('Simpan Draft'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Tanggal sudah sesuai'));
          await tester.pumpAndSettle();
          expect(await appDb.db.query('pembelian'), hasLength(2));
          expect(await appDb.db.query('mutasi_stok'), isEmpty);
          return;
        }

        // Percobaan 1: tekan Posting ke Stok TANPA centang verifikasi fisik -> gagal validasi (draft tersimpan).
        await tester.tap(find.text('Posting ke Stok'));
        await tester.pumpAndSettle();
        expect(find.textContaining('verifikasi fisik'), findsOneWidget);
        expect(find.text('Ubah Draft Faktur PBF'), findsOneWidget);

        // Centang verifikasi fisik lalu tekan Posting ke Stok lagi -> sukses tanpa error UNIQUE.
        final verifikasiCheckbox = find.textContaining('Fisik kemasan utuh');
        await tester.scrollUntilVisible(
          verifikasiCheckbox,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(verifikasiCheckbox);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Posting ke Stok'));
        await tester.pumpAndSettle();

        final list = await pembelianRepo.listPembelian();
        expect(list.length, 1);
        expect(list.single.pembelian.nomorFaktur, 'FAK-RETRY-001');
        expect(list.single.pembelian.statusFaktur, StatusFaktur.diposting);
      },
    );

    }
    testWidgets(
      'Regresi QA #4b: SuratPesananFormScreen SP OOT gagal tanpa APJ/SIPA lalu retry sukses tanpa lockout UNIQUE',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await supplierRepo.saveSupplier(
          const Supplier(
            id: 'sup-sp-ui',
            kodeSupplier: 'SUP-SP01',
            namaSupplier: 'PBF Uji SP',
            jenisPemasok: JenisPemasok.pbfResmi,
            noIzinPbf: 'PBF-SP-01',
            createdAt: '2026-12-06T00:00:00Z',
            updatedAt: '2026-12-06T00:00:00Z',
          ),
        );
        await seedObat(
          id: 'o-oot-ui',
          sku: 'OBT-OOT1',
          nama: 'Tramadol Uji SP',
          golongan: GolonganObat.keras,
          jenisSp: JenisSp.oot,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: SuratPesananFormScreen(
              pembelianRepository: pembelianRepo,
              supplierRepository: supplierRepo,
              obatRepository: obatRepo,
              pengaturanRepository: pengaturanRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ganti Jenis SP ke OOT.
        await tester.tap(find.byType(DropdownButtonFormField<JenisSp>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(JenisSp.oot.label).last);
        await tester.pumpAndSettle();

        // Kosongkan APJ & SIPA jika ada pre-fill.
        await tester.enterText(
          find.widgetWithText(TextField, 'Nama Apoteker *'),
          '',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Nomor SIPA *'),
          '',
        );

        // Tambah 1 item OOT.
        final tambahItemBtn = find.text('Tambah Item');
        await tester.scrollUntilVisible(
          tambahItemBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(tambahItemBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tambahkan'));
        await tester.pumpAndSettle();

        // Percobaan 1: Simpan & Kirim SP tanpa APJ/SIPA -> gagal validasi (draft tersimpan).
        await tester.tap(find.text('Simpan & Kirim SP'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Nama Apoteker dan Nomor SIPA'), findsOneWidget);
        expect(find.text('Ubah Draft SP'), findsOneWidget);

        // Isi APJ & SIPA -> klik Simpan & Kirim SP lagi -> sukses tanpa error UNIQUE.
        await tester.enterText(
          find.widgetWithText(TextField, 'Nama Apoteker *'),
          'apt. Dian',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Nomor SIPA *'),
          'SIPA-UI-01',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Simpan & Kirim SP'));
        await tester.pumpAndSettle();

        final sps = await pembelianRepo.listSuratPesanan();
        expect(sps.length, 1);
        expect(sps.single.suratPesanan.statusSp, StatusSp.dikirim);
        expect(sps.single.suratPesanan.namaApoteker, 'apt. Dian');
      },
    );

    testWidgets(
      'Regresi QA #2 UI: PembelianFormScreen membatasi dropdown obat ke item pada SP Terkendali tertaut',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pbfNar = await supplierRepo.saveSupplier(
          const Supplier(
            id: 'sup-nar-ui',
            kodeSupplier: 'SUP-NARU',
            namaSupplier: 'PBF Narkotika UI',
            jenisPemasok: JenisPemasok.pbfNarkotika,
            noIzinPbf: 'PBF-NAR-U',
            noIzinKhususNarkotika: 'KHUSUS-U',
            createdAt: '2026-12-06T00:00:00Z',
            updatedAt: '2026-12-06T00:00:00Z',
          ),
        );
        final kodein = await seedObat(
          id: 'o-kod-ui',
          sku: 'OBT-KOD1',
          nama: 'Kodein UI 10 mg',
          golongan: GolonganObat.narkotika,
          jenisSp: JenisSp.narkotika,
        );
        await seedObat(
          id: 'o-mor-ui',
          sku: 'OBT-MOR1',
          nama: 'Morfin UI 10 mg',
          golongan: GolonganObat.narkotika,
          jenisSp: JenisSp.narkotika,
        );

        final spDraft = await pembelianRepo.saveDraftSuratPesanan(
          nomorSp: 'SP-NAR-UI-01',
          jenisSp: JenisSp.narkotika,
          supplierId: pbfNar.id,
          tanggalSpInput: '2026-12-06',
          namaApoteker: 'apt. Dian',
          nomorSipa: 'SIPA-NAR-UI',
          items: <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: kodein.obat,
              satuan: kodein.satuanList.first,
              qtyPesanInput: 10,
            ),
          ],
        );
        final spSent = await pembelianRepo.kirimSuratPesanan(
          spDraft.suratPesanan.id,
          namaApoteker: 'apt. Uji',
          nomorSipa: 'SIPA-UJI-01',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PembelianFormScreen(
              pembelianRepository: pembelianRepo,
              supplierRepository: supplierRepo,
              obatRepository: obatRepo,
              pengaturanRepository: pengaturanRepo,
              initialSp: spSent,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tambahItemBtn = find.text('Tambah Item');
        await tester.scrollUntilVisible(
          tambahItemBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(tambahItemBtn);
        await tester.pumpAndSettle();

        // Buka dropdown Obat di dalam AlertDialog: hanya Kodein UI 10 mg yang boleh tampil, bukan Morfin UI 10 mg.
        await tester.tap(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(DropdownButtonFormField<String>),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Kodein UI 10 mg'), findsWidgets);
        expect(find.textContaining('Morfin UI 10 mg'), findsNothing);
      },
    );

    testWidgets(
      'Non-blocking: SO Pilih Obat di StokOpnameListScreen menampilkan & mencari obat ke-30 tanpa batas 25',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 2.625;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (var i = 1; i <= 30; i++) {
          final pad = i.toString().padLeft(2, '0');
          await seedObat(
            id: 'o-so-$pad',
            sku: 'OBT-$pad',
            nama: 'Obat Daftar $pad',
            golongan: GolonganObat.bebas,
            jenisSp: JenisSp.reguler,
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            home: StokOpnameListScreen(
              stokOpnameRepository: soRepo,
              obatRepository: obatRepo,
              clock: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mulai Opname'));
        await tester.pumpAndSettle();

        // Pilih mode SO Pilih Obat dari dropdown.
        await tester.tap(find.byType(DropdownButtonFormField<ModeOpname>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(ModeOpname.parsialPilih.label).last);
        await tester.pumpAndSettle();

        // Cari obat ke-30 lewat kotak pencarian -> ditemukan dan bisa dicentang.
        await tester.enterText(
          find.byWidgetPredicate(
            (w) =>
                w is TextField &&
                w.decoration?.hintText == 'Cari nama / SKU / zat aktif...',
          ),
          'Obat Daftar 30',
        );
        await tester.pumpAndSettle();

        final obat30Tile = find.widgetWithText(
          CheckboxListTile,
          'Obat Daftar 30',
        );
        expect(obat30Tile, findsOneWidget);
        await tester.tap(obat30Tile);
        await tester.pumpAndSettle();
        expect(find.text('Pilih Obat (1 dipilih):'), findsOneWidget);
      },
    );
  });
}
