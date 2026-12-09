import 'package:sqflite/sqflite.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/mutasi_stok.dart';

/// True bila tabel mutasi_stok sudah memiliki kolom snapshot Register NPP (v8).
Future<bool> hasNppSnapshotColumns(DatabaseExecutor db) async {
  final tableRows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'mutasi_stok'",
  );
  if (tableRows.isEmpty) return false;
  final cols = await db.rawQuery('PRAGMA table_info(mutasi_stok)');
  return cols.any((row) => row['name'] == 'nama_obat_snapshot');
}

/// Menulis satu baris mutasi stok sekaligus mengisi snapshot Register NPP dari
/// master obat dan dokumen terkait. Mengembalikan map baris untuk payload sync.
Future<Map<String, Object?>> insertMutasiStok(
  DatabaseExecutor txn,
  MutasiStok mutasi, {
  required bool includeV5,
}) async {
  final includeV8 = await hasNppSnapshotColumns(txn);
  final map = mutasi.toDbMap(includeV5: includeV5, includeV8: includeV8);
  if (includeV8) {
    await _fillNppSnapshot(txn, mutasi, map);
  }
  await txn.insert('mutasi_stok', map);
  return map
    ..putIfAbsent('source_device_id', () => mutasi.sourceDeviceId)
    ..putIfAbsent('hlc_timestamp', () => mutasi.hlcTimestamp)
    ..putIfAbsent('synced_at', () => mutasi.syncedAt);
}

Future<void> _fillNppSnapshot(
  DatabaseExecutor txn,
  MutasiStok mutasi,
  Map<String, Object?> map,
) async {
  final rows = await txn.query(
    'obat',
    columns: <String>[
      'nama_obat',
      'bentuk_sediaan',
      'kekuatan',
      'golongan_obat',
      'jenis_sp',
    ],
    where: 'id = ?',
    whereArgs: <Object?>[mutasi.obatId],
    limit: 1,
  );
  if (rows.isNotEmpty) {
    final obat = rows.first;
    map['nama_obat_snapshot'] ??= obat['nama_obat'];
    map['bentuk_sediaan_snapshot'] ??= obat['bentuk_sediaan'];
    map['kekuatan_snapshot'] ??= obat['kekuatan'];
    map['golongan_obat_snapshot'] ??= obat['golongan_obat'];
    map['jenis_sp_snapshot'] ??= obat['jenis_sp'];
  }

  if (map['nomor_resep_snapshot'] == null) {
    if (mutasi.jenisRef == 'racikan' ||
        mutasi.jenisRef == 'pembatalan_racikan') {
      map['nomor_resep_snapshot'] = mutasi.noDokumenRef;
    } else if (mutasi.jenisMutasi == JenisMutasi.returPelangganKarantina) {
      final resepRows = await txn.rawQuery('''
        SELECT rs.nomor_resep
        FROM retur_penjualan rp
        JOIN transaksi t ON t.id = rp.transaksi_id
        JOIN resep rs ON rs.id = t.resep_id
        WHERE rp.nomor_retur = ?
        LIMIT 1
      ''', <Object?>[mutasi.noDokumenRef]);
      if (resepRows.isNotEmpty) {
        map['nomor_resep_snapshot'] = resepRows.first['nomor_resep'];
      }
    } else if (mutasi.noDokumenRef != null) {
      final resepRows = await txn.rawQuery('''
        SELECT rs.nomor_resep
        FROM transaksi t
        JOIN resep rs ON rs.id = t.resep_id
        WHERE t.nomor_nota = ?
        LIMIT 1
      ''', <Object?>[mutasi.noDokumenRef]);
      if (resepRows.isNotEmpty) {
        map['nomor_resep_snapshot'] = resepRows.first['nomor_resep'];
      }
    }
  }

  if (map['pasien_snapshot'] == null) {
    if (mutasi.jenisRef == 'racikan' ||
        mutasi.jenisRef == 'pembatalan_racikan') {
      final resepRows = await txn.query(
        'resep',
        columns: <String>['nama_pasien'],
        where: 'nomor_resep = ?',
        whereArgs: <Object?>[mutasi.noDokumenRef],
        limit: 1,
      );
      if (resepRows.isNotEmpty) {
        map['pasien_snapshot'] = resepRows.first['nama_pasien'];
      }
    } else if (mutasi.jenisMutasi == JenisMutasi.penjualanDispensing) {
      if (mutasi.noDokumenRef != null) {
        final pasienRows = await txn.rawQuery('''
          SELECT rs.nama_pasien
          FROM transaksi t
          JOIN resep rs ON rs.id = t.resep_id
          WHERE t.nomor_nota = ?
          LIMIT 1
        ''', <Object?>[mutasi.noDokumenRef]);
        if (pasienRows.isNotEmpty) {
          map['pasien_snapshot'] = pasienRows.first['nama_pasien'];
        }
      }
      map['pasien_snapshot'] ??= mutasi.sumberAtauTujuan;
    } else if (mutasi.jenisMutasi == JenisMutasi.returPelangganKarantina) {
      if (mutasi.noDokumenRef != null) {
        final pasienRows = await txn.rawQuery('''
          SELECT rs.nama_pasien
          FROM retur_penjualan rp
          JOIN transaksi t ON t.id = rp.transaksi_id
          JOIN resep rs ON rs.id = t.resep_id
          WHERE rp.nomor_retur = ?
          LIMIT 1
        ''', <Object?>[mutasi.noDokumenRef]);
        if (pasienRows.isNotEmpty) {
          map['pasien_snapshot'] = pasienRows.first['nama_pasien'];
        }
      }
      map['pasien_snapshot'] ??= mutasi.sumberAtauTujuan;
    }
  }
}
