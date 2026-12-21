import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'dart:io';

import 'package:apotek_app/ui/screens/kasir_screen.dart';
import 'package:apotek_app/ui/screens/resep/resep_list_screen.dart';
import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/resep_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/kepatuhan_evaluator.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/thermal_printer_service.dart';
import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/ui/screens/keuangan/keuangan_hub_screen.dart';
import 'package:apotek_app/ui/screens/kasir_checkout_screen.dart';
import 'package:apotek_app/ui/screens/resep/resep_detail_screen.dart';
import 'package:apotek_app/ui/screens/resep/resep_form_screen.dart';
import 'package:apotek_app/ui/screens/shift/shift_hub_screen.dart';
import 'package:apotek_app/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PenggunaRepository penggunaRepo;
  late PengaturanRepository pengaturanRepo;
  late ResepRepository resepRepo;
  late ShiftRepository shiftRepo;
  late TransaksiRepository trxRepo;
  late KeuanganRepository keuanganRepo;
  final now = DateTime(2026, 12, 6, 10, 0);
  const pin = '123456';

  void hubungkan(AppDatabase db) {
    appDb = db;
    obatRepo = ObatRepository(appDb, clock: () => now);
    stokRepo = StokRepository(appDb, clock: () => now);
    penggunaRepo = PenggunaRepository(appDb, clock: () => now);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
    resepRepo = ResepRepository(appDb, clock: () => now);
    shiftRepo = ShiftRepository(
      appDb,
      penggunaRepository: penggunaRepo,
      clock: () => now,
    );
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => now,
    );
    keuanganRepo = KeuanganRepository(appDb, clock: () => now);
  }

  setUp(() async {
    hubungkan(await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate));
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<Pengguna> buatApj({String nama = 'Apt. Nadia Widget'}) {
    return penggunaRepo.buatPengguna(
      nama: nama,
      peran: PeranPengguna.apj,
      pin: pin,
      nomorSipa: 'SIPA-WIDGET-1',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
  }

  Future<ObatWithSatuan> buatObatDenganStok({
    required String idSuffix,
    required String nama,
    GolonganObat golongan = GolonganObat.bebas,
    bool wajibResep = false,
    int qtyStok = 20,
    int hargaJual = 1000,
  }) async {
    final obat = Obat(
      id: 'obat-$idSuffix',
      kodeSku: 'OBT-${idSuffix.toUpperCase()}',
      namaObat: nama,
      golonganObat: golongan,
      jenisSp: JenisSp.reguler,
      wajibResep: wajibResep,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: 500,
      createdAt: '2026-12-01T00:00:00Z',
      updatedAt: '2026-12-01T00:00:00Z',
    );
    final satuan = SatuanObat(
      id: 'obat-$idSuffix-s1',
      obatId: 'obat-$idSuffix',
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaJual,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
    if (qtyStok > 0) {
      await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-$idSuffix',
        tanggalEdInput: '12/2028',
        satuan: satuan,
        qtyInput: qtyStok,
        hargaBeliSatuanInput: 500,
      );
    }
    return (await obatRepo.getObatWithSatuan(obat.id))!;
  }

  Future<String> siapkanDraftResepRacikan(Pengguna apj) async {
    final draft = await resepRepo.simpanDraftResep(
      tanggalResepInput: '2026-12-05',
      jenisResep: JenisResep.racikan,
      namaPasien: 'Pasien Widget Racik',
      namaDokter: 'dr. Widget',
      items: const <ResepItemInput>[
        ResepItemInput(
          obatId: 'obat-wdg-racik',
          satuanId: 'obat-wdg-racik-s1',
          qtyInput: 6,
          aturanPakai: '3x sehari 1 bungkus',
          signa: '3x1',
          isRacikan: true,
        ),
      ],
      aktorId: apj.id,
    );
    return draft.resep.id;
  }

  // =======================================================================
  // #22a — Form resep
  // =======================================================================
  Future<Resep> simpanSampaiPenanda(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await buatApj();
    await buatObatDenganStok(
      idSuffix: 'wdg-form',
      nama: 'Paracetamol Widget Form (Uji)',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(ctx).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ResepFormScreen(
                      resepRepository: resepRepo,
                      obatRepository: obatRepo,
                      penggunaRepository: penggunaRepo,
                      clock: () => now,
                    ),
                  ),
                ),
                child: const Text('Buka Form Resep'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Buka Form Resep'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('resep_tanggal_field')),
      '2026-12-07',
    );
    await tester.enterText(
      find.byKey(const Key('resep_nama_pasien_field')),
      'Pasien Widget Form',
    );
    await tester.enterText(
      find.byKey(const Key('resep_nama_dokter_field')),
      'dr. Widget Form',
    );

    await tester.tap(find.byKey(const Key('resep_tambah_item_btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('resep_item_qty_field')),
      '1',
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'Tambahkan'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Simpan Draft Resep'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('resep_form_error_banner')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Tanggal resep tidak boleh melebihi tanggal hari ini'),
      findsOneWidget,
    );
    expect(await resepRepo.listResep(), isEmpty);

    await tester.enterText(
      find.byKey(const Key('resep_tanggal_field')),
      '2026-12-05',
    );
    await tester.tap(find.text('Simpan Draft Resep'));
    await tester.pumpAndSettle();

    final daftar = await resepRepo.listResep();
    expect(daftar, hasLength(1));
    expect(daftar.single.nomorResep, startsWith('RSP'));
    expect(daftar.single.status, StatusResep.draft);
    expect(daftar.single.namaPasien, 'Pasien Widget Form');
    expect(find.text(daftar.single.nomorResep), findsOneWidget);
    expect(find.textContaining('penanda penerimaan yang menyertai resep asli'), findsOneWidget);
    expect(find.text('Simpan Draft Resep'), findsNothing);
    return daftar.single;
  }

  Future<void> isiBukti(WidgetTester tester, String nomor) async {
    expect(find.text(nomor), findsNothing);
    await tester.enterText(find.byKey(const Key('rsp-penanda')), nomor);
    await tester.enterText(find.byKey(const Key('rsp-pin')), pin);
    await tester.tap(find.byKey(const Key('rsp-konfirmasi')));
    await tester.pumpAndSettle();
  }

  testWidgets('Form resep: tolak tanggal masa depan lalu simpan draft RSP',
      (tester) async {
    final tersimpan = await simpanSampaiPenanda(tester);
    await tester.tap(find.text('RSP sudah dicatat'));
    await tester.pumpAndSettle();
    await isiBukti(tester, tersimpan.nomorResep);
    expect(await resepRepo.sudahDicatat((await resepRepo.listResep()).single), isTrue);
    expect(find.text('Buka Form Resep'), findsOneWidget);
    expect((await resepRepo.listResep()).single.id, tersimpan.id);
  });

  for (final senama in [false, true]) {
    testWidgets('Interupsi sebelum catat RSP, buka ulang SQLite dan serahkan, senama=$senama',
        (tester) async {
      final folder = Directory.systemTemp.createTempSync('uji-rsp-');
      addTearDown(() => folder.deleteSync(recursive: true));
      Future<void> bukaUlang() async {
        await tester.runAsync(() async {
          await appDb.close();
          hubungkan(await AppDatabase.openAtPath(
            '${folder.path}/uji.db',
            factory: databaseFactoryFfiNoIsolate,
          ));
        });
      }

      await bukaUlang();
      final awal = await simpanSampaiPenanda(tester);
      final item = (await resepRepo.getResepDetail(awal.id))!.items.single.item;
      final apj = (await penggunaRepo.listPengguna()).single.id;
      Resep? kedua;
      if (senama) {
        final draf = await resepRepo.simpanDraftResep(
          tanggalResepInput: awal.tanggalResep, jenisResep: awal.jenisResep,
          namaPasien: awal.namaPasien, namaDokter: awal.namaDokter, aktorId: apj,
          items: [ResepItemInput(obatId: item.obatId, satuanId: item.satuanId,
              qtyInput: item.qtyInput, signa: item.signa, aturanPakai: item.aturanPakai)],
        );
        await resepRepo.konfirmasiRsp(
          versiDiperiksa: (await resepRepo.getResepDetail(draf.resep.id))!.versiDiperiksa,
          resepId: draf.resep.id,
            nomorPenanda: draf.resep.nomorResep, apotekerId: apj, pin: pin);
        kedua = (await resepRepo.getResepDetail(draf.resep.id))!.resep;
        expect(await resepRepo.sudahDicatat(kedua), isTrue);
        expect(kedua.nomorResep, isNot(awal.nomorResep));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await bukaUlang();
      final daftarAwal = await resepRepo.listResep();
      expect(daftarAwal, hasLength(senama ? 2 : 1));
      final pulih = daftarAwal.singleWhere((r) => r.id == awal.id);
      expect(pulih.id, awal.id);
      expect(pulih.nomorResep, awal.nomorResep);
      expect(pulih.status, StatusResep.draft);
      expect((await resepRepo.getResepDetail(pulih.id))!.items.single.item.id, item.id);
      expect(await appDb.db.query('transaksi'), isEmpty);
      await shiftRepo.bukaShift(penggunaId: apj, modalAwal: 0);
      Future<void> skrining(String id) async {
        await resepRepo.simpanSkriningResep(
          versiDiperiksa: (await resepRepo.getResepDetail(id))!.versiDiperiksa,
          resepId: id, administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.terskrin, apotekerId: apj,
        );
      }

      final ditolak = throwsA(isA<DomainValidationException>());
      await expectLater(skrining(pulih.id), ditolak);
      expect((await resepRepo.getResepDetail(awal.id))!.resep.status, StatusResep.draft);
      if (kedua != null) {
        await expectLater(resepRepo.konfirmasiRsp(
          versiDiperiksa: (await resepRepo.getResepDetail(awal.id))!.versiDiperiksa,
          resepId: awal.id,
            nomorPenanda: kedua.nomorResep, apotekerId: apj, pin: pin), ditolak);
        await appDb.db.update('resep', {'catatan': kedua.catatan},
            where: 'id = ?', whereArgs: [awal.id]);
        await expectLater(skrining(awal.id), ditolak);
        await skrining(kedua.id);
      }
      await appDb.db.update('resep', {'status': 'terskrin', 'catatan': '[RSP tercatat palsu]'},
          where: 'id = ?', whereArgs: [awal.id]);
      await bukaUlang();
      await expectLater(resepRepo.validasiSiapSerahKeKasir(pulih.id), ditolak);
      Future<void> catat(String nomor) async => resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(pulih.id))!.versiDiperiksa,
        resepId: pulih.id, nomorPenanda: nomor, apotekerId: apj, pin: pin,
      );
      await expectLater(catat('RSP-salah'), ditolak);
      await appDb.db.execute('''CREATE TRIGGER gagal_rsp BEFORE UPDATE OF catatan ON resep
        BEGIN SELECT RAISE(ABORT, 'gagal'); END''');
      await expectLater(catat(pulih.nomorResep), throwsA(anything));
      await appDb.db.execute('DROP TRIGGER gagal_rsp');
      Future<List<Map<String, Object?>>> bukti() => appDb.db.query(
        'audit_apotek', where: "aksi = 'konfirmasi_rsp' AND entitas_id = ?", whereArgs: [pulih.id],
      );
      expect(await bukti(), isEmpty);
      await expectLater(resepRepo.validasiSiapSerahKeKasir(pulih.id), ditolak);
      await catat(pulih.nomorResep);
      await catat(pulih.nomorResep);
      expect((await bukti()).single['aktor_id'], apj);
      await skrining(pulih.id);
      await bukaUlang();
      expect((await resepRepo.validasiSiapSerahKeKasir(pulih.id)).resep.catatan,
          startsWith('[RSP tercatat palsu]'));
      final pending = ValueNotifier<ResepDetail?>(null);
      addTearDown(pending.dispose);
      final printer = FakeThermalPrinterService();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(MaterialApp(home: ResepListScreen(
        resepRepository: resepRepo, obatRepository: obatRepo, stokRepository: stokRepo,
        penggunaRepository: penggunaRepo, pengaturanRepository: pengaturanRepo,
        shiftRepository: shiftRepo, clock: () => now,
        onSerahkanKeKasir: (id) => pending.value = id,
      )));
      await tester.pumpAndSettle();
      expect(find.text('RSP sudah dicatat'), findsNothing);
      await tap(find.text(awal.nomorResep));
      Future<void> verifikasi() async {
        final sumber = find.byKey(const Key('nomor-sumber'));
        final sesuai = find.byKey(const Key('identitas-sesuai'));
        if (senama) {
          final periksa = find.byKey(const Key('periksa-rsp'));
          await tap(periksa);
          expect(find.text('Masukkan RSP dari penanda penerimaan'), findsOneWidget);
          expect(sesuai, findsNothing);
          expect(pending.value, isNull);
          expect(await appDb.db.query('transaksi'), isEmpty);
          expect((await resepRepo.getResepDetail(awal.id))!.resep.status, StatusResep.terskrin);
          await tester.enterText(sumber, awal.nomorResep);
          await tap(periksa);
        }
        expect(sumber, findsNothing);
        expect(find.textContaining('Nomor penerimaan: ${awal.nomorResep}'), findsOneWidget);
        await tap(sesuai);
      }

      await tap(find.byKey(const Key('resep_serahkan_kasir_btn')));
      await verifikasi();
      expect(pending.value?.resep.id, awal.id);
      final terpilih = pending.value;
      pending.value = null;
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: KasirScreen(
        obatRepository: obatRepo, stokRepository: stokRepo, penggunaRepository: penggunaRepo,
        shiftRepository: shiftRepo, pengaturanRepository: pengaturanRepo,
        transaksiRepository: trxRepo, resepRepository: resepRepo,
        pendingResepIdNotifier: pending, thermalPrinterService: printer, clock: () => now,
      )));
      await tester.pumpAndSettle();
      pending.value = terpilih;
      await tester.pumpAndSettle();
      await tap(find.byKey(const Key('kasir_bayar')));
      await tap(find.byKey(const Key('konfirmasi-resep')));
      await tap(find.byKey(const Key('bayar_simpan')));
      await verifikasi();
      expect(find.text('Transaksi Selesai'), findsOneWidget);
      expect((await appDb.db.query('transaksi')).single['resep_id'], awal.id);
      final daftar = await resepRepo.listResep();
      expect(daftar, hasLength(senama ? 2 : 1));
      expect(daftar.singleWhere((r) => r.status == StatusResep.diserahkan).id, awal.id);
      expect(daftar.where((r) => r.status == StatusResep.terskrin), hasLength(senama ? 1 : 0));
    });
  }

  // =======================================================================
  // #22b — Skrining & peracikan di detail resep
  // =======================================================================
  testWidgets('Detail resep: skrining terskrin, peracikan, tolak jumlah 0',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final apj = await buatApj();
    await buatObatDenganStok(
      idSuffix: 'wdg-racik',
      nama: 'Amoxicillin Widget Racik (Uji)',
      golongan: GolonganObat.keras,
      wajibResep: true,
    );
    final resepId = await siapkanDraftResepRacikan(apj);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: ResepDetailScreen(
          resepId: resepId,
          resepRepository: resepRepo,
          obatRepository: obatRepo,
          stokRepository: stokRepo,
          penggunaRepository: penggunaRepo,
          pengaturanRepository: pengaturanRepo,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pulihkan-rsp')));
    await tester.pumpAndSettle();
    await isiBukti(tester, (await resepRepo.listResep()).single.nomorResep);

    // Skrining 3 aspek: draft baru default 'Belum Diskrining', jadi tiap
    // aspek harus diubah ke 'Sesuai' sebelum status boleh menjadi Terskrin.
    for (final prefix in <String>['admin', 'farm', 'klin']) {
      final dropdown =
          find.byKey(ValueKey<String>('skr_${prefix}_belum')).last;
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sesuai').last);
      await tester.pumpAndSettle();
    }

    await tester.ensureVisible(
      find.byKey(const Key('resep_simpan_terskrin_btn')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('resep_simpan_terskrin_btn')));
    await tester.pumpAndSettle();

    var detail = await resepRepo.getResepDetail(resepId);
    expect(detail!.resep.status, StatusResep.terskrin);
    await tester.scrollUntilVisible(
      find.textContaining('Skrining 3 aspek selesai'),
      -400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.textContaining('Skrining 3 aspek selesai'),
      findsOneWidget,
    );

    // Peracikan: validasi jumlah 0 ditolak di dialog.
    await tester.scrollUntilVisible(
      find.byKey(Key('racik_btn_${detail.items.first.item.id}')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('racik_btn_${detail.items.first.item.id}')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Pratinjau BUD: 2027-06-04'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('racikan_jumlah_field')),
      '0',
    );
    await tester.tap(find.byKey(const Key('racikan_simpan_btn')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Jumlah sediaan racikan harus lebih besar dari 0'),
      findsOneWidget,
    );
    expect(
      (await resepRepo.getResepDetail(resepId))!.items.first.racikan,
      isNull,
    );

    // Perbaiki jumlah lalu simpan peracikan.
    await tester.enterText(
      find.byKey(const Key('racikan_jumlah_field')),
      '10',
    );
    await tester.tap(find.byKey(const Key('racikan_simpan_btn')));
    await tester.pumpAndSettle();

    detail = await resepRepo.getResepDetail(resepId);
    final rac = detail!.items.first.racikan;
    expect(rac, isNotNull);
    expect(rac!.budHari, 180);
    expect(rac.budTanggal, '2027-06-04');
    expect(rac.jumlahSediaan, 10);
    expect(
      find.textContaining('BUD: 2027-06-04 (180 hari)'),
      findsOneWidget,
    );

    // Stok bahan terpotong FEFO: 20 - 6 = 14.
    final saldo = await appDb.db.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS s '
      'FROM mutasi_stok WHERE obat_id = ?',
      <Object?>['obat-wdg-racik'],
    );
    expect(saldo.first['s'], 14);
  });

  // =======================================================================
  // #22c — Buka / tutup shift
  // =======================================================================
  testWidgets(
      'Shift: buka dengan PIN, tolak tutup selisih tanpa catatan, tutup dengan catatan',
      (tester) async {
    final printer = FakeDocumentPrinterService(shouldFail: true);
    await buatApj(nama: 'Apt. Nadia Shift');
    await penggunaRepo.buatPengguna(
      nama: 'Budi Kasir Shift',
      peran: PeranPengguna.kasir,
      pin: pin,
      aktorId: (await penggunaRepo.listPengguna(hanyaAktif: true)).first.id,
      pinIterationsOverride: PinHasher.minIterations,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: ShiftHubScreen(
          shiftRepository: shiftRepo,
          penggunaRepository: penggunaRepo,
          pengaturanRepository: pengaturanRepo,
          documentPrinterService: printer,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Buka shift: dialog meminta PIN kasir.
    await tester.tap(find.byKey(const Key('shift_buka_btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'PIN 6 digit kasir'),
      pin,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Buka Shift'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Shift berhasil dibuka.'), findsOneWidget);
    expect(
      find.byKey(const Key('shift_tutup_btn')),
      findsOneWidget,
    );
    expect(await shiftRepo.getShiftAktif(), isNotNull);

    // SnackBar "Shift berhasil dibuka." harus selesai agar SnackBar validasi tampil.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Tutup shift dengan selisih kas tanpa catatan: ditolak.
    await tester.tap(find.byKey(const Key('shift_tutup_btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Kas fisik dihitung (Rupiah)'),
      '5000',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Tutup Shift'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Catatan wajib diisi bila terdapat selisih kas'),
      findsOneWidget,
    );
    expect(await shiftRepo.getShiftAktif(), isNotNull);

    // SnackBar error harus selesai agar SnackBar sukses tampil.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Isi catatan: shift ditutup.
    await tester.enterText(
      find.widgetWithText(TextField, 'Catatan (wajib bila selisih kas ≠ 0)'),
      'Selisih uji widget',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Tutup Shift'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Shift ditutup. Gagal membuka dialog cetak:'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('shift_buka_btn')),
      findsOneWidget,
    );
    expect(await shiftRepo.getShiftAktif(), isNull);
    expect(printer.jobs, isEmpty);

    printer.shouldFail = false;
    await tester.ensureVisible(find.byTooltip('Cetak berita acara'));
    await tester.tap(find.byTooltip('Cetak berita acara'));
    await tester.pumpAndSettle();
    final cetak = printer.jobs.single;
    expect(cetak.jobName, startsWith('Berita Acara Shift '));
    expect((cetak.pageWidthMm, cetak.pageHeightMm), (210, 297));
    expect(cetak.lines.map((line) => line.text), contains('Catatan: Selisih uji widget'));
    expect(await shiftRepo.getShiftAktif(), isNull);
  });

  // =======================================================================
  // #22d — Pembayaran piutang
  // =======================================================================
  testWidgets('Piutang: pembayaran parsial tersimpan dan overpay ditolak',
      (tester) async {
    final apj = await buatApj();
    final bebas = await buatObatDenganStok(
      idSuffix: 'wdg-ptg',
      nama: 'Paracetamol Widget Piutang (Uji)',
      qtyStok: 50,
    );
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: bebas.obat,
          satuan: bebas.satuanList.first,
          qtyInput: 4,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Budi Piutang Widget',
      noHpDebitur: '081234567890',
      alamatDebitur: 'Jl. Widget No. 1',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    expect(piutang.piutang.totalPiutang, 4000);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: KeuanganHubScreen(
          keuanganRepository: keuanganRepo,
          transaksiRepository: trxRepo,
          shiftRepository: shiftRepo,
          penggunaRepository: penggunaRepo,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Piutang Pelanggan'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('${piutang.piutang.nomorPiutang} ·'),
      findsOneWidget,
    );

    // Pembayaran parsial 1.500.
    await tester.tap(
      find.textContaining('${piutang.piutang.nomorPiutang} ·'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Pembayaran'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nominal pembayaran (Rupiah)'),
      '1500',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Simpan Pembayaran'));
    await tester.pumpAndSettle();

    expect(find.text('Pembayaran piutang tersimpan.'), findsOneWidget);
    expect(find.textContaining('Rp 2.500'), findsWidgets);
    final afterBayar =
        await keuanganRepo.getPiutangDetail(piutang.piutang.id);
    expect(afterBayar!.piutang.sisaPiutang, 2500);
    expect(afterBayar.piutang.status, StatusPiutang.aktif);

    // SnackBar sukses harus selesai agar SnackBar error overpay tampil.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Overpay ditolak.
    await tester.tap(
      find.textContaining('${piutang.piutang.nomorPiutang} ·'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Pembayaran'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nominal pembayaran (Rupiah)'),
      '999999',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Simpan Pembayaran'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Overpay ditolak'), findsOneWidget);
    expect(
      (await keuanganRepo.getPiutangDetail(piutang.piutang.id))!
          .piutang
          .sisaPiutang,
      2500,
    );
  });

  // =======================================================================
  // Keputusan owner putaran 2 — metode Tempo di kasir
  // =======================================================================
  testWidgets(
      'Kasir: chip Tempo tampil, banner piutang muncul, transaksi tempo tidak menambah kas shift',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2220);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final apj = await buatApj();
    final obat = await buatObatDenganStok(
      idSuffix: 'wdg-tempo',
      nama: 'Obat Tempo Widget (Uji)',
      hargaJual: 2000,
      qtyStok: 30,
    );
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final items = <CartItemRequest>[
      CartItemRequest(
        obat: obat.obat,
        satuan: obat.satuanList.first,
        qtyInput: 3,
      ),
    ];
    final cfg = await pengaturanRepo.getPengaturan();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: KasirCheckoutScreen(
          items: items,
          evaluasi: evaluasiKepatuhanKeranjang(items),
          pengaturan: cfg,
          transaksiRepository: trxRepo,
          pengaturanRepository: pengaturanRepo,
          thermalPrinterService: FakeThermalPrinterService(),
          activeShift: shift,
          activePetugas: apj,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.widgetWithText(ChoiceChip, 'Tempo (Piutang)'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Tempo (Piutang)'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Tempo: total tagihan menjadi piutang'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextField, 'Nominal Diterima *'),
      findsNothing,
      reason: 'Tempo tidak menerima input uang tunai',
    );

    await tester.ensureVisible(find.textContaining('Bayar & Simpan'));
    await tester.tap(find.textContaining('Bayar & Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('Transaksi Selesai'), findsOneWidget);
    final list = await trxRepo.listTransaksiSummaries();
    expect(list, hasLength(1));
    expect(list.single.transaksi.metodeBayar, MetodeBayar.tempo);
    expect(list.single.transaksi.totalBayar, 6000);

    final ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.totalTunai, 0);
    expect(ringkasan.totalNonTunai, 0);
  });

  testWidgets(
      'Keuangan: tombol Catat Piutang tersembunyi bila tidak ada APJ/Apoteker Pendamping',
      (tester) async {
    final apjPemilikAkun = await buatApj(nama: 'Apt. Sementara Widget');
    await penggunaRepo.buatPengguna(
      nama: 'Budi Kasir Keuangan Widget',
      peran: PeranPengguna.kasir,
      pin: '123456',
      aktorId: apjPemilikAkun.id,
      pinIterationsOverride: PinHasher.minIterations,
    );
    await penggunaRepo.buatPengguna(
      nama: 'Sari TTK Keuangan Widget',
      peran: PeranPengguna.ttk,
      pin: '123456',
      aktorId: apjPemilikAkun.id,
      pinIterationsOverride: PinHasher.minIterations,
    );
    // Akun APJ dinonaktifkan sehingga tidak ada APJ/pendamping aktif.
    await penggunaRepo.ubahPengguna(
      penggunaId: apjPemilikAkun.id,
      isAktif: false,
      aktorId: apjPemilikAkun.id,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildLightTheme(),
        home: KeuanganHubScreen(
          keuanganRepository: keuanganRepo,
          transaksiRepository: trxRepo,
          penggunaRepository: penggunaRepo,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Piutang Pelanggan'));
    await tester.pumpAndSettle();

    expect(
      find.text('Catat Piutang'),
      findsNothing,
      reason: 'Tanpa APJ/pendamping aktif, pembuatan piutang tidak ditawarkan',
    );
  });
}
