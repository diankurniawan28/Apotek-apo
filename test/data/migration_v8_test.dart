import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/db/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Migrasi v7 -> v8 & jaring kompatibilitas onOpen', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v8_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<AppDatabase> openV7(String dbPath) {
      return AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 7,
      );
    }

    Future<AppDatabase> openLatest(String dbPath) {
      return AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
    }

    Future<void> seedV7Data(AppDatabase appDb) async {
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
      await db.insert('obat', <String, Object?>{
        'id': 'o-efedrin',
        'kode_sku': 'SKU-EFED',
        'nama_obat': 'Efedrin Tablet',
        'bentuk_sediaan': 'Tablet',
        'kekuatan': '25 mg',
        'golongan_obat': 'keras',
        'jenis_sp': 'prekursor',
        'wajib_resep': 1,
        'is_owa': 0,
        'is_lasa': 0,
        'lemari_khusus_npp': 0,
        'kondisi_suhu': 'suhu_ruang',
        'satuan_dasar': 'Tablet',
        'harga_jual_dasar': 2000,
        'harga_beli_referensi': 1200,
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
      await db.insert('batch_obat', <String, Object?>{
        'id': 'b-efed',
        'obat_id': 'o-efedrin',
        'nomor_batch': 'B-EFED',
        'tanggal_ed': '2028-06-30',
        'tanggal_masuk': '2026-12-01',
        'harga_beli_satuan_dasar': 1200,
        'status_batch': 'aktif',
        'created_at': '2026-12-01T00:00:00Z',
      });
      await db.insert('resep', <String, Object?>{
        'id': 'resep-1',
        'nomor_resep': 'RSP-1',
        'tanggal_resep': '2026-12-02',
        'waktu_terima': '2026-12-02 09:00:00',
        'jenis_resep': 'biasa',
        'status': 'diserahkan',
        'nama_pasien': 'Siti Aminah',
        'nama_dokter': 'dr. Budi',
        'created_at': '2026-12-02T09:00:00Z',
        'updated_at': '2026-12-02T09:00:00Z',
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
        'resep_id': 'resep-1',
      });
      await db.insert('mutasi_stok', <String, Object?>{
        'id': 'm-morf-awal',
        'waktu_mutasi': '2026-12-01 08:00:00',
        'obat_id': 'o-morf',
        'batch_id': 'b-morf',
        'nomor_batch_snapshot': 'B-MORF',
        'tanggal_ed_snapshot': '2028-12-31',
        'jenis_mutasi': 'saldo_awal',
        'qty_masuk': 50,
        'qty_keluar': 0,
        'efek_stok_aktif': 50,
        'efek_stok_karantina': 0,
        'satuan_input': 'Ampul',
        'qty_input': 50,
        'faktor_konversi_input': 1,
        'harga_satuan_dasar': 18000,
        'saldo_akhir_batch': 50,
        'saldo_akhir_obat': 50,
        'petugas': 'Owner',
      });
      await db.insert('mutasi_stok', <String, Object?>{
        'id': 'm-morf-jual',
        'waktu_mutasi': '2026-12-02 09:30:00',
        'obat_id': 'o-morf',
        'batch_id': 'b-morf',
        'nomor_batch_snapshot': 'B-MORF',
        'tanggal_ed_snapshot': '2028-12-31',
        'jenis_mutasi': 'penjualan_dispensing',
        'qty_masuk': 0,
        'qty_keluar': 5,
        'efek_stok_aktif': -5,
        'efek_stok_karantina': 0,
        'satuan_input': 'Ampul',
        'qty_input': 5,
        'faktor_konversi_input': 1,
        'harga_satuan_dasar': 18000,
        'saldo_akhir_batch': 45,
        'saldo_akhir_obat': 45,
        'jenis_ref': 'transaksi',
        'no_dokumen_ref': 'TRX-1',
        'sumber_atau_tujuan': 'Siti Aminah',
        'petugas': 'Kasir 1',
      });
      await db.insert('mutasi_stok', <String, Object?>{
        'id': 'm-efed-awal',
        'waktu_mutasi': '2026-12-01 08:05:00',
        'obat_id': 'o-efedrin',
        'batch_id': 'b-efed',
        'nomor_batch_snapshot': 'B-EFED',
        'tanggal_ed_snapshot': '2028-06-30',
        'jenis_mutasi': 'saldo_awal',
        'qty_masuk': 100,
        'qty_keluar': 0,
        'efek_stok_aktif': 100,
        'efek_stok_karantina': 0,
        'satuan_input': 'Tablet',
        'qty_input': 100,
        'faktor_konversi_input': 1,
        'harga_satuan_dasar': 1200,
        'saldo_akhir_batch': 100,
        'saldo_akhir_obat': 100,
        'petugas': 'Owner',
      });
    }

    Future<Set<String>> snapshotColumns(AppDatabase appDb) async {
      final cols = await appDb.db.rawQuery('PRAGMA table_info(mutasi_stok)');
      return cols.map((r) => r['name']).whereType<String>().toSet();
    }

    Future<void> expectBackfilled(AppDatabase appDb) async {
      final sale = (await appDb.db.query(
        'mutasi_stok',
        where: 'jenis_mutasi = ?',
        whereArgs: <Object?>['penjualan_dispensing'],
      ))
          .single;
      expect(sale['nama_obat_snapshot'], 'Morfin Injeksi');
      expect(sale['bentuk_sediaan_snapshot'], 'Injeksi');
      expect(sale['kekuatan_snapshot'], '10 mg/mL');
      expect(sale['golongan_obat_snapshot'], 'narkotika');
      expect(sale['jenis_sp_snapshot'], 'narkotika');
      expect(sale['nomor_resep_snapshot'], 'RSP-1');
      expect(sale['pasien_snapshot'], 'Siti Aminah');

      final prekursor = (await appDb.db.query(
        'mutasi_stok',
        where: 'obat_id = ?',
        whereArgs: <Object?>['o-efedrin'],
      ))
          .single;
      expect(prekursor['golongan_obat_snapshot'], 'keras');
      expect(prekursor['jenis_sp_snapshot'], 'prekursor');
    }

    test('v7 -> v8 mengisi snapshot NPP, 4e/4f memperbaiki status_bayar, '
        'dan master berubah tidak mengubah register', () async {
      final dbPath = p.join(tempDir.path, 'v7.db');
      final v7 = await openV7(dbPath);
      await seedV7Data(v7);
      await v7.close();

      final db = await openLatest(dbPath);

      expect(AppDatabase.schemaVersion, 8);
      final cols = await snapshotColumns(db);
      expect(cols.containsAll(kSchemaV8NppSnapshotColumns.keys), isTrue);
      await expectBackfilled(db);

      final trx = (await db.db.query(
        'transaksi',
        where: 'id = ?',
        whereArgs: <Object?>['trx-1'],
      ))
          .single;
      expect(trx['status_bayar'], 'retur_sebagian');

      final schemaSql = (await db.db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'transaksi'",
      ))
          .single['sql'] as String;
      expect(
        schemaSql,
        contains("status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')"),
      );

      // Immutability: master obat berubah, snapshot baris lama tetap.
      await db.db.update(
        'obat',
        <String, Object?>{'nama_obat': 'Morfin Nama Baru'},
        where: 'id = ?',
        whereArgs: <Object?>['o-morf'],
      );
      final sale = (await db.db.query(
        'mutasi_stok',
        where: 'jenis_mutasi = ?',
        whereArgs: <Object?>['penjualan_dispensing'],
      ))
          .single;
      expect(sale['nama_obat_snapshot'], 'Morfin Injeksi');

      // Idempoten: buka ulang tidak menduplikasi baris.
      Future<int> hitungMutasi(AppDatabase appDb) async {
        final rows = await appDb.db.rawQuery(
          'SELECT COUNT(*) AS c FROM mutasi_stok',
        );
        return (rows.first['c'] as int?) ?? 0;
      }

      final countBefore = await hitungMutasi(db);
      await db.close();
      final reopened = await openLatest(dbPath);
      addTearDown(reopened.close);
      final countAfter = await hitungMutasi(reopened);
      expect(countAfter, countBefore);
      await expectBackfilled(reopened);
    });

    test('Jaring onOpen memperbaiki kandidat v7 yang user_version sudah 8 '
        '(CHECK lama + tanpa kolom snapshot)', () async {
      final dbPath = p.join(tempDir.path, 'candidate.db');
      final v7 = await openV7(dbPath);
      await seedV7Data(v7);

      // Simulasikan perangkat kandidat v7: CHECK status_bayar lama tanpa
      // 'retur_sebagian', dan nilai user_version sudah 8 tanpa migrasi v8.
      final db = v7.db;
      await db.execute('PRAGMA foreign_keys = OFF');
      final createSql = (await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'transaksi'",
      ))
          .single['sql'] as String;
      final candidateSql = createSql.replaceFirst(
        RegExp(r'CREATE TABLE (IF NOT EXISTS )?"?transaksi"?'),
        'CREATE TABLE transaksi_candidate',
      );
      final oldCheckSql = candidateSql.replaceFirst(
        "status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')",
        "status_bayar IN ('belum_lunas', 'lunas', 'void')",
      );
      expect(oldCheckSql, isNot(candidateSql));
      await db.execute(oldCheckSql);
      final columnNames = (await db.rawQuery('PRAGMA table_info(transaksi)'))
          .map((r) => r['name'])
          .whereType<String>()
          .join(', ');
      await db.execute(
        'INSERT INTO transaksi_candidate ($columnNames) '
        'SELECT $columnNames FROM transaksi',
      );
      await db.execute('DROP TABLE transaksi');
      await db.execute('ALTER TABLE transaksi_candidate RENAME TO transaksi');
      await db.execute('PRAGMA user_version = 8');
      await db.execute('PRAGMA foreign_keys = ON');
      await v7.close();

      final reopened = await openLatest(dbPath);
      addTearDown(reopened.close);

      final cols = await snapshotColumns(reopened);
      expect(cols.containsAll(kSchemaV8NppSnapshotColumns.keys), isTrue);
      await expectBackfilled(reopened);

      final trx = (await reopened.db.query(
        'transaksi',
        where: 'id = ?',
        whereArgs: <Object?>['trx-1'],
      ))
          .single;
      expect(trx['status_bayar'], 'retur_sebagian');

      final schemaSql = (await reopened.db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'transaksi'",
      ))
          .single['sql'] as String;
      expect(
        schemaSql,
        contains("status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')"),
      );
    });
  });
}
