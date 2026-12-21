import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/pembelian_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pembelian.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/supplier.dart';
import '../../domain/models/surat_pesanan.dart';
import '../../domain/utils/pembelian_calculator.dart';
import '../../domain/utils/pembelian_rules.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'ai_review.dart';
import '../../services/gemini_foto_service.dart' show AiDraft;
import 'pengguna_repository.dart';
import '../../domain/utils/ai_farmasi_rules.dart';
import 'jurnal_repository.dart';
import 'konsinyasi_repository.dart';
import 'pengaturan_repository.dart';
import 'mutasi_stok_writer.dart';
import 'sync_db_helper.dart';

class PembelianRepository {
  PembelianRepository(
    this._appDb, {
    PengaturanRepository? pengaturanRepository,
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _pengaturanRepository = pengaturanRepository ??
            PengaturanRepository(_appDb, clock: clock),
        _jurnalRepository = JurnalRepository(_appDb, uuid: uuid, clock: clock),
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final PengaturanRepository _pengaturanRepository;
  final JurnalRepository _jurnalRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<String> generateNextNomorSp(
    JenisSp jenisSp, {
    DateTime? tanggal,
  }) async {
    return _generateNextDocNumber(
      _db,
      table: 'surat_pesanan',
      column: 'nomor_sp',
      prefix: _prefixForJenisSp(jenisSp),
      date: tanggal ?? _clock(),
    );
  }

  Future<String> generateNextNomorPenerimaan({DateTime? tanggal}) async {
    return _generateNextDocNumber(
      _db,
      table: 'pembelian',
      column: 'nomor_penerimaan',
      prefix: 'PB',
      date: tanggal ?? _clock(),
    );
  }

  Future<SuratPesananDetail> saveDraftSuratPesanan({
    String? id,
    required String nomorSp,
    required JenisSp jenisSp,
    required String supplierId,
    required String tanggalSpInput,
    String? namaApoteker,
    String? nomorSipa,
    String? catatan,
    required List<SuratPesananItemInput> items,
    String? kunciIdempoten,
  }) async {
    final cleanNomor = nomorSp.trim();
    if (cleanNomor.isEmpty) {
      throw const DomainValidationException('Nomor Surat Pesanan wajib diisi.');
    }
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Surat Pesanan wajib berisi minimal satu item.',
      );
    }
    if (jenisSp == JenisSp.narkotika && items.length != 1) {
      throw const DomainValidationException(
        'SP Narkotika wajib berisi tepat 1 baris item obat sesuai Permenkes 5/2023.',
      );
    }

    // Idempotensi "Jadikan SP": kunci yang sama tidak boleh membuat SP kedua.
    // Bila SP berkunci ini sudah ada (termasuk sisa percobaan sebelumnya),
    // kembalikan detail yang ada tanpa menulis ulang.
    final cleanKunci = kunciIdempoten?.trim();
    if (id == null && cleanKunci != null && cleanKunci.isNotEmpty) {
      final existing = await _db.query(
        'surat_pesanan',
        columns: <String>['id'],
        where: 'kunci_idempoten = ?',
        whereArgs: <Object?>[cleanKunci],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        return (await getSuratPesananDetail(existing.first['id'] as String))!;
      }
    }

    final tanggalSpIso = parseTanggalEd(tanggalSpInput);
    final nowIso = _clock().toIso8601String();
    final spId = id ?? _uuid.v4();

    try {
      await _db.transaction((txn) async {
        String createdAt = nowIso;
        if (id != null) {
          final existing = await txn.query(
            'surat_pesanan',
            where: 'id = ?',
            whereArgs: <Object?>[id],
            limit: 1,
          );
          if (existing.isEmpty) {
            throw const DomainValidationException(
              'Surat Pesanan tidak ditemukan.',
            );
          }
          final prev = SuratPesanan.fromDbMap(existing.first);
          if (prev.statusSp != StatusSp.draft) {
            throw const DomainValidationException(
              'Hanya Surat Pesanan berstatus Draft yang dapat diubah.',
            );
          }
          createdAt = prev.createdAt;
          await txn.delete(
            'surat_pesanan_item',
            where: 'surat_pesanan_id = ?',
            whereArgs: <Object?>[id],
          );
        }

        final supplier = await _getSupplierOrThrow(txn, supplierId);
        if (!supplier.isAktif) {
          throw DomainValidationException(
            'Supplier "${supplier.namaSupplier}" sedang diarsipkan.',
          );
        }
        await assertCompanionAllowedForControlledSp(txn, jenisSp: jenisSp);

        final hasV5 = await hasV5SyncSchema(txn);
        final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;

        final itemModels = <SuratPesananItem>[];
        final seenObatIds = <String>{};
        for (var i = 0; i < items.length; i++) {
          final req = items[i];
          if (req.qtyPesanInput <= 0) {
            throw const DomainValidationException(
              'Jumlah pesanan item harus lebih dari 0.',
            );
          }
          final obat = await _getObatOrThrow(txn, req.obat.id);
          if (!seenObatIds.add(obat.id)) {
            throw DomainValidationException(
              'Obat "${obat.namaObat}" tercantum lebih dari sekali pada Surat Pesanan yang sama. Gabungkan jumlah pesanan pada satu baris.',
            );
          }
          if (!obat.isAktif) {
            throw DomainValidationException(
              'Obat "${obat.namaObat}" sedang diarsipkan.',
            );
          }
          if (obat.jenisSp != jenisSp) {
            throw DomainValidationException(
              'Item "${obat.namaObat}" berjenis SP ${obat.jenisSp.label}, tidak dapat masuk ke SP ${jenisSp.label}.',
            );
          }
          validateSupplierUntukObat(supplier: supplier, obat: obat);
          final satuan = await _getSatuanOrThrow(txn, req.satuan.id, obat.id);
          final qtyDasar = konversiKeSatuanDasar(
            qtyInput: req.qtyPesanInput,
            faktorKeDasar: satuan.faktorKeDasar,
          );
          itemModels.add(
            SuratPesananItem(
              id: _uuid.v4(),
              suratPesananId: spId,
              obatId: obat.id,
              satuanId: satuan.id,
              namaObatSnapshot: obat.namaObat,
              bentukSediaanSnapshot: obat.bentukSediaan,
              kekuatanSnapshot: obat.kekuatan,
              zatAktifSnapshot: obat.zatAktif,
              satuanNamaSnapshot: satuan.namaSatuan,
              faktorKonversi: satuan.faktorKeDasar,
              qtyPesanInput: req.qtyPesanInput,
              qtyPesanDasar: qtyDasar,
              catatan: req.catatan,
              urutanBaris: i + 1,
            ),
          );
        }

        final sp = SuratPesanan(
          id: spId,
          nomorSp: cleanNomor,
          jenisSp: jenisSp,
          supplierId: supplier.id,
          tanggalSp: tanggalSpIso,
          statusSp: StatusSp.draft,
          namaApoteker: namaApoteker,
          nomorSipa: nomorSipa,
          catatan: catatan,
          sourceDeviceId: syncState?.deviceId,
          createdAt: createdAt,
          updatedAt: nowIso,
        );
        final map = sp.toDbMap(includeV5: hasV5);
        if (id == null) {
          if (cleanKunci != null && cleanKunci.isNotEmpty) {
            map['kunci_idempoten'] = cleanKunci;
          }
          await txn.insert('surat_pesanan', map);
        } else {
          map.remove('created_at');
          await txn.update(
            'surat_pesanan',
            map,
            where: 'id = ?',
            whereArgs: <Object?>[spId],
          );
        }
        for (final item in itemModels) {
          await txn.insert(
            'surat_pesanan_item',
            item.toDbMap(includeV5: hasV5),
          );
        }
      });
    } on DatabaseException catch (e) {
      if (e.toString().contains('surat_pesanan.nomor_sp')) {
        throw DomainValidationException(
          'Nomor SP "$cleanNomor" sudah terdaftar.',
        );
      }
      rethrow;
    }

    return (await getSuratPesananDetail(spId))!;
  }

  Future<SuratPesananDetail> kirimSuratPesanan(
    String suratPesananId, {
    String? namaApoteker,
    String? nomorSipa,
    String? aktorId,
  }) async {
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final detail = await _getSuratPesananDetailInExecutor(txn, suratPesananId);
      if (detail == null) {
        throw const DomainValidationException('Surat Pesanan tidak ditemukan.');
      }
      final sp = detail.suratPesanan;
      if (sp.statusSp != StatusSp.draft) {
        throw const DomainValidationException(
          'Hanya Surat Pesanan berstatus Draft yang dapat dikirim.',
        );
      }
      final rbacActive = await hasActivePenggunaInExecutor(txn);
      Pengguna? aktor;
      if (aktorId != null && aktorId.trim().isNotEmpty) {
        aktor = await loadPenggunaInExecutor(txn, aktorId);
        if (aktor == null) {
          throw const AuthorizationException('Akun penanda tangan SP tidak ditemukan.');
        }
      }
      if (aktor != null || rbacActive) {
        if (aktor == null) {
          throw const AuthorizationException(
            'Menandatangani dan mengirim Surat Pesanan wajib dilakukan oleh APJ.',
          );
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.tandaTanganSp,
          now: now,
        );
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: 'kirim_surat_pesanan',
          entitas: 'surat_pesanan',
          entitasId: sp.id,
          aktor: aktor,
          detail: <String, Object?>{
            'nomor_sp': sp.nomorSp,
            'jenis_sp': sp.jenisSp.dbValue,
          },
          uuid: _uuid,
        );
      }
      await assertCompanionAllowedForControlledSp(txn, jenisSp: sp.jenisSp);
      if (detail.items.isEmpty) {
        throw const DomainValidationException(
          'Surat Pesanan belum memiliki item.',
        );
      }
      if (sp.jenisSp == JenisSp.narkotika && detail.items.length != 1) {
        throw const DomainValidationException(
          'SP Narkotika wajib berisi tepat 1 baris item obat.',
        );
      }

      if (!detail.supplier.isAktif) {
        throw DomainValidationException(
          'Supplier "${detail.supplier.namaSupplier}" sedang diarsipkan dan tidak dapat menerima pengiriman SP.',
        );
      }

      for (final item in detail.items) {
        final obat = await _getObatOrThrow(txn, item.obatId);
        if (!obat.isAktif) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" sedang diarsipkan sehingga SP tidak dapat dikirim.',
          );
        }
        if (obat.jenisSp != sp.jenisSp) {
          throw DomainValidationException(
            'Klasifikasi SP untuk "${obat.namaObat}" telah berubah menjadi ${obat.jenisSp.label}, tidak cocok lagi dengan SP ${sp.jenisSp.label}.',
          );
        }
        validateSupplierUntukObat(supplier: detail.supplier, obat: obat);
      }

      final apj = (namaApoteker ?? sp.namaApoteker ?? '').trim();
      final sipa = (nomorSipa ?? sp.nomorSipa ?? '').trim();
      if (apj.isEmpty || sipa.isEmpty) {
        throw DomainValidationException(
          'SP ${sp.jenisSp.label} wajib mencantumkan Nama Apoteker dan Nomor SIPA sebelum dikirim.',
        );
      }

      await txn.update(
        'surat_pesanan',
        <String, Object?>{
          'status_sp': StatusSp.dikirim.dbValue,
          'nama_apoteker': apj.isEmpty ? null : apj,
          'nomor_sipa': sipa.isEmpty ? null : sipa,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[sp.id],
      );

      final updated = (await _getSuratPesananDetailInExecutor(txn, sp.id))!;
      await _enqueueSuratPesananOutbox(txn, updated, now: now);
    });

    return (await getSuratPesananDetail(suratPesananId))!;
  }

  Future<SuratPesananDetail> batalkanSuratPesanan({
    required String suratPesananId,
    required String alasanBatal,
  }) async {
    final cleanAlasan = alasanBatal.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Alasan pembatalan Surat Pesanan wajib diisi.',
      );
    }
    final now = _clock();
    final nowIso = now.toIso8601String();
    await _db.transaction((txn) async {
      final detail = await _getSuratPesananDetailInExecutor(txn, suratPesananId);
      if (detail == null) {
        throw const DomainValidationException('Surat Pesanan tidak ditemukan.');
      }
      final sp = detail.suratPesanan;
      if (sp.statusSp != StatusSp.draft && sp.statusSp != StatusSp.dikirim) {
        throw DomainValidationException(
          'SP berstatus ${sp.statusSp.label} tidak dapat dibatalkan.',
        );
      }
      final hasReceived =
          detail.items.any((item) => item.qtyDiterimaDasar > 0);
      if (hasReceived) {
        throw const DomainValidationException(
          'SP yang sudah menerima sebagian barang tidak dapat dibatalkan; gunakan tutup manual jika sisa pesanan batal.',
        );
      }
      final wasSent = sp.statusSp != StatusSp.draft;
      await txn.update(
        'surat_pesanan',
        <String, Object?>{
          'status_sp': StatusSp.dibatalkan.dbValue,
          'alasan_batal': cleanAlasan,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[sp.id],
      );
      if (wasSent) {
        final updated = (await _getSuratPesananDetailInExecutor(txn, sp.id))!;
        await _enqueueSuratPesananOutbox(txn, updated, now: now);
      }
    });
    return (await getSuratPesananDetail(suratPesananId))!;
  }

  Future<SuratPesananDetail> tutupManualSuratPesanan({
    required String suratPesananId,
    required String alasanTutup,
  }) async {
    final cleanAlasan = alasanTutup.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Alasan penutupan manual Surat Pesanan wajib diisi.',
      );
    }
    final now = _clock();
    final nowIso = now.toIso8601String();
    await _db.transaction((txn) async {
      final detail = await _getSuratPesananDetailInExecutor(txn, suratPesananId);
      if (detail == null) {
        throw const DomainValidationException('Surat Pesanan tidak ditemukan.');
      }
      final sp = detail.suratPesanan;
      if (sp.statusSp != StatusSp.dikirim && sp.statusSp != StatusSp.parsial) {
        throw const DomainValidationException(
          'Hanya SP berstatus Dikirim atau Parsial yang dapat ditutup manual.',
        );
      }
      final mergedCatatan = (sp.catatan ?? '').trim().isEmpty
          ? 'Ditutup manual: $cleanAlasan'
          : '${sp.catatan!.trim()} | Ditutup manual: $cleanAlasan';
      await txn.update(
        'surat_pesanan',
        <String, Object?>{
          'status_sp': StatusSp.selesai.dbValue,
          'catatan': mergedCatatan,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[sp.id],
      );
      final updated = (await _getSuratPesananDetailInExecutor(txn, sp.id))!;
      await _enqueueSuratPesananOutbox(txn, updated, now: now);
    });
    return (await getSuratPesananDetail(suratPesananId))!;
  }

  Future<void> _enqueueSuratPesananOutbox(
    DatabaseExecutor txn,
    SuratPesananDetail detail, {
    required DateTime now,
  }) async {
    if (!await hasV5SyncSchema(txn)) return;
    await enqueueOutboxEvent(
      txn,
      aggregateType: 'surat_pesanan',
      aggregateId: detail.suratPesanan.id,
      eventType: 'surat_pesanan_synced',
      payload: <String, Object?>{
        'surat_pesanan': detail.suratPesanan.toDbMap(includeV5: true),
        'items': detail.items
            .map((i) => i.toDbMap(includeV5: true))
            .toList(),
      },
      now: now,
      uuid: _uuid,
    );
  }

  Future<SuratPesananDetail?> getSuratPesananDetail(String id) async {
    return _getSuratPesananDetailInExecutor(_db, id);
  }

  Future<List<SuratPesananSummary>> listSuratPesanan({
    JenisSp? jenisFilter,
    StatusSp? statusFilter,
    String? supplierId,
    bool onlyReceivable = false,
    String query = '',
  }) async {
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (jenisFilter != null) {
      whereClauses.add('sp.jenis_sp = ?');
      args.add(jenisFilter.dbValue);
    }
    if (statusFilter != null) {
      whereClauses.add('sp.status_sp = ?');
      args.add(statusFilter.dbValue);
    }
    if (onlyReceivable) {
      whereClauses.add("sp.status_sp IN ('dikirim', 'parsial')");
    }
    if (supplierId != null && supplierId.trim().isNotEmpty) {
      whereClauses.add('sp.supplier_id = ?');
      args.add(supplierId.trim());
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    final rows = await _db.rawQuery('''
      SELECT
        sp.*,
        s.nama_supplier,
        (SELECT COUNT(*) FROM surat_pesanan_item spi WHERE spi.surat_pesanan_id = sp.id) AS jumlah_item,
        (SELECT COALESCE(SUM(spi.qty_pesan_dasar), 0) FROM surat_pesanan_item spi WHERE spi.surat_pesanan_id = sp.id) AS total_pesan,
        (SELECT COALESCE(SUM(spi.qty_diterima_dasar), 0) FROM surat_pesanan_item spi WHERE spi.surat_pesanan_id = sp.id) AS total_diterima
      FROM surat_pesanan sp
      JOIN supplier s ON s.id = sp.supplier_id
      $whereSql
      ORDER BY sp.tanggal_sp DESC, sp.created_at DESC
    ''', args);

    final q = query.trim().toLowerCase();
    final results = <SuratPesananSummary>[];
    for (final row in rows) {
      final sp = SuratPesanan.fromDbMap(row);
      final namaSupplier = row['nama_supplier'] as String;
      if (q.isNotEmpty &&
          !sp.nomorSp.toLowerCase().contains(q) &&
          !namaSupplier.toLowerCase().contains(q)) {
        continue;
      }
      results.add(
        SuratPesananSummary(
          suratPesanan: sp,
          namaSupplier: namaSupplier,
          jumlahItem: (row['jumlah_item'] as int?) ?? 0,
          totalQtyPesanDasar: (row['total_pesan'] as int?) ?? 0,
          totalQtyDiterimaDasar: (row['total_diterima'] as int?) ?? 0,
        ),
      );
    }
    return results;
  }

  Future<Map<String, String>?> photoConfirmation(String id) async {
    final audit = await _photoAudit(_db, id);
    return audit == null ? null : Map<String, String>.from(audit['konfirmasi'] as Map);
  }

  Future<Map<String, dynamic>?> _photoAudit(DatabaseExecutor txn, String id) async {
    if (!await hasV7Fase4Schema(txn)) return null;
    final rows = await txn.query('audit_apotek', columns: ['detail_json'],
      where: "entitas = 'pembelian' AND entitas_id = ? AND aksi = 'verifikasi_foto'",
      whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return jsonDecode(rows.single['detail_json'] as String) as Map<String, dynamic>;
  }

  Future<bool> _checkInvoice(Transaction txn, PembelianDetail detail, DateTime now) async {
    final header = detail.pembelian;
    final audit = await _photoAudit(txn, header.id);
    if (audit == null) return false;
    final checked = Map<String, String>.from(audit['konfirmasi'] as Map);
    final items = detail.items;
    checkTotals(items.length, header.totalFaktur, angkaFoto(checked['Jumlah baris']), angkaFoto(checked['Total cetak']));
    final expected = <String, String>{
      'Pemasok': detail.supplier.namaSupplier, 'Nomor': header.nomorFaktur,
      'Tanggal': header.tanggalFaktur, 'Terima': header.tanggalTerima,
      'Diskon faktur': '${header.diskonFaktur}',
    };
    final batches = <(String, String, String)>{};
    final inputs = <HppItemInput>[];
    for (final (index, item) in items.indexed) {
      final drug = await _getObatOrThrow(txn, item.obatId);
      final pack = await _getSatuanOrThrow(txn, item.satuanId, item.obatId);
      regularOnly(drug);
      final n = index + 1;
      if (item.tanggalEd.compareTo(formatIsoDate(now)) <= 0 ||
          item.tanggalEd.compareTo(header.tanggalTerima) <= 0 ||
          pack.faktorKeDasar != item.faktorKonversi ||
          !batches.add((item.obatId, normal(item.nomorBatch), item.tanggalEd))) {
        throw DomainValidationException('Periksa kemasan, batch dan ED baris $n.');
      }
      expected.addAll({
        'Produk $n': masterKey(drug, pack), 'Nama $n': drug.namaObat,
        'Isi $n': '${pack.faktorKeDasar} ${drug.satuanDasar}',
        'Batch $n': item.nomorBatch, 'ED $n': item.tanggalEd,
        'Beli $n': '${item.qtyBeliInput}', 'Bonus $n': '${item.qtyBonusInput}',
        'Harga $n': '${item.hargaBeliSatuan}', 'Diskon $n': '${item.diskonItem}', 'PPN $n': '${item.ppnMasukanItem}',
      });
      inputs.add(HppItemInput(qtyBeliInput: item.qtyBeliInput, qtyBonusInput: item.qtyBonusInput,
        faktorKonversi: pack.faktorKeDasar, hargaBeliSatuan: item.hargaBeliSatuan,
        diskonItem: item.diskonItem, ppnMasukanItem: item.ppnMasukanItem));
    }
    final calc = hitungFakturDanHpp(items: inputs, diskonFaktur: header.diskonFaktur);
    if ((audit['baris'] as List).length != items.length || calc.totalFaktur != header.totalFaktur ||
        expected.entries.any((e) => checked[e.key] != e.value) ||
        items.indexed.any((pair) => pair.$2.qtyTotalDasar != calc.items[pair.$1].qtyTotalDasar)) {
      throw const DomainValidationException('Faktur berbeda dari konfirmasi apoteker. Batalkan draf dan periksa ulang.');
    }
    return true;
  }

  Future<String?> tanggalAktif(String supplier, String number, String date,
      {String? kecuali, DatabaseExecutor? executor}) async {
    final rows = await (executor ?? _db).rawQuery('''
      SELECT tanggal_faktur FROM pembelian
      WHERE supplier_id = ? AND nomor_faktur = ? AND status_faktur != 'dibatalkan'
        AND (? IS NULL OR id != ?)
      ORDER BY tanggal_faktur = ? DESC, tanggal_faktur DESC LIMIT 1
    ''', [supplier, number.trim(), kecuali, kecuali, date]);
    return rows.isEmpty ? null : rows.single['tanggal_faktur'] as String;
  }

  Future<String?> matchPhoto(String supplier, String number, String date) async {
    final lain = await tanggalAktif(supplier, number, date);
    if (lain == null) return null;
    return lain == date ? 'Faktur sudah ada.' : 'Nomor sama, tanggal berbeda. Periksa faktur asli.';
  }

  Future<PembelianDetail> saveDraftPembelian({
    String? tanggalPembanding,
    AiDraft? photoSource,
    AiReview? review,
    String? id,
    String? nomorPenerimaan,
    required String nomorFaktur,
    required String supplierId,
    String? suratPesananId,
    String? nomorSpReferensi,
    required String tanggalFakturInput,
    required String tanggalTerimaInput,
    MetodePembayaranPembelian metodePembayaran =
        MetodePembayaranPembelian.tunai,
    String? tanggalJatuhTempoInput,
    int diskonFaktur = 0,
    String petugasPenerima = 'Owner',
    String? namaApotekerVerifikasi,
    String? nomorSipaVerifikasi,
    int? suhuTerimaCSepuluh,
    int? suhuTerimaKulkasCSepuluh,
    int? suhuTerimaBekuCSepuluh,
    KondisiCoolbox? kondisiCoolboxIcepack,
    StatusVvm? statusVvm,
    String? kondisiVvmKontainer,
    bool verifikasiFisikSesuai = false,
    String? catatan,
    required List<PembelianItemInput> items,
  }) async {
    AiReview.requireForPhoto(photoSource, review);
    final cleanNomorFaktur = nomorFaktur.trim();
    if (cleanNomorFaktur.isEmpty) {
      throw const DomainValidationException('Nomor faktur PBF wajib diisi.');
    }
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Faktur pembelian wajib memiliki minimal satu item.',
      );
    }

    final tglFakturIso = parseTanggalEd(tanggalFakturInput);
    final tglTerimaIso = parseTanggalEd(tanggalTerimaInput);
    final now = _clock();
    final nowIso = now.toIso8601String();
    final pembelianId = id ?? _uuid.v4();

    try {
      await _db.transaction((txn) async {
        final lain = await tanggalAktif(supplierId, cleanNomorFaktur, tglFakturIso,
            kecuali: id, executor: txn);
        if (lain == tglFakturIso) {
          throw const DomainValidationException('Faktur sudah terdaftar aktif untuk pemasok, nomor dan tanggal ini.');
        }
        if (lain != null && tanggalPembanding != lain) {
          throw const DomainValidationException('Nomor sama, tanggal berbeda. Konfirmasi ulang tanggal faktur.');
        }
        String createdAt = nowIso;
        String resolvedNomorPenerimaan;
        if (id != null) {
          final existing = await txn.query(
            'pembelian',
            where: 'id = ?',
            whereArgs: <Object?>[id],
            limit: 1,
          );
          if (existing.isEmpty) {
            throw const DomainValidationException(
              'Draft faktur pembelian tidak ditemukan.',
            );
          }
          final prev = Pembelian.fromDbMap(existing.first);
          if (prev.statusFaktur != StatusFaktur.draft) {
            throw const DomainValidationException(
              'Hanya faktur berstatus Draft yang dapat diubah.',
            );
          }
          createdAt = prev.createdAt;
          resolvedNomorPenerimaan = prev.nomorPenerimaan;
          await txn.delete(
            'pembelian_item',
            where: 'pembelian_id = ?',
            whereArgs: <Object?>[id],
          );
        } else {
          resolvedNomorPenerimaan = (nomorPenerimaan ?? '').trim().isNotEmpty
              ? nomorPenerimaan!.trim()
              : await _generateNextDocNumber(
                  txn,
                  table: 'pembelian',
                  column: 'nomor_penerimaan',
                  prefix: 'PB',
                  date: parseIsoDateUtc(tglTerimaIso),
                );
        }

        final supplier = await _getSupplierOrThrow(txn, supplierId);
        if (!supplier.isAktif) {
          throw DomainValidationException(
            'Supplier "${supplier.namaSupplier}" sedang diarsipkan.',
          );
        }

        SuratPesananDetail? linkedSpDetail;
        if (suratPesananId != null && suratPesananId.trim().isNotEmpty) {
          linkedSpDetail = await _getSuratPesananDetailInExecutor(
            txn,
            suratPesananId.trim(),
          );
          if (linkedSpDetail == null) {
            throw const DomainValidationException(
              'Surat Pesanan tertaut tidak ditemukan.',
            );
          }
          final linkedSp = linkedSpDetail.suratPesanan;
          if (linkedSp.supplierId != supplier.id) {
            throw const DomainValidationException(
              'Surat Pesanan tertaut bukan milik supplier yang dipilih.',
            );
          }
          if (!linkedSp.statusSp.canReceiveFaktur) {
            throw DomainValidationException(
              'SP ${linkedSp.nomorSp} berstatus ${linkedSp.statusSp.label} dan tidak dapat menerima faktur.',
            );
          }
        }

        String? resolvedJatuhTempo;
        late final StatusPembayaranPembelian statusPembayaran;
        if (metodePembayaran == MetodePembayaranPembelian.tempo) {
          if ((tanggalJatuhTempoInput ?? '').trim().isEmpty) {
            final due = parseIsoDateUtc(tglFakturIso)
                .add(Duration(days: supplier.terminHariDefault));
            resolvedJatuhTempo = formatIsoDate(due);
          } else {
            resolvedJatuhTempo = parseTanggalEd(tanggalJatuhTempoInput!);
          }
          if (parseIsoDateUtc(resolvedJatuhTempo)
              .isBefore(parseIsoDateUtc(tglFakturIso))) {
            throw const DomainValidationException(
              'Tanggal jatuh tempo tidak boleh sebelum tanggal faktur.',
            );
          }
          statusPembayaran = StatusPembayaranPembelian.belumLunas;
        } else {
          resolvedJatuhTempo = null;
          statusPembayaran = StatusPembayaranPembelian.lunas;
        }

        final resolvedObats = <Obat>[];
        final resolvedSatuans = <SatuanObat>[];
        final resolvedEdIsos = <String>[];
        final hppInputs = <HppItemInput>[];

        for (final req in items) {
          final cleanBatch = req.nomorBatch.trim();
          if (cleanBatch.isEmpty) {
            throw DomainValidationException(
              'Nomor batch untuk "${req.obat.namaObat}" wajib diisi.',
            );
          }
          final edIso = parseTanggalEd(req.tanggalEdInput);
          final obat = await _getObatOrThrow(txn, req.obat.id);
          if (!obat.isAktif) {
            throw DomainValidationException(
              'Obat "${obat.namaObat}" sedang diarsipkan.',
            );
          }
          validateSupplierUntukObat(supplier: supplier, obat: obat);
          if (linkedSpDetail != null &&
              obat.jenisSp != linkedSpDetail.suratPesanan.jenisSp) {
            throw DomainValidationException(
              'Item "${obat.namaObat}" (${obat.jenisSp.label}) tidak cocok dengan jenis SP ${linkedSpDetail.suratPesanan.jenisSp.label}.',
            );
          }
          final satuan = await _getSatuanOrThrow(txn, req.satuan.id, obat.id);

          resolvedObats.add(obat);
          resolvedSatuans.add(satuan);
          resolvedEdIsos.add(edIso);
          hppInputs.add(
            HppItemInput(
              qtyBeliInput: req.qtyBeliInput,
              qtyBonusInput: req.qtyBonusInput,
              faktorKonversi: satuan.faktorKeDasar,
              hargaBeliSatuan: req.hargaBeliSatuan,
              diskonItem: req.diskonItem,
              ppnMasukanItem: req.ppnMasukanItem,
            ),
          );
        }

        final calc = hitungFakturDanHpp(
          items: hppInputs,
          diskonFaktur: diskonFaktur,
        );
        if (review != null) {
          if (id != null) throw const DomainValidationException('Gunakan faktur baru untuk foto.');
          await review.record(_db, txn, 'pembelian', pembelianId, now);
        }
        late final List<String?> resolvedSpItemIds;
        if (linkedSpDetail != null) {
          resolvedSpItemIds = _resolveAndValidateLinkedSpItems(
            spDetail: linkedSpDetail,
            lines: <({
              String? requestedSpItemId,
              String obatId,
              String namaObat,
              int qtyTotalDasar,
            })>[
              for (var i = 0; i < items.length; i++)
                (
                  requestedSpItemId: items[i].suratPesananItemId,
                  obatId: resolvedObats[i].id,
                  namaObat: resolvedObats[i].namaObat,
                  qtyTotalDasar: calc.items[i].qtyTotalDasar,
                ),
            ],
          );
        } else {
          for (final req in items) {
            if (req.suratPesananItemId != null &&
                req.suratPesananItemId!.trim().isNotEmpty) {
              throw const DomainValidationException(
                'Referensi baris item Surat Pesanan tidak valid.',
              );
            }
          }
          resolvedSpItemIds = List<String?>.filled(items.length, null);
        }
        final ccpObats = resolvedObats.where(isItemCcp).toList();
        final adaItemCcp = ccpObats.isNotEmpty;
        final hasDinginKulkas =
            ccpObats.any((o) => o.kondisiSuhu == KondisiSuhu.dinginKulkas);
        final hasBeku = ccpObats.any((o) => o.kondisiSuhu == KondisiSuhu.beku);
        final effectiveSuhuKulkas = suhuTerimaKulkasCSepuluh ??
            (hasDinginKulkas && !hasBeku ? suhuTerimaCSepuluh : null);
        final effectiveSuhuBeku = suhuTerimaBekuCSepuluh ??
            (hasBeku && !hasDinginKulkas ? suhuTerimaCSepuluh : null);
        final effectiveLegacySuhu =
            suhuTerimaCSepuluh ?? effectiveSuhuKulkas ?? effectiveSuhuBeku;
        final cleanKondisiVvmKontainer = (kondisiVvmKontainer ?? '').trim();
        final hasV5 = await hasV5SyncSchema(txn);
        final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;

        final header = Pembelian(
          id: pembelianId,
          nomorPenerimaan: resolvedNomorPenerimaan,
          nomorFaktur: cleanNomorFaktur,
          supplierId: supplier.id,
          suratPesananId: linkedSpDetail?.suratPesanan.id,
          nomorSpReferensi:
              linkedSpDetail?.suratPesanan.nomorSp ?? nomorSpReferensi,
          tanggalFaktur: tglFakturIso,
          tanggalTerima: tglTerimaIso,
          metodePembayaran: metodePembayaran,
          tanggalJatuhTempo: resolvedJatuhTempo,
          statusPembayaran: statusPembayaran,
          statusFaktur: StatusFaktur.draft,
          subtotalBruto: calc.subtotalBruto,
          totalDiskonItem: calc.totalDiskonItem,
          diskonFaktur: calc.diskonFaktur,
          totalPpnMasukan: calc.totalPpnMasukan,
          totalFaktur: calc.totalFaktur,
          petugasPenerima: petugasPenerima,
          namaApotekerVerifikasi: namaApotekerVerifikasi,
          nomorSipaVerifikasi: nomorSipaVerifikasi,
          adaItemCcp: adaItemCcp,
          suhuTerimaCSepuluh: effectiveLegacySuhu,
          suhuTerimaKulkasCSepuluh: effectiveSuhuKulkas,
          suhuTerimaBekuCSepuluh: effectiveSuhuBeku,
          kondisiCoolboxIcepack: kondisiCoolboxIcepack,
          statusVvm: statusVvm,
          kondisiVvmKontainer: cleanKondisiVvmKontainer.isEmpty
              ? null
              : cleanKondisiVvmKontainer,
          verifikasiFisikSesuai: verifikasiFisikSesuai,
          catatan: catatan,
          sourceDeviceId: syncState?.deviceId,
          createdAt: createdAt,
          updatedAt: nowIso,
        );

        final map = header.toDbMap(includeV5: hasV5);
        if (id == null) {
          await txn.insert('pembelian', map);
        } else {
          map.remove('created_at');
          await txn.update(
            'pembelian',
            map,
            where: 'id = ?',
            whereArgs: <Object?>[pembelianId],
          );
        }

        for (var i = 0; i < items.length; i++) {
          final req = items[i];
          final obat = resolvedObats[i];
          final satuan = resolvedSatuans[i];
          final res = calc.items[i];

          final itemModel = PembelianItem(
            id: _uuid.v4(),
            pembelianId: pembelianId,
            suratPesananItemId: resolvedSpItemIds[i],
            obatId: obat.id,
            satuanId: satuan.id,
            namaObatSnapshot: obat.namaObat,
            bentukSediaanSnapshot: obat.bentukSediaan,
            kekuatanSnapshot: obat.kekuatan,
            satuanNamaSnapshot: satuan.namaSatuan,
            faktorKonversi: satuan.faktorKeDasar,
            nomorBatch: req.nomorBatch.trim(),
            tanggalEd: resolvedEdIsos[i],
            qtyBeliInput: req.qtyBeliInput,
            qtyBonusInput: req.qtyBonusInput,
            qtyTotalDasar: res.qtyTotalDasar,
            hargaBeliSatuan: req.hargaBeliSatuan,
            diskonItem: req.diskonItem,
            ppnMasukanItem: req.ppnMasukanItem,
            totalBiayaItem: res.totalBiayaItem,
            hppSatuanDasar: res.hppSatuanDasar,
            ppnSatuanDasar: res.ppnSatuanDasar,
            konfirmasiEdDekat: req.konfirmasiEdDekat,
            catatan: req.catatan,
            urutanBaris: i + 1,
          );
          await txn.insert(
            'pembelian_item',
            itemModel.toDbMap(includeV5: hasV5),
          );
        }
        if (review != null || id != null) {
          final detail = (await _getPembelianDetailInExecutor(txn, pembelianId))!;
          final audited = await _checkInvoice(txn, detail, now);
          if (review != null && !audited) {
            throw const AuthorizationException('Audit verifikasi faktur tidak ditemukan.');
          }
        }
      });
    } on DatabaseException catch (e) {
      final msg = e.toString();
      if (msg.contains('idx_pembelian_supplier_faktur_aktif') ||
          (msg.contains('UNIQUE') && msg.contains('nomor_faktur'))) {
        throw DomainValidationException(
          'Nomor faktur "$cleanNomorFaktur" untuk supplier ini sudah terdaftar aktif.',
        );
      }
      if (msg.contains('pembelian.nomor_penerimaan')) {
        throw const DomainValidationException(
          'Nomor penerimaan duplikat, silakan ulangi.',
        );
      }
      rethrow;
    }

    return (await getPembelianDetail(pembelianId))!;
  }

  Future<void> hapusDraftPembelian(String pembelianId) async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'pembelian',
        columns: <String>['status_faktur'],
        where: 'id = ?',
        whereArgs: <Object?>[pembelianId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Faktur pembelian tidak ditemukan.');
      }
      final status = StatusFaktur.fromDb(rows.first['status_faktur'] as String);
      if (status != StatusFaktur.draft) {
        throw const DomainValidationException(
          'Hanya faktur berstatus Draft yang dapat dihapus.',
        );
      }
      await txn.delete(
        'pembelian_item',
        where: 'pembelian_id = ?',
        whereArgs: <Object?>[pembelianId],
      );
      await txn.delete(
        'pembelian',
        where: 'id = ?',
        whereArgs: <Object?>[pembelianId],
      );
    });
  }

  Future<PembelianDetail> postingPembelian(
    String pembelianId, {
    AksesLaporan? photoAccess,
    String? aktorId,
  }) async {
    final now = _clock();
    final nowIso = now.toUtc().toIso8601String();
    final waktuMutasiStr = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final detail = await _getPembelianDetailInExecutor(txn, pembelianId);
      if (detail == null) {
        throw const DomainValidationException(
          'Faktur pembelian tidak ditemukan.',
        );
      }
      final header = detail.pembelian;
      final supplier = detail.supplier;
      final items = detail.items;

      if (header.statusFaktur != StatusFaktur.draft) {
        throw const DomainValidationException(
          'Faktur ini sudah diposting atau dibatalkan.',
        );
      }
      if (items.isEmpty) {
        throw const DomainValidationException(
          'Faktur pembelian belum memiliki baris item.',
        );
      }
      final fromPhoto = await _checkInvoice(txn, detail, now);
      if (!header.verifikasiFisikSesuai) {
        throw const DomainValidationException(
          'Checklist verifikasi fisik kemasan utuh, segel baik, & sesuai faktur/SP wajib dicentang sebelum posting.',
        );
      }
      if (!supplier.isAktif) {
        throw DomainValidationException(
          'Supplier "${supplier.namaSupplier}" sedang diarsipkan.',
        );
      }

      final tglTerimaDate = parseIsoDateUtc(header.tanggalTerima);
      final todayUtc = DateTime.utc(now.year, now.month, now.day);
      final obats = <Obat>[];
      var hasNppItem = false;
      for (final item in items) {
        final obat = await _getObatOrThrow(txn, item.obatId);
        if (!obat.isAktif) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" sedang diarsipkan.',
          );
        }
        if (obat.golonganObat.isNpp ||
            obat.jenisSp == JenisSp.narkotika ||
            obat.jenisSp == JenisSp.psikotropika ||
            obat.jenisSp == JenisSp.prekursor) {
          hasNppItem = true;
        }
        validateSupplierUntukObat(supplier: supplier, obat: obat);

        // Validasi ED per baris terhadap tanggal terima faktur DAN tanggal hari ini.
        final sisaHariEdTerima = hitungSisaHariEd(item.tanggalEd, tglTerimaDate);
        final sisaHariEdHariIni = hitungSisaHariEd(item.tanggalEd, todayUtc);
        if (sisaHariEdTerima <= 0 || sisaHariEdHariIni <= 0) {
          throw DomainValidationException(
            'Item "${obat.namaObat}" batch ${item.nomorBatch} sudah kedaluwarsa (${item.tanggalEd}) pada tanggal terima/hari ini dan ditolak masuk stok.',
          );
        }
        final sisaHariEd = sisaHariEdHariIni < sisaHariEdTerima
            ? sisaHariEdHariIni
            : sisaHariEdTerima;
        if (sisaHariEd <= 180 && !item.konfirmasiEdDekat) {
          throw DomainValidationException(
            'Item "${obat.namaObat}" batch ${item.nomorBatch} memiliki ED dekat ($sisaHariEd hari <= 180 hari). Centang konfirmasi penerimaan ED dekat terlebih dahulu.',
          );
        }
        obats.add(obat);
      }

      // Validasi Cold Chain (PerBPOM 5/2026 & CDOB) per zona suhu — hard-block sebelum mutasi aktif.
      final ccpObats = obats.where(isItemCcp).toList();
      final hasDinginKulkas =
          ccpObats.any((o) => o.kondisiSuhu == KondisiSuhu.dinginKulkas);
      final hasBeku = ccpObats.any((o) => o.kondisiSuhu == KondisiSuhu.beku);
      final adaItemCcp = ccpObats.isNotEmpty;
      if (adaItemCcp) {
        final ccpNames = ccpObats.map((o) => o.namaObat).toSet().join(', ');
        final suhuKulkas = header.suhuTerimaKulkasCSepuluh ??
            (hasDinginKulkas && !hasBeku ? header.suhuTerimaCSepuluh : null);
        final suhuBeku = header.suhuTerimaBekuCSepuluh ??
            (hasBeku && !hasDinginKulkas ? header.suhuTerimaCSepuluh : null);

        final missingCcp = <String>[];
        if (hasDinginKulkas && suhuKulkas == null) {
          missingCcp.add('suhu zona Kulkas (2–8 °C)');
        }
        if (hasBeku && suhuBeku == null) {
          missingCcp.add('suhu zona Beku (-25 s.d. -15 °C)');
        }
        if (header.kondisiCoolboxIcepack == null) {
          missingCcp.add('kondisi coolbox/ice pack');
        }
        if (missingCcp.isNotEmpty) {
          throw DomainValidationException(
            'Faktur mengandung item Cold Chain ($ccpNames): wajib mengisi ${missingCcp.join(', ')}.',
          );
        }

        final alasanDeviasi = <String>[];
        if (header.statusVvm != null && header.statusVvm!.isRejected) {
          alasanDeviasi.add(
            'status VVM ${header.statusVvm!.label} (paparan panas melewati batas)',
          );
        }
        if (hasDinginKulkas && isSuhuKulkasDiLuarRentang(suhuKulkas!)) {
          alasanDeviasi.add(
            'suhu terima zona Kulkas ${formatSuhuPersepuluh(suhuKulkas)} di luar rentang 2,0–8,0 °C',
          );
        }
        if (hasBeku && isSuhuBekuDiLuarRentang(suhuBeku!)) {
          alasanDeviasi.add(
            'suhu terima zona Beku ${formatSuhuPersepuluh(suhuBeku)} di luar rentang -25,0 s.d. -15,0 °C',
          );
        }
        if (header.kondisiCoolboxIcepack == KondisiCoolbox.bermasalah) {
          alasanDeviasi.add('kondisi coolbox/ice pack bermasalah');
        }
        if (alasanDeviasi.isNotEmpty) {
          throw DomainValidationException(
            'Deviasi Cold Chain pada item $ccpNames (${alasanDeviasi.join('; ')}): posting ke stok aktif ditolak. Tolak dan kembalikan barang ke kurir PBF atau alihkan ke karantina deviasi terpisah sesuai CDOB & PerBPOM 5/2026.',
          );
        }
      }

      // Validasi NPP (APJ + SIPA wajib saat penerimaan).
      final hasNpp = obats.any(isItemNpp);
      if (hasNpp &&
          ((header.namaApotekerVerifikasi ?? '').trim().isEmpty ||
              (header.nomorSipaVerifikasi ?? '').trim().isEmpty)) {
        throw const DomainValidationException(
          'Penerimaan item Narkotika / Psikotropika wajib mencantumkan Nama Apoteker dan Nomor SIPA verifikator.',
        );
      }

      // Validasi Surat Pesanan (wajib SP resmi utk NPP/OOT/Prekursor; auto-arsip jalur cepat utk Reguler tanpa SP).
      final hasTerkendali = obats.any((o) => o.jenisSp != JenisSp.reguler);
      String? effectiveSpId = header.suratPesananId;
      String? effectiveNomorSpRef = header.nomorSpReferensi;
      final effectiveSpItemIdByItemId = <String, String?>{
        for (final it in items) it.id: it.suratPesananItemId,
      };

      if (hasTerkendali && effectiveSpId == null) {
        throw const DomainValidationException(
          'Penerimaan item Narkotika, Psikotropika, OOT, atau Prekursor wajib memilih Surat Pesanan resmi berstatus Dikirim/Parsial.',
        );
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;
      final linkedExistingSp = effectiveSpId != null;
      SuratPesanan? autoSpModel;
      final autoSpItemModels = <SuratPesananItem>[];

      if (linkedExistingSp) {
        final spDetail =
            await _getSuratPesananDetailInExecutor(txn, effectiveSpId);
        if (spDetail == null) {
          throw const DomainValidationException(
            'Surat Pesanan tertaut tidak ditemukan.',
          );
        }
        if (spDetail.suratPesanan.supplierId != supplier.id) {
          throw const DomainValidationException(
            'Surat Pesanan tertaut bukan milik supplier faktur ini.',
          );
        }
        if (!spDetail.suratPesanan.statusSp.canReceiveFaktur) {
          throw DomainValidationException(
            'SP ${spDetail.suratPesanan.nomorSp} berstatus ${spDetail.suratPesanan.statusSp.label} dan tidak dapat dipakai untuk penerimaan.',
          );
        }
        for (final obat in obats) {
          if (obat.jenisSp != spDetail.suratPesanan.jenisSp) {
            throw DomainValidationException(
              'Obat "${obat.namaObat}" (${obat.jenisSp.label}) tidak cocok dengan SP ${spDetail.suratPesanan.jenisSp.label}.',
            );
          }
        }
        effectiveNomorSpRef = spDetail.suratPesanan.nomorSp;

        final resolvedSpItemIds = _resolveAndValidateLinkedSpItems(
          spDetail: spDetail,
          lines: <({
            String? requestedSpItemId,
            String obatId,
            String namaObat,
            int qtyTotalDasar,
          })>[
            for (final item in items)
              (
                requestedSpItemId: item.suratPesananItemId,
                obatId: item.obatId,
                namaObat: item.namaObatSnapshot,
                qtyTotalDasar: item.qtyTotalDasar,
              ),
          ],
        );
        for (var i = 0; i < items.length; i++) {
          effectiveSpItemIdByItemId[items[i].id] = resolvedSpItemIds[i];
        }
      } else {
        // Jalur cepat SP Reguler auto-arsip (is_auto_dari_faktur = 1, status_sp = 'selesai').
        final autoSpId = _uuid.v4();
        final requestedNoSp = (header.nomorSpReferensi ?? '').trim();
        final String autoNomorSp;
        if (requestedNoSp.isNotEmpty) {
          final conflict = await txn.query(
            'surat_pesanan',
            columns: <String>['id'],
            where: 'nomor_sp = ?',
            whereArgs: <Object?>[requestedNoSp],
            limit: 1,
          );
          if (conflict.isNotEmpty) {
            throw DomainValidationException(
              'Nomor SP referensi "$requestedNoSp" sudah terdaftar di arsip SP. Pilih SP yang ada atau gunakan nomor SP baru.',
            );
          }
          autoNomorSp = requestedNoSp;
        } else {
          autoNomorSp = await _generateNextDocNumber(
            txn,
            table: 'surat_pesanan',
            column: 'nomor_sp',
            prefix: 'SP-REG',
            date: parseIsoDateUtc(header.tanggalFaktur),
          );
        }

        final autoSp = SuratPesanan(
          id: autoSpId,
          nomorSp: autoNomorSp,
          jenisSp: JenisSp.reguler,
          supplierId: supplier.id,
          tanggalSp: header.tanggalFaktur,
          statusSp: StatusSp.selesai,
          namaApoteker: header.namaApotekerVerifikasi,
          nomorSipa: header.nomorSipaVerifikasi,
          isAutoDariFaktur: true,
          catatan: 'Auto-arsip dari penerimaan faktur ${header.nomorFaktur}',
          sourceDeviceId: syncState?.deviceId,
          createdAt: nowIso,
          updatedAt: nowIso,
        );
        autoSpModel = autoSp;
        await txn.insert('surat_pesanan', autoSp.toDbMap(includeV5: hasV5));

        for (var i = 0; i < items.length; i++) {
          final item = items[i];
          final obat = obats[i];
          final autoSpiId = _uuid.v4();
          final spi = SuratPesananItem(
            id: autoSpiId,
            suratPesananId: autoSpId,
            obatId: obat.id,
            satuanId: item.satuanId,
            namaObatSnapshot: obat.namaObat,
            bentukSediaanSnapshot: obat.bentukSediaan,
            kekuatanSnapshot: obat.kekuatan,
            zatAktifSnapshot: obat.zatAktif,
            satuanNamaSnapshot: item.satuanNamaSnapshot,
            faktorKonversi: item.faktorKonversi,
            qtyPesanInput: item.qtyBeliInput + item.qtyBonusInput,
            qtyPesanDasar: item.qtyTotalDasar,
            qtyDiterimaDasar: item.qtyTotalDasar,
            urutanBaris: i + 1,
          );
          autoSpItemModels.add(spi);
          await txn.insert(
            'surat_pesanan_item',
            spi.toDbMap(includeV5: hasV5),
          );
          effectiveSpItemIdByItemId[item.id] = autoSpiId;
        }
        effectiveSpId = autoSpId;
        effectiveNomorSpRef = autoNomorSp;
      }

      // Eksekusi posting stok append-only ke batch_obat & mutasi_stok.
      final rbacActive = await hasActivePenggunaInExecutor(txn);
      Pengguna? aktor;
      if (fromPhoto) {
        aktor = await photoAccess?.aktorBerwenang(_db, AksiRbac.siapkanEtiketStokEntri, executor: txn);
        if (aktor == null || !aktor.peran.isApoteker || !aktor.hasValidSipaOn(now)) {
          throw const AuthorizationException('Verifikasi ulang PIN apoteker sebelum posting foto.');
        }
      } else if (aktorId != null && aktorId.trim().isNotEmpty) {
        aktor = await loadPenggunaInExecutor(txn, aktorId);
        if (aktor == null) {
          throw const AuthorizationException('Petugas penerimaan faktur tidak ditemukan.');
        }
      }
      if (aktor != null || rbacActive) {
        if (aktor == null) {
          throw AuthorizationException(
            hasNppItem
                ? 'Penerimaan NPP wajib diotorisasi oleh APJ atau Apoteker Pendamping dengan delegasi tertulis.'
                : 'Pilih petugas kefarmasian aktif sebelum memposting faktur pembelian.',
          );
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: hasNppItem
              ? AksiRbac.terimaNpp
              : AksiRbac.siapkanEtiketStokEntri,
          now: now,
        );
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: hasNppItem ? 'terima_faktur_npp' : 'posting_faktur_pbf',
          entitas: 'pembelian',
          entitasId: header.id,
          aktor: aktor,
          detail: <String, Object?>{
            'nomor_faktur': header.nomorFaktur,
            'has_npp': hasNppItem,
          },
          uuid: _uuid,
        );
      }

      final touchedBatches = <String, Map<String, Object?>>{};
      final createdMutasiMaps = <Map<String, Object?>>[];
      final updatedObatHpp = <Map<String, Object?>>[];
      String? lastHlc;

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final obat = obats[i];
        await assertCompanionAllowedForControlledObat(
          txn,
          obat: obat,
          actionLabel: 'Posting pembelian',
        );

        final existingBatchRows = await txn.query(
          'batch_obat',
          where: 'obat_id = ? AND nomor_batch = ? AND tanggal_ed = ?'
            '${await filterBatchMilikApotek(txn)}',
          whereArgs: <Object?>[obat.id, item.nomorBatch, item.tanggalEd],
          limit: 1,
        );

        late final BatchObat batch;
        if (existingBatchRows.isEmpty) {
          batch = BatchObat(
            id: _uuid.v4(),
            obatId: obat.id,
            nomorBatch: item.nomorBatch,
            tanggalEd: item.tanggalEd,
            tanggalMasuk: nowIso,
            hargaBeliSatuanDasar: item.hppSatuanDasar,
            hppTanpaPpn: item.hppSatuanDasar - item.ppnSatuanDasar,
            ppnSatuanDasar: item.ppnSatuanDasar,
            statusBatch: StatusBatch.aktif,
            createdAt: nowIso,
          );
          await txn.insert('batch_obat', batch.toDbMap());
        } else {
          batch = BatchObat.fromDbMap(existingBatchRows.first);
          if (batch.statusBatch != StatusBatch.aktif) {
            throw BatchStatusException(
              'Batch ${batch.nomorBatch} berstatus ${batch.statusBatch.label} dan tidak dapat menerima stok pembelian PBF.',
            );
          }
        }
        touchedBatches[batch.id] = batch.toDbMap();

        final saldoBatchSebelum = await _getSaldoAktifBatch(txn, batch.id);
        final saldoObatSebelum = await _getSaldoAktifObat(txn, obat.id);
        final saldoBatchSesudah = saldoBatchSebelum + item.qtyTotalDasar;
        final saldoObatSesudah = saldoObatSebelum + item.qtyTotalDasar;

        final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
        if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

        final mutasiId = _uuid.v4();
        final mutasi = MutasiStok(
          id: mutasiId,
          waktuMutasi: waktuMutasiStr,
          obatId: obat.id,
          batchId: batch.id,
          nomorBatchSnapshot: batch.nomorBatch,
          tanggalEdSnapshot: batch.tanggalEd,
          jenisMutasi: JenisMutasi.pembelianPbf,
          qtyMasuk: item.qtyTotalDasar,
          qtyKeluar: 0,
          efekStokAktif: item.qtyTotalDasar,
          efekStokKarantina: 0,
          satuanInput: item.satuanNamaSnapshot,
          qtyInput: item.qtyBeliInput + item.qtyBonusInput,
          faktorKonversiInput: item.faktorKonversi,
          hargaSatuanDasar: item.hppSatuanDasar,
          saldoAkhirBatch: saldoBatchSesudah < 0 ? 0 : saldoBatchSesudah,
          saldoAkhirObat: saldoObatSesudah < 0 ? 0 : saldoObatSesudah,
          jenisRef: 'faktur_pbf',
          noDokumenRef: header.nomorFaktur,
          sumberAtauTujuan: supplier.namaSupplier,
          petugas: header.petugasPenerima,
          catatan:
              'Penerimaan ${header.nomorPenerimaan}${item.qtyBonusInput > 0 ? ' (+bonus ${item.qtyBonusInput} ${item.satuanNamaSnapshot})' : ''}',
          sourceDeviceId: hlcAlloc?.deviceId,
          hlcTimestamp: hlcAlloc?.hlc,
        );
        final mutasiMap = await insertMutasiStok(
          txn,
          mutasi,
          includeV5: hasV5,
        );
        createdMutasiMaps.add(mutasiMap);

        if (item.hppSatuanDasar > 0) {
          await txn.update(
            'obat',
            <String, Object?>{
              'harga_beli_referensi': item.hppSatuanDasar,
              'updated_at': nowIso,
            },
            where: 'id = ?',
            whereArgs: <Object?>[obat.id],
          );
          updatedObatHpp.add(<String, Object?>{
            'obat_id': obat.id,
            'harga_beli_referensi': item.hppSatuanDasar,
            'updated_at': nowIso,
          });
        }

        final linkedSpiId = effectiveSpItemIdByItemId[item.id];
        // Update pembelian_item SEBELUM mengubah header status_faktur ke 'diposting'.
        await txn.update(
          'pembelian_item',
          <String, Object?>{
            'surat_pesanan_item_id': linkedSpiId,
            'batch_id': batch.id,
            'mutasi_stok_id': mutasiId,
          },
          where: 'id = ?',
          whereArgs: <Object?>[item.id],
        );

        if (linkedSpiId != null && linkedExistingSp) {
          await txn.rawUpdate(
            '''
            UPDATE surat_pesanan_item
            SET qty_diterima_dasar = qty_diterima_dasar + ?
            WHERE id = ?
            ''',
            <Object?>[item.qtyTotalDasar, linkedSpiId],
          );
        }
      }

      if (linkedExistingSp) {
        await _refreshStatusSp(txn, header.suratPesananId!, nowIso);
      }

      await txn.update(
        'pembelian',
        <String, Object?>{
          'status_faktur': StatusFaktur.diposting.dbValue,
          'surat_pesanan_id': effectiveSpId,
          'nomor_sp_referensi': effectiveNomorSpRef,
          'ada_item_ccp': adaItemCcp ? 1 : 0,
          'diposting_pada': nowIso,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[header.id],
      );

      // Mesin posting Fase 5: jurnal perolehan persediaan pada tanggal
      // terima. PKP memecah PPN Masukan sebagai aset; non-PKP memasukkan
      // seluruh nilai faktur ke persediaan (kebijakan satu PPN Bagian 7).
      // Database legacy pra-v9 belum punya tabel jurnal: dilewati saja.
      if (await hasV9AkuntansiSchema(txn)) {
      // Gate mode_pkp mengikuti pembacaan pengaturan resmi (QA v0.2.0
      // memaksa false sampai fitur PKP diaktifkan produk).
      final modePkp =
          (await _pengaturanRepository.getPengaturanInExecutor(txn)).modePkp;
      final dppBersih = header.totalFaktur - header.totalPpnMasukan;
      final isPembelianTempo =
          header.metodePembayaran == MetodePembayaranPembelian.tempo;
      final tanggalJurnalPembelian = header.tanggalTerima.substring(0, 10);
      final barisPembelian = <JurnalBarisInput>[
        JurnalBarisInput(
          kodeAkun: AkunKode.persediaan,
          debit: modePkp ? dppBersih : header.totalFaktur,
          memo: 'Persediaan ${header.nomorFaktur}',
        ),
        if (modePkp && header.totalPpnMasukan > 0)
          JurnalBarisInput(
            kodeAkun: AkunKode.ppnMasukan,
            debit: header.totalPpnMasukan,
            memo: 'PPN Masukan ${header.nomorFaktur}',
          ),
        if (isPembelianTempo)
          JurnalBarisInput(
            kodeAkun: AkunKode.utangPbf,
            kredit: header.totalFaktur,
            memo: 'Utang ${header.nomorFaktur}',
          )
        else
          JurnalBarisInput(
            kodeAkun: AkunKode.kas,
            kredit: header.totalFaktur,
            memo: 'Pembayaran ${header.nomorFaktur}',
          ),
      ];
      await _jurnalRepository.postInTxn(
        txn,
        tipeSumber: 'pembelian',
        sumberId: header.id,
        peran: 'perolehan',
        tanggal: tanggalJurnalPembelian,
        tanggalKas: isPembelianTempo ? null : tanggalJurnalPembelian,
        baris: barisPembelian,
        keterangan: 'Pembelian ${header.nomorFaktur} dari ${supplier.namaSupplier}',
        noBukti: header.nomorFaktur,
        dibuatOleh: aktorId,
        now: now,
      );
      }

      if (hasV5) {
        final latestPembelianDetail =
            (await _getPembelianDetailInExecutor(txn, header.id))!;
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pembelian',
          aggregateId: header.id,
          eventType: 'pembelian_posted',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'pembelian': latestPembelianDetail.pembelian.toDbMap(includeV5: true),
            'items': latestPembelianDetail.items
                .map((it) => it.toDbMap(includeV5: true))
                .toList(),
            'batches': touchedBatches.values.toList(),
            'mutasi_list': createdMutasiMaps,
            'auto_sp': autoSpModel?.toDbMap(includeV5: true),
            'auto_sp_items': autoSpItemModels
                .map((it) => it.toDbMap(includeV5: true))
                .toList(),
            'linked_sp': linkedExistingSp
                ? latestPembelianDetail.suratPesanan?.toDbMap(includeV5: true)
                : null,
            'updated_obat_hpp': updatedObatHpp,
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getPembelianDetail(pembelianId))!;
  }

  Future<PembelianReversalEligibility> canBatalkanPembelian(
    String pembelianId,
  ) async {
    return _checkReversalEligibility(_db, pembelianId);
  }

  Future<PembelianDetail> batalkanPembelian({
    required String pembelianId,
    required String alasanBatal,
    String dibatalkanOleh = 'Owner',
  }) async {
    final cleanAlasan = alasanBatal.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException(
        'Alasan pembatalan/reversal faktur wajib diisi.',
      );
    }
    final cleanUser =
        dibatalkanOleh.trim().isEmpty ? 'Owner' : dibatalkanOleh.trim();
    final now = _clock();
    final nowIso = now.toIso8601String();
    final waktuStr = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final eligibility = await _checkReversalEligibility(txn, pembelianId);
      if (!eligibility.allowed) {
        throw DomainValidationException(
          eligibility.blockingReason ??
              'Faktur ini tidak memenuhi syarat pembatalan/reversal.',
        );
      }

      final detail = (await _getPembelianDetailInExecutor(txn, pembelianId))!;
      final header = detail.pembelian;
      final supplier = detail.supplier;
      final hasV5 = await hasV5SyncSchema(txn);
      final reversalMutasiMaps = <Map<String, Object?>>[];
      final itemReversalIds = <String, String>{};
      String? lastHlc;

      for (final item in detail.items) {
        final controlledObat = await _getObatOrThrow(txn, item.obatId);
        await assertCompanionAllowedForControlledObat(
          txn,
          obat: controlledObat,
          actionLabel: 'Pembatalan pembelian',
        );
        final batchId = item.batchId!;
        final batchRows = await txn.query(
          'batch_obat',
          where: 'id = ?',
          whereArgs: <Object?>[batchId],
          limit: 1,
        );
        final batch = BatchObat.fromDbMap(batchRows.first);
        final saldoBatchSebelum = await _getSaldoAktifBatch(txn, batchId);
        final saldoObatSebelum = await _getSaldoAktifObat(txn, item.obatId);
        final saldoBatchSesudah = saldoBatchSebelum - item.qtyTotalDasar;
        final saldoObatSesudah = saldoObatSebelum - item.qtyTotalDasar;

        if (saldoBatchSesudah < 0) {
          throw const InsufficientStockException(
            'Saldo batch tidak cukup untuk reversal faktur.',
          );
        }

        final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
        if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

        final reversalId = _uuid.v4();
        final reversalMutasi = MutasiStok(
          id: reversalId,
          waktuMutasi: waktuStr,
          obatId: item.obatId,
          batchId: batchId,
          nomorBatchSnapshot: batch.nomorBatch,
          tanggalEdSnapshot: batch.tanggalEd,
          jenisMutasi: JenisMutasi.returPbf,
          qtyMasuk: 0,
          qtyKeluar: item.qtyTotalDasar,
          efekStokAktif: -item.qtyTotalDasar,
          efekStokKarantina: 0,
          satuanInput: item.satuanNamaSnapshot,
          qtyInput: item.qtyBeliInput + item.qtyBonusInput,
          faktorKonversiInput: item.faktorKonversi,
          hargaSatuanDasar: item.hppSatuanDasar,
          saldoAkhirBatch: saldoBatchSesudah < 0 ? 0 : saldoBatchSesudah,
          saldoAkhirObat: saldoObatSesudah < 0 ? 0 : saldoObatSesudah,
          jenisRef: 'batal_faktur_pbf',
          noDokumenRef: header.nomorFaktur,
          sumberAtauTujuan: supplier.namaSupplier,
          petugas: cleanUser,
          catatan: 'Reversal faktur ${header.nomorPenerimaan}: $cleanAlasan',
          sourceDeviceId: hlcAlloc?.deviceId,
          hlcTimestamp: hlcAlloc?.hlc,
        );
        final reversalMutasiMap = await insertMutasiStok(
          txn,
          reversalMutasi,
          includeV5: hasV5,
        );
        reversalMutasiMaps.add(reversalMutasiMap);
        itemReversalIds[item.id] = reversalId;

        // Isi mutasi_reversal_id SEBELUM status_faktur header diubah ke 'dibatalkan'.
        await txn.update(
          'pembelian_item',
          <String, Object?>{'mutasi_reversal_id': reversalId},
          where: 'id = ?',
          whereArgs: <Object?>[item.id],
        );

        if (item.suratPesananItemId != null) {
          await txn.rawUpdate(
            '''
            UPDATE surat_pesanan_item
            SET qty_diterima_dasar = MAX(0, qty_diterima_dasar - ?)
            WHERE id = ?
            ''',
            <Object?>[item.qtyTotalDasar, item.suratPesananItemId],
          );
        }
      }

      if (header.suratPesananId != null) {
        final spRows = await txn.query(
          'surat_pesanan',
          where: 'id = ?',
          whereArgs: <Object?>[header.suratPesananId],
          limit: 1,
        );
        if (spRows.isNotEmpty) {
          final sp = SuratPesanan.fromDbMap(spRows.first);
          if (sp.isAutoDariFaktur) {
            final suffixTag = '-BATAL-${sp.id.substring(0, 8)}';
            final releasedNomorSp = sp.nomorSp.endsWith(suffixTag)
                ? sp.nomorSp
                : '${sp.nomorSp}$suffixTag';
            await txn.update(
              'surat_pesanan',
              <String, Object?>{
                'nomor_sp': releasedNomorSp,
                'status_sp': StatusSp.dibatalkan.dbValue,
                'alasan_batal':
                    'Faktur ${header.nomorFaktur} dibatalkan (nomor SP asal ${sp.nomorSp}): $cleanAlasan',
                'updated_at': nowIso,
              },
              where: 'id = ?',
              whereArgs: <Object?>[sp.id],
            );
          } else {
            await _refreshStatusSp(txn, sp.id, nowIso);
          }
        }
      }

      await txn.update(
        'pembelian',
        <String, Object?>{
          'status_faktur': StatusFaktur.dibatalkan.dbValue,
          'dibatalkan_pada': nowIso,
          'alasan_batal': cleanAlasan,
          'dibatalkan_oleh': cleanUser,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[header.id],
      );

      // Jurnal Fase 5 (brief Bagian 4.6): pembatalan faktur terposting
      // membalik penuh jurnal pembelian asal termasuk PPN Masukan.
      if (await hasV9AkuntansiSchema(txn)) {
        await _jurnalRepository.postReversalInTxn(
          txn,
          tipeSumberSumber: 'pembelian',
          sumberId: pembelianId,
          peranSumber: 'perolehan',
          tipeSumberBalik: 'batal_faktur_pbf',
          sumberIdBalik: pembelianId,
          peranBalik: 'perolehan',
          tanggal: waktuStr.substring(0, 10),
          keterangan: 'Batal faktur ${header.nomorFaktur}: $cleanAlasan',
          dibuatOleh: cleanUser,
          now: now,
        );
      }

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pembelian',
          aggregateId: header.id,
          eventType: 'pembelian_reversed',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'pembelian_id': header.id,
            'dibatalkan_pada': nowIso,
            'alasan_batal': cleanAlasan,
            'dibatalkan_oleh': cleanUser,
            'updated_at': nowIso,
            'item_reversal_ids': itemReversalIds,
            'mutasi_list': reversalMutasiMaps,
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getPembelianDetail(pembelianId))!;
  }

  Future<PembelianDetail> lunasiPembelian({
    required String pembelianId,
    String? tanggalLunasInput,
    String? catatanPelunasan,
  }) async {
    final now = _clock();
    final nowIso = now.toIso8601String();
    final tanggalLunasIso = (tanggalLunasInput ?? '').trim().isEmpty
        ? formatIsoDate(now)
        : parseTanggalEd(tanggalLunasInput!);
    final cleanCatatan = (catatanPelunasan ?? '').trim();

    await _db.transaction((txn) async {
      final detail = await _getPembelianDetailInExecutor(txn, pembelianId);
      if (detail == null) {
        throw const DomainValidationException('Faktur pembelian tidak ditemukan.');
      }
      final header = detail.pembelian;
      if (header.statusFaktur != StatusFaktur.diposting) {
        throw DomainValidationException(
          'Hanya faktur berstatus Diposting yang dapat dilunasi (status saat ini: ${header.statusFaktur.label}).',
        );
      }
      if (header.metodePembayaran != MetodePembayaranPembelian.tempo) {
        throw const DomainValidationException(
          'Pelunasan hanya berlaku untuk faktur dengan metode pembayaran Tempo.',
        );
      }
      if (header.statusPembayaran != StatusPembayaranPembelian.belumLunas) {
        throw const DomainValidationException(
          'Faktur tempo ini sudah berstatus Lunas.',
        );
      }
      if (parseIsoDateUtc(tanggalLunasIso)
          .isBefore(parseIsoDateUtc(header.tanggalFaktur))) {
        throw const DomainValidationException(
          'Tanggal pelunasan tidak boleh sebelum tanggal faktur.',
        );
      }

      await txn.update(
        'pembelian',
        <String, Object?>{
          'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
          'tanggal_lunas': tanggalLunasIso,
          'catatan_pelunasan': cleanCatatan.isEmpty ? null : cleanCatatan,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[header.id],
      );

      if (await hasV5SyncSchema(txn)) {
        final hlcAlloc = await allocateNextHlc(txn, now: now);
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pembelian',
          aggregateId: header.id,
          eventType: 'pembelian_dilunasi',
          hlcOverride: hlcAlloc?.hlc,
          payload: <String, Object?>{
            'pembelian_id': header.id,
            'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
            'tanggal_lunas': tanggalLunasIso,
            'catatan_pelunasan': cleanCatatan.isEmpty ? null : cleanCatatan,
            'updated_at': nowIso,
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getPembelianDetail(pembelianId))!;
  }

  Future<PembelianDetail?> getPembelianDetail(String pembelianId) async {
    return _getPembelianDetailInExecutor(_db, pembelianId);
  }

  Future<List<PembelianSummary>> listPembelian({
    StatusFaktur? statusFilter,
    String? supplierId,
    String query = '',
  }) async {
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (statusFilter != null) {
      whereClauses.add('p.status_faktur = ?');
      args.add(statusFilter.dbValue);
    }
    if (supplierId != null && supplierId.trim().isNotEmpty) {
      whereClauses.add('p.supplier_id = ?');
      args.add(supplierId.trim());
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    final rows = await _db.rawQuery('''
      SELECT
        p.*,
        s.nama_supplier,
        (SELECT COUNT(*) FROM pembelian_item pi WHERE pi.pembelian_id = p.id) AS jumlah_item
      FROM pembelian p
      JOIN supplier s ON s.id = p.supplier_id
      $whereSql
      ORDER BY p.tanggal_terima DESC, p.created_at DESC
    ''', args);

    final q = query.trim().toLowerCase();
    final results = <PembelianSummary>[];
    for (final row in rows) {
      final p = Pembelian.fromDbMap(row);
      final namaSupplier = row['nama_supplier'] as String;
      if (q.isNotEmpty &&
          !p.nomorFaktur.toLowerCase().contains(q) &&
          !p.nomorPenerimaan.toLowerCase().contains(q) &&
          !namaSupplier.toLowerCase().contains(q)) {
        continue;
      }
      results.add(
        PembelianSummary(
          pembelian: p,
          namaSupplier: namaSupplier,
          jumlahItem: (row['jumlah_item'] as int?) ?? 0,
        ),
      );
    }
    return results;
  }

  Future<PembelianReversalEligibility> _checkReversalEligibility(
    DatabaseExecutor executor,
    String pembelianId,
  ) async {
    final detail = await _getPembelianDetailInExecutor(executor, pembelianId);
    if (detail == null) {
      return const PembelianReversalEligibility(
        allowed: false,
        blockingReason: 'Faktur pembelian tidak ditemukan.',
      );
    }
    if (detail.pembelian.statusFaktur != StatusFaktur.diposting) {
      return PembelianReversalEligibility(
        allowed: false,
        blockingReason:
            'Hanya faktur berstatus Diposting yang dapat dibatalkan (status saat ini: ${detail.pembelian.statusFaktur.label}).',
      );
    }

    final qtyByBatch = <String, int>{};
    final postedMutasiIdsByBatch = <String, List<String>>{};

    for (final item in detail.items) {
      if (item.batchId == null || item.mutasiStokId == null) {
        return const PembelianReversalEligibility(
          allowed: false,
          blockingReason: 'Data batch/mutasi item faktur tidak lengkap.',
        );
      }
      qtyByBatch[item.batchId!] =
          (qtyByBatch[item.batchId!] ?? 0) + item.qtyTotalDasar;
      postedMutasiIdsByBatch
          .putIfAbsent(item.batchId!, () => <String>[])
          .add(item.mutasiStokId!);
    }

    for (final entry in qtyByBatch.entries) {
      final batchId = entry.key;
      final reqReverse = entry.value;
      final batchRows = await executor.query(
        'batch_obat',
        where: 'id = ?',
        whereArgs: <Object?>[batchId],
        limit: 1,
      );
      if (batchRows.isEmpty) {
        return const PembelianReversalEligibility(
          allowed: false,
          blockingReason: 'Batch terkait faktur tidak ditemukan.',
        );
      }
      final batch = BatchObat.fromDbMap(batchRows.first);
      if (batch.statusBatch != StatusBatch.aktif) {
        return PembelianReversalEligibility(
          allowed: false,
          blockingReason:
              'Batch ${batch.nomorBatch} berstatus ${batch.statusBatch.label}. Gunakan Retur ke PBF per batch atau Stok Opname.',
        );
      }
      final saldoAktif = await _getSaldoAktifBatch(executor, batchId);
      if (saldoAktif < reqReverse) {
        return PembelianReversalEligibility(
          allowed: false,
          blockingReason:
              'Sebagian stok batch ${batch.nomorBatch} sudah terjual/bermutasi (sisa $saldoAktif < masuk $reqReverse). Gunakan Retur ke PBF per batch atau Stok Opname.',
        );
      }

      final hasV5 = await hasV5SyncSchema(executor);
      if (hasV5) {
        final heldIds = await getHeldBatchIds(executor);
        if (heldIds.contains(batchId)) {
          return PembelianReversalEligibility(
            allowed: false,
            blockingReason:
                'Batch ${batch.nomorBatch} sedang ditahan untuk rekonsiliasi sync. Selesaikan rekonsiliasi terlebih dahulu.',
          );
        }
      }

      final postedIds = postedMutasiIdsByBatch[batchId]!;
      final placeholders = List<String>.filled(postedIds.length, '?').join(',');
      if (hasV5) {
        final postingMetaRows = await executor.rawQuery(
          '''
          SELECT
            MAX(hlc_timestamp) AS max_hlc,
            MAX(waktu_mutasi) AS max_waktu
          FROM mutasi_stok
          WHERE id IN ($placeholders)
          ''',
          postedIds,
        );
        final maxHlc = postingMetaRows.first['max_hlc'] as String?;
        final maxWaktu = postingMetaRows.first['max_waktu'] as String?;
        final postMutRows = await executor.rawQuery(
          '''
          SELECT 1
          FROM mutasi_stok
          WHERE batch_id = ?
            AND id NOT IN ($placeholders)
            AND (
              (? IS NOT NULL AND hlc_timestamp IS NOT NULL AND hlc_timestamp > ?)
              OR ((hlc_timestamp IS NULL OR ? IS NULL) AND ? IS NOT NULL AND waktu_mutasi > ?)
              OR (? IS NOT NULL AND waktu_mutasi > ? AND jenis_mutasi != 'saldo_awal')
            )
          LIMIT 1
          ''',
          <Object?>[
            batchId,
            ...postedIds,
            maxHlc,
            maxHlc,
            maxHlc,
            maxWaktu,
            maxWaktu,
            maxWaktu,
            maxWaktu,
          ],
        );
        if (postMutRows.isNotEmpty) {
          return PembelianReversalEligibility(
            allowed: false,
            blockingReason:
                'Batch ${batch.nomorBatch} sudah memiliki mutasi pasca-posting faktur ini (penjualan/karantina/opname). Gunakan Retur ke PBF per batch atau Stok Opname.',
          );
        }
      } else {
        final postingMetaRows = await executor.rawQuery(
          'SELECT MAX(waktu_mutasi) AS max_waktu FROM mutasi_stok WHERE id IN ($placeholders)',
          postedIds,
        );
        final maxWaktu = postingMetaRows.first['max_waktu'] as String?;
        final postMutRows = await executor.rawQuery(
          '''
          SELECT 1
          FROM mutasi_stok
          WHERE batch_id = ?
            AND id NOT IN ($placeholders)
            AND (? IS NOT NULL AND waktu_mutasi > ?)
          LIMIT 1
          ''',
          <Object?>[batchId, ...postedIds, maxWaktu, maxWaktu],
        );
        if (postMutRows.isNotEmpty) {
          return PembelianReversalEligibility(
            allowed: false,
            blockingReason:
                'Batch ${batch.nomorBatch} sudah memiliki mutasi pasca-posting faktur ini (penjualan/karantina/opname). Gunakan Retur ke PBF per batch atau Stok Opname.',
          );
        }
      }
    }

    return const PembelianReversalEligibility(allowed: true);
  }

  Future<void> _refreshStatusSp(
    DatabaseExecutor executor,
    String suratPesananId,
    String nowIso,
  ) async {
    final rows = await executor.query(
      'surat_pesanan_item',
      where: 'surat_pesanan_id = ?',
      whereArgs: <Object?>[suratPesananId],
    );
    final items = rows.map(SuratPesananItem.fromDbMap).toList();
    late final StatusSp nextStatus;
    if (items.isNotEmpty &&
        items.every((i) => i.qtyDiterimaDasar >= i.qtyPesanDasar)) {
      nextStatus = StatusSp.selesai;
    } else if (items.any((i) => i.qtyDiterimaDasar > 0)) {
      nextStatus = StatusSp.parsial;
    } else {
      nextStatus = StatusSp.dikirim;
    }
    await executor.update(
      'surat_pesanan',
      <String, Object?>{
        'status_sp': nextStatus.dbValue,
        'updated_at': nowIso,
      },
      where: 'id = ?',
      whereArgs: <Object?>[suratPesananId],
    );
  }

  Future<SuratPesananDetail?> _getSuratPesananDetailInExecutor(
    DatabaseExecutor executor,
    String id,
  ) async {
    final spRows = await executor.query(
      'surat_pesanan',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (spRows.isEmpty) return null;
    final sp = SuratPesanan.fromDbMap(spRows.first);
    final supplier = await _getSupplierOrThrow(executor, sp.supplierId);
    final hasV5 = await hasV5SyncSchema(executor);
    final itemRows = await executor.query(
      'surat_pesanan_item',
      where: 'surat_pesanan_id = ?',
      whereArgs: <Object?>[sp.id],
      orderBy: hasV5 ? 'urutan_baris ASC, id ASC' : 'id ASC',
    );
    return SuratPesananDetail(
      suratPesanan: sp,
      supplier: supplier,
      items: itemRows.map(SuratPesananItem.fromDbMap).toList(),
    );
  }

  Future<PembelianDetail?> _getPembelianDetailInExecutor(
    DatabaseExecutor executor,
    String id,
  ) async {
    final pRows = await executor.query(
      'pembelian',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (pRows.isEmpty) return null;
    final pembelian = Pembelian.fromDbMap(pRows.first);
    final supplier = await _getSupplierOrThrow(executor, pembelian.supplierId);
    SuratPesanan? sp;
    if (pembelian.suratPesananId != null) {
      final spRows = await executor.query(
        'surat_pesanan',
        where: 'id = ?',
        whereArgs: <Object?>[pembelian.suratPesananId],
        limit: 1,
      );
      if (spRows.isNotEmpty) {
        sp = SuratPesanan.fromDbMap(spRows.first);
      }
    }
    final hasV5 = await hasV5SyncSchema(executor);
    final itemRows = await executor.query(
      'pembelian_item',
      where: 'pembelian_id = ?',
      whereArgs: <Object?>[pembelian.id],
      orderBy: hasV5 ? 'urutan_baris ASC, id ASC' : 'id ASC',
    );
    return PembelianDetail(
      pembelian: pembelian,
      supplier: supplier,
      suratPesanan: sp,
      items: itemRows.map(PembelianItem.fromDbMap).toList(),
    );
  }

  Future<Supplier> _getSupplierOrThrow(
    DatabaseExecutor executor,
    String supplierId,
  ) async {
    final rows = await executor.query(
      'supplier',
      where: 'id = ?',
      whereArgs: <Object?>[supplierId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException('Supplier tidak ditemukan.');
    }
    return Supplier.fromDbMap(rows.first);
  }

  Future<Obat> _getObatOrThrow(
    DatabaseExecutor executor,
    String obatId,
  ) async {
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

  Future<SatuanObat> _getSatuanOrThrow(
    DatabaseExecutor executor,
    String satuanId,
    String obatId,
  ) async {
    final rows = await executor.query(
      'satuan_obat',
      where: 'id = ? AND obat_id = ?',
      whereArgs: <Object?>[satuanId, obatId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException(
        'Satuan obat tidak ditemukan pada master obat.',
      );
    }
    return SatuanObat.fromDbMap(rows.first);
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

  Future<String> _generateNextDocNumber(
    DatabaseExecutor executor, {
    required String table,
    required String column,
    required String prefix,
    required DateTime date,
  }) async {
    final deviceCode = await getActiveDeviceCode(executor);
    final activePrefix = '$prefix-$deviceCode';
    final yyyymmdd = formatIsoDate(date).replaceAll('-', '');
    final docPrefix = '$activePrefix-$yyyymmdd-';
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

  List<String?> _resolveAndValidateLinkedSpItems({
    required SuratPesananDetail spDetail,
    required List<
        ({
          String? requestedSpItemId,
          String obatId,
          String namaObat,
          int qtyTotalDasar,
        })>
        lines,
  }) {
    final sp = spDetail.suratPesanan;
    final isSpTerkendali = sp.jenisSp != JenisSp.reguler;
    final spItemById = <String, SuratPesananItem>{
      for (final spi in spDetail.items) spi.id: spi,
    };
    final resolvedIds = <String?>[];
    final qtyBaruBySpiId = <String, int>{};

    for (final line in lines) {
      String? spiId;
      final reqId = line.requestedSpItemId?.trim();
      if (reqId != null && reqId.isNotEmpty) {
        final targetSpi = spItemById[reqId];
        if (targetSpi == null || targetSpi.obatId != line.obatId) {
          throw DomainValidationException(
            'Referensi baris item Surat Pesanan tidak valid untuk "${line.namaObat}".',
          );
        }
        spiId = reqId;
      } else {
        final match = spDetail.items.cast<SuratPesananItem?>().firstWhere(
              (spi) => spi!.obatId == line.obatId,
              orElse: () => null,
            );
        if (match != null) {
          spiId = match.id;
        }
      }

      if (isSpTerkendali && spiId == null) {
        throw DomainValidationException(
          'Obat "${line.namaObat}" tidak tercantum pada Surat Pesanan Terkendali ${sp.nomorSp}.',
        );
      }
      resolvedIds.add(spiId);
      if (isSpTerkendali && spiId != null) {
        qtyBaruBySpiId[spiId] =
            (qtyBaruBySpiId[spiId] ?? 0) + line.qtyTotalDasar;
      }
    }

    if (isSpTerkendali) {
      for (final entry in qtyBaruBySpiId.entries) {
        final spi = spItemById[entry.key]!;
        final totalSetelah = spi.qtyDiterimaDasar + entry.value;
        if (totalSetelah > spi.qtyPesanDasar) {
          throw DomainValidationException(
            'Total penerimaan "${spi.namaObatSnapshot}" ($totalSetelah unit dasar) melebihi jumlah pada Surat Pesanan ${sp.nomorSp} (${spi.qtyPesanDasar} unit dasar).',
          );
        }
      }
    }

    return resolvedIds;
  }

  String _prefixForJenisSp(JenisSp jenisSp) {
    switch (jenisSp) {
      case JenisSp.reguler:
        return 'SP-REG';
      case JenisSp.prekursor:
        return 'SP-PRE';
      case JenisSp.oot:
        return 'SP-OOT';
      case JenisSp.psikotropika:
        return 'SP-PSI';
      case JenisSp.narkotika:
        return 'SP-NAR';
    }
  }
}
