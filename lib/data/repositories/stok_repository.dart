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
import 'jurnal_repository.dart';
import 'konsinyasi_repository.dart';
import 'mutasi_stok_writer.dart';
import 'sync_db_helper.dart';

/// Biaya satuan dasar batch untuk penilaian persediaan: batch PKP menyimpan
/// `hpp_tanpa_ppn`, batch non-PKP memakai harga beli yang sudah termasuk PPN.
int _biayaSatuanBatch(Map<String, Object?> row) {
  final hppTanpaPpn = (row['hpp_tanpa_ppn'] as int?) ?? 0;
  final hargaBeli = (row['harga_beli_satuan_dasar'] as int?) ?? 0;
  return hppTanpaPpn > 0 ? hppTanpaPpn : hargaBeli;
}

class StokRepository {
  StokRepository(
    AppDatabase appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _appDb = appDb,
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now,
        _jurnalRepository = JurnalRepository(appDb, uuid: uuid, clock: clock);

  final AppDatabase _appDb;
  final JurnalRepository _jurnalRepository;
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
    final hasV5 = await hasV5SyncSchema(_db);
    final rows = await _db.query(
      'mutasi_stok',
      where: where,
      whereArgs: args,
      orderBy: hasV5
          ? 'waktu_mutasi DESC, hlc_timestamp DESC, id DESC'
          : 'waktu_mutasi DESC, id DESC',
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
    if (!jenisMutasi.isManualStokMasukAllowed) {
      final arahan = switch (jenisMutasi) {
        JenisMutasi.pembelianPbf =>
          'Gunakan modul Pembelian PBF (Draft & Posting Faktur) agar faktur, SP, dan suhu CCP tercatat utuh.',
        JenisMutasi.penyesuaianOpnameMasuk =>
          'Gunakan modul Stok Opname untuk mencatat penyesuaian stok lebih.',
        JenisMutasi.batalTransaksiMasuk =>
          'Pembatalan nota hanya dapat dilakukan melalui modul Riwayat Transaksi.',
        _ => 'Gunakan modul transaksi resmi yang sesuai.',
      };
      throw DomainValidationException(
        'Mutasi "${jenisMutasi.label}" tidak boleh dicatat lewat stok masuk manual. $arahan',
      );
    }

    final batchNumber = nomorBatch.trim();
    if (batchNumber.isEmpty) {
      throw const DomainValidationException('Nomor batch wajib diisi.');
    }

    final tanggalEdIso = parseTanggalEd(tanggalEdInput);
    konversiKeSatuanDasar(
      qtyInput: qtyInput,
      faktorKeDasar: satuan.faktorKeDasar,
    );
    validateRupiah(
      hargaBeliSatuanInput,
      fieldName: 'Harga beli',
    );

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
      await assertCompanionAllowedForControlledObat(
        txn,
        obat: obat,
        actionLabel: 'Stok masuk',
      );
      final verifiedSatuan = await _verifySatuanAgainstDb(txn, obatId, satuan);
      final qtyDasar = konversiKeSatuanDasar(
        qtyInput: qtyInput,
        faktorKeDasar: verifiedSatuan.faktorKeDasar,
      );
      final hargaSatuanDasar = verifiedSatuan.faktorKeDasar == 1
          ? hargaBeliSatuanInput
          : hargaBeliSatuanInput ~/ verifiedSatuan.faktorKeDasar;

      final existingBatchRows = await txn.query(
        'batch_obat',
        where: 'obat_id = ? AND nomor_batch = ? AND tanggal_ed = ?'
            '${await filterBatchMilikApotek(txn)}',
        whereArgs: <Object?>[obatId, batchNumber, tanggalEdIso],
        limit: 1,
      );

      final hasV5 = await hasV5SyncSchema(txn);
      final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
      final isNewBatch = existingBatchRows.isEmpty;

      BatchObat batch;
      if (isNewBatch) {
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
        final batchMap = batch.toDbMap();
        // DB legacy (pra-v9) belum punya kolom HPP PKP; buang kunci yang
        // tidak ada di tabel supaya seed/migrasi tetap bisa insert.
        final batchCols = await txn.rawQuery(
          'PRAGMA table_info(batch_obat)',
        );
        final batchColNames =
            batchCols.map((row) => row['name']).whereType<String>().toSet();
        batchMap.removeWhere(
          (key, _) => !batchColNames.contains(key),
        );
        await txn.insert('batch_obat', batchMap);
      } else {
        batch = BatchObat.fromDbMap(existingBatchRows.first);
        if (batch.statusBatch.isBlockedForActiveUse) {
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
        satuanInput: verifiedSatuan.namaSatuan,
        qtyInput: qtyInput,
        faktorKonversiInput: verifiedSatuan.faktorKeDasar,
        hargaSatuanDasar: hargaSatuanDasar,
        saldoAkhirBatch: saldoBatchSesudah < 0 ? 0 : saldoBatchSesudah,
        saldoAkhirObat: saldoObatSesudah < 0 ? 0 : saldoObatSesudah,
        jenisRef: jenisRef,
        noDokumenRef: noDokumenRef,
        sumberAtauTujuan: sumberAtauTujuan,
        petugas: petugas,
        catatan: catatan,
        sourceDeviceId: hlcAlloc?.deviceId,
        hlcTimestamp: hlcAlloc?.hlc,
      );

      final mutasiMap = await insertMutasiStok(txn, mutasi, includeV5: hasV5);

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'mutasi_stok',
          aggregateId: mutasi.id,
          eventType: 'stok_masuk_recorded',
          hlcOverride: hlcAlloc?.hlc,
          payload: <String, Object?>{
            'obat_id': obatId,
            'is_new_batch': isNewBatch,
            'batch': batch.toDbMap(),
            'mutasi': mutasiMap,
          },
          now: now,
          uuid: _uuid,
        );
      }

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
    if (!jenisMutasi.isManualFefoAllowed) {
      final arahan = switch (jenisMutasi) {
        JenisMutasi.penjualanDispensing =>
          'Gunakan modul Kasir agar nota, kepatuhan farmasi, dan pembayaran tercatat utuh.',
        JenisMutasi.penyesuaianOpnameKeluar =>
          'Gunakan modul Stok Opname untuk mencatat penyesuaian stok kurang.',
        _ => 'Gunakan modul transaksi resmi yang sesuai.',
      };
      throw DomainValidationException(
        'Mutasi "${jenisMutasi.label}" tidak boleh dicatat lewat stok keluar FEFO manual. $arahan',
      );
    }

    konversiKeSatuanDasar(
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
      await assertCompanionAllowedForControlledObat(
        txn,
        obat: obat,
        actionLabel: 'Stok keluar',
      );
      final verifiedSatuan = await _verifySatuanAgainstDb(txn, obatId, satuan);
      final qtyDasar = konversiKeSatuanDasar(
        qtyInput: qtyInput,
        faktorKeDasar: verifiedSatuan.faktorKeDasar,
      );
      final hargaDasar = hargaSatuanDasarOverride ?? obat.hargaJualDasar;
      validateRupiah(hargaDasar, fieldName: 'Harga satuan dasar');

      final batches = await _fetchBatchSummariesInExecutor(txn, obatId, now);
      final preview = previewFefoAllocation(
        batches: batches.where((entry) => entry.batch.supplierKonsinyasiId == null).toList(),
        qtyDasarDiminta: qtyDasar,
        hariIni: now,
      );

      if (!preview.cukup) {
        if (preview.blockedConflictBatches.isNotEmpty &&
            preview.totalTersediaLayakJual < qtyDasar) {
          throw InsufficientStockException(
            'Stok layak jual tidak cukup (tersedia ${preview.totalTersediaLayakJual} ${obat.satuanDasar}, diminta $qtyDasar ${obat.satuanDasar}; ada batch yang sedang ditahan untuk rekonsiliasi sync).',
          );
        }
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

      final hasV5 = await hasV5SyncSchema(txn);
      // F2: mulai dari total saldo obat aktual; cek negatif hanya pada batch
      // target, dan clamp saldo_akhir_obat >= 0 jika ada batch lain yang negatif.
      var runningObatSaldo = await _getSaldoAktifObat(txn, obatId);
      final created = <MutasiStok>[];
      final createdMutasiMaps = <Map<String, Object?>>[];
      String? lastHlc;

      for (final item in preview.items) {
        final take = item.qtyDasarDiambil;
        runningObatSaldo -= take;
        if (item.saldoSesudah < 0) {
          throw const InsufficientStockException(
            'Stok tidak mencukupi dan ditolak agar tidak menjadi negatif.',
          );
        }

        // Pastikan tiap baris mutasi hasil split FEFO menjaga identitas qty_keluar == qty_input * faktor_konversi_input.
        final exactPack = take % verifiedSatuan.faktorKeDasar == 0;
        final rowSatuanInput = exactPack ? verifiedSatuan.namaSatuan : obat.satuanDasar;
        final rowQtyInput = exactPack ? take ~/ verifiedSatuan.faktorKeDasar : take;
        final rowFaktor = exactPack ? verifiedSatuan.faktorKeDasar : 1;
        final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
        if (hlcAlloc != null) {
          lastHlc = hlcAlloc.hlc;
        }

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
          saldoAkhirBatch: item.saldoSesudah < 0 ? 0 : item.saldoSesudah,
          saldoAkhirObat: runningObatSaldo < 0 ? 0 : runningObatSaldo,
          jenisRef: jenisRef,
          noDokumenRef: noDokumenRef,
          sumberAtauTujuan: sumberAtauTujuan,
          petugas: petugas,
          catatan: catatan,
          sourceDeviceId: hlcAlloc?.deviceId,
          hlcTimestamp: hlcAlloc?.hlc,
        );
        final mutasiMap = await insertMutasiStok(
          txn,
          mutasi,
          includeV5: hasV5,
        );
        created.add(mutasi);
        createdMutasiMaps.add(mutasiMap);
      }

      // Jurnal Fase 5 (brief Bagian 4.6): pemakaian internal membebankan
      // biaya batch yang keluar (FEFO) ke Beban Pemakaian Internal.
      if (jenisMutasi == JenisMutasi.pemakaianInternal &&
          created.isNotEmpty &&
          await hasV9AkuntansiSchema(txn)) {
        final tanggalJurnal = waktuStr.substring(0, 10);
        final batchIds = <String>{for (final m in created) m.batchId}.toList();
        final placeholders = List.filled(batchIds.length, '?').join(', ');
        final costRows = await txn.rawQuery(
          'SELECT id, hpp_tanpa_ppn, harga_beli_satuan_dasar '
          'FROM batch_obat WHERE id IN ($placeholders)',
          batchIds,
        );
        final costById = <String, int>{
          for (final row in costRows)
            row['id'] as String: _biayaSatuanBatch(row),
        };
        for (final m in created) {
          final nilai = m.qtyKeluar * (costById[m.batchId] ?? 0);
          if (nilai <= 0) continue;
          await _jurnalRepository.postInTxn(
            txn,
            tipeSumber: 'pemakaian_internal',
            sumberId: m.id,
            peran: 'persediaan',
            tanggal: tanggalJurnal,
            baris: <JurnalBarisInput>[
              JurnalBarisInput(
                kodeAkun: AkunKode.bebanPemakaianInternal,
                debit: nilai,
                memo: 'Pemakaian internal ${obat.namaObat}',
              ),
              JurnalBarisInput(
                kodeAkun: AkunKode.persediaan,
                kredit: nilai,
                memo: 'Persediaan keluar ${obat.namaObat}',
              ),
            ],
            keterangan:
                'Pemakaian internal ${obat.namaObat}: ${catatan ?? 'tanpa catatan'}',
            dibuatOleh: petugas,
            now: now,
          );
        }
      }

      if (hasV5 && createdMutasiMaps.isNotEmpty) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'mutasi_stok',
          aggregateId: createdMutasiMaps.first['id'] as String,
          eventType: 'stok_keluar_fefo_recorded',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'obat_id': obatId,
            'mutasi_list': createdMutasiMaps,
          },
          now: now,
          uuid: _uuid,
        );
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
    PerlakuanRecall? perlakuanRecall,
    DateTime? waktuMutasiOverride,
  }) async {
    if (jenisMutasi == JenisMutasi.penarikanRecall &&
        perlakuanRecall == null) {
      throw const DomainValidationException(
        'Penarikan / Recall wajib memilih perlakuan: Diganti PBF, Diganti Tunai, atau Tanpa Ganti.',
      );
    }
    if (perlakuanRecall != null &&
        jenisMutasi != JenisMutasi.penarikanRecall) {
      throw const DomainValidationException(
        'Perlakuan recall hanya berlaku untuk mutasi Penarikan / Recall.',
      );
    }
    if (!jenisMutasi.isManualBatchSpesifikAllowed) {
      final arahan = jenisMutasi == JenisMutasi.returPelangganKarantina
          ? 'Gunakan fitur Retur pada Riwayat Transaksi agar pengembalian uang dan rujukan nota tercatat utuh.'
          : 'Gunakan modul transaksi resmi yang sesuai.';
      throw DomainValidationException(
        'Mutasi "${jenisMutasi.label}" tidak boleh dicatat lewat aksi batch manual. $arahan',
      );
    }
    if (dariKarantina &&
        jenisMutasi != JenisMutasi.returPbf &&
        jenisMutasi != JenisMutasi.penarikanRecall) {
      throw const DomainValidationException(
        'Pemotongan dari stok karantina hanya berlaku untuk Retur ke PBF atau Penarikan / Recall.',
      );
    }

    konversiKeSatuanDasar(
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
      await assertCompanionAllowedForControlledObat(
        txn,
        obat: obat,
        actionLabel: jenisMutasi == JenisMutasi.pemusnahan
            ? 'Pemusnahan batch'
            : 'Mutasi batch',
      );
      final verifiedSatuan = await _verifySatuanAgainstDb(txn, obatId, satuan);
      final qtyDasar = konversiKeSatuanDasar(
        qtyInput: qtyInput,
        faktorKeDasar: verifiedSatuan.faktorKeDasar,
      );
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
      if (batch.supplierKonsinyasiId != null && jenisMutasi == JenisMutasi.returPbf) {
        throw const DomainValidationException('Gunakan Konsinyasi untuk mengembalikan batch titipan.');
      }

      final saldoAktifBatch = await _getSaldoAktifBatch(txn, batchId);
      final saldoKarantinaBatch = await _getSaldoKarantinaBatch(txn, batchId);
      final saldoAktifObat = await _getSaldoAktifObat(txn, obatId);

      late final int qtyMasuk;
      late final int qtyKeluar;
      late final int efekAktif;
      late final int efekKarantina;
      late final int saldoAkhirBatch;
      late final int saldoAkhirObat;

      if (jenisMutasi == JenisMutasi.karantinaMasuk) {
        if (batch.statusBatch == StatusBatch.dimusnahkanLot) {
          throw const BatchStatusException(
            'Batch berstatus Dimusnahkan (Lot) tidak dapat dikarantina.',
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
      } else if (jenisMutasi.isKeluarAktifNonFefo) {
        if (batch.statusBatch == StatusBatch.dimusnahkanLot) {
          throw const BatchStatusException(
            'Batch berstatus Dimusnahkan (Lot) tidak dapat diproses.',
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
      } else {
        throw const DomainValidationException(
          'Jenis mutasi tidak didukung untuk aksi batch spesifik.',
        );
      }


      final hasV5 = await hasV5SyncSchema(txn);
      final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;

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
        satuanInput: verifiedSatuan.namaSatuan,
        qtyInput: qtyInput,
        faktorKonversiInput: verifiedSatuan.faktorKeDasar,
        hargaSatuanDasar: batch.hargaBeliSatuanDasar,
        saldoAkhirBatch: saldoAkhirBatch < 0 ? 0 : saldoAkhirBatch,
        saldoAkhirObat: saldoAkhirObat < 0 ? 0 : saldoAkhirObat,
        jenisRef: jenisRef,
        noDokumenRef: noDokumenRef,
        sumberAtauTujuan: sumberAtauTujuan,
        petugas: petugas,
        catatan: catatan,
        sourceDeviceId: hlcAlloc?.deviceId,
        hlcTimestamp: hlcAlloc?.hlc,
      );

      final mutasiMap = await insertMutasiStok(txn, mutasi, includeV5: hasV5);

      // Jurnal Fase 5 (brief Bagian 4.6): pemusnahan dan penarikan recall
      // membebankan biaya batch; debit recall mengikuti perlakuan yang
      // wajib dipilih (diganti PBF -> Utang PBF, tunai -> Kas, tanpa ganti
      // -> Beban Susut). Retur PBF sudah dijurnal di potongan pembelian.
      if ((jenisMutasi == JenisMutasi.pemusnahan ||
              jenisMutasi == JenisMutasi.penarikanRecall) &&
          await hasV9AkuntansiSchema(txn)) {
        final nilai = qtyKeluar * _biayaSatuanBatch(batchRows.first);
        if (nilai > 0) {
          final isRecall = jenisMutasi == JenisMutasi.penarikanRecall;
          final akunDebit = !isRecall
              ? AkunKode.bebanSusutPemusnahan
              : switch (perlakuanRecall!) {
                  PerlakuanRecall.digantiPbf => AkunKode.utangPbf,
                  PerlakuanRecall.tunai => AkunKode.kas,
                  PerlakuanRecall.tanpaGanti =>
                    AkunKode.bebanSusutPemusnahan,
                };
          await _jurnalRepository.postInTxn(
            txn,
            tipeSumber: isRecall ? 'penarikan_recall' : 'pemusnahan',
            sumberId: mutasi.id,
            peran: 'persediaan',
            tanggal: waktuStr.substring(0, 10),
            baris: <JurnalBarisInput>[
              JurnalBarisInput(
                kodeAkun: akunDebit,
                debit: nilai,
                memo: '${jenisMutasi.label} ${batch.nomorBatch}',
              ),
              JurnalBarisInput(
                kodeAkun: AkunKode.persediaan,
                kredit: nilai,
                memo: 'Persediaan ${batch.nomorBatch}',
              ),
            ],
            keterangan:
                '${jenisMutasi.label} ${obat.namaObat} batch ${batch.nomorBatch}: ${catatan ?? jenisMutasi.label}',
            dibuatOleh: petugas,
            now: now,
          );
        }
      }

      if (hasV5) {
        final latestBatchRows = await txn.query(
          'batch_obat',
          where: 'id = ?',
          whereArgs: <Object?>[batchId],
          limit: 1,
        );
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'mutasi_stok',
          aggregateId: mutasi.id,
          eventType: 'stok_mutasi_spesifik_recorded',
          hlcOverride: hlcAlloc?.hlc,
          payload: <String, Object?>{
            'obat_id': obatId,
            'batch': Map<String, Object?>.from(latestBatchRows.first),
            'mutasi': mutasiMap,
          },
          now: now,
          uuid: _uuid,
        );
      }

      return mutasi;
    });
  }

  /// Aksi eksplisit untuk mengubah status kualitas tingkat lot (mis. Recall BPOM,
  /// Karantina Lot, atau menandai Dimusnahkan Lot setelah seluruh unit nol).
  /// Mutasi unit parsial tidak pernah mengubah status lot secara otomatis.
  Future<BatchStokSummary> ubahStatusLotBatch({
    required String obatId,
    required String batchId,
    required StatusBatch statusBaru,
    DateTime? hariIni,
  }) async {
    final now = hariIni ?? _clock();
    return _db.transaction((txn) async {
      final obat = await _getObatOrThrow(txn, obatId);
      await assertCompanionAllowedForControlledObat(
        txn,
        obat: obat,
        actionLabel: 'Ubah status lot batch',
      );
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
      final saldoAktif = await _getSaldoAktifBatch(txn, batchId);
      final saldoKarantina = await _getSaldoKarantinaBatch(txn, batchId);

      if (_batchStatusRank(statusBaru.dbValue) <
          _batchStatusRank(batch.statusBatch.dbValue)) {
        throw BatchStatusException(
          'Status batch tidak dapat dilonggarkan dari ${batch.statusBatch.label} menjadi ${statusBaru.label}.',
        );
      }
      if (statusBaru == StatusBatch.dimusnahkanLot) {
        if (saldoAktif != 0 || saldoKarantina != 0) {
          throw BatchStatusException(
            'Status lot tidak dapat diubah ke Dimusnahkan (Lot) karena saldo aktif ($saldoAktif) atau karantina ($saldoKarantina) ${obat.satuanDasar} belum nol.',
          );
        }
        final pemusnahanRows = await txn.rawQuery(
          '''
          SELECT 1
          FROM mutasi_stok
          WHERE batch_id = ?
            AND jenis_mutasi = 'pemusnahan'
            AND length(trim(COALESCE(no_dokumen_ref, ''))) > 0
          LIMIT 1
          ''',
          <Object?>[batchId],
        );
        if (pemusnahanRows.isEmpty) {
          throw const BatchStatusException(
            'Status lot hanya dapat diubah ke Dimusnahkan (Lot) jika terdapat mutasi pemusnahan dengan Nomor BAP yang sah.',
          );
        }
      }

      if (batch.statusBatch != statusBaru) {
        await txn.update(
          'batch_obat',
          <String, Object?>{'status_batch': statusBaru.dbValue},
          where: 'id = ?',
          whereArgs: <Object?>[batchId],
        );
        final hasV5 = await hasV5SyncSchema(txn);
        if (hasV5) {
          final hlcAlloc = await allocateNextHlc(txn, now: now);
          final latestBatchRows = await txn.query(
            'batch_obat',
            where: 'id = ?',
            whereArgs: <Object?>[batchId],
            limit: 1,
          );
          await enqueueOutboxEvent(
            txn,
            aggregateType: 'batch_obat',
            aggregateId: batchId,
            eventType: 'batch_status_changed',
            hlcOverride: hlcAlloc?.hlc,
            payload: <String, Object?>{
              'obat_id': obatId,
              'batch': Map<String, Object?>.from(latestBatchRows.first),
              'requested_status_batch': statusBaru.dbValue,
            },
            now: now,
            uuid: _uuid,
          );
        }
      }

      final updatedBatch = batch.copyWith(statusBatch: statusBaru);
      final sisaHari = hitungSisaHariEd(updatedBatch.tanggalEd, now);
      return BatchStokSummary(
        batch: updatedBatch,
        saldoAktif: saldoAktif,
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

  int _batchStatusRank(String status) {
    return switch (StatusBatch.fromDb(status)) {
      StatusBatch.aktif => 1,
      StatusBatch.karantinaLot => 2,
      StatusBatch.recall => 3,
      StatusBatch.dimusnahkanLot => 4,
    };
  }

  Future<List<BatchStokSummary>> _fetchBatchSummariesInExecutor(
    DatabaseExecutor executor,
    String obatId,
    DateTime hariIni,
  ) async {
    final obat = await _getObatOrThrow(executor, obatId);
    final heldIds = await getHeldBatchIds(executor, obatId: obatId);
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
      final ditahan = heldIds.contains(batch.id);
      final titipan = batch.supplierKonsinyasiId != null;
      final saldoAktif = row['saldo_aktif'] as int;
      final saldoKarantina = row['saldo_karantina'] as int;
      final sisaHari = hitungSisaHariEd(batch.tanggalEd, hariIni);
      return BatchStokSummary(
        batch: batch,
        saldoAktif: titipan && (ditahan || saldoAktif < 0) ? 0 : saldoAktif,
        saldoKarantina: titipan && (ditahan || saldoKarantina < 0)
            ? 0
            : saldoKarantina,
        sisaHari: sisaHari,
        statusEd: evaluasiStatusEdDariSisaHari(
          sisaHari: sisaHari,
          statusReturPbf: obat.statusReturPbf,
          batasReturEdHari: obat.batasReturEdHari,
        ),
        ditahanRekonsiliasi: ditahan,
      );
    }).toList();
  }

  Future<SatuanObat> _verifySatuanAgainstDb(
    DatabaseExecutor executor,
    String obatId,
    SatuanObat satuan,
  ) async {
    final rows = await executor.query(
      'satuan_obat',
      where: 'id = ? AND obat_id = ?',
      whereArgs: <Object?>[satuan.id, obatId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException(
        'Satuan yang dipilih tidak ditemukan atau bukan milik obat ini.',
      );
    }
    final dbSatuan = SatuanObat.fromDbMap(rows.first);
    if (dbSatuan.faktorKeDasar != satuan.faktorKeDasar) {
      throw DomainValidationException(
        'Faktor konversi satuan "${dbSatuan.namaSatuan}" telah berubah (di basis data: ${dbSatuan.faktorKeDasar}, dikirim: ${satuan.faktorKeDasar}). Muat ulang data obat lalu coba lagi.',
      );
    }
    return dbSatuan;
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
