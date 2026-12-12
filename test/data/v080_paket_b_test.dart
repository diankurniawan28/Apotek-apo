import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/absensi_repository.dart';
import 'package:apotek_app/data/repositories/jadwal_shift_repository.dart';
import 'package:apotek_app/data/repositories/member_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/target_penjualan_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/target_penjualan.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.8.0 Paket B: absensi, jadwal kerja, target kasir, dan member poin.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('Migrasi v12 -> v13', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v13_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('Tabel SDM dibuat, data lama tetap, migrasi idempoten', () async {
      final dbPath = p.join(tempDir.path, 'apotek_v13.db');
      final v12 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 12,
      );
      final pengaturanLama = await v12.db.query('pengaturan_apotek');
      expect(pengaturanLama, isNotEmpty);
      await v12.close();

      final latest = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final tables = await latest.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = tables.map((row) => row['name']).toSet();
      for (final t in <String>[
        'absensi',
        'jadwal_shift',
        'jadwal_shift_revisi',
        'target_penjualan',
        'member_poin_mutasi',
      ]) {
        expect(names, contains(t), reason: 'tabel $t harus ada');
      }
      final pengaturanBaru = await latest.db.query('pengaturan_apotek');
      expect(pengaturanBaru, hasLength(pengaturanLama.length));
      expect(await latest.db.query('member'), isEmpty);

      // Menjalankan ulang skema v13 tidak boleh gagal / menggandakan.
      await AppDatabase.applyV13Schema(latest.db);
      await AppDatabase.applyV13Schema(latest.db);
      expect(await latest.db.query('member'), isEmpty);
      await latest.close();
    });
  });

  group('Absensi', () {
    late AppDatabase appDb;
    late AbsensiRepository repo;
    late Pengguna apj;
    late Pengguna kasir;
    final jam = DateTime(2026, 12, 12, 8, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = AbsensiRepository(appDb, clock: () => jam);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => jam);
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Absensi',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-ABS-1',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir = await penggunaRepo.buatPengguna(
        nama: 'Kasir Absensi',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
    });

    tearDown(() async => appDb.close());

    test('Absen dobel ditolak', () async {
      await repo.catatMasuk(
        petugasId: apj.id,
        tanggal: '2026-12-12',
        shiftId: 'pagi',
        aktorId: apj.id,
      );
      await expectLater(
        repo.catatMasuk(
          petugasId: apj.id,
          tanggal: '2026-12-12',
          shiftId: 'pagi',
          aktorId: apj.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(await repo.listAbsensi(bulan: '2026-12'), hasLength(1));
    });

    test('Jam pulang sebelum masuk ditolak', () async {
      final a = await repo.catatMasuk(
        petugasId: apj.id,
        tanggal: '2026-12-12',
        shiftId: 'pagi',
        aktorId: apj.id,
      );
      await expectLater(
        repo.catatPulang(
          petugasId: apj.id,
          tanggal: '2026-12-12',
          shiftId: 'pagi',
          aktorId: apj.id,
          jamPulang: '2026-12-11T23:00:00Z',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect(a.sudahPulang, isFalse);
    });

    test('Tanggal masa depan ditolak', () async {
      await expectLater(
        repo.catatMasuk(
          petugasId: apj.id,
          tanggal: '2026-12-13',
          shiftId: 'pagi',
          aktorId: apj.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Kasir tidak bisa absen untuk orang lain', () async {
      await expectLater(
        repo.catatMasuk(
          petugasId: apj.id,
          tanggal: '2026-12-12',
          shiftId: 'pagi',
          aktorId: kasir.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      // Untuk dirinya sendiri tetap boleh.
      await repo.catatMasuk(
        petugasId: kasir.id,
        tanggal: '2026-12-12',
        shiftId: 'pagi',
        aktorId: kasir.id,
      );
      expect(await repo.listAbsensi(bulan: '2026-12'), hasLength(1));
    });

    test('Koreksi APJ tercatat siapa dan alasannya, non-APJ ditolak', () async {
      final a = await repo.catatMasuk(
        petugasId: kasir.id,
        tanggal: '2026-12-12',
        shiftId: 'pagi',
        aktorId: kasir.id,
      );
      await expectLater(
        repo.koreksiAbsensi(
          absensiId: a.id,
          aktorId: kasir.id,
          alasan: 'Salah input',
          jamMasuk: '2026-12-12T07:30:00Z',
        ),
        throwsA(isA<AuthorizationException>()),
      );
      final koreksi = await repo.koreksiAbsensi(
        absensiId: a.id,
        aktorId: apj.id,
        alasan: 'Datang lebih awal',
        jamMasuk: '2026-12-12T07:30:00Z',
      );
      expect(koreksi.koreksiOleh, apj.id);
      expect(koreksi.alasanKoreksi, 'Datang lebih awal');
      expect(koreksi.jamMasuk, '2026-12-12T07:30:00Z');
    });

    test('Rekap bulanan cocok dengan daftar absensi dan ekspor CSV', () async {
      await repo.catatMasuk(
        petugasId: apj.id,
        tanggal: '2026-12-01',
        shiftId: 'pagi',
        aktorId: apj.id,
        jamMasuk: '2026-12-01T08:00:00Z',
      );
      await repo.catatPulang(
        petugasId: apj.id,
        tanggal: '2026-12-01',
        shiftId: 'pagi',
        aktorId: apj.id,
        jamPulang: '2026-12-01T14:00:00Z',
      );
      await repo.catatMasuk(
        petugasId: apj.id,
        tanggal: '2026-12-02',
        shiftId: 'siang',
        aktorId: apj.id,
        jamMasuk: '2026-12-02T14:10:00Z',
      );
      final daftar = await repo.listAbsensi(bulan: '2026-12');
      final rekap = await repo.rekapBulanan('2026-12');
      expect(rekap, hasLength(1));
      expect(rekap.first.jumlahHari, daftar.length);
      expect(rekap.first.totalMenit, 360); // 6 jam pada hari pertama
      final csv = await repo.eksporCsvBulanan('2026-12');
      expect(csv, contains('Apt. Absensi'));
      expect(csv, contains(',2,360,'));
    });
  });

  group('Jadwal kerja', () {
    late AppDatabase appDb;
    late JadwalShiftRepository repo;
    late Pengguna apj;
    late Pengguna apoteker;
    late Pengguna kasir1;
    late Pengguna kasir2;
    final jam = DateTime(2026, 12, 12, 9, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = JadwalShiftRepository(appDb, clock: () => jam);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => jam);
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Jadwal',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-JDW-1',
        pinIterationsOverride: PinHasher.minIterations,
      );
      apoteker = await penggunaRepo.buatPengguna(
        nama: 'Apt. Pendamping Jadwal',
        peran: PeranPengguna.apotekerPendamping,
        pin: '123456',
        nomorSipa: 'SIPA-JDW-2',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir1 = await penggunaRepo.buatPengguna(
        nama: 'Kasir Jadwal 1',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir2 = await penggunaRepo.buatPengguna(
        nama: 'Kasir Jadwal 2',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
    });

    tearDown(() async => appDb.close());

    test('Satu petugas hanya satu shift per hari', () async {
      await repo.simpanJadwal(
        tanggal: '2026-12-14',
        shiftId: 'pagi',
        petugasId: kasir1.id,
        aktorId: apj.id,
      );
      await expectLater(
        repo.simpanJadwal(
          tanggal: '2026-12-14',
          shiftId: 'siang',
          petugasId: kasir1.id,
          aktorId: apj.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Shift yang sama tidak diisi dua orang dengan peran sama', () async {
      await repo.simpanJadwal(
        tanggal: '2026-12-14',
        shiftId: 'pagi',
        petugasId: kasir1.id,
        aktorId: apj.id,
      );
      await expectLater(
        repo.simpanJadwal(
          tanggal: '2026-12-14',
          shiftId: 'pagi',
          petugasId: kasir2.id,
          aktorId: apj.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Hanya APJ yang menyetujui final', () async {
      final j = await repo.simpanJadwal(
        tanggal: '2026-12-14',
        shiftId: 'pagi',
        petugasId: kasir1.id,
        aktorId: apj.id,
      );
      await expectLater(
        repo.setujuiJadwal(jadwalId: j.id, aktorId: apoteker.id),
        throwsA(isA<AuthorizationException>()),
      );
      final finalJadwal = await repo.setujuiJadwal(
        jadwalId: j.id,
        aktorId: apj.id,
      );
      expect(finalJadwal.status.dbValue, 'final');
      expect(finalJadwal.disetujuiOleh, apj.id);
    });

    test('Revisi final tersimpan sebagai riwayat, bukan menimpa', () async {
      final j = await repo.simpanJadwal(
        tanggal: '2026-12-14',
        shiftId: 'pagi',
        petugasId: kasir1.id,
        aktorId: apj.id,
      );
      await repo.setujuiJadwal(jadwalId: j.id, aktorId: apj.id);
      await repo.revisiJadwal(
        jadwalId: j.id,
        aktorId: apj.id,
        shiftId: 'siang',
        catatan: 'Tukar shift karena sakit',
      );
      final rows = await repo.listRevisi(j.id);
      expect(rows, hasLength(2));
      // Riwayat punya dua baris; urutannya tidak diuji karena di jam tes
      // (clock dipaku) kedua baris bisa berbagi waktu yang sama.
      expect(rows.map((r) => r.statusSesudah).toSet(), <String>{'final'});
      expect(
        rows.map((r) => r.catatan).toSet(),
        containsAll(<String>['Disetujui final', 'Tukar shift karena sakit']),
      );
      final sekarang = await repo.getJadwal(j.id);
      expect(sekarang!.shiftId, 'siang');
    });

    test('Salin minggu lalu dan laporan jadwal vs absensi', () async {
      await repo.simpanJadwal(
        tanggal: '2026-12-08',
        shiftId: 'pagi',
        petugasId: apj.id,
        aktorId: apj.id,
      );
      final disalin = await repo.salinMingguLalu(
        tanggalAwal: '2026-12-14',
        aktorId: apj.id,
      );
      expect(disalin, 1);
      final jadwal = await repo.listJadwal(
        tanggalAwal: '2026-12-14',
        tanggalAkhir: '2026-12-20',
      );
      expect(jadwal, hasLength(1));
      expect(jadwal.first.tanggal, '2026-12-15');

      var laporan = await repo.laporanJadwalVsAbsensi(
        tanggalAwal: '2026-12-14',
        tanggalAkhir: '2026-12-20',
      );
      expect(laporan, hasLength(1));
      expect(laporan.first.adaAbsensiMasuk, isFalse);

      await appDb.db.insert('absensi', <String, Object?>{
        'id': 'abs-laporan',
        'petugas_id': apj.id,
        'tanggal': '2026-12-15',
        'shift_id': 'pagi',
        'jam_masuk': '2026-12-15T08:00:00Z',
        'device_id': 'local',
        'created_at': '2026-12-15T08:00:00Z',
        'updated_at': '2026-12-15T08:00:00Z',
      });
      laporan = await repo.laporanJadwalVsAbsensi(
        tanggalAwal: '2026-12-14',
        tanggalAkhir: '2026-12-20',
      );
      expect(laporan.first.adaAbsensiMasuk, isTrue);
    });
  });

  group('Target penjualan', () {
    late AppDatabase appDb;
    late TargetPenjualanRepository repo;
    late Pengguna apj;
    late Pengguna kasir;
    final jam = DateTime(2026, 12, 12, 9, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = TargetPenjualanRepository(appDb, clock: () => jam);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => jam);
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Target',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-TGT-1',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir = await penggunaRepo.buatPengguna(
        nama: 'Kasir Target',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
    });

    tearDown(() async => appDb.close());

    Future<void> tambahTransaksi({
      required String id,
      required int total,
      required String waktu,
      String status = 'selesai',
    }) async {
      await appDb.db.insert('transaksi', <String, Object?>{
        'id': id,
        'nomor_nota': 'NOTA-$id',
        'waktu_transaksi': waktu,
        'status_transaksi': status,
        'subtotal': total,
        'total_bayar': total,
        'metode_bayar': 'tunai',
        'nominal_diterima': total,
        'kembalian': 0,
        'nama_kasir': 'Kasir Target',
        'petugas_id': kasir.id,
        'created_at': waktu,
      });
    }

    test('Realisasi dihitung dari transaksi dan ikut berubah saat void',
        () async {
      await tambahTransaksi(
        id: 't1',
        total: 100000,
        waktu: '2026-12-05 10:00:00',
      );
      await tambahTransaksi(
        id: 't2',
        total: 50000,
        waktu: '2026-12-06 10:00:00',
      );
      await tambahTransaksi(
        id: 't3',
        total: 990000,
        waktu: '2027-01-02 10:00:00',
      );
      await repo.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.petugas,
        petugasId: kasir.id,
        aktorId: apj.id,
        nominal: 200000,
      );
      final target = (await repo.listRealisasi('2026-12')).single;
      expect(target.realisasi, 150000);
      expect(target.sisa, 50000);
      expect(target.persenBasisPoin, 7500);
      expect(target.persenTeks, '75,00%');

      await appDb.db.update(
        'transaksi',
        <String, Object?>{
          'status_transaksi': 'dibatalkan',
          'dibatalkan_pada': '2026-12-07T10:00:00Z',
          'alasan_batal': 'Uji void',
          'dibatalkan_oleh': apj.id,
        },
        where: 'id = ?',
        whereArgs: <Object?>['t2'],
      );
      final setelah = (await repo.listRealisasi('2026-12')).single;
      expect(setelah.realisasi, 100000);
      expect(setelah.sisa, 100000);
      expect(setelah.persenBasisPoin, 5000);
    });

    test('Retur pelanggan mengurangi realisasi', () async {
      await tambahTransaksi(
        id: 't1',
        total: 100000,
        waktu: '2026-12-05 10:00:00',
      );
      await repo.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.toko,
        aktorId: apj.id,
        nominal: 200000,
      );
      await appDb.db.insert('retur_penjualan', <String, Object?>{
        'id': 'r1',
        'nomor_retur': 'RET-1',
        'transaksi_id': 't1',
        'waktu_retur': '2026-12-06 10:00:00',
        'alasan_retur': 'Kemasan rusak',
        'total_nilai_retur': 25000,
        'petugas': 'Kasir Target',
        'created_at': '2026-12-06 10:00:00',
      });
      final target = (await repo.listRealisasi('2026-12')).single;
      expect(target.realisasi, 75000);
      expect(target.sisa, 125000);
      expect(target.persenBasisPoin, 3750);
    });

    test('Persentase deterministik tanpa float', () async {
      await tambahTransaksi(
        id: 't1',
        total: 10000,
        waktu: '2026-12-05 10:00:00',
      );
      await repo.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.toko,
        aktorId: apj.id,
        nominal: 30000,
      );
      final target = (await repo.listRealisasi('2026-12')).single;
      expect(target.persenBasisPoin, 3333);
      expect(target.persenTeks, '33,33%');
      expect(target.realisasi, isA<int>());
    });

    test('Hanya APJ yang boleh mengubah target', () async {
      await expectLater(
        repo.setTarget(
          periode: '2026-12',
          sasaran: SasaranTargetPenjualan.toko,
          aktorId: kasir.id,
          nominal: 500000,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      await repo.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.toko,
        aktorId: apj.id,
        nominal: 500000,
      );
      expect(await repo.listTarget('2026-12'), hasLength(1));
    });

    test('Nominal 0 menghapus target', () async {
      await repo.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.toko,
        aktorId: apj.id,
        nominal: 500000,
      );
      await repo.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.toko,
        aktorId: apj.id,
        nominal: 0,
      );
      expect(await repo.listTarget('2026-12'), isEmpty);
    });
  });

  group('Member poin', () {
    late AppDatabase appDb;
    late MemberRepository repo;
    late Pengguna apj;
    late Pengguna kasir;
    final jam = DateTime(2026, 12, 12, 9, 0);

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = MemberRepository(appDb, clock: () => jam);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => jam);
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Member',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-MBR-1',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir = await penggunaRepo.buatPengguna(
        nama: 'Kasir Member',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
    });

    tearDown(() async => appDb.close());

    test('Earn ganda untuk transaksi sama tidak menggandakan poin', () async {
      final m = await repo.simpanMember(
        nama: 'Budi',
        telepon: '081200001111',
        aktorId: kasir.id,
      );
      final pertama = await repo.catatEarn(
        memberId: m.id,
        poin: 10,
        rujukanTransaksiId: 'trx-77',
        aktorId: kasir.id,
      );
      final kedua = await repo.catatEarn(
        memberId: m.id,
        poin: 10,
        rujukanTransaksiId: 'trx-77',
        aktorId: kasir.id,
      );
      expect(kedua.id, pertama.id);
      expect(await repo.saldoPoin(m.id), 10);
      expect(await repo.listMutasi(m.id), hasLength(1));
    });

    test('Redeem melebihi saldo ditolak, redeem sah mengurangi saldo',
        () async {
      final m = await repo.simpanMember(nama: 'Sari', aktorId: kasir.id);
      await repo.catatEarn(
        memberId: m.id,
        poin: 10,
        rujukanTransaksiId: 'trx-88',
        aktorId: kasir.id,
      );
      await expectLater(
        repo.redeem(
          memberId: m.id,
          poin: 11,
          alasan: 'Tukar hadiah',
          aktorId: kasir.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await repo.redeem(
        memberId: m.id,
        poin: 4,
        alasan: 'Tukar sabun',
        aktorId: kasir.id,
      );
      expect(await repo.saldoPoin(m.id), 6);
      expect(
        (await repo.listMember()).first.saldoPoin,
        await repo.saldoPoin(m.id),
      );
    });

    test('Redeem tanpa alasan ditolak', () async {
      final m = await repo.simpanMember(nama: 'Tanpa Alasan', aktorId: kasir.id);
      await repo.catatEarn(
        memberId: m.id,
        poin: 5,
        rujukanTransaksiId: 'trx-99',
        aktorId: kasir.id,
      );
      await expectLater(
        repo.redeem(
          memberId: m.id,
          poin: 1,
          alasan: '   ',
          aktorId: kasir.id,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Koreksi poin hanya APJ dan wajib alasan', () async {
      final m = await repo.simpanMember(nama: 'Koreksi', aktorId: kasir.id);
      await expectLater(
        repo.koreksi(
          memberId: m.id,
          poin: 5,
          alasan: 'Bonus',
          aktorId: kasir.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      final koreksi = await repo.koreksi(
        memberId: m.id,
        poin: 5,
        alasan: 'Bonus ulang tahun',
        aktorId: apj.id,
      );
      expect(koreksi.dibuatOleh, apj.id);
      expect(await repo.saldoPoin(m.id), 5);
    });
  });
}
