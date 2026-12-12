import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Saldo awal per akun (draft -> final) dan jurnal manual bertemplate dengan
/// otorisasi kedua APJ (Fase 5 langkah 4).
void main() {
  late AppDatabase appDb;
  late AkuntansiRepository akunRepo;
  final now = DateTime(2026, 12, 6, 10, 0);
  const aktorApj1 = 'apj-pembuat';
  const aktorApj2 = 'apj-penyetuju';

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    akunRepo = AkuntansiRepository(appDb, clock: () => now);
  });

  tearDown(() async {
    await appDb.close();
  });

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

  Future<List<Map<String, Object?>>> barisJurnal(String jurnalId) async {
    return appDb.db.rawQuery(
      'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit '
      'FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id '
      'WHERE b.jurnal_id = ? ORDER BY b.urutan',
      <Object?>[jurnalId],
    );
  }

  test('Saldo awal seimbang: final membekukan baris dan posting jurnal per akun',
      () async {
    final kas = await akunIdByKode('1-1000');
    final persediaan = await akunIdByKode('1-1300');
    final utangPbf = await akunIdByKode('2-1000');
    final modal = await akunIdByKode('3-1000');
    await akunRepo.simpanSaldoAwalDraft(
      akunId: kas,
      tanggalBukti: '2026-12-01',
      nominal: 10000000,
      noBukti: 'BA-KAS-001',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akunRepo.simpanSaldoAwalDraft(
      akunId: persediaan,
      tanggalBukti: '2026-12-01',
      nominal: 5000000,
      noBukti: 'BA-STOK-001',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akunRepo.simpanSaldoAwalDraft(
      akunId: utangPbf,
      tanggalBukti: '2026-12-01',
      nominal: 3000000,
      noBukti: 'REKAP-UTANG-001',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akunRepo.simpanSaldoAwalDraft(
      akunId: modal,
      tanggalBukti: '2026-12-01',
      nominal: 12000000,
      noBukti: 'BA-MODAL-001',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );

    final pratinjau = await akunRepo.pratinjauSaldoAwal();
    expect(pratinjau.totalDebit, 15000000);
    expect(pratinjau.totalKredit, 15000000);
    expect(pratinjau.seimbang, isTrue);

    final jumlah = await akunRepo.finalisasiSaldoAwal(
      aktorId: aktorApj2,
      aktorPeran: PeranPengguna.apj,
      namaApoteker: 'Apt. Uji APJ',
      nomorSipa: 'SIPA-UJI-01',
    );
    expect(jumlah, 4);

    final baris = await akunRepo.listSaldoAwal();
    for (final b in baris) {
      expect(b.status, StatusSaldoAwal.final_);
      expect(b.dibekukanPada, isNotNull);
    }

    // Jurnal per akun: debit-normal debit akun/kredit 3-2000, sebaliknya untuk
    // kredit-normal. Kunci idempoten sesuai brief: saldo_awal:<akun_id>.
    final jurnals = await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['saldo_awal'],
      orderBy: 'kunci_idempoten',
    );
    expect(jurnals.length, 4);
    final jurnalKas = jurnals
        .singleWhere((j) => j['kunci_idempoten'] == 'saldo_awal:$kas');
    expect(jurnalKas['tanggal'], '2026-12-01');
    expect(jurnalKas['total_debit'], 10000000);
    final barisKas = await barisJurnal(jurnalKas['id'] as String);
    expect(barisKas[0]['kode'], '1-1000');
    expect(barisKas[0]['debit'], 10000000);
    expect(barisKas[1]['kode'], '3-2000');
    expect(barisKas[1]['kredit'], 10000000);

    final jurnalModal = jurnals
        .singleWhere((j) => j['kunci_idempoten'] == 'saldo_awal:$modal');
    final barisModal = await barisJurnal(jurnalModal['id'] as String);
    expect(barisModal[0]['kode'], '3-2000');
    expect(barisModal[0]['debit'], 12000000);
    expect(barisModal[1]['kode'], '3-1000');
    expect(barisModal[1]['kredit'], 12000000);
  });

  test('Saldo awal tidak seimbang: final ditolak dan draft tetap terbuka',
      () async {
    final kas = await akunIdByKode('1-1000');
    final modal = await akunIdByKode('3-1000');
    await akunRepo.simpanSaldoAwalDraft(
      akunId: kas,
      tanggalBukti: '2026-12-01',
      nominal: 10000000,
      noBukti: 'BA-KAS-002',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akunRepo.simpanSaldoAwalDraft(
      akunId: modal,
      tanggalBukti: '2026-12-01',
      nominal: 7000000,
      noBukti: 'BA-MODAL-002',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );

    final pratinjau = await akunRepo.pratinjauSaldoAwal();
    expect(pratinjau.seimbang, isFalse);

    await expectLater(
      akunRepo.finalisasiSaldoAwal(
        aktorId: aktorApj2,
        aktorPeran: PeranPengguna.apj,
        namaApoteker: 'Apt. Uji APJ',
        nomorSipa: 'SIPA-UJI-01',
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('tidak seimbang'),
        ),
      ),
    );

    final baris = await akunRepo.listSaldoAwal();
    expect(baris.length, 2);
    for (final b in baris) {
      expect(b.status, StatusSaldoAwal.draft);
      expect(b.dibekukanPada, isNull);
    }
    final jurnals = await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['saldo_awal'],
    );
    expect(jurnals, isEmpty);
  });

  test('Saldo awal: bukti wajib, nominal non-negatif, dan bukan akun 3-2000',
      () async {
    final kas = await akunIdByKode('1-1000');
    final labaDitahan = await akunIdByKode('3-2000');
    await expectLater(
      akunRepo.simpanSaldoAwalDraft(
        akunId: kas,
        tanggalBukti: '2026-12-01',
        nominal: 1000,
        noBukti: ' ',
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    await expectLater(
      akunRepo.simpanSaldoAwalDraft(
        akunId: kas,
        tanggalBukti: '2026-12-01',
        nominal: -5,
        noBukti: 'BA-X',
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    await expectLater(
      akunRepo.simpanSaldoAwalDraft(
        akunId: labaDitahan,
        tanggalBukti: '2026-12-01',
        nominal: 1000,
        noBukti: 'BA-LD',
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('RBAC: hanya APJ boleh mengisi, membekukan, dan memproses jurnal manual',
      () async {
    final kas = await akunIdByKode('1-1000');
    await expectLater(
      akunRepo.simpanSaldoAwalDraft(
        akunId: kas,
        tanggalBukti: '2026-12-01',
        nominal: 1000,
        noBukti: 'BA-APD',
        aktorId: 'apd-1',
        aktorPeran: PeranPengguna.apotekerPendamping,
      ),
      throwsA(isA<AuthorizationException>()),
    );
    await expectLater(
      akunRepo.finalisasiSaldoAwal(
        aktorId: 'apd-1',
        aktorPeran: PeranPengguna.apotekerPendamping,
      ),
      throwsA(isA<AuthorizationException>()),
    );
    await expectLater(
      akunRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.beban,
        akunDebitId: kas,
        akunKreditId: kas,
        nominal: 1000,
        tanggal: '2026-12-06',
        dibuatOleh: 'apd-1',
        aktorPeran: PeranPengguna.apotekerPendamping,
      ),
      throwsA(isA<AuthorizationException>()),
    );
  });

  test('Jurnal manual beban: draf -> disetujui APJ kedua mempost jurnal',
      () async {
    final bebanGaji = await akunIdByKode('6-1000');
    final kas = await akunIdByKode('1-1000');
    final draf = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.beban,
      akunDebitId: bebanGaji,
      akunKreditId: kas,
      nominal: 2500000,
      tanggal: '2026-12-05',
      noBukti: 'NOTA-GAJI-12',
      keterangan: 'Gaji tengah bulan',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    expect(draf.status, StatusJurnalManualDraf.menungguOtorisasi);

    // Belum disetujui: belum ada jurnal.
    var jurnals = await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['beban'],
    );
    expect(jurnals, isEmpty);

    final jurnalId = await akunRepo.setujuiJurnalManualDraf(
      drafId: draf.id,
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );

    jurnals = await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['beban'],
    );
    expect(jurnals.length, 1);
    expect(jurnals.single['id'], jurnalId);
    expect(jurnals.single['kunci_idempoten'], 'beban:${draf.id}');
    expect(jurnals.single['total_debit'], 2500000);
    expect(jurnals.single['tanggal_kas'], '2026-12-05',
        reason: 'Kas terlibat, arus kas tercatat');
    final baris = await barisJurnal(jurnalId);
    expect(baris[0]['kode'], '6-1000');
    expect(baris[0]['debit'], 2500000);
    expect(baris[1]['kode'], '1-1000');
    expect(baris[1]['kredit'], 2500000);

    final drafSetelah = (await akunRepo.listJurnalManualDraf(
      status: StatusJurnalManualDraf.disetujui,
    ))
        .single;
    expect(drafSetelah.jurnalId, jurnalId);
    expect(drafSetelah.disetujuiOleh, aktorApj2);

    // Idempoten: draf yang sudah diputus tidak dapat diproses ulang.
    await expectLater(
      akunRepo.setujuiJurnalManualDraf(
        drafId: draf.id,
        disetujuiOleh: aktorApj2,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    jurnals = await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['beban'],
    );
    expect(jurnals.length, 1);
  });

  test('Pembuat tidak dapat menyetujui jurnalnya sendiri', () async {
    final bebanSewa = await akunIdByKode('6-1100');
    final bank = await akunIdByKode('1-1100');
    final draf = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.beban,
      akunDebitId: bebanSewa,
      akunKreditId: bank,
      nominal: 3000000,
      tanggal: '2026-12-05',
      noBukti: 'SEWA-12',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      akunRepo.setujuiJurnalManualDraf(
        drafId: draf.id,
        disetujuiOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<AuthorizationException>()),
    );
  });

  test('Penolakan wajib alasan, draf jadi immutable, dan tidak menjurnal',
      () async {
    final prive = await akunIdByKode('3-1100');
    final kas = await akunIdByKode('1-1000');
    final draf = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.prive,
      akunDebitId: prive,
      akunKreditId: kas,
      nominal: 500000,
      tanggal: '2026-12-05',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      akunRepo.tolakJurnalManualDraf(
        drafId: draf.id,
        alasan: ' ',
        disetujuiOleh: aktorApj2,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    await akunRepo.tolakJurnalManualDraf(
      drafId: draf.id,
      alasan: 'Bukti tidak lengkap',
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );

    final ditolak = (await akunRepo.listJurnalManualDraf(
      status: StatusJurnalManualDraf.ditolak,
    ))
        .single;
    expect(ditolak.disetujuiOleh, aktorApj2);
    expect(ditolak.keterangan, contains('Bukti tidak lengkap'));
    final jurnals = await appDb.db.query('jurnal');
    expect(jurnals, isEmpty);

    // Immutable setelah diputus: UPDATE langsung ditolak trigger.
    await expectLater(
      appDb.db.update(
        'jurnal_manual_draf',
        <String, Object?>{'nominal': 999},
        where: 'id = ?',
        whereArgs: <Object?>[draf.id],
      ),
      throwsA(anything),
    );
  });

  test('Jurnal manual: validasi template, akun sama, dan modal/prive/aset',
      () async {
    final modal = await akunIdByKode('3-1000');
    final kas = await akunIdByKode('1-1000');
    final asetTetap = await akunIdByKode('1-1500');
    final utangLain = await akunIdByKode('2-1200');

    await expectLater(
      akunRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.modal,
        akunDebitId: kas,
        akunKreditId: kas,
        nominal: 1000,
        tanggal: '2026-12-05',
        dibuatOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );

    // Setoran modal: Debit Kas / Kredit Modal.
    final drafModal = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.modal,
      akunDebitId: kas,
      akunKreditId: modal,
      nominal: 20000000,
      tanggal: '2026-12-05',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    final jurnalModal = await akunRepo.setujuiJurnalManualDraf(
      drafId: drafModal.id,
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );
    final kepalaModal = (await appDb.db.query(
      'jurnal',
      where: 'id = ?',
      whereArgs: <Object?>[jurnalModal],
    ))
        .single;
    expect(kepalaModal['tipe_sumber'], 'modal');
    expect(kepalaModal['kunci_idempoten'], 'modal:${drafModal.id}');
    expect(kepalaModal['tanggal_kas'], '2026-12-05');

    // Beli aset tetap tempo: Debit Aset Tetap / Kredit Utang Lain, tanpa
    // tanggal kas karena tidak menyentuh kas/bank.
    final drafAset = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.asetTetap,
      akunDebitId: asetTetap,
      akunKreditId: utangLain,
      nominal: 15000000,
      tanggal: '2026-12-05',
      noBukti: 'INV-KULKAS-1',
      keterangan: 'Kulkas vaksin',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    final jurnalAset = await akunRepo.setujuiJurnalManualDraf(
      drafId: drafAset.id,
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );
    final kepalaAset = (await appDb.db.query(
      'jurnal',
      where: 'id = ?',
      whereArgs: <Object?>[jurnalAset],
    ))
        .single;
    expect(kepalaAset['tipe_sumber'], 'aset_tetap');
    expect(kepalaAset['tanggal_kas'], isNull);
    final barisAset = await barisJurnal(jurnalAset);
    expect(barisAset[0]['kode'], '1-1500');
    expect(barisAset[1]['kode'], '2-1200');
  });

  test('Jurnal koreksi: wajib jurnal asal, bukti, keterangan; periode tertutup ditolak',
      () async {
    final bebanGaji = await akunIdByKode('6-1000');
    final kas = await akunIdByKode('1-1000');

    // Template non-koreksi tidak boleh merujuk jurnal asal.
    await expectLater(
      akunRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.beban,
        akunDebitId: bebanGaji,
        akunKreditId: kas,
        nominal: 1000,
        tanggal: '2026-12-05',
        jurnalAsalId: 'jurnal-palsu',
        dibuatOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );

    // Koreksi wajib jurnal asal yang ada.
    await expectLater(
      akunRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.koreksi,
        akunDebitId: kas,
        akunKreditId: bebanGaji,
        nominal: 1000,
        tanggal: '2026-12-05',
        noBukti: 'KOR-1',
        keterangan: 'Koreksi gaji',
        jurnalAsalId: 'jurnal-palsu',
        dibuatOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );

    // Koreksi wajib bukti dan keterangan.
    final jurnalAsalId = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.beban,
      akunDebitId: bebanGaji,
      akunKreditId: kas,
      nominal: 2500000,
      tanggal: '2026-12-05',
      noBukti: 'NOTA-GAJI-12',
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    ).then(
      (draf) => akunRepo.setujuiJurnalManualDraf(
        drafId: draf.id,
        disetujuiOleh: aktorApj2,
        aktorPeran: PeranPengguna.apj,
      ),
    );

    await expectLater(
      akunRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.koreksi,
        akunDebitId: kas,
        akunKreditId: bebanGaji,
        nominal: 500000,
        tanggal: '2026-12-05',
        keterangan: 'Koreksi gaji berlebih',
        jurnalAsalId: jurnalAsalId,
        dibuatOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );

    final drafKoreksi = await akunRepo.buatJurnalManualDraf(
      template: TemplateJurnalManual.koreksi,
      akunDebitId: kas,
      akunKreditId: bebanGaji,
      nominal: 500000,
      tanggal: '2026-12-05',
      noBukti: 'KOR-GAJI-1',
      keterangan: 'Koreksi gaji berlebih',
      jurnalAsalId: jurnalAsalId,
      dibuatOleh: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    final jurnalKoreksi = await akunRepo.setujuiJurnalManualDraf(
      drafId: drafKoreksi.id,
      disetujuiOleh: aktorApj2,
      aktorPeran: PeranPengguna.apj,
    );
    final kepala = (await appDb.db.query(
      'jurnal',
      where: 'id = ?',
      whereArgs: <Object?>[jurnalKoreksi],
    ))
        .single;
    expect(kepala['tipe_sumber'], 'koreksi');
    expect(kepala['jurnal_asal_id'], jurnalAsalId);
    expect(kepala['kunci_idempoten'], 'koreksi:${drafKoreksi.id}');

    // Periode ditutup: draf baru dan persetujuan ditolak.
    // Periode 2026-12 sudah dibuat otomatis saat jurnal pertama; tutup di sini.
    await appDb.db.update(
      'periode_akuntansi',
      <String, Object?>{'status': 'ditutup'},
      where: 'kode = ?',
      whereArgs: <Object?>['2026-12'],
    );
    await expectLater(
      akunRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.koreksi,
        akunDebitId: kas,
        akunKreditId: bebanGaji,
        nominal: 500000,
        tanggal: '2026-12-06',
        noBukti: 'KOR-GAJI-2',
        keterangan: 'Koreksi setelah tutup buku',
        jurnalAsalId: jurnalAsalId,
        dibuatOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('Finalisasi saldo awal pada periode tertutup ditolak', () async {
    final kas = await akunIdByKode('1-1000');
    final modal = await akunIdByKode('3-1000');
    await akunRepo.simpanSaldoAwalDraft(
      akunId: kas,
      tanggalBukti: '2026-11-30',
      nominal: 10000000,
      noBukti: 'BA-KAS-NOV',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akunRepo.simpanSaldoAwalDraft(
      akunId: modal,
      tanggalBukti: '2026-11-30',
      nominal: 10000000,
      noBukti: 'BA-MODAL-NOV',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await appDb.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-nov-tutup',
      'kode': '2026-11',
      'tanggal_awal': '2026-11-01',
      'tanggal_akhir': '2026-11-30',
      'status': 'ditutup',
      'created_at': '2026-12-06T10:00:00.000',
    });
    await expectLater(
      akunRepo.finalisasiSaldoAwal(
        aktorId: aktorApj2,
        aktorPeran: PeranPengguna.apj,
        namaApoteker: 'Apt. Uji APJ',
        nomorSipa: 'SIPA-UJI-01',
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });
}
