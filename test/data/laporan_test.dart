import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/data/repositories/laporan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/laporan_csv.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Laporan Fase 5: Laba Rugi, Arus Kas, Neraca, diagnostik subledger, label
/// Parsial, CSV, dan drilldown. Skenario: saldo awal kas + persediaan, satu
/// penjualan tunai, satu beban manual, satu setoran modal.
void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  late AkuntansiRepository akuntansiRepo;
  late LaporanRepository laporanRepo;
  final now = DateTime(2026, 12, 6, 10, 0);
  const aktorApj1 = 'apj-pembuat';
  const aktorApj2 = 'apj-penyetuju';

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => now);
    stokRepo = StokRepository(appDb, clock: () => now);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => now,
    );
    akuntansiRepo = AkuntansiRepository(appDb, clock: () => now);
    laporanRepo = LaporanRepository(appDb);
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> buatObatDenganStok({
    String idSuffix = 'lap',
    int hargaJual = 5000,
    int hargaBeli = 500,
    int qtyStok = 3,
  }) async {
    final obat = Obat(
      id: 'obat-$idSuffix',
      kodeSku: 'OBT-${idSuffix.toUpperCase()}',
      namaObat: 'Obat Laporan Uji $idSuffix',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: hargaBeli,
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
    await stokRepo.catatStokMasuk(
      obatId: obat.id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'B-$idSuffix',
      tanggalEdInput: '12/2028',
      satuan: satuan,
      qtyInput: qtyStok,
      hargaBeliSatuanInput: hargaBeli,
    );
    return (await obatRepo.getObatWithSatuan(obat.id))!;
  }

  Future<String> akunIdByKode(String kode) async {
    final rows = await appDb.db.query(
      'akun',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[kode],
      limit: 1,
    );
    return rows.first['id'] as String;
  }

  /// Skenario dasar: saldo awal, penjualan tunai 1 tablet (5.000, HPP 500),
  /// beban gaji 2.500.000 kas, setoran modal 2.000.000 kas.
  Future<void> bangunSkenario() async {
    final kas = await akunIdByKode('1-1000');
    final persediaan = await akunIdByKode('1-1300');
    final modal = await akunIdByKode('3-1000');
    await akuntansiRepo.simpanSaldoAwalDraft(
      akunId: kas,
      tanggalBukti: '2026-12-01',
      nominal: 10000000,
      noBukti: 'BA-KAS-LAP',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.simpanSaldoAwalDraft(
      akunId: persediaan,
      tanggalBukti: '2026-12-01',
      nominal: 1500,
      noBukti: 'BA-STOK-LAP',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.simpanSaldoAwalDraft(
      akunId: modal,
      tanggalBukti: '2026-12-01',
      nominal: 10001500,
      noBukti: 'BA-MODAL-LAP',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.finalisasiSaldoAwal(
      aktorId: aktorApj2,
      aktorPeran: PeranPengguna.apj,
      namaApoteker: 'Apt. Uji APJ',
      nomorSipa: 'SIPA-UJI-01',
    );

    final obat = await buatObatDenganStok();
    await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 1,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 5000,
    );

    final bebanGaji = await akunIdByKode('6-1000');
    final drafBeban = await akuntansiRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.beban,
      akunDebitId: bebanGaji,
      akunKreditId: kas,
      nominal: 2500000,
      tanggal: '2026-12-06',
      noBukti: 'NOTA-GAJI-LAP',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.setujuiJurnalManualDraf(
      drafId: drafBeban.id,
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );

    final drafModal = await akuntansiRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.modal,
      akunDebitId: kas,
      akunKreditId: modal,
      nominal: 2000000,
      tanggal: '2026-12-06',
      noBukti: 'SETOR-MODAL-LAP',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.setujuiJurnalManualDraf(
      drafId: drafModal.id,
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );
  }

  test('Laba Rugi: baris sesuai brief 5.1 dan laba bersih benar', () async {
    await bangunSkenario();
    final laporan = await laporanRepo.labaRugi(
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-31',
    );
    int nilai(String label) =>
        laporan.baris.singleWhere((b) => b.label == label).nilai;
    expect(nilai('Penjualan bruto'), 5000);
    expect(nilai('Diskon penjualan'), 0);
    expect(nilai('Retur penjualan'), 0);
    expect(nilai('Penjualan neto'), 5000);
    expect(nilai('Tuslah dan embalase'), 0);
    expect(nilai('Pembulatan'), 0);
    expect(nilai('Pendapatan neto'), 5000);
    expect(nilai('HPP Penjualan'), 500);
    expect(nilai('Laba kotor'), 4500);
    expect(nilai('Beban operasional'), 2500000);
    expect(nilai('Laba operasi'), -2495500);
    expect(nilai('Pendapatan lain'), 0);
    expect(nilai('Beban lain (termasuk pemusnahan dan opname kurang)'), 0);
    expect(nilai('Laba bersih'), -2495500);
    expect(laporan.labaBersih, -2495500);
  });

  test('Arus Kas: saldo awal, kategori, dan saldo akhir benar', () async {
    await bangunSkenario();
    final laporan = await laporanRepo.arusKas(
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-31',
    );
    expect(laporan.saldoAwalKas, 10000000);
    expect(laporan.saldoAwalBank, 0);
    final masukOperasi = laporan.baris.singleWhere(
      (b) => b.kategori == 'operasi' && b.masuk,
    );
    expect(masukOperasi.kas, 5000);
    final keluarOperasi = laporan.baris.singleWhere(
      (b) => b.kategori == 'operasi' && !b.masuk,
    );
    expect(keluarOperasi.kas, 2500000);
    final masukPendanaan = laporan.baris.singleWhere(
      (b) => b.kategori == 'pendanaan' && b.masuk,
    );
    expect(masukPendanaan.kas, 2000000);
    expect(
      laporan.baris.where((b) => b.kategori == 'investasi'),
      isEmpty,
    );
    expect(laporan.saldoAkhirKas, 9505000);
    expect(laporan.saldoAkhirTotal, 9505000);
    expect(laporan.arusBersihTotal, -495000);
  });

  test('Neraca: aset = kewajiban + ekuitas, laba berjalan benar', () async {
    await bangunSkenario();
    final laporan = await laporanRepo.neraca(tanggal: '2026-12-06');
    expect(laporan.totalAset, 9506000,
        reason: 'Kas 9.505.000 + Persediaan 1.000');
    expect(laporan.totalKewajiban, 0);
    expect(laporan.labaBerjalan, -2495500,
        reason: 'Pendapatan 5.000 - HPP 500 - beban 2.500.000');
    expect(laporan.totalEkuitas, 9506000);
    expect(laporan.selisih, 0);
    // Invarian utama neraca: aset = kewajiban + ekuitas.
    expect(laporan.totalAset, laporan.totalKewajiban + laporan.totalEkuitas);
    expect(laporan.tanggalMulaiPembukuan, '2026-12-01');
    final persediaan = laporan.aset.singleWhere((b) => b.kode == '1-1300');
    expect(persediaan.saldo, 1000);
    final modal = laporan.ekuitas.singleWhere((b) => b.kode == '3-1000');
    expect(modal.saldo, 12001500);
  });

  test('Diagnostik subledger: persediaan/piutang/utang dalam ambang',
      () async {
    await bangunSkenario();
    final diag = await laporanRepo.diagnostikSubledger(
      tanggal: '2026-12-06',
      ambangPersen: 2,
    );
    expect(diag.baris.length, 3);
    final persediaan = diag.baris.first;
    expect(persediaan.nilaiJurnal, 1000);
    expect(persediaan.nilaiSubledger, 1000,
        reason: 'Sisa batch 2 tablet x 500');
    expect(persediaan.selisih, 0);
    expect(diag.perluRekonsiliasi, isFalse);
    expect(diag.batchTanpaBiaya.jumlahBatch, 0);
  });

  test('Label Parsial: false setelah saldo awal final + beban ada', () async {
    await bangunSkenario();
    final label = await laporanRepo.labelLaporan(
      tanggalAkhir: '2026-12-06',
      ambangPersen: 2,
    );
    expect(label.parsial, isFalse);
    expect(label.alasan, isEmpty);
    expect(label.jumlahBarisTidakKonsisten, 0);
  });

  test('Label HPP tidak lengkap: batch tanpa biaya di atas ambang',
      () async {
    await bangunSkenario();
    // Batch bernilai (stok 10) tanpa biaya: harga beli 0, HPP 0. Nilai
    // hilang diestimasi dari harga beli referensi obat (10 x 1000).
    final obat = await buatObatDenganStok(
      idSuffix: 'hpp0',
      hargaBeli: 1000,
      qtyStok: 10,
    );
    await appDb.db.update(
      'batch_obat',
      <String, Object?>{'harga_beli_satuan_dasar': 0, 'hpp_tanpa_ppn': 0},
      where: 'obat_id = ?',
      whereArgs: <Object?>[obat.obat.id],
    );

    final diag = await laporanRepo.diagnostikSubledger(
      tanggal: '2026-12-06',
      ambangPersen: 2,
    );
    expect(diag.batchTanpaBiaya.jumlahBatch, 1);
    expect(diag.batchTanpaBiaya.totalQty, 10);
    expect(diag.batchTanpaBiaya.nilaiHilang, 10000);

    final label = await laporanRepo.labelLaporan(
      tanggalAkhir: '2026-12-06',
      ambangPersen: 2,
    );
    expect(
      label.alasan.where((a) => a.contains('HPP tidak lengkap')),
      isNotEmpty,
      reason: 'Nilai hilang 10.000 > ambang 0',
    );
  });

  test('Label Parsial: true saat saldo awal belum final', () async {
    // Database kosong: belum saldo awal final, belum beban.
    final label = await laporanRepo.labelLaporan(
      tanggalAkhir: '2026-12-06',
      ambangPersen: 2,
    );
    expect(label.parsial, isTrue);
    expect(label.alasan, contains('Saldo awal belum final'));
    expect(label.alasan, contains('Belum ada jurnal beban non-kasir'));
  });

  test('RBAC baca laporan: kasir ditolak di lapisan data, APJ boleh',
      () async {
    final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
    final kasir = await penggunaRepo.buatPengguna(
      nama: 'Kasir Laporan',
      peran: PeranPengguna.kasir,
      pin: '123456',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final apj = await penggunaRepo.buatPengguna(
      nama: 'Apt. RBAC Laporan',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA-LAP-1',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
    await expectLater(
      laporanRepo.labaRugi(
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-06',
        aktorId: kasir.id,
      ),
      throwsA(isA<AuthorizationException>()),
    );
    final laporan = await laporanRepo.labaRugi(
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-06',
      aktorId: apj.id,
    );
    expect(laporan.tanggalAkhir, '2026-12-06');
  });

  test('Drilldown jurnal per akun mengembalikan baris jurnal', () async {
    await bangunSkenario();
    final baris = await laporanRepo.drilldownJurnal(
      akunKode: const <String>['4-1000'],
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-31',
    );
    expect(baris.length, 1);
    expect(baris.single.kodeAkun, '4-1000');
    expect(baris.single.kredit, 5000);
    expect(baris.single.nomorJurnal, startsWith('JU-2026-12-'));
  });

  test('CSV Laba Rugi, Arus Kas, dan Neraca memuat baris kunci', () async {
    await bangunSkenario();
    final lr = await laporanRepo.labaRugi(
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-31',
    );
    final csvLr = buildLabaRugiCsv(lr);
    expect(csvLr, contains('Laba Rugi'));
    expect(csvLr, contains('Laba bersih,-2495500'));

    final ak = await laporanRepo.arusKas(
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-31',
    );
    final csvAk = buildArusKasCsv(ak);
    expect(csvAk, contains('Saldo akhir,,9505000,0,9505000'));

    final nr = await laporanRepo.neraca(tanggal: '2026-12-06');
    final csvNr = buildNeracaCsv(nr);
    expect(csvNr, contains('Selisih neraca,,,0'));
  });

  test('Jurnal dengan jumlah baris tidak konsisten terdeteksi label', () async {
    await bangunSkenario();
    // Simulasi data rusak: sisipkan jurnal tanpa baris.
    await appDb.db.insert('jurnal', <String, Object?>{
      'id': 'jurnal-rusak',
      'nomor_jurnal': 'JU-2026-12-A-999',
      'tanggal': '2026-12-06',
      'waktu_posting': '2026-12-06T10:00:00.000',
      'tipe_sumber': 'beban',
      'sumber_id': null,
      'kunci_idempoten': 'beban:rusak:manual',
      'jumlah_baris': 2,
      'total_debit': 0,
      'total_kredit': 0,
      'created_at': '2026-12-06T10:00:00.000',
    });
    final label = await laporanRepo.labelLaporan(
      tanggalAkhir: '2026-12-06',
      ambangPersen: 2,
    );
    expect(label.jumlahBarisTidakKonsisten, 1);
    expect(label.parsial, isTrue);
    expect(
      label.alasan,
      contains('Ada jurnal dengan jumlah baris tidak konsisten'),
    );
  });

  test('Koreksi periode tertutup: laporan tetap bisa dibaca, RBAC baca bebas',
      () async {
    await bangunSkenario();
    // Laporan tidak menulis, jadi periode tertutup tetap bisa dibuka.
    // Periode 2026-12 sudah dibuat otomatis saat jurnal pertama; tutup di sini.
    await appDb.db.update(
      'periode_akuntansi',
      <String, Object?>{'status': 'ditutup'},
      where: 'kode = ?',
      whereArgs: <Object?>['2026-12'],
    );
    final laporan = await laporanRepo.labaRugi(
      tanggalAwal: '2026-12-01',
      tanggalAkhir: '2026-12-31',
    );
    expect(laporan.labaBersih, -2495500);
  });
}
