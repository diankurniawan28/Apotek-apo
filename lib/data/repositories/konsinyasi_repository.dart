import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/sync_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'jurnal_repository.dart';
import 'mutasi_stok_writer.dart';
import 'pengguna_repository.dart';
import 'shift_repository.dart';
import 'sync_db_helper.dart';

Future<bool> hasKonsinyasiSchema(DatabaseExecutor db) async =>
    (await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'konsinyasi_setoran'",
    )).isNotEmpty;

Future<bool> hasSetoranReviewSchema(DatabaseExecutor db) async =>
    ((await db.rawQuery('PRAGMA user_version')).single.values.single as int) >= 16;

Future<int> countKonflikSetoran(DatabaseExecutor db) async {
  if (!await hasSetoranReviewSchema(db)) return 0;
  final rows = await db.rawQuery('''
    SELECT COUNT(*) FROM (
      SELECT supplier_id, referensi FROM konsinyasi_status_setoran
      WHERE status_setoran = 'ditahan' GROUP BY supplier_id, referensi
    )
  ''');
  return rows.single.values.single as int;
}

Future<String> filterBatchMilikApotek(DatabaseExecutor db) async =>
    await hasKonsinyasiSchema(db) ? ' AND supplier_konsinyasi_id IS NULL' : '';

typedef KonsinyasiRingkasan = ({
  List<Map<String, Object?>> batch,
  List<Map<String, Object?>> riwayat,
  int nilaiTerjual,
  int totalSetor,
  bool bolehSetor,
  int buktiDitahan,
  int nominalDitahan,
});

class KonsinyasiRepository {
  KonsinyasiRepository(AppDatabase appDb, {DateTime Function()? clock, Uuid? uuid})
      : _db = appDb.db,
        _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid(),
        _jurnal = JurnalRepository(appDb, clock: clock, uuid: uuid);

  final Database _db;
  final DateTime Function() _clock;
  final Uuid _uuid;
  final JurnalRepository _jurnal;

  Future<void> periksaAkses(AksesLaporan akses) =>
      akses.wajibBerwenang(_db, AksiRbac.siapkanEtiketStokEntri);

  Future<KonsinyasiRingkasan> ringkasan(String supplierId, AksesLaporan akses) =>
      _db.transaction((txn) async {
        final petugas = await akses.aktorBerwenang(
          _db, AksiRbac.siapkanEtiketStokEntri, executor: txn,
        );
        final bolehSetor = petugas.peran.isApoteker;
        final ditahan = await getHeldBatchIds(txn);
        final batch = await txn.rawQuery('''
          WITH stok AS (
            SELECT batch_id, SUM(efek_stok_aktif) aktif,
                   SUM(efek_stok_karantina) karantina
            FROM mutasi_stok GROUP BY batch_id
          ), penjualan AS (
            SELECT link.batch_id, SUM(link.qty_dasar - MIN(link.qty_dasar, COALESCE((
              SELECT SUM(ri.qty_dasar) FROM retur_penjualan_item ri
              WHERE ri.transaksi_item_id = link.transaksi_item_id AND ri.batch_id = link.batch_id
            ), 0))) terjual
            FROM transaksi_item_batch link
            JOIN transaksi_item i ON i.id = link.transaksi_item_id
            JOIN transaksi t ON t.id = i.transaksi_id
            WHERE t.status_transaksi IN ('selesai', 'retur_sebagian', 'retur_penuh')
              AND link.setoran_satuan_dasar IS NOT NULL
            GROUP BY link.batch_id
          )
          SELECT b.id, b.nomor_batch, b.tanggal_ed, o.nama_obat, o.satuan_dasar,
                 b.setoran_satuan_dasar, COALESCE(stok.aktif, 0) aktif,
                 COALESCE(stok.karantina, 0) karantina, COALESCE(p.terjual, 0) terjual
          FROM batch_obat b JOIN obat o ON o.id = b.obat_id
          LEFT JOIN stok ON stok.batch_id = b.id
          LEFT JOIN penjualan p ON p.batch_id = b.id
          WHERE b.supplier_konsinyasi_id = ?
          ORDER BY b.tanggal_ed, b.tanggal_masuk, b.id
        ''', [supplierId]);
        final cekBukti = bolehSetor && await hasSetoranReviewSchema(txn);
        final riwayat = await txn.rawQuery('''
          SELECT m.id, m.jenis_mutasi jenis, m.no_dokumen_ref bukti,
                 m.waktu_mutasi waktu, o.nama_obat nama, b.nomor_batch,
                 m.qty_masuk + m.qty_keluar qty, NULL nominal, NULL status_setoran,
                 NULL nomor_jurnal, NULL nomor_jurnal_koreksi,
                 NULL bukti_keputusan, NULL alasan, NULL apj
          FROM mutasi_stok m JOIN batch_obat b ON b.id = m.batch_id
          JOIN obat o ON o.id = b.obat_id
          WHERE b.supplier_konsinyasi_id = ?
          ${bolehSetor ? """
            UNION ALL
            SELECT id, 'setoran', no_bukti, created_at, NULL, NULL, NULL, nominal,
                   ${cekBukti ? 'status_setoran, nomor_jurnal, nomor_jurnal_koreksi, bukti_keputusan, alasan, apj' : 'NULL, NULL, NULL, NULL, NULL, NULL'}
            FROM ${cekBukti ? 'konsinyasi_status_setoran' : 'konsinyasi_setoran'}
            WHERE supplier_id = ?
          """ : ''}
          ORDER BY waktu DESC, id
        ''', [supplierId, if (bolehSetor) supplierId]);
        final saldo = bolehSetor
            ? await _saldoSetoran(txn, supplierId)
            : (nilaiTerjual: 0, totalSetor: 0);
        final ditahanApj = riwayat.where((row) => row['status_setoran'] == 'ditahan').toList();
        return (
          batch: [
            for (final row in batch)
              {
                ...row,
                'ditahan': ditahan.contains(row['id']),
                'aktif': ditahan.contains(row['id']) ? 0 : max(0, row['aktif'] as int),
                'karantina': ditahan.contains(row['id']) ? 0 : max(0, row['karantina'] as int),
              },
          ],
          riwayat: riwayat, bolehSetor: bolehSetor,
          nilaiTerjual: saldo.nilaiTerjual, totalSetor: saldo.totalSetor,
          buktiDitahan: ditahanApj.length,
          nominalDitahan: ditahanApj.fold<int>(0, (total, row) => total + (row['nominal'] as int)),
        );
      });

  Future<String> terima({
    required AksesLaporan akses,
    required String supplierId,
    required String obatId,
    required String satuanId,
    required int qty,
    required String nomorBatch,
    required String ed,
    required int setoranSatuanDasar,
    required String bukti,
  }) async {
    if (nomorBatch.trim().isEmpty || bukti.trim().isEmpty || setoranSatuanDasar <= 0) {
      throw const DomainValidationException('Isi nomor batch, bukti, dan tarif setoran positif.');
    }
    final tanggalEd = parseTanggalEd(ed);
    final now = _clock();
    if (hitungSisaHariEd(tanggalEd, now) <= 0) {
      throw const DomainValidationException('Barang sudah mencapai tanggal kedaluwarsa.');
    }
    return _db.transaction((txn) async {
      final petugas = await akses.aktorBerwenang(
        _db, AksiRbac.siapkanEtiketStokEntri, executor: txn,
      );
      final supplier = await txn.query('supplier',
          where: 'id = ? AND is_aktif = 1', whereArgs: [supplierId]);
      if (supplier.isEmpty) throw const DomainValidationException('Penitip harus aktif.');
      final obat = await _obat(txn, obatId, petugas);
      if (!obat.isAktif || !obat.statusDijual) {
        throw const DomainValidationException('Pilih obat aktif yang dapat dijual.');
      }
      final satuan = await txn.query('satuan_obat',
          where: 'id = ? AND obat_id = ?', whereArgs: [satuanId, obatId]);
      if (satuan.isEmpty) throw const DomainValidationException('Satuan obat tidak ditemukan.');
      final pak = SatuanObat.fromDbMap(satuan.single);
      final dasar = konversiKeSatuanDasar(qtyInput: qty, faktorKeDasar: pak.faktorKeDasar);
      if (dasar > 0x7fffffffffffffff ~/ setoranSatuanDasar) {
        throw const DomainValidationException('Nilai titipan melampaui batas Rupiah.');
      }
      final batch = BatchObat(
        id: _uuid.v4(), obatId: obatId, nomorBatch: nomorBatch.trim(),
        tanggalEd: tanggalEd, tanggalMasuk: now.toIso8601String(),
        createdAt: now.toIso8601String(), supplierKonsinyasiId: supplierId,
        setoranSatuanDasar: setoranSatuanDasar,
      );
      await txn.insert('batch_obat', batch.toDbMap());
      await _tulisMutasi(
        txn, batch, petugas, now, bukti.trim(), qty, pak.namaSatuan, pak.faktorKeDasar,
        jenis: JenisMutasi.titipanMasuk, deltaAktif: dasar, deltaKarantina: 0,
        saldoAktif: 0,
      );
      return batch.id;
    });
  }

  Future<void> returKePenitip({
    required AksesLaporan akses,
    required String batchId,
    required int qtyDasar,
    required String bukti,
    required bool dariKarantina,
  }) => _db.transaction((txn) async {
    final petugas = await akses.aktorBerwenang(
      _db, AksiRbac.siapkanEtiketStokEntri, executor: txn,
    );
    final rows = await txn.query('batch_obat',
        where: 'id = ? AND supplier_konsinyasi_id IS NOT NULL', whereArgs: [batchId]);
    if (rows.isEmpty) throw const DomainValidationException('Batch titipan tidak ditemukan.');
    final batch = BatchObat.fromDbMap(rows.single);
    final obat = await _obat(txn, batch.obatId, petugas);
    if (batch.statusBatch == StatusBatch.dimusnahkanLot) {
      throw const DomainValidationException('Batch sudah dimusnahkan.');
    }
    if ((await getHeldBatchIds(txn, obatId: batch.obatId)).contains(batchId)) {
      throw const DomainValidationException(
        'Batch ditahan. Selesaikan temuan stok di Rekonsiliasi Sync sebelum retur.',
      );
    }
    final saldo = (await txn.rawQuery('''
      SELECT COALESCE(SUM(efek_stok_aktif), 0) aktif,
             COALESCE(SUM(efek_stok_karantina), 0) karantina
      FROM mutasi_stok WHERE batch_id = ?
    ''', [batchId])).single;
    final aktif = saldo['aktif'] as int;
    final sumberSaldo = saldo[dariKarantina ? 'karantina' : 'aktif'] as int;
    if (qtyDasar <= 0 || qtyDasar > sumberSaldo || bukti.trim().isEmpty) {
      throw DomainValidationException('Isi bukti dan jumlah retur antara 1 dan ${max(0, sumberSaldo)}.');
    }
    await _tulisMutasi(
      txn, batch, petugas, _clock(), bukti.trim(), qtyDasar, obat.satuanDasar, 1,
      jenis: JenisMutasi.titipanKembali,
      deltaAktif: dariKarantina ? 0 : -qtyDasar,
      deltaKarantina: dariKarantina ? -qtyDasar : 0,
      saldoAktif: aktif,
    );
  });

  Future<String> setor({
    required AksesLaporan akses,
    required String supplierId,
    required int nominal,
    required String bukti,
    required bool lewatBank,
    bool simpanMenungguApj = false,
  }) => _db.transaction((txn) async {
    final petugas = await akses.aktorBerwenang(
      _db, AksiRbac.bacaLaporanKeuangan, executor: txn,
    );
    final nomorBukti = bukti.trim();
    final saldo = await _saldoSetoran(txn, supplierId);
    final tersisa = saldo.nilaiTerjual - saldo.totalSetor;
    if (nominal <= 0 || nominal > tersisa || nomorBukti.isEmpty) {
      throw const DomainValidationException('Isi nomor bukti dan nominal dalam sisa setoran.');
    }
    final versi = (await txn.rawQuery('PRAGMA user_version')).single.values.single as int;
    var buktiSama = false;
    if (versi >= 16) {
      final perluPeriksa = await txn.rawQuery("""
        SELECT status_setoran, CASE WHEN ? = 1 AND bank = 1
          AND referensi = LOWER(TRIM(?)) AND tindakan IS NOT 'ganda'
          THEN 1 ELSE 0 END AS nomor_sama
        FROM konsinyasi_status_setoran WHERE supplier_id = ?
          AND (status_setoran = 'ditahan' OR
               (? = 1 AND bank = 1 AND referensi = LOWER(TRIM(?)) AND tindakan IS NOT 'ganda'))
      """, [lewatBank ? 1 : 0, nomorBukti, supplierId, lewatBank ? 1 : 0, nomorBukti]);
      buktiSama = perluPeriksa.any((row) => row['nomor_sama'] == 1);
      if (buktiSama && versi >= 18) {
        if (!simpanMenungguApj) throw const BuktiBankKonsinyasiSamaException();
      } else if (buktiSama || perluPeriksa.any((row) => row['status_setoran'] == 'ditahan')) {
        throw const DomainValidationException(
          'Periksa bukti bank di Riwayat dan Rekonsiliasi Sync sebelum mencatat setoran.',
        );
      }
    }
    if (simpanMenungguApj && !buktiSama) {
      throw const DomainValidationException('Status nomor bukti berubah. Periksa dan simpan kembali.');
    }
    final now = _clock();
    final tanggal = formatWaktuMutasi(now).substring(0, 10);
    final shift = lewatBank ? null : await ShiftRepository.getShiftAktifInExecutor(txn);
    final id = _uuid.v4();
    final row = <String, Object?>{
      'id': id, 'supplier_id': supplierId, 'nominal': nominal,
      'no_bukti': nomorBukti, 'petugas': petugas.nama,
      'created_at': now.toIso8601String(),
      'shift_kasir_id': shift?.id,
      if (simpanMenungguApj) 'tunggu_apj': 1,
    };
    await txn.insert('konsinyasi_setoran', row);
    await _jurnal.postInTxn(
      txn, tipeSumber: 'setoran_konsinyasi', sumberId: id, peran: 'setor',
      tanggal: tanggal, tanggalKas: tanggal, noBukti: nomorBukti,
      dibuatOleh: petugas.id, now: now,
      baris: [
        JurnalBarisInput(kodeAkun: AkunKode.utangKonsinyasi, debit: nominal),
        JurnalBarisInput(kodeAkun: lewatBank ? AkunKode.bank : AkunKode.kas, kredit: nominal),
      ],
    );
    await enqueueOutboxEvent(txn,
      aggregateType: 'konsinyasi_setoran', aggregateId: id,
      eventType: 'konsinyasi_setoran_recorded', payload: {'setoran': row},
      now: now, uuid: _uuid,
    );
    return id;
  });

  Future<List<Map<String, Object?>>> buktiSetoranUntukApj(AksesLaporan akses) =>
      _db.transaction((txn) async {
        await _wajibApj(txn, akses);
        return txn.rawQuery('''
          SELECT s.*, p.nama_supplier FROM konsinyasi_status_setoran s
          JOIN supplier p ON p.id = s.supplier_id
          WHERE s.bank = 1 AND s.tindakan IS NOT 'ganda' AND EXISTS (
            SELECT 1 FROM konsinyasi_status_setoran tahan
            WHERE tahan.supplier_id = s.supplier_id AND tahan.referensi = s.referensi
              AND tahan.status_setoran = 'ditahan'
          )
          ORDER BY p.nama_supplier, s.supplier_id, s.referensi, s.created_at, s.id
        ''');
      });

  Future<void> putuskanSetoran({
    required AksesLaporan akses,
    required String setoranId,
    required bool ganda,
    required String bukti,
    required String alasan,
    ({String? id})? pembandingDiperiksa,
  }) => _db.transaction((txn) async {
    final apj = await _wajibApj(txn, akses);
    if ((await getSyncStateInExecutor(txn))?.deviceRole != DeviceRole.utama) {
      throw const AuthorizationException('Gunakan Perangkat Utama untuk memutuskan setoran.');
    }
    if (bukti.trim().isEmpty || alasan.trim().isEmpty) {
      throw const DomainValidationException('Isi bukti pemeriksaan bank dan alasan keputusan.');
    }
    final rows = await txn.rawQuery('''
      SELECT s.* FROM konsinyasi_status_setoran s
      WHERE s.id = ? AND s.bank = 1 AND s.tindakan IS NULL AND EXISTS (
        SELECT 1 FROM konsinyasi_status_setoran tahan
        WHERE tahan.supplier_id = s.supplier_id AND tahan.referensi = s.referensi
          AND tahan.status_setoran = 'ditahan'
      )
    ''', [setoranId]);
    if (rows.isEmpty || (!ganda && rows.single['status_setoran'] != 'ditahan')) {
      throw const DomainValidationException('Status bukti sudah berubah. Muat ulang daftar.');
    }
    final setoran = rows.single;
    final versi = (await txn.rawQuery('PRAGMA user_version')).single.values.single as int;
    String? pembandingId;
    if (versi >= 21) {
      final aktif = await txn.rawQuery('''
        SELECT id FROM konsinyasi_status_setoran
        WHERE supplier_id = ? AND referensi = ? AND bank = 1
          AND status_setoran = 'efektif' AND tindakan IS NULL
      ''', [setoran['supplier_id'], setoran['referensi']]);
      if (aktif.length == 1) pembandingId = aktif.single['id'] as String;
      if (pembandingDiperiksa != null &&
          pembandingDiperiksa.id != pembandingId) {
        throw const DomainValidationException(
          'Bukti pembanding berubah. Tutup dialog dan periksa daftar kembali.',
        );
      }
    } else if (versi >= 19 && !ganda && setoran['tunggu_apj'] == 1) {
      final pembanding = await txn.rawQuery('''
        SELECT COALESCE(
          MIN(CASE WHEN tunggu_apj = 1 AND tindakan = 'sah' THEN pembanding_id END),
          (SELECT id FROM konsinyasi_bukti_setoran
            WHERE supplier_id = ? AND referensi = ? AND tunggu_apj = 0
              AND (bank = 1 OR tindakan = 'ganda')
            ORDER BY created_at, id LIMIT 1)
        ) AS id
        FROM konsinyasi_bukti_setoran WHERE supplier_id = ? AND referensi = ?
      ''', [
        setoran['supplier_id'], setoran['referensi'],
        setoran['supplier_id'], setoran['referensi'],
      ]);
      pembandingId = pembanding.single['id'] as String? ?? setoranId;
    }
    final now = _clock();
    String? jurnalId;
    if (ganda) {
      jurnalId = await _jurnal.postReversalInTxn(
        txn, tipeSumberSumber: 'setoran_konsinyasi', sumberId: setoranId,
        peranSumber: 'setor', tipeSumberBalik: 'koreksi', sumberIdBalik: setoranId,
        peranBalik: 'setoran-konsinyasi-ganda',
        tanggal: formatWaktuMutasi(now).substring(0, 10),
        keterangan: alasan.trim(), noBukti: bukti.trim(), dibuatOleh: apj.id,
        now: now, tautkanJurnalAsal: true,
        jurnalSumberPenggantiId: rows.single['jurnal_id'] as String,
      );
      if (jurnalId == null) {
        throw const DomainValidationException('Jurnal setoran asal belum tersedia.');
      }
    }
    final row = <String, Object?>{
      'setoran_id': setoranId,
      'tindakan': ganda ? 'ganda' : 'sah',
      'bukti': bukti.trim(),
      'alasan': alasan.trim(),
      'petugas': apj.nama,
      'jurnal_koreksi_id': jurnalId,
      'pembanding_id': ?pembandingId,
      'created_at': now.toIso8601String(),
    };
    await txn.insert('konsinyasi_keputusan_setoran', row);
    await enqueueOutboxEvent(
      txn, aggregateType: 'konsinyasi_keputusan_setoran', aggregateId: setoranId,
      eventType: 'konsinyasi_keputusan_setoran_recorded', payload: {'keputusan': row},
      now: now, uuid: _uuid,
    );
  });

  Future<Pengguna> _wajibApj(DatabaseExecutor txn, AksesLaporan akses) async {
    final petugas = await akses.aktorBerwenang(
      _db, AksiRbac.bacaLaporanKeuangan, executor: txn,
    );
    if (petugas.peran != PeranPengguna.apj) {
      throw const AuthorizationException('Keputusan bukti setoran memerlukan APJ.');
    }
    return petugas;
  }

  Future<({int nilaiTerjual, int totalSetor})> _saldoSetoran(
    DatabaseExecutor db, String supplierId,
  ) async {
    final cekBukti = await hasSetoranReviewSchema(db);
    final row = (await db.rawQuery('''
      SELECT COALESCE(SUM(link.setoran_satuan_dasar * (
        link.qty_dasar - MIN(link.qty_dasar, COALESCE((
          SELECT SUM(ri.qty_dasar) FROM retur_penjualan_item ri
          WHERE ri.transaksi_item_id = link.transaksi_item_id AND ri.batch_id = link.batch_id
        ), 0))
      )), 0) nilai_terjual, (
        SELECT COALESCE(SUM(nominal), 0)
        FROM ${cekBukti ? 'konsinyasi_status_setoran' : 'konsinyasi_setoran'}
        WHERE supplier_id = ? ${cekBukti ? "AND status_setoran = 'efektif'" : ''}
      ) total_setor
      FROM transaksi_item_batch link
      JOIN transaksi_item i ON i.id = link.transaksi_item_id
      JOIN transaksi t ON t.id = i.transaksi_id
      JOIN batch_obat b ON b.id = link.batch_id
      WHERE b.supplier_konsinyasi_id = ? AND t.status_transaksi IN
        ('selesai', 'retur_sebagian', 'retur_penuh')
    ''', [supplierId, supplierId])).single;
    return (nilaiTerjual: row['nilai_terjual'] as int, totalSetor: row['total_setor'] as int);
  }

  Future<Obat> _obat(DatabaseExecutor db, String id, Pengguna petugas) async {
    final rows = await db.query('obat', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw const DomainValidationException('Obat tidak ditemukan.');
    final obat = Obat.fromDbMap(rows.single);
    await assertCompanionAllowedForControlledObat(db, obat: obat, actionLabel: 'Konsinyasi');
    if (isObatTerkendali(golonganObat: obat.golonganObat, jenisSp: obat.jenisSp)) {
      if (petugas.peran != PeranPengguna.apj &&
          !(petugas.peran == PeranPengguna.apotekerPendamping &&
            petugas.delegasiTerimaNpp && petugas.hasValidSipaOn(_clock()))) {
        throw const AuthorizationException('Mutasi titipan terkendali memerlukan APJ atau delegasi aktif.');
      }
    }
    return obat;
  }

  Future<void> _tulisMutasi(
    Transaction txn, BatchObat batch, Pengguna petugas, DateTime now, String bukti,
    int qtyInput, String satuan, int faktor, {
    required JenisMutasi jenis,
    required int deltaAktif,
    required int deltaKarantina,
    required int saldoAktif,
  }) async {
    final obatSaldo = (await txn.rawQuery('''
      SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo
      FROM mutasi_stok WHERE obat_id = ?
    ''', [batch.obatId])).single['saldo'] as int;
    final hlc = await allocateNextHlc(txn, now: now);
    final id = _uuid.v4();
    final mutasi = MutasiStok(
      id: id, waktuMutasi: formatWaktuMutasi(now), obatId: batch.obatId,
      batchId: batch.id, nomorBatchSnapshot: batch.nomorBatch,
      tanggalEdSnapshot: batch.tanggalEd, jenisMutasi: jenis,
      qtyMasuk: max(deltaAktif, 0),
      qtyKeluar: max(0, -deltaAktif - deltaKarantina),
      efekStokAktif: deltaAktif, efekStokKarantina: deltaKarantina,
      satuanInput: satuan, qtyInput: qtyInput, faktorKonversiInput: faktor,
      hargaSatuanDasar: 0, saldoAkhirBatch: max(0, saldoAktif + deltaAktif),
      saldoAkhirObat: max(0, obatSaldo + deltaAktif),
      jenisRef: 'konsinyasi', noDokumenRef: bukti,
      sumberAtauTujuan: batch.supplierKonsinyasiId, petugas: petugas.nama,
      sourceDeviceId: hlc?.deviceId, hlcTimestamp: hlc?.hlc,
    );
    final row = await insertMutasiStok(txn, mutasi, includeV5: true);
    await enqueueOutboxEvent(txn,
      aggregateType: 'mutasi_stok', aggregateId: id,
      eventType: 'konsinyasi_stok_recorded', hlcOverride: hlc?.hlc,
      payload: {'batch': batch.toDbMap(), 'mutasi': row}, now: now, uuid: _uuid,
    );
  }
}
