import 'package:sqflite/sqflite.dart';

Future<List<Map<String, Object?>>> pemakaianBersihPerObat(
  DatabaseExecutor db, {
  required String mulai,
  required String sampai,
}) {
  return db.rawQuery(
    '''
    SELECT ti.obat_id,
      SUM(MAX(0, ti.qty_dasar - COALESCE((
        SELECT SUM(ri.qty_dasar)
        FROM retur_penjualan_item ri
        JOIN retur_penjualan r ON r.id = ri.retur_penjualan_id
        WHERE ri.transaksi_item_id = ti.id AND r.transaksi_id = t.id
          AND substr(r.waktu_retur, 1, 10) <= ?
      ), 0))) AS qty
    FROM transaksi_item ti
    JOIN transaksi t ON t.id = ti.transaksi_id
    WHERE t.status_transaksi IN ('selesai', 'retur_sebagian', 'retur_penuh')
      AND t.status_bayar != 'void'
      AND substr(t.waktu_transaksi, 1, 10) >= ?
      AND substr(t.waktu_transaksi, 1, 10) <= ?
    GROUP BY ti.obat_id
    ''',
    <Object?>[sampai, mulai, sampai],
  );
}

Future<bool> bacaModePkp(DatabaseExecutor db) async {
  final rows = await db.query(
    'pengaturan_apotek',
    columns: ['mode_pkp'],
    limit: 1,
  );
  return rows.isNotEmpty && rows.first['mode_pkp'] == 1;
}

int biayaPersediaanSatuan({
  required bool modePkp,
  required int hargaBeli,
  required int hppTanpaPpn,
}) => modePkp && hppTanpaPpn > 0 ? hppTanpaPpn : hargaBeli;
