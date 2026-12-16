import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/db/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Migrasi v8 -> v9 & jaring kompatibilitas onOpen', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v9_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<AppDatabase> openV8(String dbPath) {
      return AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 8,
      );
    }

    Future<AppDatabase> openLatest(String dbPath) {
      return AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
    }

    /// DB v8 dengan contoh sintetis: satu obat + batch berharga, satu
    /// transaksi tempo, dan satu retur lama tanpa pemisahan PPN.
    Future<void> seedV8Data(AppDatabase appDb) async {
      final db = appDb.db;
      await db.insert('obat', <String, Object?>{
        'id': 'o-morf',
        'kode_sku': 'SKU-MORF',
        'nama_obat': 'Morfin Injeksi',
        'bentuk_sediaan': 'Injeksi',
        'kekuatan': '10 mg/mL',
        'golongan_obat': 'narkotika',
        'jenis_sp': 'narkotika',
        'wajib_resep': 1,
        'is_owa': 0,
        'is_lasa': 0,
        'lemari_khusus_npp': 1,
        'kondisi_suhu': 'suhu_ruang',
        'satuan_dasar': 'Ampul',
        'harga_jual_dasar': 25000,
        'harga_beli_referensi': 18000,
        'stok_minimal': 0,
        'status_retur_pbf': 'bebas',
        'status_dijual': 1,
        'is_aktif': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('batch_obat', <String, Object?>{
        'id': 'b-morf',
        'obat_id': 'o-morf',
        'nomor_batch': 'B-MORF',
        'tanggal_ed': '2028-12-31',
        'tanggal_masuk': '2026-12-01',
        'harga_beli_satuan_dasar': 18000,
        'status_batch': 'aktif',
        'created_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('transaksi', <String, Object?>{
        'id': 'trx-1',
        'nomor_nota': 'TRX-1',
        'waktu_transaksi': '2026-12-02 09:30:00',
        'status_transaksi': 'retur_sebagian',
        'subtotal': 5000,
        'diskon_nota': 0,
        'pajak_nominal': 0,
        'pembulatan_nominal': 0,
        'total_bayar': 5000,
        'metode_bayar': 'tempo',
        'status_bayar': 'belum_lunas',
        'total_tagihan': 5000,
        'dibayar_dp': 0,
        'sisa_piutang': 5000,
        'nominal_diterima': 0,
        'kembalian': 0,
        'nama_kasir': 'Kasir 1',
        'created_at': '2026-12-02T09:30:00Z',
      });
      await db.insert('retur_penjualan', <String, Object?>{
        'id': 'ret-1',
        'nomor_retur': 'RET-1',
        'transaksi_id': 'trx-1',
        'waktu_retur': '2026-12-03 10:00:00',
        'alasan_retur': 'penggunaan sendiri',
        'total_nilai_retur': 5000,
        'petugas': 'Owner',
        'created_at': '2026-12-03T10:00:00Z',
      });
    }

    test('v8 -> v9: tabel baru, COA lengkap, kolom baru, backfill benar',
        () async {
      final dbPath = p.join(tempDir.path, 'v8.db');
      final v8 = await openV8(dbPath);
      await seedV8Data(v8);
      await v8.close();

      final db = await openLatest(dbPath);
      addTearDown(db.close);

      expect(await db.db.getVersion(), AppDatabase.schemaVersion);

      // Enam tabel baru + indeks ada.
      for (final table in <String>[
        'akun',
        'jurnal',
        'jurnal_baris',
        'periode_akuntansi',
        'periode_tutup_konfirmasi',
        'saldo_awal_akun',
        'jurnal_manual_draf',
      ]) {
        final rows = await db.db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
          <Object?>[table],
        );
        expect(rows, isNotEmpty, reason: 'tabel $table harus ada');
      }

      // COA seed lengkap termasuk Utang Konsinyasi, kode unik, jurnal masih kosong.
      final coa = await db.db.query('akun', orderBy: 'kode');
      expect(coa.length, kSchemaV9CoaSeedRows.length + 1);
      expect(
        coa.map((r) => r['kode']).toSet(),
        {...kSchemaV9CoaSeedRows.map((r) => r[0]), '2-1400'},
      );
      expect(coa.every((r) => r['is_sistem'] == 1), isTrue);
      final kas = coa.firstWhere((r) => r['kode'] == '1-1000');
      expect(kas['nama'], 'Kas');
      expect(kas['tipe'], 'aset');
      expect(kas['saldo_normal'], 'debit');
      final jurnalCount = await db.db.rawQuery(
        'SELECT COUNT(*) AS c FROM jurnal',
      );
      expect((jurnalCount.first['c'] as int?) ?? 0, 0);

      // Kolom ambang materialitas, default 2.
      final pengaturan = (await db.db.query('pengaturan_apotek')).single;
      expect(pengaturan['ambang_materialitas_persen'], 2);

      // Backfill retur lama: seluruh nilai masuk dpp_retur, PPN nol.
      final retur = (await db.db.query(
        'retur_penjualan',
        where: 'id = ?',
        whereArgs: <Object?>['ret-1'],
      ))
          .single;
      expect(retur['total_nilai_retur'], 5000);
      expect(retur['dpp_retur'], 5000);
      expect(retur['ppn_retur'], 0);
      expect(retur['tuslah_retur'], 0);
      expect(retur['pembulatan_retur'], 0);

      // Backfill batch lama: biaya termasuk PPN, pemisahan PPN nol.
      final batch = (await db.db.query(
        'batch_obat',
        where: 'id = ?',
        whereArgs: <Object?>['b-morf'],
      ))
          .single;
      expect(batch['harga_beli_satuan_dasar'], 18000);
      expect(batch['ppn_satuan_dasar'], 0);
      expect(batch['hpp_tanpa_ppn'], 18000);

      // mutasi_stok tidak berubah bentuk.
      final mutasiCols = await db.db.rawQuery(
        'PRAGMA table_info(mutasi_stok)',
      );
      final mutasiColNames =
          mutasiCols.map((r) => r['name']).whereType<String>().toSet();
      expect(mutasiColNames.contains('hpp_tanpa_ppn'), isFalse);
    });

    test('buka ulang idempoten: COA tidak duplikat, backfill tidak menimpa',
        () async {
      final dbPath = p.join(tempDir.path, 'v8-idem.db');
      final v8 = await openV8(dbPath);
      await seedV8Data(v8);
      await v8.close();

      final first = await openLatest(dbPath);
      final coaBefore = await first.db.rawQuery(
        'SELECT COUNT(*) AS c FROM akun',
      );
      final returBefore = (await first.db.query(
        'retur_penjualan',
        where: 'id = ?',
        whereArgs: <Object?>['ret-1'],
      ))
          .single;
      await first.close();

      final reopened = await openLatest(dbPath);
      addTearDown(reopened.close);
      final coaAfter = await reopened.db.rawQuery(
        'SELECT COUNT(*) AS c FROM akun',
      );
      expect(coaAfter.first['c'], coaBefore.first['c']);
      final returAfter = (await reopened.db.query(
        'retur_penjualan',
        where: 'id = ?',
        whereArgs: <Object?>['ret-1'],
      ))
          .single;
      expect(returAfter['dpp_retur'], returBefore['dpp_retur']);
    });

    test('jaring onOpen memperbaiki DB user_version 9 tanpa tabel v9',
        () async {
      final dbPath = p.join(tempDir.path, 'candidate.db');
      final v8 = await openV8(dbPath);
      await seedV8Data(v8);
      // Simulasikan perangkat yang user_version-nya sudah 9 tetapi migrasi
      // v9 tidak pernah berjalan: tabel akun dihapus manual.
      await v8.db.execute('DROP TABLE IF EXISTS akun');
      await v8.db.execute('PRAGMA user_version = 9');
      await v8.close();

      final db = await openLatest(dbPath);
      addTearDown(db.close);
      final coa = await db.db.rawQuery('SELECT COUNT(*) AS c FROM akun');
      expect(coa.first['c'], kSchemaV9CoaSeedRows.length + 1);
    });

    group('trigger v9 pada DB hasil migrasi', () {
      late AppDatabase db;

      setUp(() async {
        final dbPath = p.join(tempDir.path, 'triggers.db');
        final v8 = await openV8(dbPath);
        await seedV8Data(v8);
        await v8.close();
        db = await openLatest(dbPath);
      });

      tearDown(() async {
        await db.close();
      });

      Future<String> akunId(String kode) async {
        final rows = await db.db.query(
          'akun',
          where: 'kode = ?',
          whereArgs: <Object?>[kode],
          limit: 1,
        );
        return rows.first['id'] as String;
      }

      Future<String> buatJurnal({
        required int jumlahBaris,
        int debit = 1000,
      }) async {
        final kas = await akunId('1-1000');
        final penjualan = await akunId('4-1000');
        await db.db.insert('jurnal', <String, Object?>{
          'id': 'ju-1',
          'nomor_jurnal': 'JU-2026-12-A-001',
          'tanggal': '2026-12-02',
          'waktu_posting': '2026-12-02T09:30:00',
          'tipe_sumber': 'penjualan',
          'sumber_id': 'trx-1',
          'kunci_idempoten': 'penjualan:trx-1:pendapatan',
          'jumlah_baris': jumlahBaris,
          'total_debit': debit,
          'total_kredit': debit,
          'dibuat_oleh': 'apj',
          'created_at': '2026-12-02T09:30:00Z',
        });
        await db.db.insert('jurnal_baris', <String, Object?>{
          'id': 'jb-1',
          'jurnal_id': 'ju-1',
          'akun_id': kas,
          'debit': debit,
          'kredit': 0,
          'memo': 'kas masuk',
          'urutan': 1,
        });
        await db.db.insert('jurnal_baris', <String, Object?>{
          'id': 'jb-2',
          'jurnal_id': 'ju-1',
          'akun_id': penjualan,
          'debit': 0,
          'kredit': debit,
          'memo': 'pendapatan',
          'urutan': 2,
        });
        return 'ju-1';
      }

      test('atomisitas: baris ke-N+1 ditolak trigger', () async {
        await buatJurnal(jumlahBaris: 2);
        final kas = await akunId('1-1000');
        await expectLater(
          db.db.insert('jurnal_baris', <String, Object?>{
            'id': 'jb-3',
            'jurnal_id': 'ju-1',
            'akun_id': kas,
            'debit': 100,
            'kredit': 0,
            'urutan': 3,
          }),
          throwsA(isA<DatabaseException>()),
        );
      });

      test('jurnal append-only: UPDATE dan DELETE ditolak', () async {
        await buatJurnal(jumlahBaris: 2);
        await expectLater(
          db.db.update(
            'jurnal',
            <String, Object?>{'keterangan': 'diubah'},
            where: 'id = ?',
            whereArgs: <Object?>['ju-1'],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          db.db.delete('jurnal', where: 'id = ?',
              whereArgs: <Object?>['ju-1']),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          db.db.update(
            'jurnal_baris',
            <String, Object?>{'memo': 'diubah'},
            where: 'id = ?',
            whereArgs: <Object?>['jb-1'],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          db.db.delete('jurnal_baris',
              where: 'id = ?', whereArgs: <Object?>['jb-1']),
          throwsA(isA<DatabaseException>()),
        );
      });

      test('CHECK jurnal: total debit harus sama dengan total kredit',
          () async {
        await expectLater(
          db.db.insert('jurnal', <String, Object?>{
            'id': 'ju-2',
            'nomor_jurnal': 'JU-2026-12-A-002',
            'tanggal': '2026-12-02',
            'waktu_posting': '2026-12-02T09:30:00',
            'tipe_sumber': 'penjualan',
            'kunci_idempoten': 'penjualan:trx-1:pendapatan2',
            'jumlah_baris': 2,
            'total_debit': 1000,
            'total_kredit': 999,
            'created_at': '2026-12-02T09:30:00Z',
          }),
          throwsA(isA<DatabaseException>()),
        );
      });

      test('saldo_awal_akun: draft bebas, final immutable, unik per akun',
          () async {
        final kas = await akunId('1-1000');
        await db.db.insert('saldo_awal_akun', <String, Object?>{
          'id': 'sa-1',
          'akun_id': kas,
          'tanggal_bukti': '2026-12-01',
          'nominal': 5000000,
          'no_bukti': 'BA-001',
          'status': 'draft',
          'created_at': '2026-12-01T00:00:00Z',
          'updated_at': '2026-12-01T00:00:00Z',
        });
        // Draft masih boleh diedit.
        await db.db.update(
          'saldo_awal_akun',
          <String, Object?>{'nominal': 6000000},
          where: 'id = ?',
          whereArgs: <Object?>['sa-1'],
        );
        // Final: trigger menolak UPDATE dan DELETE.
        await db.db.update(
          'saldo_awal_akun',
          <String, Object?>{'status': 'final', 'dibekukan_pada': '2026-12-04T00:00:00Z'},
          where: 'id = ?',
          whereArgs: <Object?>['sa-1'],
        );
        await expectLater(
          db.db.update(
            'saldo_awal_akun',
            <String, Object?>{'nominal': 7000000},
            where: 'id = ?',
            whereArgs: <Object?>['sa-1'],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          db.db.delete('saldo_awal_akun',
              where: 'id = ?', whereArgs: <Object?>['sa-1']),
          throwsA(isA<DatabaseException>()),
        );
        // Satu akun hanya boleh punya satu baris final.
        await expectLater(
          db.db.insert('saldo_awal_akun', <String, Object?>{
            'id': 'sa-2',
            'akun_id': kas,
            'tanggal_bukti': '2026-12-01',
            'nominal': 1000,
            'no_bukti': 'BA-002',
            'status': 'final',
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-01T00:00:00Z',
          }),
          throwsA(isA<DatabaseException>()),
        );
      });

      test('jurnal_manual_draf: menunggu boleh diedit, diputus immutable',
          () async {
        final kas = await akunId('1-1000');
        final beban = await akunId('6-1000');
        await db.db.insert('jurnal_manual_draf', <String, Object?>{
          'id': 'jmd-1',
          'template': 'beban',
          'akun_debit_id': beban,
          'akun_kredit_id': kas,
          'nominal': 250000,
          'tanggal': '2026-12-02',
          'no_bukti': 'BK-001',
          'status': 'menunggu_otorisasi',
          'dibuat_oleh': 'apoteker_pendamping',
          'created_at': '2026-12-02T09:00:00Z',
        });
        await db.db.update(
          'jurnal_manual_draf',
          <String, Object?>{'nominal': 300000},
          where: 'id = ?',
          whereArgs: <Object?>['jmd-1'],
        );
        await db.db.update(
          'jurnal_manual_draf',
          <String, Object?>{
            'status': 'disetujui',
            'disetujui_oleh': 'apj',
            'disetujui_pada': '2026-12-02T10:00:00Z',
          },
          where: 'id = ?',
          whereArgs: <Object?>['jmd-1'],
        );
        await expectLater(
          db.db.update(
            'jurnal_manual_draf',
            <String, Object?>{'nominal': 350000},
            where: 'id = ?',
            whereArgs: <Object?>['jmd-1'],
          ),
          throwsA(isA<DatabaseException>()),
        );
        await expectLater(
          db.db.delete('jurnal_manual_draf',
              where: 'id = ?', whereArgs: <Object?>['jmd-1']),
          throwsA(isA<DatabaseException>()),
        );
      });

      test('retur baru: pembagian nilai retur harus balance dengan total',
          () async {
        // Balance: dpp + ppn + tuslah + pembulatan = total.
        await db.db.insert('retur_penjualan', <String, Object?>{
          'id': 'ret-2',
          'nomor_retur': 'RET-2',
          'transaksi_id': 'trx-1',
          'waktu_retur': '2026-12-04 10:00:00',
          'alasan_retur': 'salah jumlah',
          'total_nilai_retur': 5000,
          'dpp_retur': 4500,
          'ppn_retur': 500,
          'tuslah_retur': 0,
          'pembulatan_retur': 0,
          'petugas': 'Owner',
          'created_at': '2026-12-04T10:00:00Z',
        });
        // Tidak balance: ditolak trigger.
        await expectLater(
          db.db.insert('retur_penjualan', <String, Object?>{
            'id': 'ret-3',
            'nomor_retur': 'RET-3',
            'transaksi_id': 'trx-1',
            'waktu_retur': '2026-12-04 11:00:00',
            'alasan_retur': 'tidak balance',
            'total_nilai_retur': 5000,
            'dpp_retur': 4000,
            'ppn_retur': 500,
            'tuslah_retur': 0,
            'pembulatan_retur': 0,
            'petugas': 'Owner',
            'created_at': '2026-12-04T11:00:00Z',
          }),
          throwsA(isA<DatabaseException>()),
        );
      });
    });
  });
}
