import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/data/repositories/tutup_buku_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Tutup buku bulanan (brief Bagian 6): minta tutup, konfirmasi perangkat,
/// penutupan, dan penolakan jurnal pada periode ditutup.
void main() {
  late AppDatabase appDb;
  late AkuntansiRepository akuntansiRepo;
  late TutupBukuRepository tutupRepo;
  final now = DateTime(2026, 12, 6, 10, 0);
  const aktorApj1 = 'apj-pembuat';
  const aktorApj2 = 'apj-penyetuju';

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    akuntansiRepo = AkuntansiRepository(appDb, clock: () => now);
    tutupRepo = TutupBukuRepository(appDb, clock: () => now);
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

  Future<String> deviceIdLokal() async {
    final rows = await appDb.db.query(
      'sync_state',
      columns: <String>['device_id'],
      where: 'id = ?',
      whereArgs: <Object?>['default'],
      limit: 1,
    );
    return rows.first['device_id'] as String;
  }

  /// Unit test ini tidak punya server sync; event akuntansi yang masuk
  /// outbox dianggap sudah terkirim dengan mengosongkan outbox.
  Future<void> kosongkanOutbox() async {
    await appDb.db.delete('sync_outbox');
  }

  /// Saldo awal seimbang yang sudah final: kas 10.000.000, modal 10.000.000.
  /// Tidak menyisakan draft, shift, atau outbox tertunda.
  Future<String> buatPeriodeDenganSaldoAwalFinal() async {
    final kas = await akunIdByKode('1-1000');
    final modal = await akunIdByKode('3-1000');
    await akuntansiRepo.simpanSaldoAwalDraft(
      akunId: kas,
      tanggalBukti: '2026-12-01',
      nominal: 10000000,
      noBukti: 'BA-KAS-TB',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.simpanSaldoAwalDraft(
      akunId: modal,
      tanggalBukti: '2026-12-01',
      nominal: 10000000,
      noBukti: 'BA-MODAL-TB',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await akuntansiRepo.finalisasiSaldoAwal(
      aktorId: aktorApj2,
      aktorPeran: PeranPengguna.apj,
      namaApoteker: 'Apt. Uji APJ',
      nomorSipa: 'SIPA-UJI-01',
    );
    final rows = await appDb.db.query(
      'periode_akuntansi',
      where: 'kode = ?',
      whereArgs: <Object?>['2026-12'],
      limit: 1,
    );
    return rows.first['id'] as String;
  }

  test('Jurnal pertama di bulan itu otomatis membuat periode terbuka',
      () async {
    await buatPeriodeDenganSaldoAwalFinal();
    final periode = await appDb.db.query(
      'periode_akuntansi',
      where: 'kode = ?',
      whereArgs: <Object?>['2026-12'],
      limit: 1,
    );
    expect(periode, isNotEmpty);
    expect(periode.first['status'], 'terbuka');
    expect(periode.first['tanggal_awal'], '2026-12-01');
    expect(periode.first['tanggal_akhir'], '2026-12-31');
  });

  test('Minta tutup hanya APJ; status menunggu konfirmasi; baris perangkat dibuat',
      () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await expectLater(
      tutupRepo.mintatTutup(
        periodeId: periodeId,
        aktorId: 'pendamping',
        aktorPeran: PeranPengguna.apotekerPendamping,
      ),
      throwsA(isA<AuthorizationException>()),
    );
    await expectLater(
      tutupRepo.mintatTutup(
        periodeId: periodeId,
        aktorId: 'ttk',
        aktorPeran: PeranPengguna.ttk,
      ),
      throwsA(isA<AuthorizationException>()),
    );

    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    final periode = await appDb.db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
      limit: 1,
    );
    expect(periode.first['status'], 'menunggu_konfirmasi');
    expect(periode.first['diminta_tutup_pada'], isNotNull);
    final konf = await appDb.db.query(
      'periode_tutup_konfirmasi',
      where: 'periode_id = ?',
      whereArgs: <Object?>[periodeId],
    );
    expect(konf.length, 1);
    expect(konf.first['device_id'], await deviceIdLokal());
    expect(konf.first['status'], 'menunggu');
  });

  test('Konfirmasi tolak membatalkan permintaan dan periode kembali terbuka',
      () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await tutupRepo.konfirmasiTutup(
      periodeId: periodeId,
      setuju: false,
      aktorId: aktorApj2,
      aktorPeran: PeranPengguna.apj,
      namaApoteker: 'Apt. Uji APJ',
      nomorSipa: 'SIPA-UJI-01',
    );
    final periode = await appDb.db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
      limit: 1,
    );
    expect(periode.first['status'], 'terbuka');
    expect(periode.first['diminta_tutup_pada'], isNull);
    final konf = await appDb.db.query(
      'periode_tutup_konfirmasi',
      where: 'periode_id = ?',
      whereArgs: <Object?>[periodeId],
    );
    expect(konf.first['status'], 'tolak');
  });

  test('TTK dan kasir tidak bisa mengonfirmasi tutup (RBAC)', () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      tutupRepo.konfirmasiTutup(
        periodeId: periodeId,
        setuju: true,
        aktorId: 'ttk',
        aktorPeran: PeranPengguna.ttk,
      ),
      throwsA(isA<AuthorizationException>()),
    );
  });

  test('Tutup ditolak saat masih ada saldo awal draft', () async {
    final kas = await akunIdByKode('1-1000');
    await akuntansiRepo.simpanSaldoAwalDraft(
      akunId: kas,
      tanggalBukti: '2026-12-01',
      nominal: 10000000,
      noBukti: 'BA-KAS-TB2',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    // Modal sengaja tidak diisi: finalisasi ditolak karena tidak seimbang,
    // draft kas tetap ada. Periode dibuka manual (belum ada jurnal).
    await expectLater(
      akuntansiRepo.finalisasiSaldoAwal(
        aktorId: aktorApj2,
        aktorPeran: PeranPengguna.apj,
        namaApoteker: 'Apt. Uji APJ',
        nomorSipa: 'SIPA-UJI-01',
      ),
      throwsA(isA<DomainValidationException>()),
    );
    final periode = await tutupRepo.bukaPeriode(
      kode: '2026-12',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    final periodeId = periode.id;
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      tutupRepo.tutupPeriode(
        periodeId: periodeId,
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('saldo awal draft'),
        ),
      ),
    );
  });

  test('Tutup ditolak saat masih ada shift kasir buka', () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await appDb.db.insert('pengguna', <String, Object?>{
      'id': 'pgw-kasir',
      'nama': 'Kasir Uji',
      'peran': 'kasir',
      'pin_hash': 'x',
      'pin_salt': 'y',
      'created_at': '2026-12-06T10:00:00.000',
      'updated_at': '2026-12-06T10:00:00.000',
    });
    await appDb.db.insert('shift_kasir', <String, Object?>{
      'id': 'shift-buka',
      'nomor_shift': 'SH-TB-1',
      'pengguna_id': 'pgw-kasir',
      'waktu_buka': '2026-12-06T08:00:00.000',
      'status': 'buka',
      'created_at': '2026-12-06T08:00:00.000',
      'updated_at': '2026-12-06T08:00:00.000',
    });
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      tutupRepo.tutupPeriode(
        periodeId: periodeId,
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('shift kasir'),
        ),
      ),
    );
  });

  test('Tutup ditolak saat ada jurnal tidak konsisten', () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await appDb.db.insert('jurnal', <String, Object?>{
      'id': 'jurnal-rusak-tb',
      'nomor_jurnal': 'JU-2026-12-A-998',
      'tanggal': '2026-12-05',
      'waktu_posting': '2026-12-05T10:00:00.000',
      'tipe_sumber': 'beban',
      'sumber_id': null,
      'kunci_idempoten': 'beban:rusak:tb',
      'jumlah_baris': 2,
      'total_debit': 0,
      'total_kredit': 0,
      'created_at': '2026-12-05T10:00:00.000',
    });
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      tutupRepo.tutupPeriode(
        periodeId: periodeId,
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('jurnal'),
        ),
      ),
    );
  });

  test('Tutup ditolak saat outbox belum kosong', () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await kosongkanOutbox();
    await appDb.db.insert('sync_outbox', <String, Object?>{
      'event_id': 'evt-tb-1',
      'aggregate_type': 'jurnal',
      'aggregate_id': 'x',
      'event_type': 'posted',
      'hlc_timestamp': '2026-12-06T10:00:00.000',
      'source_device_id': await deviceIdLokal(),
      'payload_json': '{}',
      'created_at': '2026-12-06T10:00:00.000',
    });
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      tutupRepo.tutupPeriode(
        periodeId: periodeId,
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('outbox'),
        ),
      ),
    );
  });

  test('Tutup ditolak saat belum ada konfirmasi perangkat', () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await expectLater(
      tutupRepo.tutupPeriode(
        periodeId: periodeId,
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('Alur lengkap: minta tutup, setuju, tutup sukses; jurnal periode ditutup ditolak',
      () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await kosongkanOutbox();
    await tutupRepo.mintatTutup(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    await kosongkanOutbox();
    await tutupRepo.konfirmasiTutup(
      periodeId: periodeId,
      setuju: true,
      aktorId: aktorApj2,
      aktorPeran: PeranPengguna.apj,
      namaApoteker: 'Apt. Uji APJ',
      nomorSipa: 'SIPA-UJI-01',
    );
    await kosongkanOutbox();
    await tutupRepo.tutupPeriode(
      periodeId: periodeId,
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    final periode = await appDb.db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
      limit: 1,
    );
    expect(periode.first['status'], 'ditutup');
    expect(periode.first['ditutup_pada'], isNotNull);
    expect(periode.first['ditutup_oleh'], aktorApj1);

    // Jurnal manual baru pada periode ditutup ditolak sejak pembuatan draf.
    final bebanGaji = await akunIdByKode('6-1000');
    final kas = await akunIdByKode('1-1000');
    await expectLater(
      akuntansiRepo.buatJurnalManualDraf(
        template: TemplateJurnalManual.beban,
        akunDebitId: bebanGaji,
        akunKreditId: kas,
        nominal: 1000,
        tanggal: '2026-12-06',
        noBukti: 'NOTA-TB-1',
        dibuatOleh: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('ditutup'),
        ),
      ),
    );
  });

  test('bukaPeriode: hanya APJ, format salah dan duplikat ditolak', () async {
    await expectLater(
      tutupRepo.bukaPeriode(
        kode: '2027-01',
        aktorId: 'pendamping',
        aktorPeran: PeranPengguna.apotekerPendamping,
      ),
      throwsA(isA<AuthorizationException>()),
    );
    await expectLater(
      tutupRepo.bukaPeriode(
        kode: '2027-13',
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    await expectLater(
      tutupRepo.bukaPeriode(
        kode: 'Januari',
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(isA<DomainValidationException>()),
    );
    final periode = await tutupRepo.bukaPeriode(
      kode: '2027-01',
      aktorId: aktorApj1,
      aktorPeran: PeranPengguna.apj,
    );
    expect(periode.status, 'terbuka');
    expect(periode.tanggalAwal, '2027-01-01');
    expect(periode.tanggalAkhir, '2027-01-31');
    await expectLater(
      tutupRepo.bukaPeriode(
        kode: '2027-01',
        aktorId: aktorApj1,
        aktorPeran: PeranPengguna.apj,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'message',
          contains('sudah terdaftar'),
        ),
      ),
    );
  });

  test('listPeriode dan pratinjauSyarat mengembalikan status dan syarat',
      () async {
    final periodeId = await buatPeriodeDenganSaldoAwalFinal();
    await kosongkanOutbox();
    final daftar = await tutupRepo.listPeriode();
    expect(daftar.length, 1);
    expect(daftar.single.kode, '2026-12');
    expect(daftar.single.status, 'terbuka');
    expect(daftar.single.semuaPerangkatSetuju, isFalse);

    final syarat = await tutupRepo.pratinjauSyarat(periodeId: periodeId);
    expect(syarat.length, 4);
    // Tiga syarat pertama hijau; syarat konfirmasi belum terpenuhi karena
    // periode masih terbuka dan belum ada permintaan tutup.
    for (final s in syarat.take(3)) {
      expect(s.terpenuhi, isTrue, reason: s.nama);
    }
    expect(syarat.last.terpenuhi, isFalse);
    expect(syarat.last.detail, contains('Belum ada baris konfirmasi'));
  });
}
