import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/db/schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const waktu = '2026-12-12T10:00:00Z';
  for (final terdampak in [false, true]) {
    test('DB v13 ${terdampak ? 'v0.9.0 terdampak' : 'v0.8.0'} dibuka dua kali',
        () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('upgrade-tempo-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'apotek.db');
      Future<AppDatabase> buka() =>
          AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate);

      const nota = [
        ('lunas', 'selesai', 'lunas', 0, 'lunas', 100000, 0),
        ('parsial', 'selesai', 'belum_lunas', 60000, 'aktif', 40000, 0),
        ('belum', 'selesai', 'belum_lunas', 100000, 'aktif', 0, 0),
        ('retur-parsial', 'retur_sebagian', 'retur_sebagian', 70000, 'aktif', 0, 30000),
        ('retur-penuh', 'retur_penuh', 'lunas', 0, 'lunas', 0, 100000),
        ('batal', 'dibatalkan', 'void', 0, 'dibatalkan', 0, 0),
        ('perlu-ditinjau', 'selesai', 'belum_lunas', 100000, 'lunas', 0, 0),
      ];
      final lama = await buka();
      final db = lama.db;
      if (!terdampak) {
        await db.execute('ALTER TABLE obat DROP COLUMN lead_time_hari');
        await db.execute('ALTER TABLE obat DROP COLUMN safety_stock');
      }
      for (final (id, status, bayar, sisa, piutang, nominal, retur) in nota) {
        final batal = status == 'dibatalkan';
        await db.insert('transaksi', {
          'id': id, 'nomor_nota': 'N-$id', 'waktu_transaksi': waktu,
          'status_transaksi': status, 'subtotal': 100000, 'total_bayar': 100000,
          'metode_bayar': 'tempo', 'status_bayar': bayar,
          'total_tagihan': 100000, 'nominal_diterima': 0, 'kembalian': 0,
          'sisa_piutang': sisa, 'created_at': waktu,
          if (batal) 'alasan_batal': 'Nota uji batal',
          if (batal) 'dibatalkan_pada': waktu,
        });
        await db.insert('piutang', {
          'id': 'P-$id', 'nomor_piutang': 'NP-$id', 'transaksi_id': id,
          'nama_debitur': 'Debitur Sintetis', 'no_hp_debitur': '000',
          'alamat_debitur': 'Data uji', 'total_piutang': 100000,
          'sisa_piutang': piutang == 'lunas' ? 0 : sisa,
          'tanggal_piutang': '2026-12-12', 'jatuh_tempo': '2027-01-12',
          'status': piutang, 'created_at': waktu, 'updated_at': waktu,
          if (batal) 'voided_at': waktu,
        });
        if (retur > 0) {
          await db.insert('retur_penjualan', {
            'id': 'R-$id', 'nomor_retur': 'NR-$id', 'transaksi_id': id,
            'waktu_retur': waktu, 'alasan_retur': 'Retur sintetis',
            'total_nilai_retur': retur, 'nilai_potong_piutang': retur,
            'created_at': waktu,
          });
        }
        if (nominal > 0) {
          await db.insert('piutang_pembayaran', {
            'id': 'B-$id', 'piutang_id': 'P-$id',
            'tanggal': '2026-12-12', 'nominal': nominal,
            'metode': 'tunai', 'created_at': waktu,
          });
          await db.insert('jurnal', {
            'id': 'J-$id', 'nomor_jurnal': 'JU-$id',
            'tanggal': '2026-12-12', 'waktu_posting': waktu,
            'tipe_sumber': 'pelunasan_piutang', 'sumber_id': 'B-$id',
            'kunci_idempoten': 'K-$id', 'jumlah_baris': 2,
            'total_debit': nominal, 'total_kredit': nominal, 'created_at': waktu,
          });
          for (final (urutan, kode, debit, kredit) in [
            (1, '1-1000', nominal, 0),
            (2, '1-1200', 0, nominal),
          ]) {
            final akun = await db.query('akun', where: 'kode = ?', whereArgs: [kode]);
            // Fixtures use the COA seeded by the same migration as production.
            await db.insert('jurnal_baris', {
              'id': 'JB-$id-$urutan', 'jurnal_id': 'J-$id',
              'akun_id': akun.single['id'], 'debit': debit, 'kredit': kredit,
              'urutan': urutan,
            });
          }
        }
      }
      if (terdampak) {
        await db.execute('DROP TRIGGER trg_transaksi_immutable_fields');
        await db.execute("""
          UPDATE transaksi SET sisa_piutang = total_bayar
          WHERE sisa_piutang = 0 AND metode_bayar = 'tempo'
        """);
        await db.execute("""
          UPDATE transaksi SET status_bayar = 'belum_lunas' WHERE id = 'lunas'
        """);
        await db.execute(kTriggerTransaksiImmutableFieldsV7);
      }
      const tabelTetap = [
        'piutang', 'piutang_pembayaran', 'retur_penjualan', 'jurnal', 'jurnal_baris',
      ];
      final sebelum = {
        for (final tabel in tabelTetap) tabel: await db.query(tabel, orderBy: 'id'),
      };
      await lama.close();

      for (var bukaKe = 1; bukaKe <= 2; bukaKe++) {
        final patch = await buka();
        try {
          final hasil = {
            for (final row in await patch.db.query('transaksi')) row['id']: row,
          };
          for (final (id, status, bayar, sisa, _, _, _) in nota) {
            expect(hasil[id]!['status_transaksi'], status, reason: id);
            expect(hasil[id]!['status_bayar'], bayar, reason: id);
            expect(hasil[id]!['sisa_piutang'], sisa, reason: id);
          }
          for (final tabel in tabelTetap) {
            expect(await patch.db.query(tabel, orderBy: 'id'), sebelum[tabel]);
          }
          final kolom = await patch.db.rawQuery('PRAGMA table_info(obat)');
          expect(kolom.where((r) => r['name'] == 'lead_time_hari'), hasLength(1));
          expect(kolom.where((r) => r['name'] == 'safety_stock'), hasLength(1));
          await expectLater(
            patch.db.update('transaksi', {'sisa_piutang': 1},
                where: "id = 'batal'"),
            throwsA(isA<DatabaseException>()),
          );
        } finally {
          await patch.close();
        }
      }
    });
  }
}
