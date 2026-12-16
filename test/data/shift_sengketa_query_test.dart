import 'dart:convert';
import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('Pembaruan mengindeks konfirmasi dan putusan pada audit yang sudah ada', () async {
    final folder = await Directory.systemTemp.createTemp('apotek-audit-index-');
    final path = '${folder.path}/apotek.sqlite';
    addTearDown(() => folder.delete(recursive: true));
    final awal = await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate);
    try {
      await awal.db.execute('DROP INDEX idx_audit_apotek_aksi_entitas');
      await awal.db.execute('''
        WITH RECURSIVE nomor(n) AS (
          VALUES(1) UNION ALL SELECT n + 1 FROM nomor WHERE n < 200000
        )
        INSERT INTO audit_apotek(id, waktu, aktor_peran, aksi, entitas, created_at)
        SELECT 'audit-' || n, '2026-07-01', 'sistem', 'aksi-lain', 'pengguna', '2026-07-01'
        FROM nomor
      ''');
      await awal.db.execute('''
        INSERT INTO audit_apotek(id, waktu, aktor_peran, aksi, entitas, entitas_id, created_at)
        VALUES
          ('konfirmasi', '2026-07-01', 'kasir', 'konfirmasi_retur_tunai_transisi',
            'shift_kasir', 'shift-b', '2026-07-01'),
          ('putusan', '2026-07-01', 'apj', 'putus_sengketa_retur_tunai',
            'retur_penjualan', 'retur-1', '2026-07-01')
      ''');
    } finally {
      await awal.close();
    }

    final kini = await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate);
    addTearDown(kini.close);
    const sql = 'SELECT id, entitas_id, detail_json FROM audit_apotek WHERE aksi = ? AND entitas = ?';
    for (final (aksi, entitas, id) in [
      ('konfirmasi_retur_tunai_transisi', 'shift_kasir', 'konfirmasi'),
      ('putus_sengketa_retur_tunai', 'retur_penjualan', 'putusan'),
    ]) {
      final hasil = await kini.db.rawQuery(sql, [aksi, entitas]);
      expect(hasil.single['id'], id);
      final rencana = await kini.db.rawQuery('EXPLAIN QUERY PLAN $sql', [aksi, entitas]);
      expect(
        rencana.map((row) => row['detail']),
        contains(matches(r'SEARCH audit_apotek USING INDEX idx_audit_apotek_aksi_entitas')),
      );
    }
    expect(await kini.db.rawQuery('SELECT COUNT(*) AS n FROM audit_apotek'),
        [{'n': 200002}]);
  });

  test('Kueri sengketa hanya membaca retur yang memiliki konfirmasi', () async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('PRAGMA user_version = 27');
    await db.execute('''
      CREATE TABLE retur_penjualan (
        id TEXT PRIMARY KEY, metode_refund TEXT NOT NULL, shift_refund_id TEXT,
        total_nilai_retur INTEGER NOT NULL, nilai_potong_piutang INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE retur_tunai_luar_shift (retur_id TEXT NOT NULL PRIMARY KEY)
    ''');
    await db.execute('''
      CREATE TABLE audit_apotek (
        id TEXT PRIMARY KEY, entitas_id TEXT, aksi TEXT NOT NULL,
        entitas TEXT NOT NULL, detail_json TEXT
      )
    ''');
    await db.execute('''
      WITH RECURSIVE nomor(n) AS (
        VALUES(1) UNION ALL SELECT n + 1 FROM nomor WHERE n < 200001
      )
      INSERT INTO retur_penjualan
      SELECT 'retur-' || n, 'tunai', NULL, 12000, 2000 FROM nomor
    ''');
    await db.execute('''
      INSERT INTO retur_tunai_luar_shift SELECT id FROM retur_penjualan
    ''');

    final pembaca = _PencatatKueriSengketa(db);
    var sudahDikonfirmasi = 0;
    for (final jumlah in [1, 1201]) {
      await db.insert('audit_apotek', {
        'id': 'audit-$jumlah',
        'entitas_id': 'shift-b',
        'aksi': 'konfirmasi_retur_tunai_transisi',
        'entitas': 'shift_kasir',
        'detail_json': jsonEncode({
          'bukti': [
            for (var n = sudahDikonfirmasi + 1; n <= jumlah; n++)
              {
                'id': 'retur-$n',
                'nomor_retur': 'R-$n',
                'nomor_nota': 'N-$n',
                'nominal': 9900,
                'dibayar_dari_laci': true,
              },
          ],
        }),
      });
      sudahDikonfirmasi = jumlah;
      pembaca.kueri.clear();
      final alokasi = await ShiftRepository.alokasiReturTunaiTransisi(pembaca);

      expect(alokasi.keys, unorderedEquals([
        for (var n = 1; n <= jumlah; n++) 'retur-$n',
      ]));
      expect(alokasi.values, everyElement((shiftId: null, nominal: 10000)));
      expect(pembaca.kueri.fold(0, (total, kueri) => total + kueri.baris), jumlah);
      expect(pembaca.kueri.map((kueri) => kueri.parameter),
          everyElement(lessThanOrEqualTo(999)));
      expect(pembaca.kueri.length, jumlah == 1 ? 1 : greaterThan(1));
      for (final kueri in pembaca.kueri) {
        expect(kueri.rencana, contains(startsWith('SEARCH r ')));
      }
    }
  });
}

class _PencatatKueriSengketa implements DatabaseExecutor {
  _PencatatKueriSengketa(this.db);

  final Database db;
  final kueri = <({int baris, int parameter, List<String> rencana})>[];

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    final rows = await db.rawQuery(sql, arguments);
    if (sql.contains('AS bukti_luar_shift')) {
      final rencana = await db.rawQuery('EXPLAIN QUERY PLAN $sql', arguments);
      kueri.add((
        baris: rows.length,
        parameter: arguments?.length ?? 0,
        rencana: rencana.map((row) => row['detail'] as String).toList(),
      ));
    }
    return rows;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => db.query(
    table,
    distinct: distinct,
    columns: columns,
    where: where,
    whereArgs: whereArgs,
    groupBy: groupBy,
    having: having,
    orderBy: orderBy,
    limit: limit,
    offset: offset,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
