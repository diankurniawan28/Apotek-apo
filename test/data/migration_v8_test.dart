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

      expect(await db.db.getVersion(), AppDatabase.schemaVersion);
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

    /// Turunkan tabel ke bentuk kandidat v7 tanpa kolom [buang], mempertahankan
    /// data dan nama tabel asli.
    Future<void> turunkanTabel(
      AppDatabase appDb,
      String table,
      Set<String> buang,
    ) async {
      final db = appDb.db;
      final cols = (await db.rawQuery('PRAGMA table_info($table)'))
          .map((row) => row['name'] as String)
          .where((name) => !buang.contains(name))
          .toList(growable: false);
      final tmp = '${table}_baru';
      await db.execute('PRAGMA foreign_keys = OFF');
      await db.execute(
        'CREATE TABLE $tmp AS SELECT ${cols.join(', ')} FROM $table',
      );
      await db.execute('DROP TABLE $table');
      await db.execute('ALTER TABLE $tmp RENAME TO $table');
      await db.execute('PRAGMA foreign_keys = ON');
    }

    test('DB kandidat v7 putaran 1 tanpa kolom pembayaran/piutang v7 '
        'terbuka dan kolom terisi nilai benar (rebuild 4e aman)', () async {
      final dbPath = p.join(tempDir.path, 'kandidat_putaran1.db');
      final v7 = await openV7(dbPath);

      // Bentuk pra-v7: tanpa shift_id, petugas_id, resep_id, tuslah_embalase,
      // status_bayar, total_tagihan, dibayar_dp, sisa_piutang.
      await v7.db.execute('PRAGMA foreign_keys = OFF');
      await v7.db.execute('''
        CREATE TABLE transaksi_baru (
          id TEXT PRIMARY KEY,
          nomor_nota TEXT NOT NULL UNIQUE,
          waktu_transaksi TEXT NOT NULL,
          status_transaksi TEXT NOT NULL DEFAULT 'selesai' CHECK (status_transaksi IN (
            'selesai', 'dibatalkan', 'retur_sebagian', 'retur_penuh'
          )),
          subtotal INTEGER NOT NULL CHECK (subtotal >= 0),
          diskon_nota INTEGER NOT NULL DEFAULT 0 CHECK (diskon_nota >= 0),
          pajak_nominal INTEGER NOT NULL DEFAULT 0 CHECK (pajak_nominal >= 0),
          pembulatan_nominal INTEGER NOT NULL DEFAULT 0,
          total_bayar INTEGER NOT NULL CHECK (total_bayar >= 0),
          metode_bayar TEXT NOT NULL CHECK (metode_bayar IN ('tunai', 'transfer', 'qris')),
          nominal_diterima INTEGER NOT NULL CHECK (nominal_diterima >= 0),
          kembalian INTEGER NOT NULL CHECK (kembalian >= 0),
          referensi_pembayaran TEXT,
          nama_kasir TEXT NOT NULL DEFAULT 'Owner',
          catatan TEXT,
          dibatalkan_pada TEXT,
          alasan_batal TEXT,
          dibatalkan_oleh TEXT,
          created_at TEXT NOT NULL,
          source_device_id TEXT,
          synced_at TEXT
        )
      ''');
      await v7.db.insert('transaksi_baru', <String, Object?>{
        'id': 'trx-tunai',
        'nomor_nota': 'TRX-TUNAI',
        'waktu_transaksi': '2026-12-02 09:00:00',
        'status_transaksi': 'selesai',
        'subtotal': 10000,
        'total_bayar': 10000,
        'metode_bayar': 'tunai',
        'nominal_diterima': 10000,
        'kembalian': 0,
        'nama_kasir': 'Kasir 1',
        'created_at': '2026-12-02T09:00:00Z',
      });
      await v7.db.insert('transaksi_baru', <String, Object?>{
        'id': 'trx-batal',
        'nomor_nota': 'TRX-BATAL',
        'waktu_transaksi': '2026-12-02 09:10:00',
        'status_transaksi': 'dibatalkan',
        'subtotal': 7000,
        'total_bayar': 7000,
        'metode_bayar': 'qris',
        'nominal_diterima': 7000,
        'kembalian': 0,
        'nama_kasir': 'Kasir 1',
        'dibatalkan_pada': '2026-12-02 09:20:00',
        'alasan_batal': 'salah input',
        'created_at': '2026-12-02T09:10:00Z',
      });
      await v7.db.execute('DROP TABLE transaksi');
      await v7.db.execute('ALTER TABLE transaksi_baru RENAME TO transaksi');
      await v7.db.execute('PRAGMA foreign_keys = ON');
      await v7.close();

      final reopened = await openLatest(dbPath);
      addTearDown(reopened.close);

      final cols = (await reopened.db.rawQuery('PRAGMA table_info(transaksi)'))
          .map((row) => row['name'] as String)
          .toSet();
      expect(
        cols.containsAll(<String>[
          'shift_id',
          'petugas_id',
          'resep_id',
          'tuslah_embalase',
          'status_bayar',
          'total_tagihan',
          'dibayar_dp',
          'sisa_piutang',
        ]),
        isTrue,
      );

      final tunai = (await reopened.db.query(
        'transaksi',
        where: 'id = ?',
        whereArgs: <Object?>['trx-tunai'],
      ))
          .single;
      expect(tunai['status_bayar'], 'lunas');
      expect(tunai['total_tagihan'], 10000);
      expect(tunai['dibayar_dp'], 10000);
      expect(tunai['sisa_piutang'], 0);

      final batal = (await reopened.db.query(
        'transaksi',
        where: 'id = ?',
        whereArgs: <Object?>['trx-batal'],
      ))
          .single;
      expect(batal['status_bayar'], 'void');

      final schemaSql = (await reopened.db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'transaksi'",
      ))
          .single['sql'] as String;
      expect(schemaSql, contains("'tempo'"));
      expect(
        schemaSql,
        contains("status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')"),
      );
    });

    test('DB kandidat v7 putaran 2/3 tanpa kolom 4d piutang/retur terbuka, '
        'kolom terisi default, dan piutang lama tetap terhitung', () async {
      final dbPath = p.join(tempDir.path, 'kandidat_putaran23.db');
      final v7 = await openV7(dbPath);
      await seedV7Data(v7);
      await v7.db.insert('piutang', <String, Object?>{
        'id': 'pi-1',
        'nomor_piutang': 'PI-1',
        'transaksi_id': 'trx-1',
        'nama_debitur': 'Budi',
        'no_hp_debitur': '0812',
        'alamat_debitur': 'Jl. Uji',
        'total_piutang': 5000,
        'sisa_piutang': 5000,
        'retur_offset_awal': 0,
        'tanggal_piutang': '2026-12-02',
        'jatuh_tempo': '2026-12-31',
        'status': 'aktif',
        'created_at': '2026-12-02T09:30:00Z',
        'updated_at': '2026-12-02T09:30:00Z',
      });
      await v7.db.insert('piutang_pembayaran', <String, Object?>{
        'id': 'pp-1',
        'piutang_id': 'pi-1',
        'tanggal': '2026-12-03',
        'nominal': 1000,
        'metode': 'tunai',
        'diterima_oleh': 'kasir',
        'created_at': '2026-12-03T09:00:00Z',
      });
      await v7.db.insert('retur_penjualan', <String, Object?>{
        'id': 'rp-1',
        'nomor_retur': 'RP-1',
        'transaksi_id': 'trx-1',
        'waktu_retur': '2026-12-03 10:00:00',
        'alasan_retur': 'kemasan rusak',
        'total_nilai_retur': 1000,
        'petugas': 'Kasir 1',
        'nilai_potong_piutang': 1000,
        'created_at': '2026-12-03T10:00:00Z',
      });

      await turunkanTabel(
        v7,
        'piutang',
        <String>{'retur_offset_awal', 'dibuat_oleh', 'voided_at'},
      );
      await turunkanTabel(v7, 'piutang_pembayaran', <String>{'diterima_oleh'});
      await turunkanTabel(
        v7,
        'retur_penjualan',
        <String>{'nilai_potong_piutang'},
      );
      await v7.db.execute('PRAGMA user_version = 8');
      await v7.close();

      final reopened = await openLatest(dbPath);
      addTearDown(reopened.close);

      final piutang = (await reopened.db.query(
        'piutang',
        where: 'id = ?',
        whereArgs: <Object?>['pi-1'],
      ))
          .single;
      expect(piutang['retur_offset_awal'], 0);
      expect(piutang['dibuat_oleh'], isNull);
      expect(piutang['voided_at'], isNull);

      final bayar = (await reopened.db.query(
        'piutang_pembayaran',
        where: 'id = ?',
        whereArgs: <Object?>['pp-1'],
      ))
          .single;
      expect(bayar['diterima_oleh'], isNull);

      final retur = (await reopened.db.query(
        'retur_penjualan',
        where: 'id = ?',
        whereArgs: <Object?>['rp-1'],
      ))
          .single;
      expect(retur['nilai_potong_piutang'], 0);
      expect(retur['total_nilai_retur'], 1000);

      final trx = (await reopened.db.query(
        'transaksi',
        where: 'id = ?',
        whereArgs: <Object?>['trx-1'],
      ))
          .single;
      expect(trx['status_bayar'], 'retur_sebagian');
      expect(trx['sisa_piutang'], 5000);
    });
  });
}
