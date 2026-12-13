import 'package:sqflite/sqflite.dart';

import 'jurnal_repository.dart';

const akunPengembalianRetur = [AkunKode.kas, AkunKode.bank, AkunKode.saldoPelanggan];

typedef BuktiPengembalianRetur = ({
  int refundAwal,
  int nominal,
  List<Map<String, Object?>> jurnal,
  Map<String, int> saldoPerRetur,
});

Future<BuktiPengembalianRetur> bacaBuktiPengembalianRetur(
  DatabaseExecutor db,
  String transaksiId,
) async {
  final retur = await db.rawQuery('''
    SELECT id, total_nilai_retur - COALESCE(nilai_potong_piutang, 0) AS refund_awal
    FROM retur_penjualan WHERE transaksi_id = ?
  ''', [transaksiId]);
  final awalPerRetur = {
    for (final row in retur) row['id'] as String: row['refund_awal'] as int,
  };
  final saldoPerRetur = Map<String, int>.of(awalPerRetur);
  final jurnal = <Map<String, Object?>>[];
  var nominal = 0;
  if (awalPerRetur.isNotEmpty && await hasV9AkuntansiSchema(db)) {
    final rows = await db.rawQuery('''
      WITH RECURSIVE rantai(retur_id, jurnal_id) AS (
        SELECT r.id, j.id
        FROM retur_penjualan r
        JOIN jurnal j ON j.kunci_idempoten = 'retur_penjualan:' || r.id || ':nilai'
        WHERE r.transaksi_id = ? AND j.tipe_sumber = 'retur_penjualan'
        UNION
        SELECT induk.retur_id, anak.id
        FROM rantai induk
        JOIN jurnal anak ON anak.jurnal_asal_id = induk.jurnal_id
        WHERE anak.tipe_sumber = 'koreksi'
      )
      SELECT rantai.retur_id, k.id, k.no_bukti, SUM(b.kredit - b.debit) AS nominal
      FROM rantai
      JOIN jurnal k ON k.id = rantai.jurnal_id AND k.tipe_sumber = 'koreksi'
      JOIN jurnal_baris b ON b.jurnal_id = k.id
      JOIN akun a ON a.id = b.akun_id
      WHERE a.kode IN (?, ?, ?)
      GROUP BY rantai.retur_id, k.id
      HAVING SUM(b.kredit - b.debit) != 0
      ORDER BY k.id
    ''', [transaksiId, ...akunPengembalianRetur]);
    for (final row in rows) {
      final returId = row['retur_id'] as String;
      final nilai = row['nominal'] as int;
      saldoPerRetur[returId] = saldoPerRetur[returId]! + nilai;
      nominal += nilai;
      jurnal.add({'id': row['id'], 'no_bukti': row['no_bukti'], 'nominal': nilai});
    }
  }
  return (
    refundAwal: awalPerRetur.values.fold(0, (total, nilai) => total + nilai),
    nominal: nominal,
    jurnal: jurnal,
    saldoPerRetur: saldoPerRetur,
  );
}
