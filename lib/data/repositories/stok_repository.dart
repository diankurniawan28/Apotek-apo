import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/alert_evaluator.dart';
import '../../domain/utils/fefo_allocator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';

class StokRepository {
  StokRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<BatchStokSummary>> listBatchSummaries(
    String obatId, {
    DateTime? hariIni,
  }) async {
    final effectiveToday = hariIni ?? _clock();
    return _fetchBatchSummariesInExecutor(_db, obatId, effectiveToday);
  }

  Future<List<MutasiStok>> listMutasiStok(
    String obatId, {
    String? batchId,
  }) async {
    final where = batchId == null ? 'obat_id = ?' : 'obat_id = ? AND batch_id = ?';
    final args = batchId == null
        ? <Object?>[obatId]
        : <Object?>[obatId, batchId];
    final rows = await _db.query(
      'mutasi_stok',
      where: where,
      whereArgs: args,
      orderBy: 'waktu_mutasi DESC, rowid DESC',
    );
    return rows.map(MutasiStok.fromDbMap).toList();
  }

  Future<BatchStokSummary> catatStokMasuk({
    required String obatId,
    required JenisMutasi jenisMutasi,
    required String nomorBatch,
    required String tanggalEdInput,
    required SatuanObat satuan,
    required int qtyInput,
    required int hargaBeliSatuanInput,
    String? jenisRef,
    String? noDokumenRef,
    String? sumberAtauTujuan,
    String petugas = 'Owner',
    String? catatan,
    DateTime? waktuMutasiOverride,
  }) async {
    if (!jenisMutasi.isStokMasukAktif) {
      throw const DomainValidationException(
        'Jenis mutasi ini tidak valid untuk stok masuk.',
      );
    }

    final batchNumber = nomorBatch.trim();
    if (batchNumber.isEmpty) {
      throw const DomainValidationException('Nomor batch wajib diisi.');
    }

    final tanggalEdIso = parseTanggalEd(tanggalEdInput);
    final qtyDasar = konversiKeSatuanDasar(
      qtyInput: qtyInput,
      faktorKeDasar: satuan.faktorKeDasar,
    );
    validateRupiah(
      hargaBeliSatuanInput,
      fieldName: 'Harga beli',
    );
    final hargaSatuanDasar = satuan.faktorKeDasar == 1
        ? hargaBeliSatuanInput
        : hargaBeliSatuanInput ~/ satuan.faktorKeDasar;

    final now = waktuMutasiOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final nowIso = now.toIso8601String();

    return _db.transaction((txn) async {
      final obat = await _getObatOrThrow(txn, obatId);
      if (!obat.isAktif) {
        throw const DomainValidationException(
          'Obat sedang diarsipkan dan tidak dapat menerima stok masuk. Aktifkan kembali terlebih dahulu.',
        );
      }
      final existingBatchRows = await txn.query(
        'batch_obat',
        where: 'obat_id = ? AND nomor_batch = ? AND tanggal_ed = ?',
        whereArgs: <Object?>[obatId, batchNumber, tanggalEdIso],
        limit: 1,
      );

      BatchObat batch;
      if (existingBatchRows.isEmpty) {
        batch = BatchObat(
          id: _uuid.v4(),
          obatId: obatId,
          nomorBatch: batchNumber,
          tanggalEd: tanggalEdIso,
          tanggalMasuk: nowIso,
          hargaBeliSatuanDasar: hargaSatuanDasar,
          statusBatch: StatusBatch.aktif,
          createdAt: nowIso,
        );
        await txn.insert('batch_obat', batch.toDbMap());
      } else {
        batch = BatchObat.fromDbMap(existingBatchRows.first);
        if (batch.statusBatch != StatusBatch.aktif) {
          throw BatchStatusException(
            'Batch ${batch.nomorBatch} berstatus ${batch.statusBatch.label} dan tidak bisa menerima stok masuk aktif.',
          );
        }
      }

      final saldoBatchSebelum = await _getSaldoAktifBatch(txn, batch.id);
      final saldoObatSebelum = await _getSaldoAktifObat(txn, obatId);

      final saldoBatchSesudah = saldoBatchSebelum + qtyDasar;
      final saldoObatSesudah = saldoObatSebelum + qtyDasar;

      final mutasi = MutasiStok(
        id: _uuid.v4(),
        waktuMutasi: waktuStr,
        obatId: obatId,
        batchId: batch.id,
        nomorBatchSnapshot: batch.nomorBatch,
        tanggalEdSnapshot: batch.tanggalEd,
        jenisMutasi: jenisMutasi,
        qtyMasuk: qtyDasar,
        qtyKeluar: 0,
        efekStokAktif: qtyDasar,
        efekStokKarantina: 0,
        satuanInput: satuan.namaSatuan,
        qtyInput: qtyInput,
        faktorKonversiInput: satuan.faktorKeDasar,
        hargaSatuanDasar: hargaSatuanDasar,
        saldoAkhirBatch: saldoBatchSesudah,
        saldoAkhirObat: saldoObatSesudah,
        jenisRef: jenisRef,
        noDokumenRef: noDokumenRef,
        sumberAtauTujuan: sumberAtauTujuan,
        petugas: petugas,
        catatan: catatan,
      );

      await txn.insert('mutasi_stok', mutasi.toDbMap());

      final saldoKarantina = await _getSaldoKarantinaBatch(txn, batch.id);
      final sisaHari = hitungSisaHariEd(batch.tanggalEd, now);
      return BatchStokSummary(
        batch: batch,
        saldoAktif: saldoBatchSesudah,
        saldoKarantina: saldoKarantina,
        sisaHari: sisaHari,
        statusEd: evaluasiStatusEdDariSisaHari(
          sisaHari: sisaHari,
          statusReturPbf: obat.statusReturPbf,
          batasReturEdHari: obat.batasReturEdHari,
        ),
      );
    });
  }

  Future<FefoAllocationPreview> previewKeluarFefo({
    required String obatId,
    required SatuanObat satuan,
    required int qtyInput,
    DateTime? hariIni,
  }) async {
    final qtyDasar = konversiKeSatuanDasar(
      qtyInput: qtyInput,
      faktorKeDasar: satuan.faktorKeDasar,
    );
    final effectiveToday = hariIni ?? _clock();
    final batches = await listBatchSummaries(obatId, hariIni: effectiveToday);
    return previewFefoAllocation(
      batches: batches,
      qtyDasarDiminta: qtyDasar,
      hariIni: effectiveToday,
    );
  }

  Future<List<MutasiStok>> catatKeluarFefo({
    required String obatId,
    required JenisMutasi jenisMutasi,
    required SatuanObat satuan,
    required int qtyInput,
    int? hargaSatuanDasarOverride,
    String? jenisRef,
    String? noDokumenRef,
    String? sumberAtauTujuan,
    String petugas = 'Owner',
    String? catatan,
    DateTime? waktuMutasiOverride,
  }) async {
    if (!jenisMutasi.isFefoDispensing) {
      throw const DomainValidationException(
        'Jenis mutasi ini tidak menggunakan alokasi keluar FEFO.',
      );
    }

    final qtyDasar = konversiKeSatuanDasar(
      qtyInput: qtyInput,
      faktorKeDasar: satuan.faktorKeDasar,
    );

    final now = waktuMutasiOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);

    return _db.transaction((txn) async {
      final obat = await _getObatOrThrow(txn, obatId);
      if (!obat.isAktif) {
        throw const DomainValidationException(
          'Obat sedang diarsipkan dan tidak dapat dikeluarkan lewat FEFO. Aktifkan kembali terlebih dahulu.',
        );
      }
      if (jenisMutasi == JenisMutasi.penjualanDispensing && !obat.statusDijual) {
        throw const DomainValidationException(
          'Obat berstatus Tidak Dijual dan tidak dapat dijual.',
        );
      }
      final hargaDasar = hargaSatuanDasarOverride ?? obat.hargaJualDasar;
      validateRupiah(hargaDasar, fieldName: 'Harga satuan dasar');

      final batches = await _fetchBatchSummariesInExecutor(txn, obatId, now);
      final preview = previewFefoAllocation(
        batches: batches,
        qtyDasarDiminta: qtyDasar,
        hariIni: now,
      );

      if (!preview.cukup) {
        if (preview.blockedExpiredBatches.isNotEmpty &&
            preview.totalTersediaLayakJual < qtyDasar) {
          throw InsufficientStockException(
            'Stok layak jual tidak cukup (tersedia ${preview.totalTersediaLayakJual} ${obat.satuanDasar}, diminta $qtyDasar ${obat.satuanDasar}; batch ED/hari-H diblokir otomatis).',
          );
        }
        throw InsufficientStockException(
          'Stok layak jual tidak mencukupi (tersedia ${preview.totalTersediaLayakJual} ${obat.satuanDasar}, diminta $qtyDasar ${obat.satuanDasar}).',
        );
      }

      var runningObatSaldo = await _getSaldoAktifObat(txn, obatId);
      final created = <MutasiStok>[];

      for (final item in preview.items) {
        final take = item.qtyDasarDiambil;
        runningObatSaldo -= take;
        if (runningObatSaldo < 0 || item.saldoSesudah < 0) {
          throw const InsufficientStockException(
            'Stok tidak mencukupi dan ditolak agar tidak menjadi negatif.',
          );
        }

        // Pastikan tiap baris mutasi hasil split FEFO menjaga identitas qty_keluar == qty_input * faktor_konversi_input.
        final exactPack = take % satuan.faktorKeDasar == 0;
        final rowSatuanInput = exactPack ? satuan.namaSatuan : obat.satuanDasar;
        final rowQtyInput = exactPack ? take ~/ satuan.faktorKeDasar : take;
        final rowFaktor = exactPack ? satuan.faktorKeDasar : 1;

        final mutasi = MutasiStok(
          id: _uuid.v4(),
          waktuMutasi: waktuStr,
          obatId: obatId,
          batchId: item.batchSummary.batch.id,
          nomorBatchSnapshot: item.batchSummary.batch.nomorBatch,
          tanggalEdSnapshot: item.batchSummary.batch.tanggalEd,
          jenisMutasi: jenisMutasi,
          qtyMasuk: 0,
          qtyKeluar: take,
          efekStokAktif: -take,
          efekStokKarantina: 0,
          satuanInput: rowSatuanInput,
          qtyInput: rowQtyInput,
          faktorKonversiInput: rowFaktor,
          hargaSatuanDasar: hargaDasar,
          saldoAkhirBatch: item.saldoSesudah,
          saldoAkhirObat: runningObatSaldo,
          jenisRef: jenisRef,
          noDokumenRef: noDokumenRef,
          sumberAtauTujuan: sumberAtauTujuan,
          petugas: petugas,
          catatan: catatan,
        );
        await txn.insert('mutasi_stok', mutasi.toDbMap());
        created.add(mutasi);
      }

      return created;
    });
  }

  Future<MutasiStok> catatMutasiBatchSpesifik({
    required String obatId,
    required String batchId,
    required JenisMutasi jenisMutasi,
    required SatuanObat satuan,
    required int qtyInput,
    bool dariKarantina = false,
    String? jenisRef,
    String? noDokumenRef,
    String? sumberAtauTujuan,
    String petugas = 'Owner',
    String? catatan,
    DateTime? waktuMutasiOverride,
  }) async {
    if (dariKarantina &&
        jenisMutasi != JenisMutasi.returPbf &&
        jenisMutasi != JenisMutasi.penarikanRecall) {
      throw const DomainValidationException(
        'Pemotongan dari stok karantina hanya berlaku untuk Retur ke PBF atau Penarikan / Recall.',
      );
    }

    final qtyDasar = konversiKeSatuanDasar(
      qtyInput: qtyInput,
      faktorKeDasar: satuan.faktorKeDasar,
    );
    final now = waktuMutasiOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);

    if (jenisMutasi == JenisMutasi.pemusnahan) {
      if ((noDokumenRef ?? '').trim().isEmpty) {
        throw const DomainValidationException(
          'Pemusnahan wajib menyertakan Nomor BAP Pemusnahan.',
        );
      }
      if ((catatan ?? '').trim().isEmpty) {
        throw const DomainValidationException(
          'Pemusnahan wajib menyertakan catatan/alasan pemusnahan.',
        );
      }
    }

    return _db.transaction((txn) async {
      final obat = await _getObatOrThrow(txn, obatId);
      final batchRows = await txn.query(
        'batch_obat',
        where: 'id = ? AND obat_id = ?',
        whereArgs: <Object?>[batchId, obatId],
        limit: 1,
      );
      if (batchRows.isEmpty) {
        throw const DomainValidationException('Batch obat tidak ditemukan.');
      }
      final batch = BatchObat.fromDbMap(batchRows.first);

      final saldoAktifBatch = await _getSaldoAktifBatch(txn, batchId);
      final saldoKarantinaBatch = await _getSaldoKarantinaBatch(txn, batchId);
      final saldoAktifObat = await _getSaldoAktifObat(txn, obatId);

      late final int qtyMasuk;
      late final int qtyKeluar;
      late final int efekAktif;
      late final int efekKarantina;
      late final int saldoAkhirBatch;
      late final int saldoAkhirObat;
      String? newStatusBatch;

      if (jenisMutasi == JenisMutasi.karantinaMasuk) {
        if (batch.statusBatch == StatusBatch.dimusnahkan) {
          throw const BatchStatusException(
            'Batch yang sudah dimusnahkan tidak dapat dikarantina.',
          );
        }
        if (saldoAktifBatch < qtyDasar) {
          throw InsufficientStockException(
            'Saldo aktif batch ${batch.nomorBatch} hanya $saldoAktifBatch ${obat.satuanDasar}.',
          );
        }
        qtyMasuk = 0;
        qtyKeluar = qtyDasar;
        efekAktif = -qtyDasar;
        efekKarantina = qtyDasar;
        saldoAkhirBatch = saldoAktifBatch - qtyDasar;
        saldoAkhirObat = saldoAktifObat - qtyDasar;
        if (saldoAkhirBatch == 0 && (saldoKarantinaBatch + efekKarantina) > 0) {
          newStatusBatch = StatusBatch.karantina.dbValue;
        }
      } else if (jenisMutasi.isKeluarAktifNonFefo) {
        if (batch.statusBatch == StatusBatch.dimusnahkan) {
          throw const BatchStatusException(
            'Batch yang sudah dimusnahkan tidak dapat diproses.',
          );
        }
        if (dariKarantina) {
          if (saldoKarantinaBatch < qtyDasar) {
            throw InsufficientStockException(
              'Saldo karantina batch ${batch.nomorBatch} hanya $saldoKarantinaBatch ${obat.satuanDasar}.',
            );
          }
          qtyMasuk = 0;
          qtyKeluar = qtyDasar;
          efekAktif = 0;
          efekKarantina = -qtyDasar;
          saldoAkhirBatch = saldoAktifBatch;
          saldoAkhirObat = saldoAktifObat;
          if (saldoAktifBatch == 0 &&
              (saldoKarantinaBatch - qtyDasar) == 0 &&
              batch.statusBatch == StatusBatch.karantina) {
            newStatusBatch = StatusBatch.aktif.dbValue;
          }
        } else {
          if (saldoAktifBatch < qtyDasar) {
            throw InsufficientStockException(
              'Saldo aktif batch ${batch.nomorBatch} hanya $saldoAktifBatch ${obat.satuanDasar}.',
            );
          }
          qtyMasuk = 0;
          qtyKeluar = qtyDasar;
          efekAktif = -qtyDasar;
          efekKarantina = 0;
          saldoAkhirBatch = saldoAktifBatch - qtyDasar;
          saldoAkhirObat = saldoAktifObat - qtyDasar;
        }
      } else if (jenisMutasi == JenisMutasi.returPelangganKarantina) {
        if (batch.statusBatch == StatusBatch.dimusnahkan) {
          throw const BatchStatusException(
            'Batch yang sudah dimusnahkan tidak dapat menerima retur karantina.',
          );
        }
        qtyMasuk = qtyDasar;
        qtyKeluar = 0;
        // Retur pelanggan hanya menambah saldo karantina tanpa mengunci status_batch aktif untuk restock.
        efekAktif = 0;
        efekKarantina = qtyDasar;
        saldoAkhirBatch = saldoAktifBatch;
        saldoAkhirObat = saldoAktifObat;
      } else if (jenisMutasi == JenisMutasi.pemusnahan) {
        if (saldoKarantinaBatch < qtyDasar) {
          throw InsufficientStockException(
            'Saldo karantina batch ${batch.nomorBatch} hanya $saldoKarantinaBatch ${obat.satuanDasar}. Pindahkan ke karantina terlebih dahulu sebelum pemusnahan.',
          );
        }
        qtyMasuk = 0;
        qtyKeluar = qtyDasar;
        efekAktif = 0;
        efekKarantina = -qtyDasar;
        saldoAkhirBatch = saldoAktifBatch;
        saldoAkhirObat = saldoAktifObat;
        if (saldoAktifBatch == 0 && (saldoKarantinaBatch - qtyDasar) == 0) {
          newStatusBatch = StatusBatch.dimusnahkan.dbValue;
        }
      } else {
        throw const DomainValidationException(
          'Jenis mutasi tidak didukung untuk aksi batch spesifik.',
        );
      }

      if (saldoAkhirBatch < 0 || saldoAkhirObat < 0) {
        throw const InsufficientStockException(
          'Saldo akhir tidak boleh negatif.',
        );
      }

      final mutasi = MutasiStok(
        id: _uuid.v4(),
        waktuMutasi: waktuStr,
        obatId: obatId,
        batchId: batchId,
        nomorBatchSnapshot: batch.nomorBatch,
        tanggalEdSnapshot: batch.tanggalEd,
        jenisMutasi: jenisMutasi,
        qtyMasuk: qtyMasuk,
        qtyKeluar: qtyKeluar,
        efekStokAktif: efekAktif,
        efekStokKarantina: efekKarantina,
        satuanInput: satuan.namaSatuan,
        qtyInput: qtyInput,
        faktorKonversiInput: satuan.faktorKeDasar,
        hargaSatuanDasar: batch.hargaBeliSatuanDasar,
        saldoAkhirBatch: saldoAkhirBatch,
        saldoAkhirObat: saldoAkhirObat,
        jenisRef: jenisRef,
        noDokumenRef: noDokumenRef,
        sumberAtauTujuan: sumberAtauTujuan,
        petugas: petugas,
        catatan: catatan,
      );

      await txn.insert('mutasi_stok', mutasi.toDbMap());

      if (newStatusBatch != null && newStatusBatch != batch.statusBatch.dbValue) {
        await txn.update(
          'batch_obat',
          <String, Object?>{'status_batch': newStatusBatch},
          where: 'id = ?',
          whereArgs: <Object?>[batchId],
        );
      }

      return mutasi;
    });
  }

  Future<List<BatchStokSummary>> _fetchBatchSummariesInExecutor(
    DatabaseExecutor executor,
    String obatId,
    DateTime hariIni,
  ) async {
    final obat = await _getObatOrThrow(executor, obatId);
    final rows = await executor.rawQuery('''
      SELECT
        b.*,
        COALESCE(SUM(m.efek_stok_aktif), 0) AS saldo_aktif,
        COALESCE(SUM(m.efek_stok_karantina), 0) AS saldo_karantina
      FROM batch_obat b
      LEFT JOIN mutasi_stok m ON m.batch_id = b.id
      WHERE b.obat_id = ?
      GROUP BY b.id
      ORDER BY b.tanggal_ed ASC, b.tanggal_masuk ASC, b.nomor_batch ASC, b.id ASC
    ''', <Object?>[obatId]);

    return rows.map((row) {
      final batch = BatchObat.fromDbMap(row);
      final saldoAktif = row['saldo_aktif'] as int;
      final saldoKarantina = row['saldo_karantina'] as int;
      final sisaHari = hitungSisaHariEd(batch.tanggalEd, hariIni);
      return BatchStokSummary(
        batch: batch,
        saldoAktif: saldoAktif,
        saldoKarantina: saldoKarantina,
        sisaHari: sisaHari,
        statusEd: evaluasiStatusEdDariSisaHari(
          sisaHari: sisaHari,
          statusReturPbf: obat.statusReturPbf,
          batasReturEdHari: obat.batasReturEdHari,
        ),
      );
    }).toList();
  }

  Future<Obat> _getObatOrThrow(DatabaseExecutor executor, String obatId) async {
    final rows = await executor.query(
      'obat',
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException('Obat tidak ditemukan.');
    }
    return Obat.fromDbMap(rows.first);
  }

  Future<int> _getSaldoAktifBatch(
    DatabaseExecutor executor,
    String batchId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo FROM mutasi_stok WHERE batch_id = ?',
      <Object?>[batchId],
    );
    return rows.first['saldo'] as int;
  }

  Future<int> _getSaldoKarantinaBatch(
    DatabaseExecutor executor,
    String batchId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_karantina), 0) AS saldo FROM mutasi_stok WHERE batch_id = ?',
      <Object?>[batchId],
    );
    return rows.first['saldo'] as int;
  }

  Future<int> _getSaldoAktifObat(
    DatabaseExecutor executor,
    String obatId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo FROM mutasi_stok WHERE obat_id = ?',
      <Object?>[obatId],
    );
    return rows.first['saldo'] as int;
  }
}
