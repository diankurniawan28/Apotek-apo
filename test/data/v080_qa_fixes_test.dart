import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/rak_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Perbaikan audit QA v0.7.1 yang masuk ke v0.8.0.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime(2026, 12, 12, 9, 0);

  group('Jurnal koreksi saldo awal memakai APJ pemanggil', () {
    late AppDatabase appDb;
    late SyncRepository syncRepo;
    late AkuntansiRepository akuntansi;
    late Pengguna apj;
    late Pengguna apjLain;
    late Pengguna ttk;
    late String kasAkunId;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      syncRepo = SyncRepository(appDb, clock: () => now);
      akuntansi = AkuntansiRepository(appDb, clock: () => now);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Pemanggil',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-PANGGIL-1',
        pinIterationsOverride: PinHasher.minIterations,
      );
      apjLain = await penggunaRepo.buatPengguna(
        nama: 'Apt. Lain',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-PANGGIL-2',
        pinIterationsOverride: PinHasher.minIterations,
      );
      ttk = await penggunaRepo.buatPengguna(
        nama: 'TTK Pemanggil',
        peran: PeranPengguna.ttk,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );
      kasAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      final modalAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['3-1000'],
      ))
          .single['id'] as String;
      await akuntansi.simpanSaldoAwalDraft(
        akunId: kasAkunId,
        tanggalBukti: '2026-12-01',
        nominal: 500000,
        noBukti: 'SA-KAS-QA',
        aktorId: apj.id,
        aktorPeran: PeranPengguna.apj,
      );
      await akuntansi.simpanSaldoAwalDraft(
        akunId: modalAkunId,
        tanggalBukti: '2026-12-01',
        nominal: 500000,
        noBukti: 'SA-MODAL-QA',
        aktorId: apj.id,
        aktorPeran: PeranPengguna.apj,
      );
      await akuntansi.finalisasiSaldoAwal(
        aktorId: apj.id,
        aktorPeran: PeranPengguna.apj,
        namaApoteker: apj.nama,
        nomorSipa: 'SIPA-PANGGIL-1',
      );
      await syncRepo.getSyncState();
      await appDb.db.insert('sync_konflik', <String, Object?>{
        'id': 'konflik-saldo-qa',
        'tipe_konflik': 'konflik_saldo_awal_nominal',
        'tingkat': 'sedang',
        'status': 'terbuka',
        'entitas_id': kasAkunId,
        'ringkasan': 'Nominal saldo awal beda antar perangkat',
        'detail_json': jsonEncode(<String, Object?>{'akun_id': kasAkunId}),
        'created_at': '2026-12-12T00:00:00Z',
      });
    });

    tearDown(() async => appDb.close());

    test('TTK ditolak, APJ berhasil, jurnal atas nama APJ yang benar',
        () async {
      await expectLater(
        syncRepo.buatJurnalKoreksiSaldoAwalDariKonflik(
          konflikId: 'konflik-saldo-qa',
          aktorId: ttk.id,
          nominalBaru: 700000,
          alasan: 'Uji peran',
        ),
        throwsA(isA<AuthorizationException>()),
      );
      expect(
        (await appDb.db.query(
          'sync_konflik',
          where: 'id = ?',
          whereArgs: <Object?>['konflik-saldo-qa'],
        ))
            .single['status'],
        'terbuka',
      );

      final hasil = await syncRepo.buatJurnalKoreksiSaldoAwalDariKonflik(
        konflikId: 'konflik-saldo-qa',
        aktorId: apj.id,
        nominalBaru: 700000,
        alasan: 'Hitung fisik kas',
      );
      expect(hasil.nilaiLama, 500000);
      expect(hasil.nilaiBaru, 700000);

      final jurnal = await appDb.db.query(
        'jurnal',
        where: 'id = ?',
        whereArgs: <Object?>[hasil.jurnalId],
      );
      expect(jurnal.single['dibuat_oleh'], apj.id);

      final konflik = (await appDb.db.query(
        'sync_konflik',
        where: 'id = ?',
        whereArgs: <Object?>['konflik-saldo-qa'],
      ))
          .single;
      expect(konflik['status'], 'selesai');
      expect(konflik['nama_apoteker'], apj.nama);
      expect(konflik['diselesaikan_oleh'], apj.nama);
    });

    test('APJ lain yang dipilih juga tercatat, bukan APJ pertama', () async {
      final hasil = await syncRepo.buatJurnalKoreksiSaldoAwalDariKonflik(
        konflikId: 'konflik-saldo-qa',
        aktorId: apjLain.id,
        nominalBaru: 625000,
        alasan: 'Koreksi APJ kedua',
      );
      final jurnal = await appDb.db.query(
        'jurnal',
        where: 'id = ?',
        whereArgs: <Object?>[hasil.jurnalId],
      );
      expect(jurnal.single['dibuat_oleh'], apjLain.id);
      expect(jurnal.single['dibuat_oleh'], isNot(apj.id));
    });

    test('Daftar APJ aktif tersedia untuk pemilih petugas', () async {
      final list = await syncRepo.listAkunApjAktif();
      expect(list.map((r) => r['id']), containsAll(<String>[apj.id, apjLain.id]));
      expect(list.map((r) => r['id']), isNot(contains(ttk.id)));
    });
  });

  group('Daftar obat NPP perlu dirapikan mencakup yang belum punya rak',
      () {
    test('NPP tanpa rak dan NPP di rak biasa sama-sama terdaftar', () async {
      final appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(appDb.close);
      final rakRepo = RakRepository(appDb);
      await appDb.db.insert('rak', <String, Object?>{
        'id': 'rak-biasa',
        'kode': 'RAK-UJI',
        'nama': 'Rak Biasa',
        'is_lemari_terkunci': 0,
        'is_aktif': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      Future<void> obat(String id, String? rakId) async {
        await appDb.db.insert('obat', <String, Object?>{
          'id': id,
          'kode_sku': 'SKU-$id',
          'nama_obat': 'NPP $id',
          'golongan_obat': 'psikotropika',
          'jenis_sp': 'psikotropika',
          'wajib_resep': 1,
          'is_owa': 0,
          'is_lasa': 0,
          'lemari_khusus_npp': 1,
          'kondisi_suhu': 'suhu_ruang',
          'satuan_dasar': 'Tablet',
          'harga_jual_dasar': 1000,
          'harga_beli_referensi': 800,
          'stok_minimal': 0,
          'status_retur_pbf': 'bebas',
          'status_dijual': 1,
          'is_aktif': 1,
          'rak_id': rakId,
          'created_at': '2026-12-01T00:00:00Z',
          'updated_at': '2026-12-01T00:00:00Z',
        });
      }

      await obat('npp-tanpa-rak', null);
      await obat('npp-rak-biasa', 'rak-biasa');
      final daftar = await rakRepo.listObatPerluDirapikan();
      expect(daftar.map((d) => d.obat.id), containsAll(<String>[
        'npp-tanpa-rak',
        'npp-rak-biasa',
      ]));
      final tanpaRak = daftar.firstWhere((d) => d.obat.id == 'npp-tanpa-rak');
      expect(tanpaRak.alasan, contains('Belum ditentukan'));
    });
  });
}
