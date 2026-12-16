import 'dart:convert';

import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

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
