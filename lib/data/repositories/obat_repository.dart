import 'package:sqflite/sqflite.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/alert_evaluator.dart';
import '../../domain/utils/obat_rules.dart';
import '../../domain/utils/pharmacy_barcode_parser.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'sync_db_helper.dart';
import 'pengguna_repository.dart';
import 'ai_review.dart';
import '../../services/gemini_foto_service.dart' show AiDraft;
import '../../domain/utils/ai_farmasi_rules.dart';

class ScannedBarcodeLookupResult {
  const ScannedBarcodeLookupResult({
    required this.parsed,
    required this.obatSummary,
    this.matchedSatuan,
    this.matchedViaNieBpom = false,
  });

  final ParsedPharmacyBarcode parsed;
  final ObatSummary obatSummary;
  final SatuanObat? matchedSatuan;
  final bool matchedViaNieBpom;
}

class ObatRepository {
  ObatRepository(
    this._appDb, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<String> generateNextSku() async {
    final deviceCode = await getActiveDeviceCode(_db);
    final prefix = 'OBT-$deviceCode-';
    final rows = await _db.rawQuery(
      'SELECT kode_sku FROM obat WHERE kode_sku LIKE ?',
      <Object?>['$prefix%'],
    );
    final regex = RegExp('^OBT-${RegExp.escape(deviceCode)}-(\\d+)\$');
    var maxNum = 0;
    for (final row in rows) {
      final sku = (row['kode_sku'] as String?) ?? '';
      final match = regex.firstMatch(sku.trim());
      if (match != null) {
        final value = int.tryParse(match.group(1)!) ?? 0;
        // Abaikan SKU dummy lawas >= 9000 agar nomor SKU obat baru tetap urut wajar.
        if (value >= 9000) continue;
        if (value > maxNum) {
          maxNum = value;
        }
      }
    }
    final next = maxNum + 1;
    return '$prefix${next.toString().padLeft(4, '0')}';
  }

  PenggunaRepository get reviewers => PenggunaRepository(_appDb);

  Future<void> saveObat({
    AiDraft? photoSource,
    AiReview? review,
    required Obat obat,
    required List<SatuanObat> satuanList,
  }) async {
    AiReview.requireForPhoto(photoSource, review);
    if (review != null) satuanList = List.unmodifiable(satuanList);
    validateObatDanSatuan(obat: obat, satuanList: satuanList);
    review?.requireProduct(obat, satuanList);

    try {
      await _db.transaction((txn) async {
        final existing = await txn.query(
          'obat',
          columns: <String>['id', 'created_at', 'updated_at', 'satuan_dasar'],
          where: 'id = ?',
          whereArgs: <Object?>[obat.id],
          limit: 1,
        );
        String? baseUpdatedAt;
        if (existing.isNotEmpty && review != null) {
          throw const AuthorizationException(
            'Draf foto hanya untuk obat baru. Gunakan formulir manual untuk perubahan.',
          );
        }
        if (review != null) {
          regularOnly(obat);
          final packs = satuanList.where((s) => s.isSatuanBeliDefault);
          if (packs.length > 1 || (packs.isEmpty && satuanList.length > 1)) {
            throw const DomainValidationException('Tentukan satu kemasan beli utama.');
          }
          final pack = packs.isEmpty ? satuanList.single : packs.single;
          final key = masterKey(obat, pack);
          final rows = await txn.rawQuery('''SELECT o.kekuatan, o.bentuk_sediaan, s.nama_satuan, s.faktor_ke_dasar
            FROM obat o JOIN satuan_obat s ON o.id = s.obat_id
            WHERE upper(trim(o.nie_bpom)) = ?
              AND (s.is_satuan_beli_default = 1 OR NOT EXISTS (
                SELECT 1 FROM satuan_obat u WHERE u.obat_id = o.id AND u.is_satuan_beli_default = 1))''', [normal(obat.nieBpom)]);
          for (final row in rows) {
            if (pack.faktorKeDasar == row['faktor_ke_dasar'] && key == productKey(obat.nieBpom, row['kekuatan'] as String?,
                row['bentuk_sediaan'] as String?, row['nama_satuan'] as String?)) {
              throw const DomainValidationException('Produk sudah ada. Periksa NIE, kekuatan, bentuk dan kemasan.');
            }
          }
        }
        if (existing.isNotEmpty) {
          baseUpdatedAt = existing.first['updated_at'] as String?;
          final hasMutations = await txn.rawQuery(
            'SELECT 1 FROM mutasi_stok WHERE obat_id = ? LIMIT 1',
            <Object?>[obat.id],
          );
          final previousBaseUnit = existing.first['satuan_dasar'] as String;
          if (hasMutations.isNotEmpty &&
              previousBaseUnit.trim().toLowerCase() !=
                  obat.satuanDasar.trim().toLowerCase()) {
            throw const DomainValidationException(
              'Satuan dasar tidak dapat diubah setelah obat memiliki mutasi stok.',
            );
          }
        }

        final dbMap = obat.toDbMap();
        // Kompatibilitas migrasi lama: kolom rak_id baru ada sejak skema v11.
        // Basis data legacy yang masih dibuka oleh tes migrasi tidak boleh
        // gagal hanya karena kolom ini belum ada.
        if (!await _hasObatColumn(txn, 'rak_id')) {
          dbMap.remove('rak_id');
        }
        if (!await _hasObatColumn(txn, 'lead_time_hari')) {
          dbMap.remove('lead_time_hari');
        }
        if (!await _hasObatColumn(txn, 'safety_stock')) {
          dbMap.remove('safety_stock');
        }
        if (existing.isEmpty) {
          await review?.record(_db, txn, 'obat', obat.id, _clock());
          await txn.insert('obat', dbMap);
        } else {
          dbMap.remove('created_at');
          await txn.update(
            'obat',
            dbMap,
            where: 'id = ?',
            whereArgs: <Object?>[obat.id],
          );
        }

        final existingSatuanRows = await txn.query(
          'satuan_obat',
          columns: <String>['id'],
          where: 'obat_id = ?',
          whereArgs: <Object?>[obat.id],
        );
        final existingIds =
            existingSatuanRows.map((r) => r['id'] as String).toSet();
        final incomingIds = satuanList.map((s) => s.id).toSet();

        for (final removedId in existingIds.difference(incomingIds)) {
          await txn.delete(
            'satuan_obat',
            where: 'id = ? AND obat_id = ?',
            whereArgs: <Object?>[removedId, obat.id],
          );
        }

        final updatesById = <String, SatuanObat>{
          for (final satuan in satuanList)
            if (existingIds.contains(satuan.id)) satuan.id: satuan,
        };
        for (final satuan in updatesById.values) {
          await txn.update(
            'satuan_obat',
            <String, Object?>{
              'barcode': null,
              'nama_satuan': '__pending_${satuan.id}',
              'is_satuan_dasar': 0,
            },
            where: 'id = ? AND obat_id = ?',
            whereArgs: <Object?>[satuan.id, obat.id],
          );
        }

        await txn.update(
          'satuan_obat',
          <String, Object?>{'is_satuan_dasar': 0},
          where: 'obat_id = ?',
          whereArgs: <Object?>[obat.id],
        );

        for (final satuan in satuanList) {
          final satuanMap = satuan.copyWith(obatId: obat.id).toDbMap();
          if (existingIds.contains(satuan.id)) {
            await txn.update(
              'satuan_obat',
              satuanMap,
              where: 'id = ?',
              whereArgs: <Object?>[satuan.id],
            );
          } else {
            await txn.insert('satuan_obat', satuanMap);
          }
        }

        await _enqueueObatOutbox(
          txn,
          obatId: obat.id,
          baseUpdatedAt: baseUpdatedAt,
        );
      });
    } on DatabaseException catch (e) {
      final msg = e.toString();
      if (msg.contains('idx_satuan_obat_barcode_unique') ||
          msg.contains('satuan_obat.barcode')) {
        throw const DuplicateBarcodeException(
          'Barcode sudah dipakai pada satuan obat lain.',
        );
      }
      if (msg.contains('obat.kode_sku')) {
        throw const DomainValidationException(
          'Kode SKU sudah digunakan obat lain.',
        );
      }
      if (msg.toUpperCase().contains('FOREIGN KEY')) {
        throw const DomainValidationException(
          'Satuan yang sudah dipakai dalam transaksi tidak dapat dihapus.',
        );
      }
      rethrow;
    }
  }

  Future<bool> hasStockMutations(String obatId) async {
    final rows = await _db.rawQuery(
      'SELECT 1 FROM mutasi_stok WHERE obat_id = ? LIMIT 1',
      <Object?>[obatId],
    );
    return rows.isNotEmpty;
  }

  Future<Set<String>> listReferencedSatuanIds(String obatId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT DISTINCT satuan_id FROM transaksi_item WHERE obat_id = ?
      UNION
      SELECT DISTINCT satuan_id FROM pembelian_item WHERE obat_id = ?
      UNION
      SELECT DISTINCT satuan_id FROM surat_pesanan_item WHERE obat_id = ?
      ''',
      <Object?>[obatId, obatId, obatId],
    );
    return rows
        .map((r) => r['satuan_id'] as String?)
        .whereType<String>()
        .toSet();
  }

  Future<void> arsipkanObat(String obatId) async {
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'obat',
        columns: <String>['updated_at'],
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
        limit: 1,
      );
      if (existing.isEmpty) {
        throw const DomainValidationException('Obat tidak ditemukan.');
      }
      final baseUpdatedAt = existing.first['updated_at'] as String?;
      await txn.update(
        'obat',
        <String, Object?>{
          'is_aktif': 0,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
      );
      await _enqueueObatOutbox(
        txn,
        obatId: obatId,
        baseUpdatedAt: baseUpdatedAt,
      );
    });
  }

  Future<void> aktifkanKembaliObat(String obatId) async {
    final nowIso = _clock().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'obat',
        columns: <String>['updated_at'],
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
        limit: 1,
      );
      if (existing.isEmpty) {
        throw const DomainValidationException('Obat tidak ditemukan.');
      }
      final baseUpdatedAt = existing.first['updated_at'] as String?;
      await txn.update(
        'obat',
        <String, Object?>{
          'is_aktif': 1,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
      );
      await _enqueueObatOutbox(
        txn,
        obatId: obatId,
        baseUpdatedAt: baseUpdatedAt,
      );
    });
  }

  Future<bool> _hasObatColumn(DatabaseExecutor db, String column) async {
    final cols = await db.rawQuery('PRAGMA table_info(obat)');
    return cols.any((row) => row['name'] == column);
  }

  Future<void> _enqueueObatOutbox(
    DatabaseExecutor txn, {
    required String obatId,
    String? baseUpdatedAt,
  }) async {
    if (!await hasV5SyncSchema(txn)) return;
    final obatRows = await txn.query(
      'obat',
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );
    if (obatRows.isEmpty) return;
    final satuanRows = await txn.query(
      'satuan_obat',
      where: 'obat_id = ?',
      whereArgs: <Object?>[obatId],
      orderBy: 'is_satuan_dasar DESC, faktor_ke_dasar ASC, nama_satuan ASC',
    );
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'obat',
      aggregateId: obatId,
      eventType: 'obat_upserted',
      payload: <String, Object?>{
        'obat': Map<String, Object?>.from(obatRows.first),
        'satuan_list': satuanRows
            .map((r) => Map<String, Object?>.from(r))
            .toList(),
        'base_updated_at': baseUpdatedAt,
      },
      now: _clock(),
    );
  }

  Future<ObatWithSatuan?> getObatWithSatuan(String obatId) async {
    final obatRows = await _db.query(
      'obat',
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );
    if (obatRows.isEmpty) return null;

    final satuanRows = await _db.query(
      'satuan_obat',
      where: 'obat_id = ?',
      whereArgs: <Object?>[obatId],
      orderBy: 'is_satuan_dasar DESC, faktor_ke_dasar ASC, nama_satuan ASC',
    );
    return ObatWithSatuan(
      obat: Obat.fromDbMap(obatRows.first),
      satuanList: satuanRows.map(SatuanObat.fromDbMap).toList(),
    );
  }

  Future<ObatSummary?> getObatSummary(
    String obatId, {
    DateTime? hariIni,
  }) async {
    final result = await listObatSummaries(
      hariIni: hariIni,
      includeArchived: true,
    );
    for (final item in result.items) {
      if (item.obat.id == obatId) return item;
    }
    return null;
  }

  /// Daftar obat Narkotika/Psikotropika yang belum ditempatkan di rak
  /// bertanda "lemari terkunci" (v0.7.1). Dipakai peringatan defecta/FEFO dan
  /// daftar kerja "obat perlu dirapikan".
  Future<List<ObatPerluDirapikan>> listObatPerluDirapikan() async {
    final rows = await _db.rawQuery('''
      SELECT o.*, r.nama AS rak_nama
      FROM obat o
      LEFT JOIN rak r ON r.id = o.rak_id
      WHERE o.is_aktif = 1
        AND o.golongan_obat IN ('psikotropika', 'narkotika')
        AND (o.rak_id IS NULL OR COALESCE(r.is_lemari_terkunci, 0) = 0)
      ORDER BY o.nama_obat ASC, o.id ASC
    ''');
    return <ObatPerluDirapikan>[
      for (final row in rows)
        ObatPerluDirapikan(
          obat: Obat.fromDbMap(row),
          namaRak: row['rak_nama'] as String?,
          alasan: row['rak_id'] == null
              ? 'Belum ditentukan raknya'
              : 'Rak ${(row['rak_nama'] as String?) ?? '-'} bukan lemari terkunci',
        ),
    ];
  }

  Future<BerandaLoadResult> listObatSummaries({
    DateTime? hariIni,
    String query = '',
    GolonganObat? golongan,
    JenisSp? jenisSp,
    bool includeArchived = false,
    AlertFilter? alertFilter,
  }) async {
    final effectiveToday = hariIni ?? _clock();

    final heldBatchIds = await getHeldBatchIds(_db);
    final obatRows = await _db.query(
      'obat',
      orderBy: 'is_aktif DESC, nama_obat ASC',
    );
    final satuanRows = await _db.query(
      'satuan_obat',
      orderBy: 'is_satuan_dasar DESC, faktor_ke_dasar ASC, nama_satuan ASC',
    );
    final batchBalanceRows = await _db.rawQuery('''
      SELECT
        b.obat_id,
        b.id AS batch_id,
        b.tanggal_ed,
        b.status_batch,
        COALESCE(SUM(m.efek_stok_aktif), 0) AS saldo_aktif,
        COALESCE(SUM(m.efek_stok_karantina), 0) AS saldo_karantina
      FROM batch_obat b
      LEFT JOIN mutasi_stok m ON m.batch_id = b.id
      GROUP BY b.id
      ORDER BY b.tanggal_ed ASC, b.tanggal_masuk ASC, b.nomor_batch ASC, b.id ASC
    ''');

    final satuanByObat = <String, List<SatuanObat>>{};
    for (final row in satuanRows) {
      final s = SatuanObat.fromDbMap(row);
      satuanByObat.putIfAbsent(s.obatId, () => <SatuanObat>[]).add(s);
    }

    final batchesByObat = <String, List<Map<String, Object?>>>{};
    for (final row in batchBalanceRows) {
      final obatId = row['obat_id'] as String;
      batchesByObat.putIfAbsent(obatId, () => <Map<String, Object?>>[]).add(row);
    }

    final allSummaries = <ObatSummary>[];
    var totalObatAktif = 0;
    var jumlahStokMenipis = 0;
    var jumlahEdKritisAtauLewat = 0;
    var jumlahWaspadaEd = 0;
    var jumlahPraReturPbf = 0;

    for (final row in obatRows) {
      final obat = Obat.fromDbMap(row);
      final satuanList = satuanByObat[obat.id] ?? const <SatuanObat>[];
      final batchRows = batchesByObat[obat.id] ?? const <Map<String, Object?>>[];

      var totalLayakJual = 0;
      var totalEdAktif = 0;
      var totalKarantina = 0;
      String? edTerdekatIso;
      StatusEdBatch? statusEdTerdekat;
      var hasEdKritisAtauLewat = false;
      var hasEdWaspada = false;
      var hasPraReturPbf = false;

      for (final bRow in batchRows) {
        final batchId = bRow['batch_id'] as String;
        final isHeld = heldBatchIds.contains(batchId);
        final saldoAktif = bRow['saldo_aktif'] as int;
        final saldoKarantina = bRow['saldo_karantina'] as int;
        final statusBatch = StatusBatch.fromDb(bRow['status_batch'] as String);
        final tanggalEd = bRow['tanggal_ed'] as String;
        totalKarantina += saldoKarantina;

        if (statusBatch == StatusBatch.aktif && saldoAktif > 0) {
          final sisaHari = hitungSisaHariEd(tanggalEd, effectiveToday);
          final statusEd = evaluasiStatusEdDariSisaHari(
            sisaHari: sisaHari,
            statusReturPbf: obat.statusReturPbf,
            batasReturEdHari: obat.batasReturEdHari,
          );

          edTerdekatIso ??= tanggalEd;
          statusEdTerdekat ??= statusEd;

          if (sisaHari <= 0) {
            totalEdAktif += saldoAktif;
            hasEdKritisAtauLewat = true;
          } else {
            if (!isHeld) {
              totalLayakJual += saldoAktif;
            }
            if (statusEd == StatusEdBatch.kritis) {
              hasEdKritisAtauLewat = true;
            } else if (statusEd == StatusEdBatch.waspada) {
              hasEdWaspada = true;
            }
            if (isBatchPraReturPbf(
              sisaHari: sisaHari,
              statusReturPbf: obat.statusReturPbf,
              batasReturEdHari: obat.batasReturEdHari,
            )) {
              hasPraReturPbf = true;
            }
          }
        }
      }

      final stokMenipis = isStokMenipis(
        stokMinimal: obat.stokMinimal,
        totalStokLayakJual: totalLayakJual,
      );

      if (obat.isAktif) {
        totalObatAktif++;
        if (stokMenipis) jumlahStokMenipis++;
        if (hasEdKritisAtauLewat) jumlahEdKritisAtauLewat++;
        if (hasEdWaspada) jumlahWaspadaEd++;
        if (hasPraReturPbf) jumlahPraReturPbf++;
      }

      allSummaries.add(
        ObatSummary(
          obat: obat,
          satuanList: satuanList,
          totalStokLayakJual: totalLayakJual,
          totalStokEdAktif: totalEdAktif,
          totalStokKarantina: totalKarantina,
          edTerdekatIso: edTerdekatIso,
          statusEdTerdekat: statusEdTerdekat,
          hasEdKritisAtauLewat: hasEdKritisAtauLewat,
          hasEdWaspada: hasEdWaspada,
          hasPraReturPbf: hasPraReturPbf,
          isStokMenipis: stokMenipis,
        ),
      );
    }

    final normalizedQuery = query.trim().toLowerCase();
    final filtered = allSummaries.where((summary) {
      final obat = summary.obat;
      if (!includeArchived && !obat.isAktif) return false;
      if (golongan != null && obat.golonganObat != golongan) return false;
      if (jenisSp != null && obat.jenisSp != jenisSp) return false;

      if (alertFilter != null) {
        switch (alertFilter) {
          case AlertFilter.stokMenipis:
            if (!summary.isStokMenipis) return false;
          case AlertFilter.edKritisAtauLewat:
            if (!summary.hasEdKritisAtauLewat) return false;
          case AlertFilter.waspadaEd:
            if (!summary.hasEdWaspada) return false;
          case AlertFilter.praReturPbf:
            if (!summary.hasPraReturPbf) return false;
        }
      }

      if (normalizedQuery.isNotEmpty) {
        final queryCandidates = parsePharmacyBarcode(query)
            .barcodeCandidates
            .map((c) => c.toLowerCase())
            .toList();
        final matchNama =
            obat.namaObat.toLowerCase().contains(normalizedQuery);
        final matchZat =
            (obat.zatAktif ?? '').toLowerCase().contains(normalizedQuery);
        final matchSku = obat.kodeSku.toLowerCase().contains(normalizedQuery);
        final matchBarcode = summary.satuanList.any((s) {
          final barcodeLower = (s.barcode ?? '').toLowerCase();
          if (barcodeLower.isEmpty) return false;
          if (barcodeLower.contains(normalizedQuery)) return true;
          return queryCandidates.contains(barcodeLower);
        });
        if (!matchNama && !matchZat && !matchSku && !matchBarcode) {
          return false;
        }
      }
      return true;
    }).toList();

    return BerandaLoadResult(
      ringkasan: BerandaRingkasan(
        totalObatAktif: totalObatAktif,
        jumlahStokMenipis: jumlahStokMenipis,
        jumlahEdKritisAtauLewat: jumlahEdKritisAtauLewat,
        jumlahWaspadaEd: jumlahWaspadaEd,
        jumlahPraReturPbf: jumlahPraReturPbf,
      ),
      items: filtered,
    );
  }

  Future<ScannedBarcodeLookupResult?> findObatByScannedBarcode(
    String rawScan, {
    DateTime? hariIni,
    bool includeArchived = false,
  }) async {
    final parsed = parsePharmacyBarcode(rawScan);
    if (parsed.raw.isEmpty) return null;

    for (final candidate in parsed.barcodeCandidates) {
      final rows = await _db.rawQuery(
        '''
        SELECT s.*, o.is_aktif
        FROM satuan_obat s
        JOIN obat o ON o.id = s.obat_id
        WHERE s.barcode = ?
        LIMIT 1
        ''',
        <Object?>[candidate],
      );
      if (rows.isNotEmpty) {
        final isAktif = (rows.first['is_aktif'] as int) == 1;
        if (!includeArchived && !isAktif) continue;
        final satuan = SatuanObat.fromDbMap(rows.first);
        final summary = await getObatSummary(satuan.obatId, hariIni: hariIni);
        if (summary != null) {
          final matchedInList = summary.satuanList.firstWhere(
            (s) => s.id == satuan.id,
            orElse: () => satuan,
          );
          return ScannedBarcodeLookupResult(
            parsed: parsed,
            obatSummary: summary,
            matchedSatuan: matchedInList,
          );
        }
      }
    }

    if (parsed.nieBpom != null) {
      final targetNie = parsed.nieBpom!;
      final obatRows = await _db.query(
        'obat',
        columns: <String>['id', 'nie_bpom', 'is_aktif'],
        where: 'nie_bpom IS NOT NULL',
      );
      for (final row in obatRows) {
        final isAktif = (row['is_aktif'] as int) == 1;
        if (!includeArchived && !isAktif) continue;
        final dbNie = row['nie_bpom'] as String?;
        if (dbNie != null && normalizeNieBpom(dbNie) == targetNie) {
          final summary = await getObatSummary(
            row['id'] as String,
            hariIni: hariIni,
          );
          if (summary != null) {
            final singleSatuan = summary.satuanList.length == 1
                ? summary.satuanList.first
                : null;
            return ScannedBarcodeLookupResult(
              parsed: parsed,
              obatSummary: summary,
              matchedSatuan: singleSatuan,
              matchedViaNieBpom: true,
            );
          }
        }
      }
    }

    if (parsed.kind == BarcodeKind.plain1dOrSku ||
        parsed.kind == BarcodeKind.bpomQr) {
      final skuRows = await _db.query(
        'obat',
        columns: <String>['id', 'is_aktif'],
        where: includeArchived
            ? 'LOWER(TRIM(kode_sku)) = ?'
            : 'LOWER(TRIM(kode_sku)) = ? AND is_aktif = 1',
        whereArgs: <Object?>[parsed.raw.trim().toLowerCase()],
        orderBy: 'is_aktif DESC, id ASC',
        limit: 1,
      );
      if (skuRows.isNotEmpty) {
        final isAktif = (skuRows.first['is_aktif'] as int) == 1;
        if (includeArchived || isAktif) {
          final summary = await getObatSummary(
            skuRows.first['id'] as String,
            hariIni: hariIni,
          );
          if (summary != null) {
            final defaultSatuan = summary.satuanList.firstWhere(
              (s) => s.isSatuanJualDefault,
              orElse: () => summary.satuanList.first,
            );
            return ScannedBarcodeLookupResult(
              parsed: parsed,
              obatSummary: summary,
              matchedSatuan: defaultSatuan,
            );
          }
        }
      }
    }

    return null;
  }
}


/// Satu temuan obat NPP yang belum berada di lemari terkunci.
class ObatPerluDirapikan {
  const ObatPerluDirapikan({
    required this.obat,
    this.namaRak,
    required this.alasan,
  });

  final Obat obat;
  final String? namaRak;
  final String alasan;
}
