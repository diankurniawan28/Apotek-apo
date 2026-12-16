import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/swamedikasi.dart';
import '../db/app_database.dart';
import 'pengguna_repository.dart';

class SwamedikasiRepository {
  SwamedikasiRepository(this._app, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final AppDatabase _app;
  final DateTime Function() _clock;
  Database get _db => _app.db;

  static const _tabel = 'swamedikasi_lokal';
  static const _obatLayak = '''
    golongan_obat IN ('bebas', 'bebas_terbatas')
    AND jenis_sp = 'reguler' AND wajib_resep = 0 AND is_owa = 0
    AND lemari_khusus_npp = 0 AND is_aktif = 1 AND status_dijual = 1
  ''';

  Future<Pengguna> petugas(AksesLaporan akses) =>
      akses.aktorBerwenang(_db, AksiRbac.bukaSwamedikasi);

  Future<String> bukaPermintaan(AksesLaporan akses, String id) {
    if (id.trim().isEmpty) {
      throw const DomainValidationException('Nomor permintaan belum dibuat.');
    }
    return _db.transaction((txn) async {
      final aktor = await akses.aktorBerwenang(
        _db, AksiRbac.bukaSwamedikasi, executor: txn,
      );
      final kode = kodePermintaanSwamedikasi(id);
      // UUID mulai dengan kode dan tanda hubung. Rentang ini memakai indeks ID.
      final bentrok = await txn.query(
        _tabel,
        columns: ['id'],
        where: '(id = ? OR (id >= ? AND id < ?)) AND id != ?',
        whereArgs: [kode, '$kode-', '$kode.', id],
        limit: 1,
      );
      if (bentrok.isNotEmpty) {
        final lama = await txn.query(
          _tabel, columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1,
        );
        if (lama.isNotEmpty) return id;
        throw const KodePermintaanSwamedikasiBentrok();
      }
      final now = _clock().toUtc().toIso8601String();
      await txn.insert(_tabel, {
        'id': id, 'status': StatusSwamedikasi.permintaan.name,
        'waktu_buka': now, 'waktu_ubah': now, 'pembuka_id': aktor.id,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      return kode;
    });
  }

  Future<List<LayananSwamedikasi>> daftar(AksesLaporan akses, {int batas = 50}) async {
    final aktor = await akses.aktorBerwenang(_db, AksiRbac.bacaDanSiapkanSwamedikasi);
    const prefix = "substr(s.id, 1, instr(s.id || '-', '-') - 1)";
    final filter = aktor.peran.isApoteker
        ? ''
        : "WHERE s.status IN ('permintaan', 'draf')";
    final rows = await _db.rawQuery('''
      SELECT s.*, CASE WHEN EXISTS (
        SELECT 1 FROM $_tabel AS lain
        WHERE lain.id != s.id
          AND (lain.id = $prefix
            OR (lain.id >= ($prefix || '-') AND lain.id < ($prefix || '.')))
      ) THEN s.id ELSE $prefix END AS kode_tampil
      FROM $_tabel AS s
      $filter
      ORDER BY s.waktu_ubah DESC, s.id
      LIMIT ?
    ''', [batas]);
    return rows.map(LayananSwamedikasi.fromDb).toList();
  }

  Future<LayananSwamedikasi> ambilUntukDitinjau(AksesLaporan akses, String id) =>
      _db.transaction((txn) async {
        final aktor = await akses.aktorBerwenang(_db, AksiRbac.bacaDanSiapkanSwamedikasi, executor: txn);
        final layanan = await _ambil(txn, id);
        if (layanan.status.selesai && !aktor.peran.isApoteker) {
          throw const AuthorizationException('Hanya apoteker dapat membaca putusan tersimpan.');
        }
        return layanan;
      });

  Future<void> simpanDraf(
    AksesLaporan akses, LayananSwamedikasi layanan, CatatanSwamedikasi catatan, {
    String? kondisiRujukan,
  }) {
    if (catatan.keluhan.trim().isEmpty || catatan.durasi.trim().isEmpty) {
      throw const DomainValidationException('Isi keluhan dan durasi sebelum menyimpan draf.');
    }
    return _db.transaction((txn) async {
      final aktor = await akses.aktorBerwenang(
        _db, AksiRbac.bacaDanSiapkanSwamedikasi, executor: txn,
      );
      final kini = await _ambil(txn, layanan.id);
      _masihDapatDiubah(kini, layanan.revisi);
      final kondisi = kondisiRujukan?.trim();
      if (kondisiRujukan != null && !aktor.peran.isApoteker) {
        throw const AuthorizationException('Hanya apoteker dapat menetapkan rujukan.');
      }
      if (kondisi == '') {
        throw const DomainValidationException('Catat kondisi yang memerlukan rujukan.');
      }
      await _ubah(txn, kini, {
        'status': StatusSwamedikasi.draf.name,
        'petugas_draf_id': kini.petugasDrafId ?? aktor.id,
        'keluhan': catatan.keluhan.trim(), 'durasi': catatan.durasi.trim(),
        'informasi': catatan.informasi.trim(),
        'kondisi_rujukan': kondisi ?? kini.kondisiRujukan,
      }, _clock());
    });
  }

  Future<void> tutupTanpaPenjualan({
    required AksesLaporan akses,
    required LayananSwamedikasi layanan,
    required StatusSwamedikasi hasil,
    required String alasan,
    required String edukasi,
  }) {
    if (hasil != StatusSwamedikasi.dirujuk && hasil != StatusSwamedikasi.tidakDiserahkan) {
      throw const DomainValidationException('Pilih Dirujuk atau Tidak diserahkan.');
    }
    if (alasan.trim().isEmpty) {
      throw const DomainValidationException('Isi alasan putusan.');
    }
    return _db.transaction((txn) async {
      final apoteker = await akses.aktorBerwenang(_db, AksiRbac.putusSwamedikasi, executor: txn);
      final kini = await _ambil(txn, layanan.id);
      if (kini.status == hasil) return;
      _siapFinal(kini, layanan.revisi, edukasi);
      if (kini.perluRujukan != (hasil == StatusSwamedikasi.dirujuk)) {
        throw DomainValidationException(kini.perluRujukan
            ? 'Layanan perlu rujukan. Pilih Dirujuk.'
            : 'Catat kondisi yang memerlukan rujukan di draf.');
      }
      await _tutup(txn, kini, hasil, apoteker.id, edukasi, _clock(), alasan: alasan);
    });
  }

  Future<List<Obat>> cariObat(AksesLaporan akses, String teks) async {
    await akses.aktorBerwenang(_db, AksiRbac.putusSwamedikasi);
    final query = '%${teks.trim()}%';
    final rows = await _db.query(
      'obat', where: '$_obatLayak AND (nama_obat LIKE ? OR kode_sku LIKE ?)',
      whereArgs: [query, query], orderBy: 'nama_obat', limit: 50,
    );
    return rows.map(Obat.fromDbMap).toList();
  }

  static Future<bool> obatLayak(DatabaseExecutor txn, String id) async =>
      (await txn.query('obat', columns: ['id'], where: 'id = ? AND $_obatLayak',
        whereArgs: [id], limit: 1)).isNotEmpty;

  Future<({LayananSwamedikasi layanan, Pengguna apoteker})> siapkanPenyerahan(
    Transaction txn, PenyerahanSwamedikasi instruksi,
  ) async {
    final apoteker = await instruksi.akses.aktorBerwenang(
      _db, AksiRbac.putusSwamedikasi, executor: txn,
    );
    final kini = await _ambil(txn, instruksi.id);
    if (kini.status != StatusSwamedikasi.diserahkan) {
      _siapFinal(kini, instruksi.revisi, instruksi.edukasi);
      if (kini.perluRujukan) {
        throw const DomainValidationException('Layanan perlu rujukan. Penyerahan diblokir.');
      }
    }
    return (layanan: kini, apoteker: apoteker);
  }

  Future<void> rekamPenyerahan(
    Transaction txn, PenyerahanSwamedikasi instruksi, String transaksiId, DateTime now,
  ) async {
    final siap = await siapkanPenyerahan(txn, instruksi);
    if (siap.layanan.status == StatusSwamedikasi.diserahkan) {
      throw const DomainValidationException('Layanan sudah memiliki transaksi.');
    }
    await _tutup(txn, siap.layanan, StatusSwamedikasi.diserahkan,
      siap.apoteker.id, instruksi.edukasi, now, transaksiId: transaksiId,
    );
  }

  static Future<LayananSwamedikasi> _ambil(DatabaseExecutor db, String id) async {
    final rows = await db.query(_tabel, where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw const DomainValidationException('Permintaan tidak ditemukan.');
    return LayananSwamedikasi.fromDb(rows.single);
  }

  static void _masihDapatDiubah(LayananSwamedikasi layanan, int revisi) {
    if (layanan.status.selesai || layanan.revisi != revisi) {
      throw const DomainValidationException('Layanan sudah berubah. Buka kembali dari daftar.');
    }
  }

  static void _siapFinal(LayananSwamedikasi layanan, int revisi, String edukasi) {
    _masihDapatDiubah(layanan, revisi);
    if (layanan.status != StatusSwamedikasi.draf || edukasi.trim().isEmpty) {
      throw const DomainValidationException('Simpan draf dan isi edukasi sebelum menetapkan hasil.');
    }
  }

  static Future<void> _ubah(
    Transaction txn, LayananSwamedikasi layanan, Map<String, Object?> data, DateTime now,
  ) async {
    await txn.update(_tabel, {
      ...data, 'revisi': layanan.revisi + 1, 'waktu_ubah': now.toUtc().toIso8601String(),
    }, where: 'id = ?', whereArgs: [layanan.id]);
  }

  static Future<void> _tutup(
    Transaction txn, LayananSwamedikasi layanan, StatusSwamedikasi status,
    String apotekerId, String edukasi, DateTime now, {String? alasan, String? transaksiId}
  ) => _ubah(txn, layanan, {
    'status': status.name, 'apoteker_id': apotekerId,
    'waktu_putusan': now.toUtc().toIso8601String(),
    'edukasi': edukasi.trim(), 'alasan': alasan?.trim(), 'transaksi_id': transaksiId,
  }, now);
}

class PenyerahanSwamedikasi {
  const PenyerahanSwamedikasi({
    required this.akses, required this.id, required this.revisi, required this.edukasi,
  });

  final AksesLaporan akses;
  final String id;
  final int revisi;
  final String edukasi;
}
