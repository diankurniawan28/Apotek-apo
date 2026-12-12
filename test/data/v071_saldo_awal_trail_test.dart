import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.7.1 kelompok 4: jejak apoteker pada finalisasi saldo awal dan koreksi
/// resmi lewat jurnal (baris final tidak pernah diubah).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime(2026, 12, 10, 9, 0);

  group('Saldo awal: jejak apoteker dan jurnal koreksi', () {
    late AppDatabase appDb;
    late AkuntansiRepository repo;
    late String kasAkunId;
    late String modalAkunId;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = AkuntansiRepository(appDb, clock: () => now);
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

    Future<void> isiDanFinal() async {
      await repo.simpanSaldoAwalDraft(
        akunId: kasAkunId,
        tanggalBukti: '2026-12-01',
        nominal: 500000,
        noBukti: 'SA-KAS-01',
        aktorId: 'apj-v071',
        aktorPeran: PeranPengguna.apj,
      );
      await repo.simpanSaldoAwalDraft(
        akunId: modalAkunId,
        tanggalBukti: '2026-12-01',
        nominal: 500000,
        noBukti: 'SA-MODAL-01',
        aktorId: 'apj-v071',
        aktorPeran: PeranPengguna.apj,
      );
      await repo.finalisasiSaldoAwal(
        aktorId: 'apj-v071',
        aktorPeran: PeranPengguna.apj,
        namaApoteker: 'Apt. Jejak APJ',
        nomorSipa: 'SIPA-JEJAK-01',
      );
    }

    Future<int> saldoAkun(String akunId) async {
      final rows = await appDb.db.rawQuery('''
        SELECT COALESCE(SUM(jb.debit - jb.kredit), 0) AS saldo
        FROM jurnal_baris jb
        WHERE jb.akun_id = ?
      ''', <Object?>[akunId]);
      return (rows.first['saldo'] as int?) ?? 0;
    }

    test('Finalisasi menyimpan nama apoteker, SIPA, dan waktu', () async {
      await isiDanFinal();
      final rows = await repo.listSaldoAwal();
      final kas = rows.firstWhere((r) => r.akunId == kasAkunId);
      expect(kas.status, StatusSaldoAwal.final_);
      expect(kas.namaApoteker, 'Apt. Jejak APJ');
      expect(kas.nomorSipa, 'SIPA-JEJAK-01');
      expect(kas.dibekukanPada, isNotNull);
      expect(kas.nominal, 500000);
    });

    test('Koreksi: baris final utuh, jurnal seimbang, Neraca berubah',
        () async {
      await isiDanFinal();
      final sebelum = await repo.listSaldoAwal();
      final kasSebelum = sebelum.firstWhere((r) => r.akunId == kasAkunId);
      final saldoAwalKas = await saldoAkun(kasAkunId);
      expect(saldoAwalKas, 500000);

      final hasil = await repo.buatJurnalKoreksiSaldoAwal(
        akunId: kasAkunId,
        nominalBaru: 800000,
        alasan: 'Hasil hitung fisik kas lebih besar',
        aktorId: 'apj-v071',
        aktorPeran: PeranPengguna.apj,
        tanggal: '2026-12-10',
      );
      expect(hasil.nilaiLama, 500000);
      expect(hasil.nilaiBaru, 800000);
      expect(hasil.selisih, 300000);

      // Baris final lama tidak berubah sama sekali.
      final sesudah = await repo.listSaldoAwal();
      final kasSesudah = sesudah.firstWhere((r) => r.akunId == kasAkunId);
      expect(kasSesudah.id, kasSebelum.id);
      expect(kasSesudah.nominal, 500000);
      expect(kasSesudah.status, StatusSaldoAwal.final_);
      expect(kasSesudah.namaApoteker, 'Apt. Jejak APJ');
      expect(kasSesudah.dibekukanPada, kasSebelum.dibekukanPada);

      // Jurnal koreksi seimbang dan Neraca kas naik sesuai koreksi.
      final jurnal = await appDb.db.query(
        'jurnal',
        where: 'id = ?',
        whereArgs: <Object?>[hasil.jurnalId],
        limit: 1,
      );
      expect(jurnal.single['tipe_sumber'], 'koreksi');
      final total = jurnal.single['total_debit'] as int;
      expect(jurnal.single['total_kredit'], total);
      expect(total, 300000);
      expect(await saldoAkun(kasAkunId), 800000);

      // Koreksi juga tercatat di buku besar dengan alasan dan petugas.
      final baris = await appDb.db.query(
        'jurnal_baris',
        where: 'jurnal_id = ?',
        whereArgs: <Object?>[hasil.jurnalId],
      );
      expect(baris.length, 2);
      expect(
        baris.fold<int>(0, (s, b) => s + (b['debit'] as int)),
        baris.fold<int>(0, (s, b) => s + (b['kredit'] as int)),
      );
      expect(jurnal.single['dibuat_oleh'], 'apj-v071');
      expect(jurnal.single['keterangan'], contains('Hasil hitung fisik'));
    });

    test('Koreksi ditolak tanpa saldo awal final / nominal sama / non-APJ',
        () async {
      await expectLater(
        repo.buatJurnalKoreksiSaldoAwal(
          akunId: kasAkunId,
          nominalBaru: 100000,
          alasan: 'Uji',
          aktorId: 'apj-v071',
          aktorPeran: PeranPengguna.apj,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      await isiDanFinal();
      await expectLater(
        repo.buatJurnalKoreksiSaldoAwal(
          akunId: kasAkunId,
          nominalBaru: 500000,
          alasan: 'Nilai sama',
          aktorId: 'apj-v071',
          aktorPeran: PeranPengguna.apj,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        repo.buatJurnalKoreksiSaldoAwal(
          akunId: kasAkunId,
          nominalBaru: 600000,
          alasan: 'Bukan APJ',
          aktorId: 'ttk-1',
          aktorPeran: PeranPengguna.ttk,
        ),
        throwsA(isA<AuthorizationException>()),
      );
    });
  });
}
