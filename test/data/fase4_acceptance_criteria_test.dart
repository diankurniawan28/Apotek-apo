import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/fase4_db_helper.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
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
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/bud_calculator.dart';
import 'package:apotek_app/domain/utils/etiket_and_docs_pdf_layout.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/domain/utils/rupiah.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _clockAwal = '2026-12-06';

Future<ObatWithSatuan> _siapkanObatDenganStok(
  ObatRepository obatRepo,
  StokRepository stokRepo, {
  required String idSuffix,
  required String nama,
  required GolonganObat golongan,
  JenisSp jenisSp = JenisSp.reguler,
  bool wajibResep = false,
  bool lemariKhususNpp = false,
  int hargaJual = 1000,
  int qtyStok = 20,
  String nomorBatch = 'B-UJI',
}) async {
  final obat = Obat(
    id: 'obat-$idSuffix',
    kodeSku: 'OBT-${idSuffix.toUpperCase()}',
    namaObat: nama,
    bentukSediaan: 'Tablet',
    kekuatan: '500 mg',
    golonganObat: golongan,
    jenisSp: jenisSp,
    wajibResep: wajibResep,
    lemariKhususNpp: lemariKhususNpp,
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
      nomorBatch: nomorBatch,
      tanggalEdInput: '12/2028',
      satuan: satuan,
      qtyInput: qtyStok,
      hargaBeliSatuanInput: 500,
    );
  }
  return (await obatRepo.getObatWithSatuan(obat.id))!;
}

Future<Pengguna> _buatApj(
  PenggunaRepository penggunaRepo, {
  String nama = 'Apt. Nadia Uji',
  String nomorSipa = 'SIPA-UJI-1',
}) {
  return penggunaRepo.buatPengguna(
    nama: nama,
    peran: PeranPengguna.apj,
    pin: '123456',
    nomorSipa: nomorSipa,
    sipaKadaluarsa: '2028-12-31',
    pinIterationsOverride: PinHasher.minIterations,
  );
}

void expectNomorUnikBerurutan(List<String> nomor, String prefix) {
  expect(
    nomor,
    everyElement(matches(RegExp('^$prefix-A-20261206-\\d{4}\$'))),
  );
  expect(nomor.toSet().length, nomor.length, reason: 'nomor dokumen harus unik');
  final tails = nomor.map((n) => n.split('-').last).toList()..sort();
  final urutan = List<String>.generate(
    nomor.length,
    (i) => (i + 1).toString().padLeft(4, '0'),
  );
  expect(tails, urutan, reason: 'nomor dokumen harus berurutan tanpa lubang');
}

void main() {
  sqfliteFfiInit();

  // =========================================================================
  // Kriteria #6 — Tanggal resep masa depan ditolak
  // =========================================================================
  group('Kriteria #6 — Tanggal resep masa depan ditolak', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;
    late ResepRepository resepRepo;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      resepRepo = ResepRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Tanggal resep > hari ini ditolak; hari ini dan masa lalu diterima',
        () async {
      final apj = await _buatApj(penggunaRepo);
      final obat = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f6',
        nama: 'Obat Keras F6 (Uji)',
        golongan: GolonganObat.keras,
        wajibResep: true,
      );

      await expectLater(
        resepRepo.simpanDraftResep(
          tanggalResepInput: '2026-12-07',
          jenisResep: JenisResep.biasa,
          namaPasien: 'Pasien Masa Depan',
          namaDokter: 'dr. Uji',
          items: <ResepItemInput>[
            ResepItemInput(
              obatId: obat.obat.id,
              satuanId: obat.satuanList.first.id,
              qtyInput: 1,
            ),
          ],
          aktorId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains(
              'Tanggal resep tidak boleh melebihi tanggal hari ini',
            ),
          ),
        ),
      );

      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: _clockAwal,
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Hari Ini',
        namaDokter: 'dr. Uji',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 1,
          ),
        ],
        aktorId: apj.id,
      );
      expect(draft.resep.status, StatusResep.draft);

      final draftLampau = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-01',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Lampau',
        namaDokter: 'dr. Uji',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 1,
          ),
        ],
        aktorId: apj.id,
      );
      expect(draftLampau.resep.status, StatusResep.draft);

      await expectLater(
        resepRepo.simpanDraftResep(
          tanggalResepInput: '06/12/2026',
          jenisResep: JenisResep.biasa,
          namaPasien: 'Pasien Format Salah',
          namaDokter: 'dr. Uji',
          items: <ResepItemInput>[
            ResepItemInput(
              obatId: obat.obat.id,
              satuanId: obat.satuanList.first.id,
              qtyInput: 1,
            ),
          ],
          aktorId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('wajib berformat YYYY-MM-DD'),
          ),
        ),
      );
    });
  });

  // =========================================================================
  // Kriteria #8 — BUD 90 hari + transisi leap year / akhir bulan
  // =========================================================================
  group('Kriteria #8 — BUD 90 hari & transisi akhir bulan / leap year', () {
    test('Larutan non-air 90 hari melewati batas akhir tahun', () {
      final bud = BudCalculator.hitung(
        bentuk: BentukRacikan.sirup,
        subtipeCairan: SubtipeCairanRacikan.nonAir,
        tanggalRacik: DateTime(2026, 12, 1),
      );
      expect(bud.budHari, 90);
      expect(bud.budTanggalIso, '2027-03-01');
      expect(bud.warnaEtiketOtomatis, WarnaEtiket.putih);
      expect(bud.kocokDahuluOtomatis, isFalse);
      expect(bud.caraSimpanDefault, contains('suhu ruang'));
    });

    test('Basis akhir bulan Januari non-leap', () {
      final bud = BudCalculator.hitung(
        bentuk: BentukRacikan.sirup,
        subtipeCairan: SubtipeCairanRacikan.nonAir,
        tanggalRacik: DateTime(2026, 1, 31),
      );
      expect(bud.budHari, 90);
      expect(bud.budTanggalIso, '2026-05-01');
    });

    test('Basis akhir Februari dan hari leap year', () {
      final akhirFeb = BudCalculator.hitung(
        bentuk: BentukRacikan.sirup,
        subtipeCairan: SubtipeCairanRacikan.nonAir,
        tanggalRacik: DateTime(2028, 2, 28),
      );
      expect(akhirFeb.budTanggalIso, '2028-05-28');

      final hariLeap = BudCalculator.hitung(
        bentuk: BentukRacikan.sirup,
        subtipeCairan: SubtipeCairanRacikan.nonAir,
        tanggalRacik: DateTime(2028, 2, 29),
      );
      expect(hariLeap.budTanggalIso, '2028-05-29');
    });
  });

  // =========================================================================
  // Kriteria #9 — Racikan lewat BUD ditolak saat penyerahan
  // =========================================================================
  group('Kriteria #9 — Racikan lewat BUD ditolak saat penyerahan', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;
    late PengaturanRepository pengaturanRepo;
    late ResepRepository resepRepo;
    late ShiftRepository shiftRepo;
    late TransaksiRepository trxRepo;
    var clockNow = DateTime(2026, 12, 1, 10, 0);

    setUp(() async {
      clockNow = DateTime(2026, 12, 1, 10, 0);
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => clockNow);
      stokRepo = StokRepository(appDb, clock: () => clockNow);
      penggunaRepo = PenggunaRepository(appDb, clock: () => clockNow);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => clockNow);
      resepRepo = ResepRepository(appDb, clock: () => clockNow);
      shiftRepo = ShiftRepository(
        appDb,
        penggunaRepository: penggunaRepo,
        clock: () => clockNow,
      );
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => clockNow,
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    for (final (stok, kasus) in [
      (20, 'normal'), (6, 'pas'), (8, 'campuran'),
      (8, 'asal retur ganda'), (20, 'lewat BUD'),
      (20, 'batal'), (20, 'sebagian'), (20, 'ambigu'),
    ]) {
      test('Racikan 6, stok $stok $kasus',
          () async {
        final apj = await _buatApj(penggunaRepo);
        final obat = await _siapkanObatDenganStok(
          obatRepo,
          stokRepo,
          idSuffix: 'f9',
          nama: 'Obat Racik Sirup F9 (Uji)',
          golongan: GolonganObat.keras,
          wajibResep: true,
          qtyStok: stok,
        );

        final draft = await resepRepo.simpanDraftResep(
          tanggalResepInput: '2026-12-01',
          jenisResep: JenisResep.racikan,
          namaPasien: 'Pasien BUD',
          namaDokter: 'dr. Uji',
          sipDokter: 'SIP-UJI',
          items: <ResepItemInput>[
            ResepItemInput(
              obatId: obat.obat.id,
              satuanId: obat.satuanList.first.id,
              qtyInput: 6,
              aturanPakai: '3x sehari 1 sendok',
              signa: '3x1',
              isRacikan: true,
            ),
            if (stok == 8 || kasus == 'sebagian')
              ResepItemInput(obatId: obat.obat.id, satuanId: obat.satuanList.first.id,
                  qtyInput: 2, aturanPakai: 'Uji', isRacikan: kasus == 'sebagian'),
          ],
          aktorId: apj.id,
        );
        await resepRepo.konfirmasiRsp(
          versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
          apotekerId: apj.id, pin: '123456',
        );
        await resepRepo.simpanSkriningResep(
          versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id,
          administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai,
          klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.terskrin,
          apotekerId: apj.id,
        );
        final shift = await shiftRepo.bukaShift(
          penggunaId: apj.id,
          modalAwal: 0,
        );
        Future<TransaksiDetail> bayar([InfoFarmasiInput? info, MetodeBayar metode = MetodeBayar.tunai]) async => trxRepo.simpanPenjualan(
            versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
            items: <CartItemRequest>[
              CartItemRequest(
                obat: obat.obat,
                satuan: obat.satuanList.first,
                qtyInput: stok == 8 || kasus == 'sebagian' ? 8 : 6,
              ),
            ],
            infoFarmasi: info ?? InfoFarmasiInput(noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true),
            metodeBayar: metode,
            nominalDiterima: metode == MetodeBayar.tunai ? 50000 : null,
            shiftId: shift.id,
            petugasId: apj.id,
            resepId: draft.resep.id,
          );
        Future<void> tolakRacikan({bool belumSiap = true}) async {
          final mutasi = await appDb.db.query('mutasi_stok', orderBy: 'id');
          if (belumSiap) {
            await expectLater(resepRepo.validasiSiapSerahKeKasir(draft.resep.id),
                throwsA(isA<DomainValidationException>()));
          }
          for (final metode in [MetodeBayar.tunai, MetodeBayar.tempo]) {
            await expectLater(bayar(null, metode), throwsA(isA<DomainValidationException>()
                .having((e) => e.message, 'pesan', contains('racikan'))));
          }
          expect(await appDb.db.query('transaksi'), isEmpty);
          expect(await appDb.db.query('mutasi_stok', orderBy: 'id'), mutasi);
          final detail = (await resepRepo.getResepDetail(draft.resep.id))!;
          expect(detail.resep.status, StatusResep.terskrin);
          expect(detail.items.map((r) => r.item.qtyDiserahkanDasar), everyElement(0));
        }
        if (kasus == 'normal') await tolakRacikan();
        final racikan = await resepRepo.catatPeracikan(
          versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id,
          resepItemId: draft.items.first.item.id,
          bahanInputs: kasus == 'ambigu'
              ? [RacikanBahanInput(obatId: obat.obat.id, qtyDasar: 5)] : null,
          bentuk: BentukRacikan.sirup,
          subtipeCairan: SubtipeCairanRacikan.airTanpaPengawet,
          jumlahSediaan: 10,
          satuanSediaan: 'Botol',
          aturanPakai: '3x sehari 1 sendok',
          aktorId: apj.id,
        );
        expect(racikan.budHari, 7);
        expect(racikan.budTanggal, '2026-12-08');

        // BUD hari-H: masih boleh diserahkan.
        clockNow = DateTime(2026, 12, 8, 10, 0);
        if (kasus == 'batal') {
          final awal = await appDb.db.query('mutasi_stok', orderBy: 'id');
          await expectLater(resepRepo.batalkanRacikan(
            racikanId: racikan.id, alasan: 'Uji', aktorId: apj.id,
          ), throwsA(isA<DomainValidationException>()));
          expect(await appDb.db.query('mutasi_stok', orderBy: 'id'), awal);
          await appDb.db.update('racikan', {'status_racikan': 'dibatalkan'});
        }
        if (['batal', 'sebagian', 'ambigu'].contains(kasus)) {
          await tolakRacikan(belumSiap: kasus != 'ambigu');
          return;
        }
        final siap = await resepRepo.validasiSiapSerahKeKasir(draft.resep.id);
        expect(siap.resep.status, StatusResep.terskrin);

        if (kasus != 'lewat BUD') {
          final awal = await appDb.db.query('mutasi_stok', orderBy: 'id');
          final bahan = siap.items.singleWhere((e) => e.item.isRacikan).bahanList.single;
          expect(bahan.qtyDasar, 6);
          for (final salah in [
            InfoFarmasiInput(noResep: draft.resep.nomorResep),
            const InfoFarmasiInput(noResep: '', itemJumlahSesuaiResep: true),
            const InfoFarmasiInput(noResep: 'R2', itemJumlahSesuaiResep: true),
            InfoFarmasiInput(noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true, namaPasien: 'Lain'),
            InfoFarmasiInput(noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true, namaDokter: 'Lain'),
            InfoFarmasiInput(noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true, tanggalResep: '2026-11-01'),
          ]) {
            await expectLater(bayar(salah), throwsA(isA<DomainValidationException>()));
            expect(await appDb.db.query('transaksi'), isEmpty);
            expect(await appDb.db.query('mutasi_stok', orderBy: 'id'), awal);
            expect((await resepRepo.getResepDetail(draft.resep.id))!.resep.status,
                StatusResep.terskrin);
          }
          final sale = await bayar();
          expect(sale.infoFarmasi.noResep, draft.resep.nomorResep);
          expect(sale.infoFarmasi.itemJumlahSesuaiResep, isTrue);
          expect(sale.transaksi.totalBayar, stok == 8 ? 8000 : 6000);
          final biaya = await appDb.db.rawQuery('''
            SELECT SUM(b.debit) AS total FROM jurnal j
            JOIN jurnal_baris b ON b.jurnal_id = j.id
            WHERE j.tipe_sumber = 'hpp_penjualan' AND j.sumber_id = ?
          ''', [sale.transaksi.id]);
          expect(biaya.single['total'], stok == 8 ? 4000 : 3000);
          final links = sale.items.first.batches;
          expect(links.first.mutasiStokId, bahan.mutasiId);
          expect(links.first.batchId, bahan.batchId);
          expect(links.first.qtyDasar, 6);
          expect(links, hasLength(1));
          if (stok == 8) expect(sale.items.last.batches.single.qtyDasar, 2);
          Future<Map<String, Object>> keadaan() async => {
            for (final table in [
              'transaksi', 'transaksi_item', 'transaksi_item_batch', 'transaksi_info_farmasi',
              'retur_penjualan', 'retur_penjualan_item', 'resep', 'resep_item',
              'racikan', 'racikan_bahan', 'mutasi_stok', 'jurnal', 'jurnal_baris',
            ]) table: await appDb.db.query(table, orderBy: 'id'),
          };
          final sebelum = await keadaan();
          await expectLater(trxRepo.batalkanTransaksi(
            transaksiId: sale.transaksi.id, alasanBatal: 'Uji',
            konfirmasiFisikBelumKeluar: true, aktorId: apj.id,
          ), throwsA(isA<DomainValidationException>()));
          expect(await keadaan(), sebelum);
          await expectLater(trxRepo.catatReturPenjualan(
            transaksiId: sale.transaksi.id, alasanRetur: 'Uji',
            items: [ReturItemRequest(transaksiItemId: sale.items.first.item.id,
                batchId: bahan.batchId, qtyDasar: 1)],
          ), throwsA(isA<DomainValidationException>()));
          expect(await keadaan(), sebelum);
          final rows = await appDb.db.rawQuery(
            'SELECT SUM(efek_stok_aktif) AS saldo FROM mutasi_stok WHERE obat_id = ?',
            [obat.obat.id],
          );
          expect(rows.single['saldo'], stok == 20 ? 14 : 0);
          if (stok == 8) {
            final biasa = ReturItemRequest(transaksiItemId: sale.items.last.item.id,
                batchId: bahan.batchId, qtyDasar: 1);
            if (kasus == 'asal retur ganda') {
              final alokasi = await appDb.db.query(
                'transaksi_item_batch',
                where: 'transaksi_item_id = ? AND batch_id = ?',
                whereArgs: [sale.items.last.item.id, bahan.batchId],
              );
              await appDb.db.insert('transaksi_item_batch', {
                ...alokasi.single,
                'id': 'alokasi-ganda-uji',
                'urutan_baris': 2,
              });
              final ganda = await keadaan();
              await expectLater(
                trxRepo.catatReturPenjualan(
                  transaksiId: sale.transaksi.id,
                  alasanRetur: 'Uji asal ganda',
                  items: [biasa],
                ),
                throwsA(isA<DomainValidationException>().having(
                  (e) => e.message, 'alasan', contains('Asal batch ambigu'),
                )),
              );
              expect(await keadaan(), ganda);
              return;
            }
            final racik = ReturItemRequest(transaksiItemId: sale.items.first.item.id,
                batchId: bahan.batchId, qtyDasar: 1);
            await expectLater(trxRepo.catatReturPenjualan(
              transaksiId: sale.transaksi.id, alasanRetur: 'Gabungan',
              items: [biasa, racik],
            ), throwsA(isA<DomainValidationException>()));
            expect(await keadaan(), sebelum);
            await trxRepo.catatReturPenjualan(
              transaksiId: sale.transaksi.id, alasanRetur: 'Uji biasa',
              items: [ReturItemRequest(transaksiItemId: sale.items.last.item.id,
                  batchId: bahan.batchId, qtyDasar: 2)],
            );
            final sesudah = await keadaan();
            final retur = (await appDb.db.query('retur_penjualan')).single;
            expect(retur['total_nilai_retur'], 2000);
            final jurnal = await appDb.db.rawQuery('''
              SELECT j.tipe_sumber, a.kode, b.debit, b.kredit
              FROM jurnal j JOIN jurnal_baris b ON j.id = b.jurnal_id
              JOIN akun a ON b.akun_id = a.id
              WHERE j.sumber_id IN (?, ?)
            ''', [sale.transaksi.id, retur['id']]);
            int nilai(String tipe, String akun, String sisi) => jurnal.singleWhere(
              (r) => r['tipe_sumber'] == tipe && r['kode'] == akun,
            )[sisi] as int;
            expect(nilai('retur_penjualan', AkunKode.kas, 'kredit'), 2000);
            expect(nilai('hpp_retur', AkunKode.persediaan, 'debit'), 1000);
            final balik = nilai('hpp_retur', AkunKode.hppPenjualan, 'kredit');
            expect(balik, 1000);
            expect(nilai('hpp_penjualan', AkunKode.hppPenjualan, 'debit') - balik, 3000);
            expect(await appDb.db.rawQuery('''
              SELECT jurnal_id FROM jurnal_baris GROUP BY jurnal_id
              HAVING SUM(debit) <> SUM(kredit)
            '''), isEmpty);
            final diserahkan = (await resepRepo.getResepDetail(draft.resep.id))!;
            expect(diserahkan.resep.status, StatusResep.diserahkan);
            expect(diserahkan.items.map((r) => r.item.qtyDiserahkanDasar), [6, 2]);
            await expectLater(bayar(), throwsA(isA<DomainValidationException>()));
            expect(await keadaan(), sesudah);
            await expectLater(trxRepo.catatReturPenjualan(
              transaksiId: sale.transaksi.id, alasanRetur: 'Berlebih', items: [biasa],
            ), throwsA(isA<DomainValidationException>()));
            expect(await keadaan(), sesudah);
            final ulang = (await trxRepo.getTransaksiDetail(sale.transaksi.id))!;
            expect(ulang.items.map((d) => d.sisaQtyDasarBisaDiretur), [0, 0]);
            final saldo = (await appDb.db.rawQuery('''
              SELECT SUM(efek_stok_aktif) AS aktif, SUM(efek_stok_karantina) AS tahan
              FROM mutasi_stok
            ''')).single;
            expect(saldo['aktif'], 0);
            expect(saldo['tahan'], 2);
          }
          return;
        }
        // Keesokan harinya: ditolak pada validasi pra-penyerahan.
        clockNow = DateTime(2026, 12, 9, 10, 0);
        await expectLater(
          resepRepo.validasiSiapSerahKeKasir(draft.resep.id),
          throwsA(
            isA<DomainValidationException>().having(
              (e) => e.message,
              'pesan',
              contains('telah melewati BUD (2026-12-08)'),
            ),
          ),
        );

        // Dan ditolak juga pada jalur penyerahan kasir.
        await expectLater(
          bayar(),
          throwsA(
            isA<DomainValidationException>().having(
              (e) => e.message,
              'pesan',
              contains('telah melewati BUD (2026-12-08)'),
            ),
          ),
        );
      });
    }
  });

  // =========================================================================
  // Kriteria #11 — Iter narkotika & iter melebihi tulisan dokter ditolak
  // =========================================================================
  group('Kriteria #11 — Aturan iter dan salinan resep', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;
    late ResepRepository resepRepo;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      resepRepo = ResepRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<String> siapkanResepTerskrin(
      Pengguna apj,
      ObatWithSatuan obat, {
      int jumlahIterDokter = 0,
    }) async {
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Iter',
        namaDokter: 'dr. Uji',
        jumlahIterDokter: jumlahIterDokter,
        resepAsliTersimpan: true,
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 1,
          ),
        ],
        aktorId: apj.id,
      );
      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );
      return draft.resep.id;
    }

    test('Resep narkotika dilarang diserahkan ulang melalui iter', () async {
      final apj = await _buatApj(penggunaRepo);
      final narkotika = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f11n',
        nama: 'Narkotika Uji F11',
        golongan: GolonganObat.narkotika,
        jenisSp: JenisSp.narkotika,
        wajibResep: true,
        lemariKhususNpp: true,
      );
      final resepId = await siapkanResepTerskrin(
        apj,
        narkotika,
        jumlahIterDokter: 2,
      );

      await expectLater(
        resepRepo.buatSalinanResep(
          resepId: resepId,
          jenis: JenisSalinanResep.iter,
          iterKe: 1,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains(
              'Ditolak: Resep Narkotika dilarang diserahkan ulang melalui iter',
            ),
          ),
        ),
      );

      // Salinan biasa sah karena resep asli tersimpan di apotek.
      final salinan = await resepRepo.buatSalinanResep(
        resepId: resepId,
        jenis: JenisSalinanResep.salinan,
        statusPenyerahan: StatusPenyerahanSalinan.det,
        apotekerId: apj.id,
      );
      expect(salinan.nomorSalinan, startsWith('SLR'));
      expect(salinan.jenis, JenisSalinanResep.salinan);
    });

    test('Iter melebihi tulisan dokter dan iter tidak berurutan ditolak',
        () async {
      final apj = await _buatApj(penggunaRepo);
      final keras = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f11k',
        nama: 'Obat Keras Uji F11',
        golongan: GolonganObat.keras,
        wajibResep: true,
      );
      final resepId = await siapkanResepTerskrin(
        apj,
        keras,
        jumlahIterDokter: 2,
      );

      await expectLater(
        resepRepo.buatSalinanResep(
          resepId: resepId,
          jenis: JenisSalinanResep.iter,
          iterKe: 3,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('melebihi batas iter tertulis dokter (2)'),
          ),
        ),
      );

      await expectLater(
        resepRepo.buatSalinanResep(
          resepId: resepId,
          jenis: JenisSalinanResep.iter,
          iterKe: 2,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('Iter berikutnya yang sah adalah iter ke-1'),
          ),
        ),
      );

      final iter1 = await resepRepo.buatSalinanResep(
        resepId: resepId,
        jenis: JenisSalinanResep.iter,
        iterKe: 1,
        statusPenyerahan: StatusPenyerahanSalinan.det,
        apotekerId: apj.id,
      );
      expect(iter1.iterKe, 1);

      await expectLater(
        resepRepo.buatSalinanResep(
          resepId: resepId,
          jenis: JenisSalinanResep.iter,
          iterKe: 1,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('Iter berikutnya yang sah adalah iter ke-2'),
          ),
        ),
      );

      final iter2 = await resepRepo.buatSalinanResep(
        resepId: resepId,
        jenis: JenisSalinanResep.iter,
        iterKe: 2,
        statusPenyerahan: StatusPenyerahanSalinan.det,
        apotekerId: apj.id,
      );
      expect(iter2.iterKe, 2);

      await expectLater(
        resepRepo.buatSalinanResep(
          resepId: resepId,
          jenis: JenisSalinanResep.iter,
          iterKe: 3,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('melebihi batas iter tertulis dokter (2)'),
          ),
        ),
      );
    });
  });

  // =========================================================================
  // Kriteria #13 — Shift tanpa apoteker: keras/NPP diblokir, OBT boleh
  // =========================================================================
  group('Kriteria #13 — Penyerahan terkendali tanpa Apoteker pada shift', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;
    late PengaturanRepository pengaturanRepo;
    late ShiftRepository shiftRepo;
    late TransaksiRepository trxRepo;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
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
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Keras & psikotropika diblokir, OBT bebas tetap boleh', () async {
      final apj = await _buatApj(penggunaRepo);
      final kasir = await penggunaRepo.buatPengguna(
        nama: 'Budi Kasir Uji',
        peran: PeranPengguna.kasir,
        pin: '123456',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );

      final keras = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f13k',
        nama: 'Obat Keras Uji F13',
        golongan: GolonganObat.keras,
        wajibResep: true,
      );
      final psiko = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f13p',
        nama: 'Psikotropika Uji F13',
        golongan: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        wajibResep: true,
        lemariKhususNpp: true,
      );
      final bebas = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f13b',
        nama: 'Paracetamol Bebas Uji F13',
        golongan: GolonganObat.bebas,
      );

      final shift = await shiftRepo.bukaShift(
        penggunaId: kasir.id,
        modalAwal: 0,
      );
      expect(shift.apotekerJagaId, isNull);

      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: keras.obat,
              satuan: keras.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 10000,
          shiftId: shift.id,
          petugasId: apj.id,
        ),
        throwsA(
          isA<AuthorizationException>().having(
            (e) => e.message,
            'pesan',
            contains('Ditolak: Shift berjalan tanpa Apoteker ber-SIPA aktif'),
          ),
        ),
      );

      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: psiko.obat,
              satuan: psiko.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 10000,
          shiftId: shift.id,
          petugasId: apj.id,
        ),
        throwsA(
          isA<AuthorizationException>().having(
            (e) => e.message,
            'pesan',
            contains('Ditolak: Shift berjalan tanpa Apoteker ber-SIPA aktif'),
          ),
        ),
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: bebas.obat,
            satuan: bebas.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
        shiftId: shift.id,
        petugasId: kasir.id,
      );
      expect(trx.transaksi.totalBayar, 2000);
      expect(trx.transaksi.statusTransaksi, StatusTransaksi.selesai);
    });
  });

  // =========================================================================
  // Kriteria #15 — PIN sama dengan salt beda menghasilkan hash beda
  // =========================================================================
  group('Kriteria #15 — Salt per PIN unik (PBKDF2)', () {
    late AppDatabase appDb;
    late PenggunaRepository penggunaRepo;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Dua akun PIN sama: salt & hash berbeda, keduanya terverifikasi',
        () async {
      final a = await _buatApj(penggunaRepo, nama: 'Apt. Satu Uji');
      final b = await penggunaRepo.buatPengguna(
        nama: 'Apt. Dua Uji',
        peran: PeranPengguna.apotekerPendamping,
        pin: '123456',
        nomorSipa: 'SIPA-UJI-2',
        sipaKadaluarsa: '2028-12-31',
        aktorId: a.id,
        pinIterationsOverride: PinHasher.minIterations,
      );

      expect(a.pinSalt, isNot(b.pinSalt), reason: 'salt harus acak per akun');
      expect(a.pinHash, isNot(b.pinHash), reason: 'hash harus beda untuk salt beda');
      expect(a.pinHash.length, 64);
      expect(a.pinIterations, PinHasher.minIterations);

      expect(
        PinHasher.verifyPin(
          pin: '123456',
          expectedHashHex: a.pinHash,
          saltHex: a.pinSalt,
          iterations: a.pinIterations,
        ),
        isTrue,
      );
      expect(
        PinHasher.verifyPin(
          pin: '654321',
          expectedHashHex: a.pinHash,
          saltHex: a.pinSalt,
          iterations: a.pinIterations,
        ),
        isFalse,
      );
      expect(
        PinHasher.verifyPin(
          pin: '123456',
          expectedHashHex: b.pinHash,
          saltHex: b.pinSalt,
          iterations: b.pinIterations,
        ),
        isTrue,
      );

      // PIN tersimpan tidak boleh bentrok antar akun.
      final terverifikasiA =
          await penggunaRepo.verifikasiPin(penggunaId: a.id, pin: '123456');
      expect(terverifikasiA.id, a.id);
      final terverifikasiB =
          await penggunaRepo.verifikasiPin(penggunaId: b.id, pin: '123456');
      expect(terverifikasiB.id, b.id);
    });

    test('hashPin deterministik untuk salt sama dan berbeda untuk salt beda',
        () {
      const saltA = '00112233445566778899aabbccddeeff';
      const saltB = 'ffeeddccbbaa99887766554433221100';
      final r1 = PinHasher.hashPin(
        '123456',
        iterations: PinHasher.minIterations,
        saltHex: saltA,
      );
      final r2 = PinHasher.hashPin(
        '123456',
        iterations: PinHasher.minIterations,
        saltHex: saltA,
      );
      final r3 = PinHasher.hashPin(
        '123456',
        iterations: PinHasher.minIterations,
        saltHex: saltB,
      );
      expect(r1.hashHex, r2.hashHex);
      expect(r3.hashHex, isNot(r1.hashHex));
      expect(r1.saltHex, saltA);
    });
  });

  // =========================================================================
  // Kriteria #20 — Konkurensi penomoran dokumen dua koneksi
  // =========================================================================
  group('Kriteria #20 — Konkurensi penomoran RSP/SFT/PTG/SLR dua koneksi', () {
    late Directory tempDir;
    late AppDatabase connA;
    late AppDatabase connB;
    late ObatRepository obatRepoA;
    late StokRepository stokRepoA;
    late PenggunaRepository penggunaRepoA;
    late ResepRepository resepRepoA;
    late ResepRepository resepRepoB;
    late ShiftRepository shiftRepoA;
    late PengaturanRepository pengaturanRepoA;
    late TransaksiRepository trxRepoA;
    late KeuanganRepository keuanganRepoA;
    late KeuanganRepository keuanganRepoB;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('fase4_docnum_');
      final dbPath = p.join(tempDir.path, 'uji_konkurensi.db');
      connA = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      connB = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepoA = ObatRepository(connA, clock: () => now);
      stokRepoA = StokRepository(connA, clock: () => now);
      penggunaRepoA = PenggunaRepository(connA, clock: () => now);
      resepRepoA = ResepRepository(connA, clock: () => now);
      resepRepoB = ResepRepository(connB, clock: () => now);
      shiftRepoA = ShiftRepository(
        connA,
        penggunaRepository: penggunaRepoA,
        clock: () => now,
      );
      pengaturanRepoA = PengaturanRepository(connA, clock: () => now);
      trxRepoA = TransaksiRepository(
        connA,
        pengaturanRepository: pengaturanRepoA,
        clock: () => now,
      );
      keuanganRepoA = KeuanganRepository(connA, clock: () => now);
      keuanganRepoB = KeuanganRepository(connB, clock: () => now);
    });

    tearDown(() async {
      await connA.close();
      await connB.close();
      await tempDir.delete(recursive: true);
    });

    test('runWithDocNumberRetry: UNIQUE collision di-retry hingga 3 attempt',
        () async {
      await connA.db.execute('CREATE TABLE uji_docnum (nomor TEXT UNIQUE)');
      await connA.db.insert('uji_docnum', <String, Object?>{'nomor': 'X-0001'});
      await connA.db.insert('uji_docnum', <String, Object?>{'nomor': 'X-0002'});

      var attempts = 0;
      final hasil = await runWithDocNumberRetry<int>(
        docColumnName: 'nomor',
        () async {
          attempts++;
          final nomor = 'X-${attempts.toString().padLeft(4, '0')}';
          await connA.db.insert('uji_docnum', <String, Object?>{'nomor': nomor});
          return attempts;
        },
      );
      expect(hasil, 3);
      expect(attempts, 3);
    });

    test('runWithDocNumberRetry: UNIQUE terus terjadi maka rethrow di attempt 3',
        () async {
      await connA.db.execute('CREATE TABLE uji_docnum (nomor TEXT UNIQUE)');
      await connA.db.insert('uji_docnum', <String, Object?>{'nomor': 'X-0001'});

      var attempts = 0;
      await expectLater(
        runWithDocNumberRetry<int>(
          docColumnName: 'nomor',
          () async {
            attempts++;
            await connA.db
                .insert('uji_docnum', <String, Object?>{'nomor': 'X-0001'});
            return attempts;
          },
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(attempts, 3);
    });

    test('runWithDocNumberRetry: error non-UNIQUE langsung rethrow', () async {
      var attempts = 0;
      await expectLater(
        runWithDocNumberRetry<int>(
          docColumnName: 'nomor_shift',
          () async {
            attempts++;
            await connA.db.rawQuery('SELECT * FROM tabel_tidak_ada');
            return attempts;
          },
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(attempts, 1);
    });

    test('Enam SFT dibuat paralel dari dua koneksi: nomor unik & berurutan',
        () async {
      final kasir = await penggunaRepoA.buatPengguna(
        nama: 'Kasir Konkurensi',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );

      var urutan = 0;
      Future<String> buatNomorShiftLangsung(AppDatabase conn) {
        final local = ++urutan;
        return runWithDocNumberRetry<String>(
          docColumnName: 'nomor_shift',
          () => conn.db.transaction((txn) async {
            final nomor = await generateNextFase4DocNumber(
              txn,
              table: 'shift_kasir',
              column: 'nomor_shift',
              prefix: 'SFT',
              date: now,
            );
            await txn.insert('shift_kasir', <String, Object?>{
              'id': 'shift-konkurensi-$local',
              'nomor_shift': nomor,
              'pengguna_id': kasir.id,
              'waktu_buka': '2026-12-06 10:00:00',
              'status': 'ditutup',
              'kas_fisik': 0,
              'selisih_kas': 0,
              'created_at': '2026-12-06T10:00:00Z',
              'updated_at': '2026-12-06T10:00:00Z',
            });
            return nomor;
          }),
        );
      }

      final nomor = await Future.wait(<Future<String>>[
        buatNomorShiftLangsung(connA),
        buatNomorShiftLangsung(connB),
        buatNomorShiftLangsung(connA),
        buatNomorShiftLangsung(connB),
        buatNomorShiftLangsung(connA),
        buatNomorShiftLangsung(connB),
      ]);
      expectNomorUnikBerurutan(nomor, 'SFT');

      final rows = await connA.db.rawQuery(
        'SELECT COUNT(*) AS c, COUNT(DISTINCT nomor_shift) AS cDist '
        'FROM shift_kasir',
      );
      expect(rows.first['c'], 6);
      expect(rows.first['cDist'], 6);
    });

    test('Enam RSP draft paralel dari dua koneksi: nomor unik & berurutan',
        () async {
      final apj = await _buatApj(penggunaRepoA);
      final obat = await _siapkanObatDenganStok(
        obatRepoA,
        stokRepoA,
        idSuffix: 'f20r',
        nama: 'Obat Konkurensi RSP (Uji)',
        golongan: GolonganObat.bebas,
      );

      Future<String> buatDraft(String sumber) {
        final repo = sumber == 'A' ? resepRepoA : resepRepoB;
        return repo
            .simpanDraftResep(
              tanggalResepInput: '2026-12-05',
              jenisResep: JenisResep.biasa,
              namaPasien: 'Pasien Konkurensi $sumber',
              namaDokter: 'dr. Uji',
              items: <ResepItemInput>[
                ResepItemInput(
                  obatId: obat.obat.id,
                  satuanId: obat.satuanList.first.id,
                  qtyInput: 1,
                ),
              ],
              aktorId: apj.id,
            )
            .then((detail) => detail.resep.nomorResep);
      }

      final nomor = await Future.wait(<Future<String>>[
        buatDraft('A'),
        buatDraft('B'),
        buatDraft('A'),
        buatDraft('B'),
        buatDraft('A'),
        buatDraft('B'),
      ]);
      expectNomorUnikBerurutan(nomor, 'RSP');
    });

    test('Empat PTG paralel dari dua koneksi: nomor unik & berurutan',
        () async {
      final apj = await _buatApj(penggunaRepoA);
      final bebas = await _siapkanObatDenganStok(
        obatRepoA,
        stokRepoA,
        idSuffix: 'f20p',
        nama: 'Obat Konkurensi PTG (Uji)',
        golongan: GolonganObat.bebas,
        qtyStok: 100,
      );
      final shift = await shiftRepoA.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );

      final transaksiIds = <String>[];
      for (var i = 0; i < 4; i++) {
        final trx = await trxRepoA.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: bebas.obat,
              satuan: bebas.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
          shiftId: shift.id,
          petugasId: apj.id,
        );
        transaksiIds.add(trx.transaksi.id);
      }

      final nomor = await Future.wait(<Future<String>>[
        keuanganRepoA
            .buatPiutangDariTransaksi(
              transaksiId: transaksiIds[0],
              namaDebitur: 'Debitur Satu',
              noHpDebitur: '081200000001',
              alamatDebitur: 'Jl. Uji 1',
              jatuhTempoInput: '2026-12-31',
              apotekerId: apj.id,
            )
            .then((d) => d.piutang.nomorPiutang),
        keuanganRepoB
            .buatPiutangDariTransaksi(
              transaksiId: transaksiIds[1],
              namaDebitur: 'Debitur Dua',
              noHpDebitur: '081200000002',
              alamatDebitur: 'Jl. Uji 2',
              jatuhTempoInput: '2026-12-31',
              apotekerId: apj.id,
            )
            .then((d) => d.piutang.nomorPiutang),
        keuanganRepoA
            .buatPiutangDariTransaksi(
              transaksiId: transaksiIds[2],
              namaDebitur: 'Debitur Tiga',
              noHpDebitur: '081200000003',
              alamatDebitur: 'Jl. Uji 3',
              jatuhTempoInput: '2026-12-31',
              apotekerId: apj.id,
            )
            .then((d) => d.piutang.nomorPiutang),
        keuanganRepoB
            .buatPiutangDariTransaksi(
              transaksiId: transaksiIds[3],
              namaDebitur: 'Debitur Empat',
              noHpDebitur: '081200000004',
              alamatDebitur: 'Jl. Uji 4',
              jatuhTempoInput: '2026-12-31',
              apotekerId: apj.id,
            )
            .then((d) => d.piutang.nomorPiutang),
      ]);
      expectNomorUnikBerurutan(nomor, 'PTG');
    });

    test('Empat SLR paralel dari dua koneksi: nomor unik & berurutan',
        () async {
      final apj = await _buatApj(penggunaRepoA);
      final keras = await _siapkanObatDenganStok(
        obatRepoA,
        stokRepoA,
        idSuffix: 'f20s',
        nama: 'Obat Konkurensi SLR (Uji)',
        golongan: GolonganObat.keras,
        wajibResep: true,
        qtyStok: 100,
      );

      final resepIds = <String>[];
      for (var i = 0; i < 4; i++) {
        final draft = await resepRepoA.simpanDraftResep(
          tanggalResepInput: '2026-12-05',
          jenisResep: JenisResep.biasa,
          namaPasien: 'Pasien SLR $i',
          namaDokter: 'dr. Uji',
          items: <ResepItemInput>[
            ResepItemInput(
              obatId: keras.obat.id,
              satuanId: keras.satuanList.first.id,
              qtyInput: 1,
            ),
          ],
          aktorId: apj.id,
        );
        await resepRepoA.konfirmasiRsp(
          versiDiperiksa: (await resepRepoA.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
          apotekerId: apj.id, pin: '123456',
        );
        await resepRepoA.simpanSkriningResep(
          versiDiperiksa: (await resepRepoA.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id,
          administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai,
          klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.terskrin,
          apotekerId: apj.id,
        );
        resepIds.add(draft.resep.id);
      }

      Future<String> buatSalinan(String resepId, String sumber) {
        final repo = sumber == 'A' ? resepRepoA : resepRepoB;
        return repo
            .buatSalinanResep(
              resepId: resepId,
              jenis: JenisSalinanResep.salinan,
              statusPenyerahan: StatusPenyerahanSalinan.det,
              apotekerId: apj.id,
            )
            .then((s) => s.nomorSalinan);
      }

      final nomor = await Future.wait(<Future<String>>[
        buatSalinan(resepIds[0], 'A'),
        buatSalinan(resepIds[1], 'B'),
        buatSalinan(resepIds[2], 'A'),
        buatSalinan(resepIds[3], 'B'),
      ]);
      expectNomorUnikBerurutan(nomor, 'SLR');
    });
  });

  // =========================================================================
  // Kriteria #3 — Nol floating-point di jalur uang Fase 4 & nominal besar
  // =========================================================================
  group('Kriteria #3 — Invarian uang integer Rupiah jalur Fase 4', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;
    late PengaturanRepository pengaturanRepo;
    late ShiftRepository shiftRepo;
    late TransaksiRepository trxRepo;
    late KeuanganRepository keuanganRepo;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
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
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Invarian statis: nol floating-point di seluruh jalur uang Fase 4',
        () {
      const files = <String>[
        'lib/data/repositories/resep_repository.dart',
        'lib/data/repositories/keuangan_repository.dart',
        'lib/data/repositories/shift_repository.dart',
        'lib/data/repositories/fase4_db_helper.dart',
        'lib/domain/utils/bud_calculator.dart',
        'lib/domain/utils/rupiah.dart',
        'lib/domain/utils/etiket_and_docs_pdf_layout.dart',
        'lib/domain/utils/pin_hasher.dart',
        'lib/domain/utils/rbac_evaluator.dart',
        'lib/domain/models/resep.dart',
        'lib/domain/models/keuangan.dart',
        'lib/domain/models/shift_kasir.dart',
      ];
      for (final path in files) {
        final source = File(path).readAsStringSync();
        expect(
          RegExp(r'\b(double|float)\b|toDouble').hasMatch(source),
          isFalse,
          reason: '$path tidak boleh memakai double/float di jalur uang',
        );
      }
    });

    test('Nominal besar tetap eksak: transaksi, piutang, cicilan, lunas',
        () async {
      final apj = await _buatApj(penggunaRepo);
      final mahal = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 'f3m',
        nama: 'Obat Mahal Uji F3',
        golongan: GolonganObat.bebas,
        hargaJual: 123456789,
        qtyStok: 10,
      );
      final shift = await shiftRepo.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: mahal.obat,
            satuan: mahal.satuanList.first,
            qtyInput: 3,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo,
        shiftId: shift.id,
        petugasId: apj.id,
      );
      expect(trx.transaksi.totalBayar, 370370367);

      final piutang = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx.transaksi.id,
        namaDebitur: 'Budi Kaya Uji',
        noHpDebitur: '081234567890',
        alamatDebitur: 'Jl. Uji No. 1',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      );
      expect(piutang.piutang.totalPiutang, 370370367);
      expect(piutang.piutang.sisaPiutang, 370370367);

      final cicilan1 = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: 100000000,
        metode: MetodeBayar.transfer,
      );
      expect(cicilan1.totalDibayar, 100000000);
      expect(cicilan1.piutang.sisaPiutang, 270370367);

      final cicilan2 = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: 270370367,
        metode: MetodeBayar.tunai,
      );
      expect(cicilan2.piutang.sisaPiutang, 0);
      expect(cicilan2.piutang.status, StatusPiutang.lunas);
    });

    test('parseRupiahInput menolak desimal dan menerima pemisah ribuan', () {
      expect(parseRupiahInput(''), 0);
      expect(parseRupiahInput('1000500'), 1000500);
      expect(parseRupiahInput('1.000.500'), 1000500);
      expect(parseRupiahInput('Rp 2.500'), 2500);
      expect(
        () => parseRupiahInput('1000.5'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseRupiahInput('1000,5'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => parseRupiahInput('-500'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(formatRupiah(1000500), 'Rp 1.000.500');
    });
  });

  // =========================================================================
  // Kriteria #10 — Layout etiket: BUD, cara simpan, putih/biru, kocok dahulu
  // =========================================================================
  group('Kriteria #10 — Layout etiket racikan', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late ResepRepository resepRepo;
    final now = DateTime(2026, 12, 6, 10, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      resepRepo = ResepRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Etiket putih obat dalam memuat BUD & cara simpan tanpa kocok',
        () {
      const pengaturan = PengaturanApotek(
        namaApotek: 'Apotek Uji Sejahtera',
        footerStruk: 'Terima kasih',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const etiket = EtiketData(
        namaPasien: 'Pasien Etiket',
        nomorResep: 'RSP-A-20261206-0001',
        tanggalRacik: '2026-12-06',
        namaSediaan: 'Amoxicillin (Puyer)',
        aturanPakai: '3x sehari 1 bungkus',
        budTanggal: '2027-06-04',
        budHari: 180,
        caraSimpan: 'Simpan di tempat kering, tertutup rapat',
        warnaEtiket: WarnaEtiket.putih,
      );
      final lines = EtiketAndDocsPdfLayout.etiketPdfLines(
        etiket: etiket,
        pengaturan: pengaturan,
      );
      final teks = lines.map((l) => l.text).join('\n');
      expect(teks, contains('[ETIKET PUTIH - OBAT DALAM]'));
      expect(teks, contains('BUD: 2027-06-04 (180 hari)'));
      expect(teks, contains('Cara Simpan: Simpan di tempat kering, tertutup rapat'));
      expect(teks, contains('Pasien    : Pasien Etiket'));
      expect(teks, isNot(contains('KOCOK DAHULU')));
      expect(teks, isNot(contains('ETIKET BIRU')));
    });

    test('Etiket biru obat luar memuat peringatan kocok dahulu', () {
      const pengaturan = PengaturanApotek(
        namaApotek: 'Apotek Uji Sejahtera',
        footerStruk: 'Terima kasih',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const etiket = EtiketData(
        namaPasien: 'Pasien Etiket Biru',
        nomorResep: 'RSP-A-20261206-0002',
        tanggalRacik: '2026-12-06',
        namaSediaan: 'Suspensi Uji (Sirup)',
        aturanPakai: '3x sehari 1 sendok takar',
        budTanggal: '2027-01-05',
        budHari: 30,
        caraSimpan: 'Simpan di tempat sejuk, kocok sebelum dipakai',
        warnaEtiket: WarnaEtiket.biru,
        kocokDahulu: true,
      );
      final lines = EtiketAndDocsPdfLayout.etiketPdfLines(
        etiket: etiket,
        pengaturan: pengaturan,
      );
      final teks = lines.map((l) => l.text).join('\n');
      expect(teks, contains('[ETIKET BIRU - OBAT LUAR / SUNTIK]'));
      expect(teks, contains('*** KOCOK DAHULU SEBELUM DIPAKAI ***'));
      expect(teks, contains('BUD: 2027-01-05 (30 hari)'));
      expect(teks, isNot(contains('ETIKET PUTIH')));

      final bytes = EtiketAndDocsPdfLayout.encodeEtiketEscPos(
        etiket: etiket,
        pengaturan: pengaturan,
      );
      expect(bytes.length, greaterThan(0));
      expect(bytes.sublist(0, 2), <int>[0x1B, 0x40]);
    });

    test('buildEtiketData item non-racikan memakai default putih & ED kemasan',
        () async {
      final apj = await _buatApj(
        PenggunaRepository(appDb, clock: () => now),
      );
      final obat = await _siapkanObatDenganStok(
        obatRepo,
        StokRepository(appDb, clock: () => now),
        idSuffix: 'f10',
        nama: 'Obat Non Racik Uji F10',
        golongan: GolonganObat.bebas,
      );
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Non Racik',
        namaDokter: 'dr. Uji',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 2,
            aturanPakai: '3x sehari 1 tablet',
          ),
        ],
        aktorId: apj.id,
      );
      final detail = (await resepRepo.getResepDetail(draft.resep.id))!;
      final etiket = resepRepo.buildEtiketData(
        detail: detail,
        itemDetail: detail.items.first,
      );
      expect(etiket.budTanggal, 'Ikuti ED kemasan');
      expect(etiket.warnaEtiket, WarnaEtiket.putih);
      expect(etiket.kocokDahulu, isFalse);
      expect(etiket.aturanPakai, '3x sehari 1 tablet');
    });
  });

  // =========================================================================
  // Kriteria #13b — Tempo: gate penyerahan tetap berlaku, piutang terpisah
  // =========================================================================
  group('Kriteria #13b — Tempo mengikuti gate penyerahan, bukan gate piutang',
      () {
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

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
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
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<String> siapkanResepTerskrin(
      Pengguna apj,
      ObatWithSatuan obat,
    ) async {
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Tempo Terkendali',
        alamatPasien: 'Jl. Pasien Tempo No. 13B',
        namaDokter: 'dr. Tempo',
        sipDokter: 'SIP-TEMPO-13B',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 2,
            aturanPakai: '2x sehari 1 tablet',
          ),
        ],
        aktorId: apj.id,
      );
      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );
      return draft.resep.id;
    }

    test('Tempo obat keras tanpa resep sah tetap ditolak seperti tunai',
        () async {
      final apj = await _buatApj(penggunaRepo, nomorSipa: 'SIPA-T13B-1');
      final keras = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 't13b-k',
        nama: 'Obat Keras Tempo Uji',
        golongan: GolonganObat.keras,
        wajibResep: true,
      );
      final shift = await shiftRepo.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );

      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: keras.obat,
              satuan: keras.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
          shiftId: shift.id,
          petugasId: apj.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('hanya boleh melalui Resep berstatus Terskrin'),
          ),
        ),
      );
    });

    test('Shift tanpa Apoteker: Tempo keras diblokir, Tempo OBT tetap boleh',
        () async {
      final apj = await _buatApj(penggunaRepo, nomorSipa: 'SIPA-T13B-2');
      final kasir = await penggunaRepo.buatPengguna(
        nama: 'Budi Kasir Tempo',
        peran: PeranPengguna.kasir,
        pin: '123456',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );
      final keras = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 't13b-k2',
        nama: 'Obat Keras Tempo Shift',
        golongan: GolonganObat.keras,
        wajibResep: true,
      );
      final bebas = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 't13b-b2',
        nama: 'Paracetamol Tempo Shift',
        golongan: GolonganObat.bebas,
      );
      final shift = await shiftRepo.bukaShift(
        penggunaId: kasir.id,
        modalAwal: 0,
      );
      expect(shift.apotekerJagaId, isNull);

      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: keras.obat,
              satuan: keras.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
          shiftId: shift.id,
          petugasId: apj.id,
        ),
        throwsA(
          isA<AuthorizationException>().having(
            (e) => e.message,
            'pesan',
            contains('Ditolak: Shift berjalan tanpa Apoteker ber-SIPA aktif'),
          ),
        ),
      );

      final trxBebas = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: bebas.obat,
            satuan: bebas.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo,
        shiftId: shift.id,
        petugasId: kasir.id,
      );
      expect(trxBebas.transaksi.statusTransaksi, StatusTransaksi.selesai);
      expect(trxBebas.transaksi.statusBayar, StatusBayar.belumLunas);
      expect(
        trxBebas.transaksi.sisaPiutangEfektif,
        trxBebas.transaksi.totalBayar,
      );
    });

    test('NPP Tempo tercatat saat penyerahan, bukan menunggu pelunasan',
        () async {
      final apj = await _buatApj(penggunaRepo, nomorSipa: 'SIPA-T13B-3');
      final psiko = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 't13b-p3',
        nama: 'Psikotropika Tempo Uji',
        golongan: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        wajibResep: true,
        lemariKhususNpp: true,
      );
      final resepId = await siapkanResepTerskrin(apj, psiko);
      final shift = await shiftRepo.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );

      final nomor = (await resepRepo.getResepDetail(resepId))!.resep.nomorResep;
      Future<TransaksiDetail> jual(int qty) async => trxRepo.simpanPenjualan(
        versiDiperiksa: (await resepRepo.getResepDetail(resepId))!.versiDiperiksa,
        items: <CartItemRequest>[
          CartItemRequest(
            obat: psiko.obat,
            satuan: psiko.satuanList.first,
            qtyInput: qty,
          ),
        ],
        infoFarmasi: InfoFarmasiInput(noResep: nomor, itemJumlahSesuaiResep: true),
        metodeBayar: MetodeBayar.tempo,
        shiftId: shift.id,
        petugasId: apj.id,
        resepId: resepId,
      );

      await expectLater(
        jual(1),
        throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'pesan', contains('tidak sesuai resep'),
        )),
      );
      expect(await appDb.db.query('transaksi'), isEmpty);
      final trx = await jual(2);

      Future<int> hitungBarisNpp() async {
        final rows = await appDb.db.rawQuery(
          'SELECT COUNT(*) AS cnt FROM transaksi_item '
          "WHERE transaksi_id = ? AND golongan_obat_snapshot IN "
          "('narkotika', 'psikotropika')",
          <Object?>[trx.transaksi.id],
        );
        return (rows.first['cnt'] as int?) ?? 0;
      }

      // Baris NPP sudah ada tepat setelah penyerahan; belum ada pelunasan.
      expect(await hitungBarisNpp(), 1);
      final pembayaranAwal = await appDb.db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM piutang_pembayaran',
      );
      expect(pembayaranAwal.first['cnt'], 0);

      final piutang = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx.transaksi.id,
        namaDebitur: 'Pasien Psikotropika Tempo',
        noHpDebitur: '081200001313',
        alamatDebitur: 'Jl. Tempo 13B',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      );
      await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: 500,
        metode: MetodeBayar.tunai,
        shiftId: shift.id,
        kasirId: apj.id,
      );
      // Pelunasan tidak menggandakan catatan penyerahan NPP.
      expect(await hitungBarisNpp(), 1);
    });

    test('Audit piutang terisi; kasir boleh melunasi tanpa wewenang serah', () async {
      final apj = await _buatApj(penggunaRepo, nomorSipa: 'SIPA-T13B-4');
      final kasir = await penggunaRepo.buatPengguna(
        nama: 'Sari Kasir Pelunasan',
        peran: PeranPengguna.kasir,
        pin: '123456',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );
      final obat = await _siapkanObatDenganStok(
        obatRepo,
        stokRepo,
        idSuffix: 't13b-a4',
        nama: 'Paracetamol Audit Piutang',
        golongan: GolonganObat.bebas,
        hargaJual: 5000,
      );
      final shift = await shiftRepo.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );
      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo,
        shiftId: shift.id,
        petugasId: apj.id,
      );
      final piutang = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx.transaksi.id,
        namaDebitur: 'Debitur Audit',
        noHpDebitur: '081200001314',
        alamatDebitur: 'Jl. Audit 14',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      );

      final auditRows = await appDb.db.query(
        'audit_apotek',
        where: 'entitas = ? AND entitas_id = ?',
        whereArgs: <Object?>['piutang', piutang.piutang.id],
      );
      expect(auditRows, hasLength(1));
      final audit = auditRows.first;
      expect(audit['aksi'], 'piutang_dibuat');
      expect(audit['aktor_id'], apj.id);
      expect(audit['aktor_peran'], 'apj');
      expect((audit['waktu'] as String).trim(), isNotEmpty);
      expect(audit['detail_json'], contains(trx.transaksi.id));
      expect(
        audit['detail_json'],
        contains(piutang.piutang.nomorPiutang),
      );

      // Kasir melunasi penuh; gate penyerahan obat keras tidak dibuka.
      final lunas = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: trx.transaksi.totalBayar,
        metode: MetodeBayar.tunai,
        kasirId: kasir.id,
      );
      expect(lunas.piutang.status, StatusPiutang.lunas);
      expect(lunas.piutang.sisaPiutang, 0);
    });
  });
}
