import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/alert_evaluator.dart';
import '../../domain/utils/fefo_allocator.dart';
import '../../domain/utils/kepatuhan_evaluator.dart';
import '../../domain/utils/pembayaran_calculator.dart';
import '../../domain/utils/retur_calculator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'pengaturan_repository.dart';
import 'sync_db_helper.dart';

class TransaksiRepository {
  TransaksiRepository(
    this._appDb, {
    PengaturanRepository? pengaturanRepository,
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _pengaturanRepository = pengaturanRepository ??
            PengaturanRepository(_appDb, clock: clock),
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final PengaturanRepository _pengaturanRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<TransaksiDetail> simpanPenjualan({
    required List<CartItemRequest> items,
    required InfoFarmasiInput infoFarmasi,
    required MetodeBayar metodeBayar,
    int diskonNota = 0,
    int? nominalDiterima,
    String? referensiPembayaran,
    String? namaKasir,
    String? catatan,
    int pajakNominal = 0,
    DateTime? waktuTransaksiOverride,
  }) async {
    if (items.isEmpty) {
      throw const DomainValidationException('Keranjang penjualan tidak boleh kosong.');
    }

    final now = waktuTransaksiOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final nowIso = now.toIso8601String();

    return _runSaleWithUniqueRetry(
      items: items,
      infoFarmasi: infoFarmasi,
      metodeBayar: metodeBayar,
      diskonNota: diskonNota,
      nominalDiterima: nominalDiterima,
      referensiPembayaran: referensiPembayaran,
      namaKasir: namaKasir,
      catatan: catatan,
      pajakNominal: pajakNominal,
      now: now,
      waktuStr: waktuStr,
      nowIso: nowIso,
    );
  }

  Future<TransaksiDetail> _runSaleWithUniqueRetry({
    required List<CartItemRequest> items,
    required InfoFarmasiInput infoFarmasi,
    required MetodeBayar metodeBayar,
    required int diskonNota,
    required int? nominalDiterima,
    required String? referensiPembayaran,
    required String? namaKasir,
    required String? catatan,
    required int pajakNominal,
    required DateTime now,
    required String waktuStr,
    required String nowIso,
  }) async {
    for (var attempt = 0; attempt <= 3; attempt++) {
      try {
        return await _db.transaction((txn) async {
      final pengaturan =
          await _pengaturanRepository.getPengaturanInExecutor(txn);
      final kasirFinal = (namaKasir ?? '').trim().isNotEmpty
          ? namaKasir!.trim()
          : pengaturan.namaKasirDefault;

      // Muat ulang master obat & satuan dari SQLite agar harga/status selalu otoritatif.
      final verifiedItems = <CartItemRequest>[];
      final subtotalItems = <int>[];

      for (final req in items) {
        if (req.qtyInput <= 0) {
          throw const DomainValidationException('Jumlah item harus lebih dari 0.');
        }
        validateRupiah(req.diskonItem, fieldName: 'Diskon item');

        final obatRows = await txn.query(
          'obat',
          where: 'id = ?',
          whereArgs: <Object?>[req.obat.id],
          limit: 1,
        );
        if (obatRows.isEmpty) {
          throw DomainValidationException(
            'Obat "${req.obat.namaObat}" tidak ditemukan.',
          );
        }
        final obat = Obat.fromDbMap(obatRows.first);
        if (!obat.isAktif) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" sedang diarsipkan dan tidak dapat dijual.',
          );
        }
        if (!obat.statusDijual) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" berstatus Tidak Dijual.',
          );
        }
        await assertCompanionAllowedForControlledObat(
          txn,
          obat: obat,
          actionLabel: 'Penjualan kasir',
        );

        final satuanRows = await txn.query(
          'satuan_obat',
          where: 'id = ? AND obat_id = ?',
          whereArgs: <Object?>[req.satuan.id, obat.id],
          limit: 1,
        );
        if (satuanRows.isEmpty) {
          throw DomainValidationException(
            'Satuan "${req.satuan.namaSatuan}" untuk "${obat.namaObat}" tidak ditemukan.',
          );
        }
        final satuan = SatuanObat.fromDbMap(satuanRows.first);
        final gross = req.qtyInput * satuan.hargaJual;
        if (req.diskonItem > gross) {
          throw DomainValidationException(
            'Diskon item "${obat.namaObat}" melebihi subtotal item.',
          );
        }

        verifiedItems.add(
          CartItemRequest(
            obat: obat,
            satuan: satuan,
            qtyInput: req.qtyInput,
            diskonItem: req.diskonItem,
          ),
        );
        subtotalItems.add(gross - req.diskonItem);
      }

      final evaluasi = evaluasiKepatuhanKeranjang(verifiedItems);
      validateInfoFarmasi(
        evaluasi: evaluasi,
        input: infoFarmasi,
        hariIni: now,
      );

      final effectivePajak = pengaturan.modePkp ? pajakNominal : 0;
      final paymentSummary = hitungRingkasanPembayaran(
        subtotalItems: subtotalItems,
        diskonNota: diskonNota,
        metodeBayar: metodeBayar,
        nominalDiterima: nominalDiterima,
        kelipatanPembulatanTunai: pengaturan.pembulatanTunaiKelipatan,
        pajakNominal: effectivePajak,
      );

      // Siapkan batch & validasi agregasi stok layak jual per obat_id sebelum alokasi FEFO.
      final batchesByObat = <String, List<BatchStokSummary>>{};
      final obatById = <String, Obat>{};
      final runningObatSaldo = <String, int>{};

      for (final req in verifiedItems) {
        final obatId = req.obat.id;
        if (batchesByObat.containsKey(obatId)) continue;
        obatById[obatId] = req.obat;
        final batches = await _fetchBatchSummaries(txn, req.obat, now);
        batchesByObat[obatId] = batches;

        final totalRequired = evaluasi.totalQtyDasarPerObat[obatId] ?? 0;
        final precheck = previewFefoAllocation(
          batches: batches,
          qtyDasarDiminta: totalRequired,
          hariIni: now,
        );
        if (!precheck.cukup) {
          if (precheck.blockedConflictBatches.isNotEmpty &&
              precheck.totalTersediaLayakJual < totalRequired) {
            throw InsufficientStockException(
              'Stok layak jual "${req.obat.namaObat}" tidak cukup (tersedia ${precheck.totalTersediaLayakJual} ${req.obat.satuanDasar}, diminta $totalRequired ${req.obat.satuanDasar}; ada batch ditahan rekonsiliasi sync).',
            );
          }
          if (precheck.blockedExpiredBatches.isNotEmpty &&
              precheck.totalTersediaLayakJual < totalRequired) {
            throw InsufficientStockException(
              'Stok layak jual "${req.obat.namaObat}" tidak cukup (tersedia ${precheck.totalTersediaLayakJual} ${req.obat.satuanDasar}, diminta $totalRequired ${req.obat.satuanDasar}; batch ED/hari-H diblokir otomatis).',
            );
          }
          throw InsufficientStockException(
            'Stok layak jual "${req.obat.namaObat}" tidak cukup (tersedia ${precheck.totalTersediaLayakJual} ${req.obat.satuanDasar}, diminta $totalRequired ${req.obat.satuanDasar}).',
          );
        }
        // F2: baca saldo obat aktual (termasuk batch ED non-negatif) lalu clamp >= 0 saat insert mutasi.
        runningObatSaldo[obatId] = await _getSaldoAktifObat(txn, obatId);
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;
      final nomorNota = await _generateNextDocNumber(
        txn,
        table: 'transaksi',
        column: 'nomor_nota',
        prefix: 'TRX',
        date: now,
      );
      final transaksiId = _uuid.v4();

      final transaksi = Transaksi(
        id: transaksiId,
        nomorNota: nomorNota,
        waktuTransaksi: waktuStr,
        statusTransaksi: StatusTransaksi.selesai,
        subtotal: paymentSummary.subtotal,
        diskonNota: paymentSummary.diskonNota,
        pajakNominal: paymentSummary.pajakNominal,
        pembulatanNominal: paymentSummary.pembulatanNominal,
        totalBayar: paymentSummary.totalBayar,
        metodeBayar: metodeBayar,
        nominalDiterima: paymentSummary.nominalDiterima,
        kembalian: paymentSummary.kembalian,
        referensiPembayaran: referensiPembayaran,
        namaKasir: kasirFinal,
        catatan: catatan,
        sourceDeviceId: syncState?.deviceId,
        createdAt: nowIso,
      );
      await txn.insert('transaksi', transaksi.toDbMap(includeV5: hasV5));

      final hasResepFields = evaluasi.requiresResep;
      final effectiveVerifId18 =
          (infoFarmasi.verifikasiIdentitas18 ?? '').trim().isNotEmpty
              ? infoFarmasi.verifikasiIdentitas18
              : (evaluasi.requiresPrekursorOotBtCheck
                  ? infoFarmasi.noIdentitasPembeli
                  : null);
      final infoRow = TransaksiInfoFarmasi(
        id: _uuid.v4(),
        transaksiId: transaksiId,
        resepId: hasResepFields ? infoFarmasi.resepId : null,
        kategoriKepatuhan: evaluasi.kategori,
        noResep: hasResepFields ? infoFarmasi.noResep : null,
        tanggalResep: hasResepFields ? infoFarmasi.tanggalResep : null,
        namaDokter: hasResepFields ? infoFarmasi.namaDokter : null,
        sipDokter: hasResepFields ? infoFarmasi.sipDokter : null,
        dokterKontak: hasResepFields ? infoFarmasi.dokterKontak : null,
        namaPasien: infoFarmasi.namaPasien,
        pasienIdentitasRingkas: infoFarmasi.pasienIdentitasRingkas,
        alamatPasien: infoFarmasi.alamatPasien,
        noHpPasien: infoFarmasi.noHpPasien,
        usiaPasien: infoFarmasi.usiaPasien,
        noIdentitasPembeli: infoFarmasi.noIdentitasPembeli,
        verifikasiIdentitas18:
            evaluasi.requiresPrekursorOotBtCheck ? effectiveVerifId18 : null,
        verifikasiResepAsli: hasResepFields && infoFarmasi.verifikasiResepAsli,
        konfirmasiUsia18Wajar: evaluasi.requiresPrekursorOotBtCheck &&
            infoFarmasi.konfirmasiUsia18Wajar,
        konfirmasiEdukasiOwa:
            evaluasi.requiresOwaCheck && infoFarmasi.konfirmasiEdukasiOwa,
        konfirmasiCekLasa: evaluasi.hasLasa && infoFarmasi.konfirmasiCekLasa,
        peringatanRantaiDinginTampil: evaluasi.hasColdChain,
        catatanPenyerahan: infoFarmasi.catatanPenyerahan,
        itemJumlahSesuaiResep:
            hasResepFields && infoFarmasi.itemJumlahSesuaiResep,
        createdAt: nowIso,
      );
      await txn.insert('transaksi_info_farmasi', infoRow.toDbMap());

      final itemDetails = <TransaksiItemDetail>[];
      final createdMutasiMaps = <Map<String, Object?>>[];
      final touchedBatches = <String, Map<String, Object?>>{};
      String? lastHlc;

      for (var i = 0; i < verifiedItems.length; i++) {
        final req = verifiedItems[i];
        final obat = req.obat;
        final satuan = req.satuan;
        final qtyDasar = konversiKeSatuanDasar(
          qtyInput: req.qtyInput,
          faktorKeDasar: satuan.faktorKeDasar,
        );
        final subtotalItem = subtotalItems[i];
        final itemId = _uuid.v4();

        final trxItem = TransaksiItem(
          id: itemId,
          transaksiId: transaksiId,
          obatId: obat.id,
          satuanId: satuan.id,
          namaObatSnapshot: obat.namaObat,
          bentukSediaanSnapshot: obat.bentukSediaan,
          kekuatanSnapshot: obat.kekuatan,
          golonganObatSnapshot: obat.golonganObat,
          jenisSpSnapshot: obat.jenisSp,
          isOwaSnapshot: obat.isOwa,
          isLasaSnapshot: obat.isLasa,
          kondisiSuhuSnapshot: obat.kondisiSuhu,
          satuanNamaSnapshot: satuan.namaSatuan,
          faktorKonversi: satuan.faktorKeDasar,
          qtyInput: req.qtyInput,
          qtyDasar: qtyDasar,
          hargaSatuan: satuan.hargaJual,
          diskonItem: req.diskonItem,
          subtotalItem: subtotalItem,
          urutanBaris: i + 1,
        );
        await txn.insert('transaksi_item', trxItem.toDbMap(includeV5: hasV5));

        final currentBatches = batchesByObat[obat.id]!;
        final preview = previewFefoAllocation(
          batches: currentBatches,
          qtyDasarDiminta: qtyDasar,
          hariIni: now,
        );
        if (!preview.cukup) {
          throw InsufficientStockException(
            'Alokasi FEFO "${obat.namaObat}" tidak mencukupi.',
          );
        }

        // Perbarui saldo batch in-memory agar baris keranjang berikutnya dari obat sama lanjut ke sisa batch yang benar.
        final sisaByBatchId = <String, int>{
          for (final alloc in preview.items)
            alloc.batchSummary.batch.id: alloc.saldoSesudah,
        };
        batchesByObat[obat.id] = currentBatches.map((summary) {
          final updatedSaldo = sisaByBatchId[summary.batch.id];
          if (updatedSaldo == null) return summary;
          return BatchStokSummary(
            batch: summary.batch,
            saldoAktif: updatedSaldo,
            saldoKarantina: summary.saldoKarantina,
            sisaHari: summary.sisaHari,
            statusEd: summary.statusEd,
            ditahanRekonsiliasi: summary.ditahanRekonsiliasi,
          );
        }).toList();

        final hargaDasarEff = subtotalItem ~/ qtyDasar;
        final batchLinks = <TransaksiItemBatch>[];

        for (var bIdx = 0; bIdx < preview.items.length; bIdx++) {
          final alloc = preview.items[bIdx];
          final take = alloc.qtyDasarDiambil;
          final nextObatSaldo = runningObatSaldo[obat.id]! - take;
          if (alloc.saldoSesudah < 0) {
            throw const InsufficientStockException(
              'Stok tidak mencukupi dan ditolak agar tidak negatif.',
            );
          }
          runningObatSaldo[obat.id] = nextObatSaldo;

          final exactPack = take % satuan.faktorKeDasar == 0;
          final rowSatuanInput =
              exactPack ? satuan.namaSatuan : obat.satuanDasar;
          final rowQtyInput = exactPack ? take ~/ satuan.faktorKeDasar : take;
          final rowFaktor = exactPack ? satuan.faktorKeDasar : 1;

          final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

          final mutasiId = _uuid.v4();
          final mutasi = MutasiStok(
            id: mutasiId,
            waktuMutasi: waktuStr,
            obatId: obat.id,
            batchId: alloc.batchSummary.batch.id,
            nomorBatchSnapshot: alloc.batchSummary.batch.nomorBatch,
            tanggalEdSnapshot: alloc.batchSummary.batch.tanggalEd,
            jenisMutasi: JenisMutasi.penjualanDispensing,
            qtyMasuk: 0,
            qtyKeluar: take,
            efekStokAktif: -take,
            efekStokKarantina: 0,
            satuanInput: rowSatuanInput,
            qtyInput: rowQtyInput,
            faktorKonversiInput: rowFaktor,
            hargaSatuanDasar: hargaDasarEff,
            saldoAkhirBatch: alloc.saldoSesudah < 0 ? 0 : alloc.saldoSesudah,
            saldoAkhirObat: nextObatSaldo < 0 ? 0 : nextObatSaldo,
            jenisRef: 'transaksi',
            noDokumenRef: nomorNota,
            sumberAtauTujuan: infoFarmasi.namaPasien,
            petugas: kasirFinal,
            catatan: 'Penjualan kasir $nomorNota',
            sourceDeviceId: hlcAlloc?.deviceId,
            hlcTimestamp: hlcAlloc?.hlc,
          );
          await txn.insert('mutasi_stok', mutasi.toDbMap(includeV5: hasV5));
          createdMutasiMaps.add(mutasi.toDbMap(includeV5: true));
          touchedBatches[alloc.batchSummary.batch.id] =
              alloc.batchSummary.batch.toDbMap();

          final batchLink = TransaksiItemBatch(
            id: _uuid.v4(),
            transaksiItemId: itemId,
            batchId: alloc.batchSummary.batch.id,
            mutasiStokId: mutasiId,
            nomorBatchSnapshot: alloc.batchSummary.batch.nomorBatch,
            tanggalEdSnapshot: alloc.batchSummary.batch.tanggalEd,
            qtyDasar: take,
            urutanBaris: bIdx + 1,
          );
          await txn.insert(
            'transaksi_item_batch',
            batchLink.toDbMap(includeV5: hasV5),
          );
          batchLinks.add(batchLink);
        }

        itemDetails.add(
          TransaksiItemDetail(
            item: trxItem,
            batches: batchLinks,
            qtyDireturPerBatch: const <String, int>{},
          ),
        );
      }

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'transaksi',
          aggregateId: transaksiId,
          eventType: 'transaksi_created',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'transaksi': transaksi.toDbMap(includeV5: true),
            'info_farmasi': infoRow.toDbMap(),
            'items': itemDetails
                .map((d) => d.item.toDbMap(includeV5: true))
                .toList(),
            'item_batches': <Map<String, Object?>>[
              for (final d in itemDetails)
                for (final b in d.batches) b.toDbMap(includeV5: true),
            ],
            'batches': touchedBatches.values.toList(),
            'mutasi_list': createdMutasiMaps,
          },
          now: now,
          uuid: _uuid,
        );
      }

      return TransaksiDetail(
        transaksi: transaksi,
        infoFarmasi: infoRow,
        items: itemDetails,
        returList: const <ReturPenjualanDetail>[],
      );
        });
      } on DatabaseException catch (e) {
        final message = e.toString().toLowerCase();
        final isNotaUnique = message.contains('unique constraint failed') &&
            message.contains('transaksi.nomor_nota');
        final isBusyLock = message.contains('database is locked') ||
            message.contains('sqlite_busy');
        if ((!isNotaUnique && !isBusyLock) || attempt == 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 20 * (attempt + 1)));
      }
    }
    throw StateError('Retry nomor nota tidak menghasilkan transaksi.');
  }

  Future<TransaksiDetail> batalkanTransaksi({
    required String transaksiId,
    required String alasanBatal,
    required bool konfirmasiFisikBelumKeluar,
    String petugas = 'Owner',
    DateTime? waktuBatalOverride,
  }) async {
    final cleanAlasan = alasanBatal.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException('Alasan pembatalan (void) wajib diisi.');
    }
    if (!konfirmasiFisikBelumKeluar) {
      throw const DomainValidationException(
        'Centang konfirmasi "Pastikan fisik obat belum keluar dari apotek" sebelum void.',
      );
    }

    final now = waktuBatalOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();

    await _db.transaction((txn) async {
      final detail = await _getTransaksiDetailInExecutor(txn, transaksiId);
      if (detail == null) {
        throw const DomainValidationException('Transaksi tidak ditemukan.');
      }
      if (detail.transaksi.statusTransaksi != StatusTransaksi.selesai) {
        throw DomainValidationException(
          'Hanya transaksi berstatus Selesai yang dapat di-void (status saat ini: ${detail.transaksi.statusTransaksi.label}).',
        );
      }
      if (detail.hasRetur) {
        throw const DomainValidationException(
          'Transaksi yang sudah memiliki retur tidak dapat di-void.',
        );
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final voidMutasiMaps = <Map<String, Object?>>[];
      String? lastHlc;

      for (final itemDetail in detail.items) {
        final item = itemDetail.item;
        final obatRows = await txn.query(
          'obat',
          columns: <String>['satuan_dasar'],
          where: 'id = ?',
          whereArgs: <Object?>[item.obatId],
          limit: 1,
        );
        final satuanDasarObat = obatRows.isNotEmpty
            ? (obatRows.first['satuan_dasar'] as String)
            : item.satuanNamaSnapshot;

        for (final batchAlloc in itemDetail.batches) {
          final batchRows = await txn.query(
            'batch_obat',
            where: 'id = ?',
            whereArgs: <Object?>[batchAlloc.batchId],
            limit: 1,
          );
          if (batchRows.isEmpty) {
            throw const DomainValidationException('Batch asal transaksi tidak ditemukan.');
          }
          final batch = BatchObat.fromDbMap(batchRows.first);
          if (batch.statusBatch != StatusBatch.aktif) {
            throw BatchStatusException(
              'Batch ${batch.nomorBatch} berstatus ${batch.statusBatch.label} sehingga tidak dapat di-void kembali ke stok aktif.',
            );
          }

          final saldoBatchSebelum =
              await _getSaldoAktifBatch(txn, batch.id);
          final saldoObatSebelum =
              await _getSaldoAktifObat(txn, item.obatId);
          final take = batchAlloc.qtyDasar;

          final exactPack = take % item.faktorKonversi == 0;
          final mutasiSatuan =
              exactPack ? item.satuanNamaSnapshot : satuanDasarObat;
          final mutasiQtyInput =
              exactPack ? take ~/ item.faktorKonversi : take;
          final mutasiFaktor = exactPack ? item.faktorKonversi : 1;

          final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

          final mutasi = MutasiStok(
            id: _uuid.v4(),
            waktuMutasi: waktuStr,
            obatId: item.obatId,
            batchId: batch.id,
            nomorBatchSnapshot: batch.nomorBatch,
            tanggalEdSnapshot: batch.tanggalEd,
            jenisMutasi: JenisMutasi.batalTransaksiMasuk,
            qtyMasuk: take,
            qtyKeluar: 0,
            efekStokAktif: take,
            efekStokKarantina: 0,
            satuanInput: mutasiSatuan,
            qtyInput: mutasiQtyInput,
            faktorKonversiInput: mutasiFaktor,
            hargaSatuanDasar: item.subtotalItem ~/ item.qtyDasar,
            saldoAkhirBatch: (saldoBatchSebelum + take) < 0 ? 0 : (saldoBatchSebelum + take),
            saldoAkhirObat: (saldoObatSebelum + take) < 0 ? 0 : (saldoObatSebelum + take),
            jenisRef: 'void_transaksi',
            noDokumenRef: detail.transaksi.nomorNota,
            sumberAtauTujuan: detail.infoFarmasi.namaPasien,
            petugas: petugasFinal,
            catatan: 'Void ${detail.transaksi.nomorNota}: $cleanAlasan',
            sourceDeviceId: hlcAlloc?.deviceId,
            hlcTimestamp: hlcAlloc?.hlc,
          );
          await txn.insert('mutasi_stok', mutasi.toDbMap(includeV5: hasV5));
          voidMutasiMaps.add(mutasi.toDbMap(includeV5: true));
        }
      }

      await txn.update(
        'transaksi',
        <String, Object?>{
          'status_transaksi': StatusTransaksi.dibatalkan.dbValue,
          'dibatalkan_pada': waktuStr,
          'alasan_batal': cleanAlasan,
          'dibatalkan_oleh': petugasFinal,
        },
        where: 'id = ?',
        whereArgs: <Object?>[transaksiId],
      );

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'transaksi',
          aggregateId: transaksiId,
          eventType: 'transaksi_voided',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'transaksi_id': transaksiId,
            'status_transaksi': StatusTransaksi.dibatalkan.dbValue,
            'dibatalkan_pada': waktuStr,
            'alasan_batal': cleanAlasan,
            'dibatalkan_oleh': petugasFinal,
            'mutasi_list': voidMutasiMaps,
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getTransaksiDetail(transaksiId))!;
  }

  Future<TransaksiDetail> catatReturPenjualan({
    required String transaksiId,
    required List<ReturItemRequest> items,
    required String alasanRetur,
    MetodeBayar? metodeRefund,
    String petugas = 'Owner',
    String? catatan,
    DateTime? waktuReturOverride,
  }) async {
    final cleanAlasan = alasanRetur.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException('Alasan retur pelanggan wajib diisi.');
    }
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Pilih minimal satu item/batch untuk diretur.',
      );
    }

    // Agregasikan permintaan retur per (transaksiItemId, batchId) untuk cegah bypass over-retur lewat baris ganda.
    final aggregatedQty = <(String, String), int>{};
    for (final req in items) {
      if (req.qtyDasar <= 0) {
        throw const DomainValidationException(
          'Jumlah retur per item/batch harus lebih dari 0.',
        );
      }
      final key = (req.transaksiItemId, req.batchId);
      aggregatedQty[key] = (aggregatedQty[key] ?? 0) + req.qtyDasar;
    }

    final now = waktuReturOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final nowIso = now.toIso8601String();
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();

    await _db.transaction((txn) async {
      final detail = await _getTransaksiDetailInExecutor(txn, transaksiId);
      if (detail == null) {
        throw const DomainValidationException('Transaksi tidak ditemukan.');
      }
      final status = detail.transaksi.statusTransaksi;
      if (status != StatusTransaksi.selesai &&
          status != StatusTransaksi.returSebagian) {
        throw DomainValidationException(
          'Transaksi berstatus ${status.label} tidak dapat menerima retur pelanggan.',
        );
      }

      final itemDetailById = <String, TransaksiItemDetail>{
        for (final d in detail.items) d.item.id: d,
      };
      final batchById = <String, BatchObat>{};

      for (final entry in aggregatedQty.entries) {
        final itemId = entry.key.$1;
        final batchId = entry.key.$2;
        final reqQty = entry.value;

        final itemDetail = itemDetailById[itemId];
        if (itemDetail == null) {
          throw const DomainValidationException(
            'Item transaksi untuk retur tidak ditemukan pada nota ini.',
          );
        }
        final batchAlloc =
            itemDetail.batches.cast<TransaksiItemBatch?>().firstWhere(
                  (b) => b!.batchId == batchId,
                  orElse: () => null,
                );
        if (batchAlloc == null) {
          throw const DomainValidationException(
            'Batch yang dipilih tidak berasal dari item transaksi ini.',
          );
        }
        final sisaBisaDiretur = itemDetail.sisaUntukBatch(batchAlloc);
        if (reqQty > sisaBisaDiretur) {
          throw DomainValidationException(
            'Jumlah retur "${itemDetail.item.namaObatSnapshot}" batch ${batchAlloc.nomorBatchSnapshot} ($reqQty) melebihi sisa terjual ($sisaBisaDiretur).',
          );
        }

        if (!batchById.containsKey(batchId)) {
          final batchRows = await txn.query(
            'batch_obat',
            where: 'id = ?',
            whereArgs: <Object?>[batchId],
            limit: 1,
          );
          if (batchRows.isEmpty) {
            throw const DomainValidationException(
              'Batch obat tidak ditemukan.',
            );
          }
          final batch = BatchObat.fromDbMap(batchRows.first);
          if (!batch.statusBatch.allowsCustomerReturnToKarantina) {
            throw BatchStatusException(
              'Lot ${batch.nomorBatch} sudah dimusnahkan penuh dan tidak dapat menerima retur karantina.',
            );
          }
          batchById[batchId] = batch;
        }
      }

      // Hitung alokasi neto + cap dua lapis sebelum menyisipkan header dan mutasi retur.
      final kalkulasi = hitungNilaiReturPenjualan(
        detail: detail,
        aggregatedQty: aggregatedQty,
      );
      final pendingRows = kalkulasi.baris
          .map(
            (row) => _PendingReturLine(
              itemDetail: row.itemDetail,
              batch: batchById[row.batchAlloc.batchId]!,
              qtyDasar: row.qtyDasar,
              nilaiReturItem: row.nilaiReturItem,
            ),
          )
          .toList();
      final totalNilaiRetur = kalkulasi.totalNilaiRetur;

      final hasV5 = await hasV5SyncSchema(txn);
      final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;
      final nomorRetur = await _generateNextDocNumber(
        txn,
        table: 'retur_penjualan',
        column: 'nomor_retur',
        prefix: 'RTR',
        date: now,
      );
      final returId = _uuid.v4();

      final effectiveMetodeRefund =
          metodeRefund ?? detail.transaksi.metodeBayar;

      final returHeader = ReturPenjualan(
        id: returId,
        nomorRetur: nomorRetur,
        transaksiId: transaksiId,
        waktuRetur: waktuStr,
        alasanRetur: cleanAlasan,
        totalNilaiRetur: totalNilaiRetur,
        metodeRefund: effectiveMetodeRefund,
        petugas: petugasFinal,
        catatan: catatan,
        sourceDeviceId: syncState?.deviceId,
        createdAt: nowIso,
      );
      await txn.insert('retur_penjualan', returHeader.toDbMap(includeV5: hasV5));

      final returItemMaps = <Map<String, Object?>>[];
      final returMutasiMaps = <Map<String, Object?>>[];
      String? lastHlc;

      for (var rIdx = 0; rIdx < pendingRows.length; rIdx++) {
        final line = pendingRows[rIdx];
        final item = line.itemDetail.item;
        final obatRows = await txn.query(
          'obat',
          columns: <String>['satuan_dasar'],
          where: 'id = ?',
          whereArgs: <Object?>[item.obatId],
          limit: 1,
        );
        final satuanDasarObat = obatRows.isNotEmpty
            ? (obatRows.first['satuan_dasar'] as String)
            : item.satuanNamaSnapshot;

        final saldoAktifBatch =
            await _getSaldoAktifBatch(txn, line.batch.id);
        final saldoAktifObat = await _getSaldoAktifObat(txn, item.obatId);

        final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
        if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

        final mutasiId = _uuid.v4();
        final mutasi = MutasiStok(
          id: mutasiId,
          waktuMutasi: waktuStr,
          obatId: item.obatId,
          batchId: line.batch.id,
          nomorBatchSnapshot: line.batch.nomorBatch,
          tanggalEdSnapshot: line.batch.tanggalEd,
          jenisMutasi: JenisMutasi.returPelangganKarantina,
          qtyMasuk: line.qtyDasar,
          qtyKeluar: 0,
          // Retur pelanggan hanya menambah stok karantina, tidak menambah stok aktif maupun mengunci status_batch aktif.
          efekStokAktif: 0,
          efekStokKarantina: line.qtyDasar,
          satuanInput: satuanDasarObat,
          qtyInput: line.qtyDasar,
          faktorKonversiInput: 1,
          hargaSatuanDasar: line.batch.hargaBeliSatuanDasar,
          saldoAkhirBatch: saldoAktifBatch < 0 ? 0 : saldoAktifBatch,
          saldoAkhirObat: saldoAktifObat < 0 ? 0 : saldoAktifObat,
          jenisRef: 'retur_penjualan',
          noDokumenRef: nomorRetur,
          sumberAtauTujuan: detail.infoFarmasi.namaPasien,
          petugas: petugasFinal,
          catatan: 'Retur ${detail.transaksi.nomorNota}: $cleanAlasan',
          sourceDeviceId: hlcAlloc?.deviceId,
          hlcTimestamp: hlcAlloc?.hlc,
        );
        await txn.insert('mutasi_stok', mutasi.toDbMap(includeV5: hasV5));
        returMutasiMaps.add(mutasi.toDbMap(includeV5: true));

        final returItem = ReturPenjualanItem(
          id: _uuid.v4(),
          returPenjualanId: returId,
          transaksiItemId: item.id,
          batchId: line.batch.id,
          mutasiStokId: mutasiId,
          qtyDasar: line.qtyDasar,
          nilaiReturItem: line.nilaiReturItem,
          urutanBaris: rIdx + 1,
        );
        await txn.insert(
          'retur_penjualan_item',
          returItem.toDbMap(includeV5: hasV5),
        );
        returItemMaps.add(returItem.toDbMap(includeV5: true));
      }

      final totalSoldDasar = detail.items.fold<int>(
        0,
        (sum, d) => sum + d.item.qtyDasar,
      );
      final totalReturnedBefore = detail.items.fold<int>(
        0,
        (sum, d) => sum + d.totalQtyDiretur,
      );
      final totalReturnedNow = pendingRows.fold<int>(
        0,
        (sum, l) => sum + l.qtyDasar,
      );
      final nextStatus = (totalReturnedBefore + totalReturnedNow >= totalSoldDasar)
          ? StatusTransaksi.returPenuh
          : StatusTransaksi.returSebagian;

      await txn.update(
        'transaksi',
        <String, Object?>{'status_transaksi': nextStatus.dbValue},
        where: 'id = ?',
        whereArgs: <Object?>[transaksiId],
      );

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'retur_penjualan',
          aggregateId: returId,
          eventType: 'retur_penjualan_created',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'retur': returHeader.toDbMap(includeV5: true),
            'items': returItemMaps,
            'mutasi_list': returMutasiMaps,
            'transaksi_status': nextStatus.dbValue,
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getTransaksiDetail(transaksiId))!;
  }

  Future<TransaksiDetail?> getTransaksiDetail(String transaksiId) async {
    return _getTransaksiDetailInExecutor(_db, transaksiId);
  }

  Future<List<TransaksiSummary>> listTransaksiSummaries({
    String query = '',
    StatusTransaksi? statusFilter,
    String? tanggalIso,
  }) async {
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (statusFilter != null) {
      whereClauses.add('t.status_transaksi = ?');
      args.add(statusFilter.dbValue);
    }
    if (tanggalIso != null && tanggalIso.trim().isNotEmpty) {
      whereClauses.add('substr(t.waktu_transaksi, 1, 10) = ?');
      args.add(tanggalIso.trim());
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

    final rows = await _db.rawQuery('''
      SELECT
        t.*,
        f.kategori_kepatuhan,
        f.nama_pasien,
        f.peringatan_rantai_dingin_tampil,
        (SELECT COUNT(*) FROM transaksi_item ti WHERE ti.transaksi_id = t.id) AS jumlah_jenis_item,
        (SELECT COALESCE(SUM(ti.qty_dasar), 0) FROM transaksi_item ti WHERE ti.transaksi_id = t.id) AS total_qty_dasar,
        (SELECT COALESCE(MAX(ti.is_lasa_snapshot), 0) FROM transaksi_item ti WHERE ti.transaksi_id = t.id) AS has_lasa
      FROM transaksi t
      JOIN transaksi_info_farmasi f ON f.transaksi_id = t.id
      $whereSql
      ORDER BY t.waktu_transaksi DESC, t.created_at DESC, t.id DESC
    ''', args);

    final hasV5 = await hasV5SyncSchema(_db);
    final voidVsReturIds = hasV5
        ? await _listOpenVoidVsReturTransaksiIds(_db)
        : const <String>{};

    final normalizedQuery = query.trim().toLowerCase();
    final results = <TransaksiSummary>[];

    for (final row in rows) {
      final trx = Transaksi.fromDbMap(row);
      final namaPasien = row['nama_pasien'] as String?;
      if (normalizedQuery.isNotEmpty) {
        final matchNota = trx.nomorNota.toLowerCase().contains(normalizedQuery);
        final matchPasien =
            (namaPasien ?? '').toLowerCase().contains(normalizedQuery);
        final matchKasir =
            trx.namaKasir.toLowerCase().contains(normalizedQuery);
        if (!matchNota && !matchPasien && !matchKasir) continue;
      }

      results.add(
        TransaksiSummary(
          transaksi: trx,
          kategoriKepatuhan:
              KategoriKepatuhan.fromDb(row['kategori_kepatuhan'] as String),
          jumlahJenisItem: (row['jumlah_jenis_item'] as int?) ?? 0,
          totalQtyDasar: (row['total_qty_dasar'] as int?) ?? 0,
          hasLasa: ((row['has_lasa'] as int?) ?? 0) == 1,
          hasColdChain:
              ((row['peringatan_rantai_dingin_tampil'] as int?) ?? 0) == 1,
          namaPasien: namaPasien,
          hasKonflikVoidVsRetur: voidVsReturIds.contains(trx.id),
        ),
      );
    }
    return results;
  }

  Future<RingkasanHarian> getRingkasanHarian({DateTime? tanggal}) async {
    final targetDate = formatIsoDate(tanggal ?? _clock());
    final hasV5 = await hasV5SyncSchema(_db);
    final openVoidVsReturIds = hasV5
        ? await _listOpenVoidVsReturTransaksiIds(_db)
        : const <String>{};
    final rows = await _db.query(
      'transaksi',
      where: 'substr(waktu_transaksi, 1, 10) = ?',
      whereArgs: <Object?>[targetDate],
    );
    final returRows = await _db.rawQuery(
      '''
      SELECT
        rp.transaksi_id,
        rp.total_nilai_retur,
        t.status_transaksi,
        substr(t.waktu_transaksi, 1, 10) AS tanggal_transaksi_asal,
        COALESCE(rp.metode_refund, t.metode_bayar) AS metode_refund_efektif
      FROM retur_penjualan rp
      JOIN transaksi t ON t.id = rp.transaksi_id
      WHERE substr(rp.waktu_retur, 1, 10) = ?
      ''',
      <Object?>[targetDate],
    );

    final crossDayVoidRows = await _db.query(
      'transaksi',
      where:
          "status_transaksi = 'dibatalkan' AND substr(COALESCE(dibatalkan_pada, ''), 1, 10) = ? AND substr(waktu_transaksi, 1, 10) != ?",
      whereArgs: <Object?>[targetDate, targetDate],
    );

    final konflikTrxIdsHariIni = <String>{};
    var selesaiCount = 0;
    var batalCount = 0;
    var totalKotor = 0;
    var tunaiKotor = 0;
    var nonTunaiKotor = 0;

    for (final row in rows) {
      final trx = Transaksi.fromDbMap(row);
      if (openVoidVsReturIds.contains(trx.id)) {
        konflikTrxIdsHariIni.add(trx.id);
      }
      final voidDateIso = (trx.dibatalkanPada ?? '').length >= 10
          ? trx.dibatalkanPada!.substring(0, 10)
          : null;
      final isSameDayVoid = trx.statusTransaksi == StatusTransaksi.dibatalkan &&
          (voidDateIso == null || voidDateIso == targetDate);
      if (isSameDayVoid) {
        batalCount++;
        continue;
      }
      // Transaksi yang di-void pada hari lain tetap dicatat pada omzet historis hari asal agar tutup kas lampau tidak berubah retroaktif.
      selesaiCount++;
      totalKotor += trx.totalBayar;
      if (trx.metodeBayar == MetodeBayar.tunai) {
        tunaiKotor += trx.totalBayar;
      } else {
        nonTunaiKotor += trx.totalBayar;
      }
    }

    var voidLintasHariCount = 0;
    var totalVoidLintasHari = 0;
    var totalVoidTunaiLintasHari = 0;
    var totalVoidNonTunaiLintasHari = 0;
    for (final row in crossDayVoidRows) {
      final trx = Transaksi.fromDbMap(row);
      if (openVoidVsReturIds.contains(trx.id)) {
        konflikTrxIdsHariIni.add(trx.id);
      }
      voidLintasHariCount++;
      batalCount++;
      totalVoidLintasHari += trx.totalBayar;
      if (trx.metodeBayar == MetodeBayar.tunai) {
        totalVoidTunaiLintasHari += trx.totalBayar;
      } else {
        totalVoidNonTunaiLintasHari += trx.totalBayar;
      }
    }

    var returCount = 0;
    var returLintasHariCount = 0;
    var totalReturHariIni = 0;
    var totalRefundTunai = 0;
    var totalRefundNonTunai = 0;

    for (final r in returRows) {
      final trxId = r['transaksi_id'] as String?;
      final statusTrx = r['status_transaksi'] as String?;
      if (trxId != null && openVoidVsReturIds.contains(trxId)) {
        konflikTrxIdsHariIni.add(trxId);
      }
      // Hindari pengurangan ganda bila transaksi sudah dibatalkan (void) pada konflik Void vs Retur.
      if (statusTrx == StatusTransaksi.dibatalkan.dbValue) {
        if (trxId != null) konflikTrxIdsHariIni.add(trxId);
        continue;
      }
      returCount++;
      final nilai = (r['total_nilai_retur'] as int?) ?? 0;
      totalReturHariIni += nilai;
      final tglAsal = r['tanggal_transaksi_asal'] as String?;
      if (tglAsal != null && tglAsal != targetDate) {
        returLintasHariCount++;
      }
      final metodeStr = (r['metode_refund_efektif'] as String?) ?? 'tunai';
      if (metodeStr == MetodeBayar.tunai.dbValue) {
        totalRefundTunai += nilai;
      } else {
        totalRefundNonTunai += nilai;
      }
    }

    final bersih = totalKotor - totalReturHariIni - totalVoidLintasHari;
    final tunaiBersih =
        tunaiKotor - totalRefundTunai - totalVoidTunaiLintasHari;
    final nonTunaiBersih =
        nonTunaiKotor - totalRefundNonTunai - totalVoidNonTunaiLintasHari;

    return RingkasanHarian(
      jumlahTransaksiSelesai: selesaiCount,
      jumlahDibatalkan: batalCount,
      jumlahVoidLintasHari: voidLintasHariCount,
      jumlahRetur: returCount,
      jumlahReturLintasHari: returLintasHariCount,
      totalOmzetKotor: totalKotor,
      totalReturHariIni: totalReturHariIni,
      totalVoidLintasHari: totalVoidLintasHari,
      totalOmzetBersih: bersih,
      totalTunaiKotor: tunaiKotor,
      totalRefundTunai: totalRefundTunai,
      totalVoidTunaiLintasHari: totalVoidTunaiLintasHari,
      totalTunai: tunaiBersih,
      totalNonTunaiKotor: nonTunaiKotor,
      totalRefundNonTunai: totalRefundNonTunai,
      totalVoidNonTunaiLintasHari: totalVoidNonTunaiLintasHari,
      totalNonTunai: nonTunaiBersih,
      jumlahKonflikVoidVsRetur: konflikTrxIdsHariIni.length,
    );
  }

  Future<Set<String>> _listOpenVoidVsReturTransaksiIds(
    DatabaseExecutor executor,
  ) async {
    final rows = await executor.rawQuery(
      '''
      SELECT DISTINCT entitas_id
      FROM sync_konflik
      WHERE status = 'terbuka'
        AND entitas_id IS NOT NULL
        AND ringkasan LIKE 'Konflik Void vs Retur%'
      ''',
    );
    return rows
        .map((r) => r['entitas_id'] as String?)
        .whereType<String>()
        .toSet();
  }

  Future<TransaksiDetail?> _getTransaksiDetailInExecutor(
    DatabaseExecutor executor,
    String transaksiId,
  ) async {
    final trxRows = await executor.query(
      'transaksi',
      where: 'id = ?',
      whereArgs: <Object?>[transaksiId],
      limit: 1,
    );
    if (trxRows.isEmpty) return null;
    final transaksi = Transaksi.fromDbMap(trxRows.first);

    final infoRows = await executor.query(
      'transaksi_info_farmasi',
      where: 'transaksi_id = ?',
      whereArgs: <Object?>[transaksiId],
      limit: 1,
    );
    if (infoRows.isEmpty) {
      throw const DomainValidationException(
        'Data kepatuhan farmasi transaksi tidak ditemukan.',
      );
    }
    final infoFarmasi = TransaksiInfoFarmasi.fromDbMap(infoRows.first);

    final hasV5 = await hasV5SyncSchema(executor);
    final childOrder = hasV5 ? 'urutan_baris ASC, id ASC' : 'id ASC';

    final itemRows = await executor.query(
      'transaksi_item',
      where: 'transaksi_id = ?',
      whereArgs: <Object?>[transaksiId],
      orderBy: childOrder,
    );
    final items = itemRows.map(TransaksiItem.fromDbMap).toList();

    final returHeaderRows = await executor.query(
      'retur_penjualan',
      where: 'transaksi_id = ?',
      whereArgs: <Object?>[transaksiId],
      orderBy: 'waktu_retur DESC, created_at DESC, id DESC',
    );
    final returHeaders = returHeaderRows.map(ReturPenjualan.fromDbMap).toList();

    final returDetails = <ReturPenjualanDetail>[];
    final returnedPerItemAndBatch = <String, Map<String, int>>{};

    for (final header in returHeaders) {
      final riRows = await executor.query(
        'retur_penjualan_item',
        where: 'retur_penjualan_id = ?',
        whereArgs: <Object?>[header.id],
        orderBy: childOrder,
      );
      final riList = riRows.map(ReturPenjualanItem.fromDbMap).toList();
      for (final ri in riList) {
        final byBatch = returnedPerItemAndBatch.putIfAbsent(
          ri.transaksiItemId,
          () => <String, int>{},
        );
        byBatch[ri.batchId] = (byBatch[ri.batchId] ?? 0) + ri.qtyDasar;
      }
      returDetails.add(ReturPenjualanDetail(retur: header, items: riList));
    }

    final itemDetails = <TransaksiItemDetail>[];
    for (final item in items) {
      final batchRows = await executor.query(
        'transaksi_item_batch',
        where: 'transaksi_item_id = ?',
        whereArgs: <Object?>[item.id],
        orderBy: childOrder,
      );
      final batches = batchRows.map(TransaksiItemBatch.fromDbMap).toList();
      itemDetails.add(
        TransaksiItemDetail(
          item: item,
          batches: batches,
          qtyDireturPerBatch:
              returnedPerItemAndBatch[item.id] ?? const <String, int>{},
        ),
      );
    }

    var hasKonflikVoidVsRetur = false;
    if (hasV5) {
      final conflictRows = await executor.rawQuery(
        '''
        SELECT 1
        FROM sync_konflik
        WHERE status = 'terbuka'
          AND entitas_id = ?
          AND ringkasan LIKE 'Konflik Void vs Retur%'
        LIMIT 1
        ''',
        <Object?>[transaksiId],
      );
      hasKonflikVoidVsRetur = conflictRows.isNotEmpty;
    }

    return TransaksiDetail(
      transaksi: transaksi,
      infoFarmasi: infoFarmasi,
      items: itemDetails,
      returList: returDetails,
      hasKonflikVoidVsRetur: hasKonflikVoidVsRetur,
    );
  }

  Future<String> _generateNextDocNumber(
    DatabaseExecutor executor, {
    required String table,
    required String column,
    required String prefix,
    required DateTime date,
  }) async {
    final deviceCode = await getActiveDeviceCode(executor);
    final yyyymmdd = formatIsoDate(date).replaceAll('-', '');
    final docPrefix = '$prefix-$deviceCode-$yyyymmdd-';
    final rows = await executor.rawQuery(
      'SELECT $column AS doc_no FROM $table WHERE $column LIKE ?',
      <Object?>['$docPrefix%'],
    );
    var maxSeq = 0;
    final regex = RegExp(
      '^${RegExp.escape(prefix)}-${RegExp.escape(deviceCode)}-$yyyymmdd-(\\d+)\$',
    );
    for (final row in rows) {
      final docNo = (row['doc_no'] as String?) ?? '';
      final match = regex.firstMatch(docNo);
      if (match != null) {
        final seq = int.tryParse(match.group(1)!) ?? 0;
        if (seq > maxSeq) maxSeq = seq;
      }
    }
    final next = maxSeq + 1;
    return '$docPrefix${next.toString().padLeft(4, '0')}';
  }

  Future<List<BatchStokSummary>> _fetchBatchSummaries(
    DatabaseExecutor executor,
    Obat obat,
    DateTime hariIni,
  ) async {
    final heldIds = await getHeldBatchIds(executor, obatId: obat.id);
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
    ''', <Object?>[obat.id]);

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
        ditahanRekonsiliasi: heldIds.contains(batch.id),
      );
    }).toList();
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

class _PendingReturLine {
  const _PendingReturLine({
    required this.itemDetail,
    required this.batch,
    required this.qtyDasar,
    required this.nilaiReturItem,
  });

  final TransaksiItemDetail itemDetail;
  final BatchObat batch;
  final int qtyDasar;
  final int nilaiReturItem;
}
