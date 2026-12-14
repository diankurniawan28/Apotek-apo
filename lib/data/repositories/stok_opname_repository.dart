import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/opname_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/stok_opname.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'jurnal_repository.dart';
import 'konsinyasi_repository.dart';
import 'mutasi_stok_writer.dart';
import 'pengaturan_repository.dart';
import 'sync_db_helper.dart';

class StokOpnameRepository {
  StokOpnameRepository(
    AppDatabase appDb, {
    PengaturanRepository? pengaturanRepository,
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _appDb = appDb,
        _pengaturanRepository = pengaturanRepository ??
            PengaturanRepository(appDb, clock: clock),
        _jurnalRepository = JurnalRepository(appDb, uuid: uuid, clock: clock),
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final PengaturanRepository _pengaturanRepository;
  final JurnalRepository _jurnalRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<String> generateNextNomorBa({DateTime? tanggal}) async {
    return _generateNextDocNumber(
      _db,
      date: tanggal ?? _clock(),
    );
  }

  Future<List<String>> listLokasiRakAktif() async {
    // Master rak v11 menjadi sumber utama. Bila tabel rak belum berisi data
    // (basis data lama sebelum backfill), jatuh ke nilai teks lama.
    final rakRows = await _db.rawQuery('''
      SELECT nama FROM rak
      WHERE is_aktif = 1
      ORDER BY nama COLLATE NOCASE ASC
    ''');
    final namaRak = rakRows.map((r) => r['nama'] as String).toList();
    if (namaRak.isNotEmpty) return namaRak;
    final rows = await _db.rawQuery('''
      SELECT DISTINCT trim(lokasi_rak) AS rak
      FROM obat
      WHERE is_aktif = 1
        AND lokasi_rak IS NOT NULL
        AND length(trim(lokasi_rak)) > 0
      ORDER BY rak ASC
    ''');
    return rows.map((r) => r['rak'] as String).toList();
  }

  Future<int> countHeldOrNegativeBatches() async {
    final heldIds = await getHeldBatchIds(_db);
    final negRows = await _db.rawQuery('''
      SELECT b.id
      FROM batch_obat b
      LEFT JOIN mutasi_stok m ON m.batch_id = b.id
      WHERE b.status_batch NOT IN ('dimusnahkan', 'dimusnahkan_lot')
      GROUP BY b.id
      HAVING COALESCE(SUM(m.efek_stok_aktif), 0) < 0
         OR COALESCE(SUM(m.efek_stok_karantina), 0) < 0
    ''');
    final all = <String>{
      ...heldIds,
      for (final row in negRows) row['id'] as String,
    };
    return all.length;
  }

  Future<StokOpnameDetail> mulaiSesiOpname({
    required ModeOpname modeOpname,
    String? lokasiRak,
    List<String> selectedObatIds = const <String>[],
    bool sertakanSaldoNol = false,
    String? petugas,
    String? catatanBeritaAcara,
  }) async {
    if (modeOpname == ModeOpname.parsialRak &&
        (lokasiRak ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Pilih lokasi rak untuk Stok Opname Per Rak.',
      );
    }
    if (modeOpname == ModeOpname.parsialPilih && selectedObatIds.isEmpty) {
      throw const DomainValidationException(
        'Pilih minimal satu obat untuk Stok Opname Pilih Obat.',
      );
    }

    final now = _clock();
    final nowIso = now.toIso8601String();
    final todayIso = formatIsoDate(now);
    final soId = _uuid.v4();

    await _db.transaction((txn) async {
      final heldBatchIds = await getHeldBatchIds(txn);
      final pengaturan =
          await _pengaturanRepository.getPengaturanInExecutor(txn);
      final nomorBa = await _generateNextDocNumber(txn, date: now);
      final petugasFinal = (petugas ?? '').trim().isNotEmpty
          ? petugas!.trim()
          : pengaturan.namaKasirDefault;

      final cakupanLabel = _buildCakupanLabel(
        modeOpname: modeOpname,
        lokasiRak: lokasiRak,
        selectedCount: selectedObatIds.length,
      );

      late final List<Map<String, Object?>> batchRows;
      if (modeOpname == ModeOpname.cekKarantina) {
        final heldPlaceholders = heldBatchIds.isEmpty
            ? ''
            : 'AND b.id NOT IN (${List<String>.filled(heldBatchIds.length, '?').join(',')})';
        batchRows = await txn.rawQuery('''
          SELECT
            b.*,
            o.nama_obat,
            o.golongan_obat,
            o.jenis_sp,
            o.lokasi_rak,
            o.satuan_dasar,
            o.harga_beli_referensi,
            COALESCE(SUM(m.efek_stok_aktif), 0) AS saldo_aktif,
            COALESCE(SUM(m.efek_stok_karantina), 0) AS saldo_karantina
          FROM batch_obat b
          JOIN obat o ON o.id = b.obat_id
          LEFT JOIN mutasi_stok m ON m.batch_id = b.id
          WHERE b.status_batch NOT IN ('dimusnahkan', 'dimusnahkan_lot')
            $heldPlaceholders
          GROUP BY b.id
          HAVING saldo_karantina > 0
          ORDER BY o.nama_obat ASC, b.tanggal_ed ASC, b.nomor_batch ASC
        ''', heldBatchIds.toList());
      } else {
        final whereClauses = <String>[
          'o.is_aktif = 1',
          "b.status_batch = 'aktif'",
        ];
        final args = <Object?>[];

        if (heldBatchIds.isNotEmpty) {
          final placeholders = List<String>.filled(heldBatchIds.length, '?').join(',');
          whereClauses.add('b.id NOT IN ($placeholders)');
          args.addAll(heldBatchIds);
        }
        switch (modeOpname) {
          case ModeOpname.penuh:
            break;
          case ModeOpname.parsialNpp:
            whereClauses.add("o.golongan_obat IN ('narkotika', 'psikotropika')");
          case ModeOpname.parsialOotPrekursor:
            whereClauses.add("o.jenis_sp IN ('oot', 'prekursor')");
          case ModeOpname.parsialRak:
            whereClauses.add('lower(trim(o.lokasi_rak)) = ?');
            args.add(lokasiRak!.trim().toLowerCase());
          case ModeOpname.parsialPilih:
            final placeholders =
                List<String>.filled(selectedObatIds.length, '?').join(',');
            whereClauses.add('o.id IN ($placeholders)');
            args.addAll(selectedObatIds);
          case ModeOpname.cekKarantina:
            break;
        }

        final havingSql =
            sertakanSaldoNol ? 'HAVING saldo_aktif >= 0' : 'HAVING saldo_aktif > 0';
        batchRows = await txn.rawQuery('''
          SELECT
            b.*,
            o.nama_obat,
            o.golongan_obat,
            o.jenis_sp,
            o.lokasi_rak,
            o.satuan_dasar,
            o.harga_beli_referensi,
            COALESCE(SUM(m.efek_stok_aktif), 0) AS saldo_aktif,
            COALESCE(SUM(m.efek_stok_karantina), 0) AS saldo_karantina
          FROM batch_obat b
          JOIN obat o ON o.id = b.obat_id
          LEFT JOIN mutasi_stok m ON m.batch_id = b.id
          WHERE ${whereClauses.join(' AND ')}
          GROUP BY b.id
          $havingSql
          ORDER BY o.nama_obat ASC, b.tanggal_ed ASC, b.nomor_batch ASC
        ''', args);
      }

      final isCekKarantina = modeOpname == ModeOpname.cekKarantina;
      final eligibleRows = batchRows.where((row) {
        final saldoAktif = (row['saldo_aktif'] as int?) ?? 0;
        final saldoKarantina = (row['saldo_karantina'] as int?) ?? 0;
        final stokAwal = isCekKarantina ? saldoKarantina : saldoAktif;
        return stokAwal >= 0 && !heldBatchIds.contains(row['id'] as String);
      }).toList();

      if (eligibleRows.isEmpty &&
          modeOpname != ModeOpname.penuh &&
          modeOpname != ModeOpname.parsialPilih) {
        throw DomainValidationException(
          'Tidak ada batch yang memenuhi cakupan "$cakupanLabel".',
        );
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;

      final opname = StokOpname(
        id: soId,
        nomorBa: nomorBa,
        modeOpname: modeOpname,
        cakupanLabel: cakupanLabel,
        tanggalMulai: todayIso,
        statusOpname: StatusOpname.draft,
        petugas: petugasFinal,
        namaApoteker: pengaturan.namaApoteker,
        nomorSipa: pengaturan.nomorSipa,
        totalItemDihitung: eligibleRows.length,
        catatanBeritaAcara: catatanBeritaAcara,
        sourceDeviceId: syncState?.deviceId,
        createdAt: nowIso,
        updatedAt: nowIso,
      );
      await txn.insert('stok_opname', opname.toDbMap(includeV5: hasV5));

      final todayUtc = DateTime.utc(now.year, now.month, now.day);
      for (var i = 0; i < eligibleRows.length; i++) {
        final row = eligibleRows[i];
        final saldoAktif = (row['saldo_aktif'] as int?) ?? 0;
        final saldoKarantina = (row['saldo_karantina'] as int?) ?? 0;
        final stokAwal = isCekKarantina ? saldoKarantina : saldoAktif;
        final hppBatch = (row['harga_beli_satuan_dasar'] as int?) ?? 0;
        final hppRef = (row['harga_beli_referensi'] as int?) ?? 0;
        final hpp = row['supplier_konsinyasi_id'] != null
            ? 0
            : (hppBatch > 0 ? hppBatch : hppRef);
        final tanggalEd = row['tanggal_ed'] as String;
        final isExpiredBatch =
            !isCekKarantina && hitungSisaHariEd(tanggalEd, todayUtc) <= 0;

        final item = StokOpnameItem(
          id: _uuid.v4(),
          stokOpnameId: soId,
          obatId: row['obat_id'] as String,
          batchId: row['id'] as String,
          isBatchTemuan: false,
          isCekKarantina: isCekKarantina,
          namaObatSnapshot: row['nama_obat'] as String,
          golonganObatSnapshot:
              GolonganObat.fromDb(row['golongan_obat'] as String),
          jenisSpSnapshot: JenisSp.fromDb(row['jenis_sp'] as String),
          lokasiRakSnapshot: row['lokasi_rak'] as String?,
          satuanDasarSnapshot: row['satuan_dasar'] as String,
          nomorBatchSnapshot: row['nomor_batch'] as String,
          tanggalEdSnapshot: tanggalEd,
          hppSatuanDasar: hpp,
          stokSistemAwal: stokAwal,
          qtyFisikLayak: (isCekKarantina || isExpiredBatch) ? 0 : stokAwal,
          qtyFisikRusakEd: (isCekKarantina || isExpiredBatch) ? stokAwal : 0,
          urutanBaris: i + 1,
        );
        await txn.insert('stok_opname_item', item.toDbMap(includeV5: hasV5));
      }
    });

    return (await getStokOpnameDetail(soId))!;
  }

  Future<StokOpnameDetail> updateHeaderDraft({
    required String stokOpnameId,
    String? namaApoteker,
    String? nomorSipa,
    String? catatanBeritaAcara,
  }) async {
    final nowIso = _clock().toIso8601String();
    await _db.transaction((txn) async {
      final header = await _getOpnameHeaderOrThrow(txn, stokOpnameId);
      if (header.statusOpname != StatusOpname.draft) {
        throw const DomainValidationException(
          'Hanya sesi Stok Opname berstatus Draft yang dapat diubah.',
        );
      }
      await txn.update(
        'stok_opname',
        <String, Object?>{
          'nama_apoteker': _trimOrNull(namaApoteker),
          'nomor_sipa': _trimOrNull(nomorSipa),
          'catatan_berita_acara': _trimOrNull(catatanBeritaAcara),
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[stokOpnameId],
      );
    });
    return (await getStokOpnameDetail(stokOpnameId))!;
  }

  Future<StokOpnameDetail> updateItemHitung({
    required String stokOpnameId,
    required String itemId,
    required int qtyFisikLayak,
    required int qtyFisikRusakEd,
    String? alasanSelisih,
    String? hasilInvestigasi,
  }) async {
    if (qtyFisikLayak < 0 || qtyFisikRusakEd < 0) {
      throw const DomainValidationException(
        'Jumlah fisik layak dan rusak/ED tidak boleh negatif.',
      );
    }
    final now = _clock();
    final nowIso = now.toIso8601String();
    final todayUtc = DateTime.utc(now.year, now.month, now.day);

    await _db.transaction((txn) async {
      final header = await _getOpnameHeaderOrThrow(txn, stokOpnameId);
      if (header.statusOpname != StatusOpname.draft) {
        throw const DomainValidationException(
          'Hanya sesi Stok Opname Draft yang dapat diubah.',
        );
      }

      final itemRows = await txn.query(
        'stok_opname_item',
        where: 'id = ? AND stok_opname_id = ?',
        whereArgs: <Object?>[itemId, stokOpnameId],
        limit: 1,
      );
      if (itemRows.isEmpty) {
        throw const DomainValidationException(
          'Baris item Stok Opname tidak ditemukan.',
        );
      }
      final item = StokOpnameItem.fromDbMap(itemRows.first);

      if (item.isCekKarantina && qtyFisikLayak > 0) {
        throw const DomainValidationException(
          'Pada mode Cek Fisik Karantina, qty fisik layak jual wajib 0.',
        );
      }
      if (!item.isCekKarantina && item.batchId != null) {
        final batchRows = await txn.query(
          'batch_obat',
          where: 'id = ?',
          whereArgs: <Object?>[item.batchId!],
          limit: 1,
        );
        if (batchRows.isNotEmpty) {
          final b = BatchObat.fromDbMap(batchRows.first);
          if (b.statusBatch != StatusBatch.aktif) {
            throw BatchStatusException(
              'Batch ${b.nomorBatch} berstatus ${b.statusBatch.label} dan tidak dapat disesuaikan pada mode Stok Opname aktif.',
            );
          }
        }
      }
      if (!item.isCekKarantina && qtyFisikLayak > 0) {
        final sisaHariMulai = hitungSisaHariEd(
          item.tanggalEdSnapshot,
          parseIsoDateUtc(header.tanggalMulai),
        );
        final sisaHariNow = hitungSisaHariEd(item.tanggalEdSnapshot, todayUtc);
        if (sisaHariMulai <= 0 || sisaHariNow <= 0) {
          throw DomainValidationException(
            'Batch "${item.namaObatSnapshot}" (${item.nomorBatchSnapshot}) sudah kedaluwarsa (${item.tanggalEdSnapshot}): qty fisik layak wajib 0; catat pada qty rusak/ED agar otomatis masuk karantina.',
          );
        }
      }

      final totalFisik = item.isCekKarantina
          ? qtyFisikRusakEd
          : (qtyFisikLayak + qtyFisikRusakEd);
      final selisihDraft = totalFisik - item.stokSistemAwal;

      await txn.update(
        'stok_opname_item',
        <String, Object?>{
          'qty_fisik_layak': qtyFisikLayak,
          'qty_fisik_rusak_ed': qtyFisikRusakEd,
          'selisih_qty': selisihDraft,
          'nilai_selisih': selisihDraft * item.hppSatuanDasar,
          'alasan_selisih': _trimOrNull(alasanSelisih),
          'hasil_investigasi': _trimOrNull(hasilInvestigasi),
        },
        where: 'id = ?',
        whereArgs: <Object?>[item.id],
      );
      await txn.update(
        'stok_opname',
        <String, Object?>{'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[stokOpnameId],
      );
    });

    return (await getStokOpnameDetail(stokOpnameId))!;
  }

  Future<StokOpnameDetail> tambahBatchTemuan({
    required String stokOpnameId,
    required String obatId,
    required String nomorBatch,
    required String tanggalEdInput,
    required int qtyFisikLayak,
    int qtyFisikRusakEd = 0,
    int? hppSatuanDasar,
    required String alasanSelisih,
    String? hasilInvestigasi,
  }) async {
    final cleanBatch = nomorBatch.trim();
    if (cleanBatch.isEmpty) {
      throw const DomainValidationException(
        'Nomor batch temuan wajib diisi.',
      );
    }
    if (qtyFisikLayak < 0 || qtyFisikRusakEd < 0) {
      throw const DomainValidationException(
        'Qty fisik layak dan rusak/ED tidak boleh negatif.',
      );
    }
    if (qtyFisikLayak + qtyFisikRusakEd <= 0) {
      throw const DomainValidationException(
        'Total qty batch temuan wajib lebih dari 0.',
      );
    }
    if (alasanSelisih.trim().isEmpty) {
      throw const DomainValidationException(
        'Alasan temuan batch baru wajib diisi.',
      );
    }
    final edIso = parseTanggalEd(tanggalEdInput);
    final now = _clock();
    final nowIso = now.toIso8601String();
    final todayUtc = DateTime.utc(now.year, now.month, now.day);

    await _db.transaction((txn) async {
      final header = await _getOpnameHeaderOrThrow(txn, stokOpnameId);
      if (header.statusOpname != StatusOpname.draft) {
        throw const DomainValidationException(
          'Hanya sesi Stok Opname Draft yang dapat ditambah batch temuan.',
        );
      }
      if (header.modeOpname == ModeOpname.cekKarantina) {
        throw const DomainValidationException(
          'Mode Cek Fisik Karantina tidak menerima penambahan batch temuan baru.',
        );
      }

      final sisaHariMulai = hitungSisaHariEd(
        edIso,
        parseIsoDateUtc(header.tanggalMulai),
      );
      final sisaHariNow = hitungSisaHariEd(edIso, todayUtc);
      if ((sisaHariMulai <= 0 || sisaHariNow <= 0) && qtyFisikLayak > 0) {
        throw DomainValidationException(
          'Batch temuan sudah kedaluwarsa ($edIso): qty fisik layak jual ditolak. Masukkan sebagai qty rusak/ED agar langsung masuk karantina.',
        );
      }

      final obatRows = await txn.query(
        'obat',
        where: 'id = ?',
        whereArgs: <Object?>[obatId],
        limit: 1,
      );
      if (obatRows.isEmpty) {
        throw const DomainValidationException('Obat tidak ditemukan.');
      }
      final obat = Obat.fromDbMap(obatRows.first);
      if (!obat.isAktif) {
        throw DomainValidationException(
          'Obat "${obat.namaObat}" sedang diarsipkan.',
        );
      }

      final dupInSession = await txn.query(
        'stok_opname_item',
        columns: <String>['id'],
        where:
            'stok_opname_id = ? AND obat_id = ? AND nomor_batch_snapshot = ? AND tanggal_ed_snapshot = ?',
        whereArgs: <Object?>[stokOpnameId, obat.id, cleanBatch, edIso],
        limit: 1,
      );
      if (dupInSession.isNotEmpty) {
        throw DomainValidationException(
          'Batch "$cleanBatch" ($edIso) untuk "${obat.namaObat}" sudah ada pada sesi opname ini.',
        );
      }

      final existingBatchRows = await txn.query(
        'batch_obat',
        where: 'obat_id = ? AND nomor_batch = ? AND tanggal_ed = ?'
            '${await filterBatchMilikApotek(txn)}',
        whereArgs: <Object?>[obat.id, cleanBatch, edIso],
        limit: 1,
      );
      String? existingBatchId;
      var stokSistemAwal = 0;
      var resolvedHpp = hppSatuanDasar ?? obat.hargaBeliReferensi;
      if (existingBatchRows.isNotEmpty) {
        final b = BatchObat.fromDbMap(existingBatchRows.first);
        if (b.statusBatch != StatusBatch.aktif) {
          throw BatchStatusException(
            'Batch ${b.nomorBatch} berstatus ${b.statusBatch.label} dan tidak dapat dijadikan batch temuan pada Stok Opname stok aktif.',
          );
        }
        existingBatchId = b.id;
        stokSistemAwal = await _getSaldoAktifBatch(txn, b.id);
        if (hppSatuanDasar == null && b.hargaBeliSatuanDasar > 0) {
          resolvedHpp = b.hargaBeliSatuanDasar;
        }
      }
      if (resolvedHpp < 0) {
        throw const DomainValidationException(
          'HPP satuan dasar tidak boleh negatif.',
        );
      }

      if (stokSistemAwal < 0) {
        throw const DomainValidationException(
          'Batch memiliki saldo negatif dan harus direkonsiliasi sebelum dimasukkan ke Stok Opname.',
        );
      }

      final hasV5 = await hasV5SyncSchema(txn);
      if (hasV5 && existingBatchId != null &&
          (await getHeldBatchIds(txn)).contains(existingBatchId)) {
        throw const DomainValidationException(
          'Batch sedang ditahan untuk rekonsiliasi sync dan tidak dapat dimasukkan ke Stok Opname.',
        );
      }
      var nextUrutan = 1;
      if (hasV5) {
        final maxRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(urutan_baris), 0) AS max_u FROM stok_opname_item WHERE stok_opname_id = ?',
          <Object?>[stokOpnameId],
        );
        nextUrutan = ((maxRows.first['max_u'] as int?) ?? 0) + 1;
      }

      final totalFisik = qtyFisikLayak + qtyFisikRusakEd;
      final selisih = totalFisik - stokSistemAwal;
      final item = StokOpnameItem(
        id: _uuid.v4(),
        stokOpnameId: stokOpnameId,
        obatId: obat.id,
        batchId: existingBatchId,
        isBatchTemuan: true,
        isCekKarantina: false,
        namaObatSnapshot: obat.namaObat,
        golonganObatSnapshot: obat.golonganObat,
        jenisSpSnapshot: obat.jenisSp,
        lokasiRakSnapshot: obat.lokasiRak,
        satuanDasarSnapshot: obat.satuanDasar,
        nomorBatchSnapshot: cleanBatch,
        tanggalEdSnapshot: edIso,
        hppSatuanDasar: resolvedHpp,
        stokSistemAwal: stokSistemAwal,
        qtyFisikLayak: qtyFisikLayak,
        qtyFisikRusakEd: qtyFisikRusakEd,
        selisihQty: selisih,
        nilaiSelisih: selisih * resolvedHpp,
        alasanSelisih: alasanSelisih.trim(),
        hasilInvestigasi: _trimOrNull(hasilInvestigasi),
        urutanBaris: nextUrutan,
      );
      await txn.insert('stok_opname_item', item.toDbMap(includeV5: hasV5));

      await txn.rawUpdate(
        '''
        UPDATE stok_opname
        SET total_item_dihitung = (
          SELECT COUNT(*) FROM stok_opname_item WHERE stok_opname_id = ?
        ),
        updated_at = ?
        WHERE id = ?
        ''',
        <Object?>[stokOpnameId, nowIso, stokOpnameId],
      );
    });

    return (await getStokOpnameDetail(stokOpnameId))!;
  }

  Future<StokOpnameDetail> hapusItemTemuan({
    required String stokOpnameId,
    required String itemId,
  }) async {
    final nowIso = _clock().toIso8601String();
    await _db.transaction((txn) async {
      final header = await _getOpnameHeaderOrThrow(txn, stokOpnameId);
      if (header.statusOpname != StatusOpname.draft) {
        throw const DomainValidationException(
          'Hanya sesi Stok Opname Draft yang dapat diubah.',
        );
      }
      final rows = await txn.query(
        'stok_opname_item',
        where: 'id = ? AND stok_opname_id = ?',
        whereArgs: <Object?>[itemId, stokOpnameId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Item opname tidak ditemukan.');
      }
      final item = StokOpnameItem.fromDbMap(rows.first);
      if (!item.isBatchTemuan) {
        throw const DomainValidationException(
          'Hanya batch temuan yang boleh dihapus dari daftar opname.',
        );
      }
      await txn.delete(
        'stok_opname_item',
        where: 'id = ?',
        whereArgs: <Object?>[itemId],
      );
      await txn.rawUpdate(
        '''
        UPDATE stok_opname
        SET total_item_dihitung = (
          SELECT COUNT(*) FROM stok_opname_item WHERE stok_opname_id = ?
        ),
        updated_at = ?
        WHERE id = ?
        ''',
        <Object?>[stokOpnameId, nowIso, stokOpnameId],
      );
    });
    return (await getStokOpnameDetail(stokOpnameId))!;
  }

  Future<void> batalkanDraftOpname(String stokOpnameId) async {
    final now = _clock();
    final nowIso = now.toIso8601String();
    await _db.transaction((txn) async {
      final header = await _getOpnameHeaderOrThrow(txn, stokOpnameId);
      if (header.statusOpname != StatusOpname.draft) {
        throw const DomainValidationException(
          'Hanya sesi Stok Opname berstatus Draft yang dapat dibatalkan.',
        );
      }
      await txn.update(
        'stok_opname',
        <String, Object?>{
          'status_opname': StatusOpname.dibatalkan.dbValue,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[stokOpnameId],
      );
      if (await hasV5SyncSchema(txn)) {
        final detail = (await _getStokOpnameDetailInExecutor(txn, stokOpnameId))!;
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'stok_opname',
          aggregateId: stokOpnameId,
          eventType: 'stok_opname_cancelled',
          payload: <String, Object?>{
            'stok_opname': detail.opname.toDbMap(includeV5: true),
            'items': detail.items
                .map((it) => it.toDbMap(includeV5: true))
                .toList(),
          },
          now: now,
          uuid: _uuid,
        );
      }
    });
  }

  Future<StokOpnameDetail> finalisasiStokOpname({
    required String stokOpnameId,
    String? namaApoteker,
    String? nomorSipa,
    String? catatanBeritaAcara,
    String? aktorId,
  }) async {
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final todayUtc = DateTime.utc(now.year, now.month, now.day);
    final waktuStr = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final detail = await _getStokOpnameDetailInExecutor(txn, stokOpnameId);
      if (detail == null) {
        throw const DomainValidationException(
          'Sesi Stok Opname tidak ditemukan.',
        );
      }
      final header = detail.opname;
      if (header.statusOpname != StatusOpname.draft) {
        throw const DomainValidationException(
          'Sesi Stok Opname sudah difinalisasi atau dibatalkan.',
        );
      }
      if (detail.items.isEmpty) {
        throw const DomainValidationException(
          'Sesi Stok Opname belum memiliki item untuk difinalisasi.',
        );
      }
      await assertCompanionAllowedForSoFinalisasi(txn);

      final rbacActive = await hasActivePenggunaInExecutor(txn);
      Pengguna? aktor;
      if (aktorId != null && aktorId.trim().isNotEmpty) {
        aktor = await loadPenggunaInExecutor(txn, aktorId);
        if (aktor == null) {
          throw const AuthorizationException('Petugas finalisasi SO tidak ditemukan.');
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.siapkanEtiketStokEntri,
          now: now,
        );
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final hasV9 = await hasV9AkuntansiSchema(txn);
      final heldBatchIds = hasV5 ? await getHeldBatchIds(txn) : const <String>{};

      final apj = (namaApoteker ?? header.namaApoteker ?? '').trim();
      final sipa = (nomorSipa ?? header.nomorSipa ?? '').trim();
      final catatanFinal =
          _trimOrNull(catatanBeritaAcara ?? header.catatanBeritaAcara);

      var adaSelisihTerkendali = false;
      var totalItemSelisih = 0;
      var totalNilaiMasuk = 0;
      var totalNilaiKeluar = 0;
      final createdMutasiMaps = <Map<String, Object?>>[];
      final touchedBatches = <String, Map<String, Object?>>{};
      String? lastHlc;

      for (final item in detail.items) {
        if (item.batchId != null && heldBatchIds.contains(item.batchId)) {
          throw DomainValidationException(
            'Batch "${item.namaObatSnapshot}" (${item.nomorBatchSnapshot}) memiliki konflik sync terbuka. Selesaikan Rekonsiliasi Sync sebelum finalisasi Stok Opname.',
          );
        }
        final obatRows = await txn.query(
          'obat',
          where: 'id = ?',
          whereArgs: <Object?>[item.obatId],
          limit: 1,
        );
        if (obatRows.isEmpty) {
          throw DomainValidationException(
            'Master obat untuk "${item.namaObatSnapshot}" tidak ditemukan.',
          );
        }
        final liveObat = Obat.fromDbMap(obatRows.first);
        final isLiveTerkendali = liveObat.golonganObat.isNpp ||
            liveObat.jenisSp == JenisSp.narkotika ||
            liveObat.jenisSp == JenisSp.psikotropika ||
            liveObat.jenisSp == JenisSp.oot ||
            liveObat.jenisSp == JenisSp.prekursor;

        if (item.isCekKarantina) {
          final saldoKarantinaNow =
              await _getSaldoKarantinaBatch(txn, item.batchId!);
          final selisihQty = item.qtyFisikRusakEd - saldoKarantinaNow;
          final nilaiSelisih = selisihQty * item.hppSatuanDasar;

          if (selisihQty != 0) {
            totalItemSelisih++;
            if (nilaiSelisih > 0) {
              totalNilaiMasuk += nilaiSelisih;
            } else if (nilaiSelisih < 0) {
              totalNilaiKeluar += nilaiSelisih.abs();
            }
          }
          if ((isLiveTerkendali || item.isTerkendali) && selisihQty != 0) {
            if ((item.alasanSelisih ?? '').trim().isEmpty ||
                (item.hasilInvestigasi ?? '').trim().isEmpty) {
              throw DomainValidationException(
                'Selisih karantina pada item terkendali "${liveObat.namaObat}" (${item.nomorBatchSnapshot}) wajib mengisi alasan selisih dan hasil investigasi.',
              );
            }
            adaSelisihTerkendali = true;
          }

          await txn.update(
            'stok_opname_item',
            <String, Object?>{
              'golongan_obat_snapshot': liveObat.golonganObat.dbValue,
              'jenis_sp_snapshot': liveObat.jenisSp.dbValue,
              'stok_sistem_final': saldoKarantinaNow,
              'selisih_qty': selisihQty,
              'nilai_selisih': nilaiSelisih,
            },
            where: 'id = ?',
            whereArgs: <Object?>[item.id],
          );
          continue;
        }

        if (!liveObat.isAktif) {
          throw DomainValidationException(
            'Obat "${liveObat.namaObat}" sedang diarsipkan dan tidak dapat difinalisasi pada Stok Opname stok aktif. Aktifkan kembali atau batalkan draft opname ini.',
          );
        }

        // Mode non-karantina: validasi ED & status batch terkini untuk SEMUA baris (termasuk batchId != null).
        final sisaHariFinal = hitungSisaHariEd(item.tanggalEdSnapshot, todayUtc);
        final sisaHariMulai = hitungSisaHariEd(
          item.tanggalEdSnapshot,
          parseIsoDateUtc(header.tanggalMulai),
        );
        if ((sisaHariFinal <= 0 || sisaHariMulai <= 0) &&
            item.qtyFisikLayak > 0) {
          throw DomainValidationException(
            'Batch "${item.namaObatSnapshot}" (${item.nomorBatchSnapshot}) sudah kedaluwarsa (${item.tanggalEdSnapshot}) dan tidak boleh memiliki qty fisik layak > 0. Ubah ke qty rusak/ED agar masuk karantina.',
          );
        }

        String resolvedBatchId;
        late BatchObat resolvedBatch;
        if (item.batchId != null) {
          final existingBatchRows = await txn.query(
            'batch_obat',
            where: 'id = ?',
            whereArgs: <Object?>[item.batchId!],
            limit: 1,
          );
          if (existingBatchRows.isEmpty) {
            throw DomainValidationException(
              'Batch "${item.namaObatSnapshot}" (${item.nomorBatchSnapshot}) tidak ditemukan di database.',
            );
          }
          final b = BatchObat.fromDbMap(existingBatchRows.first);
          if (b.statusBatch != StatusBatch.aktif) {
            throw BatchStatusException(
              'Batch ${b.nomorBatch} berstatus ${b.statusBatch.label} dan tidak dapat disesuaikan melalui Stok Opname stok aktif.',
            );
          }
          resolvedBatch = b;
          resolvedBatchId = b.id;
        } else {
          final existingBatchRows = await txn.query(
            'batch_obat',
            where: 'obat_id = ? AND nomor_batch = ? AND tanggal_ed = ?'
            '${await filterBatchMilikApotek(txn)}',
            whereArgs: <Object?>[
              item.obatId,
              item.nomorBatchSnapshot,
              item.tanggalEdSnapshot,
            ],
            limit: 1,
          );
          if (existingBatchRows.isEmpty) {
            resolvedBatchId = _uuid.v4();
            final newBatch = BatchObat(
              id: resolvedBatchId,
              obatId: item.obatId,
              nomorBatch: item.nomorBatchSnapshot,
              tanggalEd: item.tanggalEdSnapshot,
              tanggalMasuk: nowIso,
              hargaBeliSatuanDasar: item.hppSatuanDasar,
              statusBatch: StatusBatch.aktif,
              createdAt: nowIso,
            );
            await txn.insert('batch_obat', newBatch.toDbMap());
            resolvedBatch = newBatch;
          } else {
            final b = BatchObat.fromDbMap(existingBatchRows.first);
            if (b.statusBatch != StatusBatch.aktif) {
              throw BatchStatusException(
                'Batch ${b.nomorBatch} berstatus ${b.statusBatch.label} dan tidak dapat disesuaikan melalui Stok Opname stok aktif.',
              );
            }
            if (heldBatchIds.contains(b.id)) {
              throw DomainValidationException(
                'Batch "${item.namaObatSnapshot}" (${b.nomorBatch}) memiliki konflik sync terbuka. Selesaikan Rekonsiliasi Sync sebelum finalisasi Stok Opname.',
              );
            }
            resolvedBatch = b;
            resolvedBatchId = b.id;
          }
        }
        touchedBatches[resolvedBatchId] = resolvedBatch.toDbMap();

        // Hitung ulang saldo sistem real-time di dalam transaksi (anti-stale).
        final stokSistemFinal =
            await _getSaldoAktifBatch(txn, resolvedBatchId);
        final totalFisik = item.qtyFisikLayak + item.qtyFisikRusakEd;
        final selisihQty = totalFisik - stokSistemFinal;
        final nilaiSelisih = selisihQty * item.hppSatuanDasar;

        if (selisihQty != 0 || item.qtyFisikRusakEd > 0) {
          totalItemSelisih++;
          if (nilaiSelisih > 0) {
            totalNilaiMasuk += nilaiSelisih;
          } else if (nilaiSelisih < 0) {
            totalNilaiKeluar += nilaiSelisih.abs();
          }
        }

        if ((isLiveTerkendali || item.isTerkendali) &&
            (selisihQty != 0 || item.qtyFisikRusakEd > 0)) {
          if ((item.alasanSelisih ?? '').trim().isEmpty ||
              (item.hasilInvestigasi ?? '').trim().isEmpty) {
            throw DomainValidationException(
              'Item terkendali (NPP/OOT/Prekursor) "${liveObat.namaObat}" batch ${item.nomorBatchSnapshot} memiliki selisih atau rusak/ED dan wajib diisi Alasan Selisih serta Hasil Investigasi.',
            );
          }
          adaSelisihTerkendali = true;
        }

        String? mutasiOpnameId;
        String? mutasiKarantinaId;
        var runningBatchSaldo = stokSistemFinal;
        var runningObatSaldo = await _getSaldoAktifObat(txn, item.obatId);

        if (selisihQty > 0) {
          runningBatchSaldo += selisihQty;
          runningObatSaldo += selisihQty;
          final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

          mutasiOpnameId = _uuid.v4();
          final mutasiMasuk = MutasiStok(
            id: mutasiOpnameId,
            waktuMutasi: waktuStr,
            obatId: item.obatId,
            batchId: resolvedBatchId,
            nomorBatchSnapshot: item.nomorBatchSnapshot,
            tanggalEdSnapshot: item.tanggalEdSnapshot,
            jenisMutasi: JenisMutasi.penyesuaianOpnameMasuk,
            qtyMasuk: selisihQty,
            qtyKeluar: 0,
            efekStokAktif: selisihQty,
            efekStokKarantina: 0,
            satuanInput: item.satuanDasarSnapshot,
            qtyInput: selisihQty,
            faktorKonversiInput: 1,
            hargaSatuanDasar: item.hppSatuanDasar,
            saldoAkhirBatch: runningBatchSaldo < 0 ? 0 : runningBatchSaldo,
            saldoAkhirObat: runningObatSaldo < 0 ? 0 : runningObatSaldo,
            jenisRef: 'stok_opname',
            noDokumenRef: header.nomorBa,
            sumberAtauTujuan: 'Stok Opname ${header.nomorBa}',
            petugas: header.petugas,
            catatan: _trimOrNull(item.alasanSelisih) ??
                'Penyesuaian opname masuk (${header.cakupanLabel})',
            sourceDeviceId: hlcAlloc?.deviceId,
            hlcTimestamp: hlcAlloc?.hlc,
          );
          final mutasiMasukMap = await insertMutasiStok(
            txn,
            mutasiMasuk,
            includeV5: hasV5,
          );
          createdMutasiMaps.add(mutasiMasukMap);
        } else if (selisihQty < 0) {
          final absSelisih = selisihQty.abs();
          runningBatchSaldo -= absSelisih;
          runningObatSaldo -= absSelisih;
          if (runningBatchSaldo < 0) {
            throw const InsufficientStockException(
              'Saldo batch opname tidak boleh menjadi negatif.',
            );
          }
          final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

          mutasiOpnameId = _uuid.v4();
          final mutasiKeluar = MutasiStok(
            id: mutasiOpnameId,
            waktuMutasi: waktuStr,
            obatId: item.obatId,
            batchId: resolvedBatchId,
            nomorBatchSnapshot: item.nomorBatchSnapshot,
            tanggalEdSnapshot: item.tanggalEdSnapshot,
            jenisMutasi: JenisMutasi.penyesuaianOpnameKeluar,
            qtyMasuk: 0,
            qtyKeluar: absSelisih,
            efekStokAktif: -absSelisih,
            efekStokKarantina: 0,
            satuanInput: item.satuanDasarSnapshot,
            qtyInput: absSelisih,
            faktorKonversiInput: 1,
            hargaSatuanDasar: item.hppSatuanDasar,
            saldoAkhirBatch: runningBatchSaldo < 0 ? 0 : runningBatchSaldo,
            saldoAkhirObat: runningObatSaldo < 0 ? 0 : runningObatSaldo,
            jenisRef: 'stok_opname',
            noDokumenRef: header.nomorBa,
            sumberAtauTujuan: 'Stok Opname ${header.nomorBa}',
            petugas: header.petugas,
            catatan: _trimOrNull(item.alasanSelisih) ??
                'Penyesuaian opname keluar (${header.cakupanLabel})',
            sourceDeviceId: hlcAlloc?.deviceId,
            hlcTimestamp: hlcAlloc?.hlc,
          );
          final mutasiKeluarMap = await insertMutasiStok(
            txn,
            mutasiKeluar,
            includeV5: hasV5,
          );
          createdMutasiMaps.add(mutasiKeluarMap);
        }

        if (item.qtyFisikRusakEd > 0) {
          runningBatchSaldo -= item.qtyFisikRusakEd;
          runningObatSaldo -= item.qtyFisikRusakEd;
          if (runningBatchSaldo < 0) {
            throw const InsufficientStockException(
              'Saldo karantina opname melebihi saldo aktif.',
            );
          }
          final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

          mutasiKarantinaId = _uuid.v4();
          final mutasiKarantina = MutasiStok(
            id: mutasiKarantinaId,
            waktuMutasi: waktuStr,
            obatId: item.obatId,
            batchId: resolvedBatchId,
            nomorBatchSnapshot: item.nomorBatchSnapshot,
            tanggalEdSnapshot: item.tanggalEdSnapshot,
            jenisMutasi: JenisMutasi.karantinaMasuk,
            qtyMasuk: 0,
            qtyKeluar: item.qtyFisikRusakEd,
            efekStokAktif: -item.qtyFisikRusakEd,
            efekStokKarantina: item.qtyFisikRusakEd,
            satuanInput: item.satuanDasarSnapshot,
            qtyInput: item.qtyFisikRusakEd,
            faktorKonversiInput: 1,
            hargaSatuanDasar: item.hppSatuanDasar,
            saldoAkhirBatch: runningBatchSaldo < 0 ? 0 : runningBatchSaldo,
            saldoAkhirObat: runningObatSaldo < 0 ? 0 : runningObatSaldo,
            jenisRef: 'stok_opname',
            noDokumenRef: header.nomorBa,
            sumberAtauTujuan: 'Karantina Hasil SO ${header.nomorBa}',
            petugas: header.petugas,
            catatan: _trimOrNull(item.alasanSelisih) ??
                'Rusak/ED ditemukan saat Stok Opname ${header.nomorBa}',
            sourceDeviceId: hlcAlloc?.deviceId,
            hlcTimestamp: hlcAlloc?.hlc,
          );
          final mutasiKarantinaMap = await insertMutasiStok(
            txn,
            mutasiKarantina,
            includeV5: hasV5,
          );
          createdMutasiMaps.add(mutasiKarantinaMap);
        }

        // Update stok_opname_item SEBELUM mengunci header stok_opname menjadi 'final'.
        await txn.update(
          'stok_opname_item',
          <String, Object?>{
            'golongan_obat_snapshot': liveObat.golonganObat.dbValue,
            'jenis_sp_snapshot': liveObat.jenisSp.dbValue,
            'batch_id': resolvedBatchId,
            'stok_sistem_final': stokSistemFinal,
            'selisih_qty': selisihQty,
            'nilai_selisih': nilaiSelisih,
            'mutasi_opname_id': mutasiOpnameId,
            'mutasi_karantina_id': mutasiKarantinaId,
          },
          where: 'id = ?',
          whereArgs: <Object?>[item.id],
        );

        // Jurnal Fase 5 (brief Bagian 4.6): selisih opname stok aktif dinilai
        // seharga biaya batch (hppSatuanDasar snapshot), satu jurnal per item
        // dengan kunci opname:<opname_id>:<item_id>.
        if (hasV9 && selisihQty != 0) {
          final nilaiJurnal = nilaiSelisih.abs();
          if (nilaiJurnal > 0) {
            final lebih = selisihQty > 0;
            await _jurnalRepository.postInTxn(
              txn,
              tipeSumber: 'opname',
              sumberId: header.id,
              peran: item.id,
              tanggal: waktuStr.substring(0, 10),
              baris: <JurnalBarisInput>[
                JurnalBarisInput(
                  kodeAkun: lebih
                      ? AkunKode.persediaan
                      : AkunKode.selisihKurangOpname,
                  debit: nilaiJurnal,
                  memo: '${lebih ? 'Opname lebih' : 'Opname kurang'} '
                      '${item.namaObatSnapshot}',
                ),
                JurnalBarisInput(
                  kodeAkun: lebih
                      ? AkunKode.selisihLebihOpname
                      : AkunKode.persediaan,
                  kredit: nilaiJurnal,
                  memo: 'Penyesuaian opname ${header.nomorBa}',
                ),
              ],
              keterangan:
                  'Stok Opname ${header.nomorBa}: ${item.namaObatSnapshot} (${item.nomorBatchSnapshot})',
              dibuatOleh: aktor?.id ?? header.petugas,
              now: now,
            );
          }
        }
      }

      if (adaSelisihTerkendali && (apj.isEmpty || sipa.isEmpty)) {
        throw const DomainValidationException(
          'Berita Acara dengan selisih atau rusak/ED pada item NPP/OOT/Prekursor wajib mengisi Nama Apoteker dan Nomor SIPA.',
        );
      }
      if (adaSelisihTerkendali && (aktor != null || rbacActive)) {
        if (aktor == null) {
          throw const AuthorizationException(
            'Finalisasi selisih Stok Opname obat terkendali wajib diotorisasi oleh APJ.',
          );
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.finalisasiSelisihAtauVoidTerkendali,
          now: now,
        );
      }
      if (aktor != null) {
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: adaSelisihTerkendali
              ? 'finalisasi_so_selisih_terkendali'
              : 'finalisasi_so',
          entitas: 'stok_opname',
          entitasId: header.id,
          aktor: aktor,
          detail: <String, Object?>{
            'nomor_ba': header.nomorBa,
            'ada_selisih_terkendali': adaSelisihTerkendali,
          },
          uuid: _uuid,
        );
      }

      await txn.update(
        'stok_opname',
        <String, Object?>{
          'status_opname': StatusOpname.finalized.dbValue,
          'tanggal_finalisasi': nowIso,
          'nama_apoteker': apj.isEmpty ? null : apj,
          'nomor_sipa': sipa.isEmpty ? null : sipa,
          'ada_selisih_terkendali': adaSelisihTerkendali ? 1 : 0,
          'total_item_dihitung': detail.items.length,
          'total_item_selisih': totalItemSelisih,
          'total_nilai_selisih_masuk': totalNilaiMasuk,
          'total_nilai_selisih_keluar': totalNilaiKeluar,
          'catatan_berita_acara': catatanFinal,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[header.id],
      );

      if (hasV5) {
        final finalDetail =
            (await _getStokOpnameDetailInExecutor(txn, header.id))!;
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'stok_opname',
          aggregateId: header.id,
          eventType: 'stok_opname_finalized',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'stok_opname': finalDetail.opname.toDbMap(includeV5: true),
            'items': finalDetail.items
                .map((it) => it.toDbMap(includeV5: true))
                .toList(),
            'batches': touchedBatches.values.toList(),
            'mutasi_list': createdMutasiMaps,
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getStokOpnameDetail(stokOpnameId))!;
  }

  Future<StokOpnameDetail?> getStokOpnameDetail(String stokOpnameId) async {
    return _getStokOpnameDetailInExecutor(_db, stokOpnameId);
  }

  Future<List<StokOpnameSummary>> listStokOpname({
    StatusOpname? statusFilter,
    ModeOpname? modeFilter,
  }) async {
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (statusFilter != null) {
      whereClauses.add('so.status_opname = ?');
      args.add(statusFilter.dbValue);
    }
    if (modeFilter != null) {
      whereClauses.add('so.mode_opname = ?');
      args.add(modeFilter.dbValue);
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    final rows = await _db.rawQuery('''
      SELECT
        so.*,
        (SELECT COUNT(*) FROM stok_opname_item soi WHERE soi.stok_opname_id = so.id) AS jumlah_baris
      FROM stok_opname so
      $whereSql
      ORDER BY so.created_at DESC, so.id DESC
    ''', args);

    return rows.map((row) {
      return StokOpnameSummary(
        opname: StokOpname.fromDbMap(row),
        jumlahBaris: (row['jumlah_baris'] as int?) ?? 0,
      );
    }).toList();
  }

  Future<StokOpnameDetail?> _getStokOpnameDetailInExecutor(
    DatabaseExecutor executor,
    String stokOpnameId,
  ) async {
    final rows = await executor.query(
      'stok_opname',
      where: 'id = ?',
      whereArgs: <Object?>[stokOpnameId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final opname = StokOpname.fromDbMap(rows.first);
    final hasV5 = await hasV5SyncSchema(executor);
    final itemRows = await executor.query(
      'stok_opname_item',
      where: 'stok_opname_id = ?',
      whereArgs: <Object?>[opname.id],
      orderBy: hasV5 ? 'urutan_baris ASC, id ASC' : 'id ASC',
    );
    return StokOpnameDetail(
      opname: opname,
      items: itemRows.map(StokOpnameItem.fromDbMap).toList(),
    );
  }

  Future<StokOpname> _getOpnameHeaderOrThrow(
    DatabaseExecutor executor,
    String id,
  ) async {
    final rows = await executor.query(
      'stok_opname',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException('Sesi Stok Opname tidak ditemukan.');
    }
    return StokOpname.fromDbMap(rows.first);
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

  Future<String> _generateNextDocNumber(
    DatabaseExecutor executor, {
    required DateTime date,
  }) async {
    final deviceCode = await getActiveDeviceCode(executor);
    final yyyymmdd = formatIsoDate(date).replaceAll('-', '');
    final docPrefix = 'SO-$deviceCode-$yyyymmdd-';
    final rows = await executor.rawQuery(
      'SELECT nomor_ba FROM stok_opname WHERE nomor_ba LIKE ?',
      <Object?>['$docPrefix%'],
    );
    var maxSeq = 0;
    final regex = RegExp('^SO-${RegExp.escape(deviceCode)}-$yyyymmdd-(\\d+)\$');
    for (final row in rows) {
      final docNo = (row['nomor_ba'] as String?) ?? '';
      final match = regex.firstMatch(docNo);
      if (match != null) {
        final seq = int.tryParse(match.group(1)!) ?? 0;
        if (seq > maxSeq) maxSeq = seq;
      }
    }
    final next = maxSeq + 1;
    return '$docPrefix${next.toString().padLeft(4, '0')}';
  }

  String _buildCakupanLabel({
    required ModeOpname modeOpname,
    String? lokasiRak,
    required int selectedCount,
  }) {
    switch (modeOpname) {
      case ModeOpname.penuh:
        return 'SO Penuh (Semua Batch Aktif)';
      case ModeOpname.parsialNpp:
        return 'SO Bulanan NPP (Narkotika & Psikotropika)';
      case ModeOpname.parsialOotPrekursor:
        return 'SO OOT & Prekursor';
      case ModeOpname.parsialRak:
        return 'SO Rak: ${lokasiRak!.trim()}';
      case ModeOpname.parsialPilih:
        return 'SO Pilih Obat ($selectedCount item)';
      case ModeOpname.cekKarantina:
        return 'Cek Fisik Stok Karantina';
    }
  }

  String? _trimOrNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
