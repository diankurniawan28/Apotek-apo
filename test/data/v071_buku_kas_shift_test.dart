import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/buku_kas_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/utils/buku_kas_csv.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.7.1 kelompok 1 & 2: buku kas berbasis `tanggal_kas` dan laporan serah
/// terima kas per shift tanpa tabel saldo baru.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime(2026, 12, 10, 9, 0);

  group('Buku kas berbasis tanggal kas', () {
    late AppDatabase appDb;
    late BukuKasRepository repo;
    late String kasAkunId;
    late String modalAkunId;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = BukuKasRepository(appDb);
      kasAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      modalAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['3-1000'],
      ))
          .single['id'] as String;
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<void> catatJurnal({
      required String id,
      required String tanggal,
      String? tanggalKas,
      required int nominal,
      String tipeSumber = 'modal',
      String? sumberId,
      String? createdAt,
    }) async {
      await appDb.db.insert('jurnal', <String, Object?>{
        'id': id,
        'nomor_jurnal': 'JU-$id',
        'tanggal': tanggal,
        'tanggal_kas': tanggalKas,
        'waktu_posting': '${createdAt ?? tanggal}T10:00:00.000Z',
        'tipe_sumber': tipeSumber,
        'sumber_id': sumberId ?? id,
        'kunci_idempoten': 'uji:$id',
        'jumlah_baris': 2,
        'total_debit': nominal,
        'total_kredit': nominal,
        'created_at': '${createdAt ?? tanggal}T10:00:00.000Z',
      });
      await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$id-d',
        'jurnal_id': id,
        'akun_id': kasAkunId,
        'debit': nominal,
        'kredit': 0,
        'urutan': 0,
      });
      await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$id-k',
        'jurnal_id': id,
        'akun_id': modalAkunId,
        'debit': 0,
        'kredit': nominal,
        'urutan': 1,
      });
    }

    test('Koreksi lintas bulan muncul di bulan tanggal_kas', () async {
      await catatJurnal(
        id: 'kor',
        tanggal: '2026-11-28',
        tanggalKas: '2026-12-02',
        nominal: 300000,
      );

      final desember = await repo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-31',
      );
      expect(desember.baris.length, 1);
      expect(desember.baris.single.tanggal, '2026-12-02');
      expect(desember.baris.single.tanggalJurnal, '2026-11-28');
      expect(desember.baris.single.isTanggalKasFallback, isFalse);
      expect(desember.saldoAwal, 0);
      expect(desember.saldoAkhir, 300000);

      final november = await repo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-11-01',
        tanggalAkhir: '2026-11-30',
      );
      expect(november.baris, isEmpty, reason: 'tanggal jurnal bukan dasar bulan');
      expect(november.saldoAkhir, 0);

      expect(await repo.saldoSampai('akunkas-kas-kecil', sampaiTanggal: '2026-11-30'), 0);
      expect(
        await repo.saldoSampai('akunkas-kas-kecil', sampaiTanggal: '2026-12-31'),
        300000,
      );
    });

    test('Baris lama tanpa tanggal_kas memakai tanggal dan ditandai', () async {
      await catatJurnal(
        id: 'lama',
        tanggal: '2026-12-03',
        nominal: 125000,
      );
      final rekap = await repo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-31',
      );
      final b = rekap.baris.single;
      expect(b.isTanggalKasFallback, isTrue);
      expect(b.tanggal, '2026-12-03');
      final csv = buildBukuKasCsv(rekap, withBom: false);
      expect(csv, contains('2026-12-03 (tanggal jurnal, data lama)'));
      expect(csv, contains('Tanggal Kas,Tanggal Jurnal,Nomor Jurnal,Shift'));
    });

    test('Urutan tanggal_kas lalu created_at', () async {
      await catatJurnal(
        id: 'b',
        tanggal: '2026-12-01',
        tanggalKas: '2026-12-04',
        nominal: 200000,
        createdAt: '2026-12-04T09:00:00.000Z',
      );
      await catatJurnal(
        id: 'a',
        tanggal: '2026-12-01',
        tanggalKas: '2026-12-04',
        nominal: 100000,
        createdAt: '2026-12-04T07:00:00.000Z',
      );
      final rekap = await repo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-04',
        tanggalAkhir: '2026-12-04',
      );
      expect(rekap.baris.map((b) => b.jurnalId), <String>['a', 'b']);
      expect(rekap.baris.map((b) => b.saldo), <int>[100000, 300000]);
    });

    test('Rentang kosong dan akun tanpa jurnal tetap nol', () async {
      final kosong = await repo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-05',
        tanggalAkhir: '2026-12-06',
      );
      expect(kosong.baris, isEmpty);
      expect(kosong.saldoAwal, 0);
      expect(kosong.saldoAkhir, 0);

      final bank = await repo.bukuKas(
        akunKasId: 'akunkas-bank',
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-31',
      );
      expect(bank.baris, isEmpty);
      expect(bank.totalDebit, 0);
      expect(bank.totalKredit, 0);
      expect(bank.saldoAkhir, 0);
    });
  });

  group('Serah terima kas per shift', () {
    late AppDatabase appDb;
    late BukuKasRepository repo;
    late PenggunaRepository penggunaRepo;
    late Pengguna kasir1;
    late Pengguna kasir2;
    late Pengguna apj;
    late Pengguna ttk;
    late String kasAkunId;
    late String modalAkunId;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = BukuKasRepository(appDb);
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      kasAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      modalAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['3-1000'],
      ))
          .single['id'] as String;
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Shift APJ',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-SHIFT-1',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir1 = await penggunaRepo.buatPengguna(
        nama: 'Kasir Satu',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasir2 = await penggunaRepo.buatPengguna(
        nama: 'Kasir Dua',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
      ttk = await penggunaRepo.buatPengguna(
        nama: 'TTK Uji',
        peran: PeranPengguna.ttk,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<void> buatShift({
      required String id,
      required String nomor,
      required Pengguna pemilik,
      required String buka,
      String? tutup,
      int kasFisik = 0,
      int selisih = 0,
    }) async {
      await appDb.db.insert('shift_kasir', <String, Object?>{
        'id': id,
        'nomor_shift': nomor,
        'pengguna_id': pemilik.id,
        'waktu_buka': buka,
        'modal_awal': 0,
        'waktu_tutup': tutup,
        'status': tutup == null ? 'buka' : 'ditutup',
        'kas_fisik': kasFisik,
        'selisih_kas': selisih,
        'apj_penutup_id': tutup == null ? null : apj.id,
        'created_at': buka,
        'updated_at': buka,
      });
    }

    Future<void> catatPenjualan({
      required String jurnalId,
      required String nota,
      required String shiftId,
      required Pengguna pemilik,
      required int nominal,
      required String tanggalKas,
    }) async {
      await appDb.db.insert('transaksi', <String, Object?>{
        'id': 'tx-$jurnalId',
        'nomor_nota': nota,
        'waktu_transaksi': '${tanggalKas}T08:30:00.000Z',
        'subtotal': nominal,
        'total_bayar': nominal,
        'metode_bayar': 'tunai',
        'nominal_diterima': nominal,
        'kembalian': 0,
        'nama_kasir': pemilik.nama,
        'shift_id': shiftId,
        'petugas_id': pemilik.id,
        'created_at': '${tanggalKas}T08:30:00.000Z',
      });
      await appDb.db.insert('jurnal', <String, Object?>{
        'id': jurnalId,
        'nomor_jurnal': 'JU-$jurnalId',
        'tanggal': tanggalKas,
        'tanggal_kas': tanggalKas,
        'waktu_posting': '${tanggalKas}T08:30:00.000Z',
        'tipe_sumber': 'penjualan',
        'sumber_id': 'tx-$jurnalId',
        'kunci_idempoten': 'uji:$jurnalId',
        'no_bukti': nota,
        'jumlah_baris': 2,
        'total_debit': nominal,
        'total_kredit': nominal,
        'created_at': '${tanggalKas}T08:30:00.000Z',
      });
      await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$jurnalId-d',
        'jurnal_id': jurnalId,
        'akun_id': kasAkunId,
        'debit': nominal,
        'kredit': 0,
        'urutan': 0,
      });
      await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$jurnalId-k',
        'jurnal_id': jurnalId,
        'akun_id': modalAkunId,
        'debit': 0,
        'kredit': nominal,
        'urutan': 1,
      });
    }

    Future<void> siapkanDuaShift() async {
      await buatShift(
        id: 's1',
        nomor: 'SH-001',
        pemilik: kasir1,
        buka: '2026-12-05T08:00:00.000Z',
        tutup: '2026-12-05T15:00:00.000Z',
        kasFisik: 460000,
        selisih: 10000,
      );
      await buatShift(
        id: 's2',
        nomor: 'SH-002',
        pemilik: kasir2,
        buka: '2026-12-05T15:00:00.000Z',
        tutup: '2026-12-05T21:00:00.000Z',
        kasFisik: 120000,
        selisih: 0,
      );
      await catatPenjualan(
        jurnalId: 'jp1',
        nota: 'NJ-001',
        shiftId: 's1',
        pemilik: kasir1,
        nominal: 450000,
        tanggalKas: '2026-12-05',
      );
      await catatPenjualan(
        jurnalId: 'jp2',
        nota: 'NJ-002',
        shiftId: 's2',
        pemilik: kasir2,
        nominal: 120000,
        tanggalKas: '2026-12-05',
      );
    }

    test('Dua shift sehari menjumlah ke total harian dan selisihbenar',
        () async {
      await siapkanDuaShift();
      final shift = await repo.bukuKasShift(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-05',
        tanggalAkhir: '2026-12-05',
        aktorId: apj.id,
      );
      expect(shift.baris.length, 2);
      expect(shift.baris[0].nomorShift, 'SH-001');
      expect(shift.baris[0].totalMasuk, 450000);
      expect(shift.baris[0].kasFisik, 460000);
      expect(
        shift.baris[0].kasFisik! - shift.baris[0].saldoAkhir,
        shift.baris[0].selisihKas,
      );
      expect(shift.baris[1].saldoAwal, 450000);
      expect(shift.baris[1].saldoAkhir, 570000);
      expect(shift.totalMasuk, 570000);
      expect(shift.saldoAkhir, 570000);

      final buku = await repo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-05',
        tanggalAkhir: '2026-12-05',
        aktorId: apj.id,
      );
      expect(buku.totalDebit, 570000);
      expect(buku.saldoAkhir, shift.saldoAkhir);
      expect(buku.baris.first.shiftId, 's1');
      expect(buku.baris.first.namaPetugas, 'Kasir Satu');
      expect(buku.baris.first.nomorBuktiSumber, 'NJ-001');

      final csv = buildBukuKasShiftCsv(shift, withBom: false);
      expect(csv, contains('Nomor Shift,Petugas,Waktu Buka'));
      expect(csv, contains('SH-001,Kasir Satu'));
      expect(csv, contains('Apt. Shift APJ'));
    });

    test('Kasir hanya melihat shift sendiri, TTK ditolak', () async {
      await siapkanDuaShift();
      final milikKasir1 = await repo.bukuKasShift(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-05',
        tanggalAkhir: '2026-12-05',
        aktorId: kasir1.id,
      );
      expect(milikKasir1.baris.length, 1);
      expect(milikKasir1.baris.single.nomorShift, 'SH-001');

      await expectLater(
        repo.bukuKasShift(
          akunKasId: 'akunkas-kas-kecil',
          tanggalAwal: '2026-12-05',
          tanggalAkhir: '2026-12-05',
          aktorId: ttk.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
    });
  });
}
