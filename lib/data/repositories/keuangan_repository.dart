import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/enums/pembelian_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/keuangan.dart';
import '../../domain/models/pembelian.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/utang_aging_calculator.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'jurnal_repository.dart';
import 'sync_db_helper.dart';

class KeuanganRepository {
  KeuanganRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _jurnalRepository = JurnalRepository(_appDb, uuid: uuid, clock: clock),
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final JurnalRepository _jurnalRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  // =========================================================================
  // 1. BUKU BESAR UTANG PBF
  // =========================================================================

  Future<List<UtangPbfSummary>> listUtangPbf({
    DateTime? tanggalAcuan,
    bool hanyaBelumLunas = false,
  }) async {
    final acuan = tanggalAcuan ?? _clock();
    final rows = await _db.rawQuery('''
      SELECT p.*, s.nama_supplier, sp.nomor_sp
      FROM pembelian p
      JOIN supplier s ON s.id = p.supplier_id
      LEFT JOIN surat_pesanan sp ON sp.id = p.surat_pesanan_id
      WHERE p.status_faktur = 'diposting'
        AND p.metode_pembayaran = 'tempo'
      ORDER BY COALESCE(p.tanggal_jatuh_tempo, p.tanggal_faktur) ASC, p.created_at DESC
    ''');

    final result = <UtangPbfSummary>[];
    for (final row in rows) {
      final summary = await _buildUtangPbfSummary(_db, row, acuan);
      if (hanyaBelumLunas && summary.isLunas) continue;
      result.add(summary);
    }
    return result;
  }

  Future<UtangPbfSummary?> getUtangPbfDetail(
    String pembelianId, {
    DateTime? tanggalAcuan,
  }) async {
    final acuan = tanggalAcuan ?? _clock();
    final rows = await _db.rawQuery('''
      SELECT p.*, s.nama_supplier, sp.nomor_sp
      FROM pembelian p
      JOIN supplier s ON s.id = p.supplier_id
      LEFT JOIN surat_pesanan sp ON sp.id = p.surat_pesanan_id
      WHERE p.id = ?
      LIMIT 1
    ''', <Object?>[pembelianId]);
    if (rows.isEmpty) return null;
    return _buildUtangPbfSummary(_db, rows.first, acuan);
  }

  Future<UtangPbfSummary> _buildUtangPbfSummary(
    DatabaseExecutor executor,
    Map<String, Object?> row,
    DateTime acuan,
  ) async {
    final pb = Pembelian.fromDbMap(row);
    final payRows = await executor.query(
      'pembelian_pembayaran',
      where: 'pembelian_id = ?',
      whereArgs: <Object?>[pb.id],
      orderBy: 'tanggal ASC, created_at ASC',
    );
    final riwayat =
        payRows.map(PembelianPembayaran.fromDbMap).toList(growable: false);

    var totalDibayar = BigInt.zero;
    var totalPotonganRetur = BigInt.zero;
    for (final entry in riwayat) {
      if (entry.jenisEntri == JenisEntriUtangPbf.potonganRetur) {
        totalPotonganRetur += BigInt.from(entry.nominal);
      } else if (entry.jenisEntri == JenisEntriUtangPbf.pembayaran) {
        totalDibayar += BigInt.from(entry.nominal);
      }
    }
    // Kompatibilitas faktur lama yang langsung dilunasi via lunasiPembelian sebelum v7.
    if (riwayat.isEmpty &&
        pb.statusPembayaran == StatusPembayaranPembelian.lunas) {
      totalDibayar = BigInt.from(pb.totalFaktur);
    }

    final sisa = UtangAgingCalculator.hitungSisaUtang(
      totalFaktur: pb.totalFaktur,
      totalDibayar: totalDibayar.toInt(),
      totalPotonganRetur: totalPotonganRetur.toInt(),
    );
    final aging = UtangAgingCalculator.hitungAging(
      tanggalJatuhTempoIso: pb.tanggalJatuhTempo,
      tanggalFakturIso: pb.tanggalFaktur,
      tanggalAcuan: acuan,
    );
    return UtangPbfSummary(
      pembelian: pb,
      namaSupplier: (row['nama_supplier'] as String?) ?? '-',
      nomorSp: row['nomor_sp'] as String?,
      totalDibayar: totalDibayar.toInt(),
      totalPotonganRetur: totalPotonganRetur.toInt(),
      sisaUtang: sisa,
      umurHari: aging.umurHari,
      agingBucket: aging.bucket,
      riwayat: riwayat,
    );
  }

  /// Mencatat cicilan pembayaran utang PBF secara append-only tanpa mengubah nominal faktur.
  Future<UtangPbfSummary> catatPembayaranUtangPbf({
    required String pembelianId,
    required String tanggalInput,
    required int nominal,
    required MetodeBayar metode,
    String? nomorReferensi,
    String? catatan,
    String? apotekerId,
    String? namaApjManual,
  }) async {
    if (nominal <= 0) {
      throw const DomainValidationException(
        'Nominal pembayaran utang PBF harus lebih besar dari 0.',
      );
    }
    final cleanTanggal = tanggalInput.trim();
    try {
      parseStrictIsoDate(cleanTanggal, fieldLabel: 'Tanggal pembayaran');
    } on FormatException catch (e) {
      throw DomainValidationException(e.message);
    }

    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final rows = await txn.rawQuery('''
        SELECT p.*, s.nama_supplier, sp.nomor_sp
        FROM pembelian p
        JOIN supplier s ON s.id = p.supplier_id
        LEFT JOIN surat_pesanan sp ON sp.id = p.surat_pesanan_id
        WHERE p.id = ?
        LIMIT 1
      ''', <Object?>[pembelianId]);
      if (rows.isEmpty) {
        throw const DomainValidationException('Faktur pembelian PBF tidak ditemukan.');
      }
      final summary = await _buildUtangPbfSummary(txn, rows.first, now);
      final pb = summary.pembelian;
      if (pb.statusFaktur != StatusFaktur.diposting) {
        throw DomainValidationException(
          'Pembayaran hanya dapat dicatat pada faktur berstatus Diposting (saat ini: ${pb.statusFaktur.label}).',
        );
      }
      if (pb.metodePembayaran != MetodePembayaranPembelian.tempo) {
        throw const DomainValidationException(
          'Faktur ini menggunakan metode tunai, bukan utang tempo PBF.',
        );
      }
      if (summary.sisaUtang <= 0) {
        throw DomainValidationException(
          'Faktur ${pb.nomorFaktur} sudah lunas.',
        );
      }
      if (nominal > summary.sisaUtang) {
        throw DomainValidationException(
          'Nominal pembayaran ($nominal) melebihi sisa utang faktur (${summary.sisaUtang}). Kelebihan bayar ditolak.',
        );
      }

      Pengguna? aktor;
      if (apotekerId != null) {
        aktor = await loadPenggunaInExecutor(txn, apotekerId);
        if (aktor == null) {
          throw const DomainValidationException('Pengguna tidak ditemukan.');
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.siapkanEtiketStokEntri,
          now: now,
        );
      }
      final namaApj = (namaApjManual ?? aktor?.nama ?? '').trim();
      final state = await getSyncStateInExecutor(txn);
      final entry = PembelianPembayaran(
        id: _uuid.v4(),
        pembelianId: pembelianId,
        jenisEntri: JenisEntriUtangPbf.pembayaran,
        tanggal: cleanTanggal,
        nominal: nominal,
        metode: metode,
        nomorReferensi: nomorReferensi,
        nomorFakturSnapshot: pb.nomorFaktur,
        nomorSpSnapshot: summary.nomorSp,
        namaApjSnapshot: namaApj.isEmpty ? null : namaApj,
        catatan: catatan,
        apotekerId: aktor?.id,
        createdAt: nowUtcIso,
        sourceDeviceId: state?.deviceId ?? 'local',
      );
      await txn.insert('pembelian_pembayaran', entry.toDbMap());

      // Mesin posting Fase 5: pembayaran utang mengurangi kewajiban dan kas
      // pada tanggal pembayaran (tanggal_kas terisi). Legacy pra-v9: lewati.
      if (await hasV9AkuntansiSchema(txn)) {
      await _jurnalRepository.postInTxn(
        txn,
        tipeSumber: 'pembayaran_utang',
        sumberId: entry.id,
        peran: 'utang',
        tanggal: cleanTanggal,
        tanggalKas: cleanTanggal,
        baris: <JurnalBarisInput>[
          JurnalBarisInput(
            kodeAkun: AkunKode.utangPbf,
            debit: nominal,
            memo: 'Pelunasan ${pb.nomorFaktur}',
          ),
          JurnalBarisInput(
            kodeAkun: metode == MetodeBayar.tunai
                ? AkunKode.kas
                : AkunKode.bank,
            kredit: nominal,
            memo: 'Pembayaran ${pb.nomorFaktur}',
          ),
        ],
        keterangan: 'Pembayaran utang ${pb.nomorFaktur}',
        noBukti: nomorReferensi,
        dibuatOleh: aktor?.id,
        now: now,
      );
      }

      final sisaBaru = summary.sisaUtang - nominal;
      if (sisaBaru == 0 &&
          pb.statusPembayaran != StatusPembayaranPembelian.lunas) {
        await txn.update(
          'pembelian',
          <String, Object?>{
            'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
            'tanggal_lunas': cleanTanggal,
            'catatan_pelunasan': (catatan ?? '').trim().isEmpty
                ? 'Lunas lewat cicilan utang PBF'
                : catatan!.trim(),
            'updated_at': nowUtcIso,
          },
          where: 'id = ?',
          whereArgs: <Object?>[pembelianId],
        );
      }

      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'pembayaran_utang_pbf',
        entitas: 'pembelian',
        entitasId: pembelianId,
        aktor: aktor,
        detail: <String, Object?>{
          'nomor_faktur': pb.nomorFaktur,
          'nomor_sp': summary.nomorSp,
          'nominal': nominal,
          'sisa_baru': sisaBaru,
        },
        uuid: _uuid,
      );

      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pembelian_pembayaran',
          aggregateId: entry.id,
          eventType: 'utang_pbf_payment_recorded',
          payload: <String, Object?>{'pembayaran': entry.toDbMap()},
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getUtangPbfDetail(pembelianId, tanggalAcuan: now))!;
  }

  /// Mencatat potongan retur PBF secara append-only tanpa mengedit nominal faktur asli.
  Future<UtangPbfSummary> catatPotonganReturUtangPbf({
    required String pembelianId,
    required String tanggalInput,
    required int nominal,
    required String nomorBaRetur,
    required String namaApj,
    String? catatan,
    String? apotekerId,
  }) async {
    if (nominal <= 0) {
      throw const DomainValidationException(
        'Nominal potongan retur PBF harus lebih besar dari 0.',
      );
    }
    if (nomorBaRetur.trim().isEmpty) {
      throw const DomainValidationException(
        'Nomor Berita Acara / dokumen serah terima retur PBF wajib diisi (PerBPOM 5/2026 butir 2.91).',
      );
    }
    if (namaApj.trim().isEmpty) {
      throw const DomainValidationException(
        'Nama APJ wajib dicatat pada potongan retur PBF.',
      );
    }
    final cleanTanggal = tanggalInput.trim();
    try {
      parseStrictIsoDate(cleanTanggal, fieldLabel: 'Tanggal potongan retur');
    } on FormatException catch (e) {
      throw DomainValidationException(e.message);
    }

    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final rows = await txn.rawQuery('''
        SELECT p.*, s.nama_supplier, sp.nomor_sp
        FROM pembelian p
        JOIN supplier s ON s.id = p.supplier_id
        LEFT JOIN surat_pesanan sp ON sp.id = p.surat_pesanan_id
        WHERE p.id = ?
        LIMIT 1
      ''', <Object?>[pembelianId]);
      if (rows.isEmpty) {
        throw const DomainValidationException('Faktur pembelian PBF tidak ditemukan.');
      }
      final summary = await _buildUtangPbfSummary(txn, rows.first, now);
      final pb = summary.pembelian;
      if (pb.statusFaktur != StatusFaktur.diposting) {
        throw const DomainValidationException(
          'Potongan retur hanya berlaku untuk faktur berstatus Diposting.',
        );
      }
      if (nominal > summary.sisaUtang) {
        throw DomainValidationException(
          'Nominal potongan retur ($nominal) melebihi sisa utang faktur (${summary.sisaUtang}).',
        );
      }

      Pengguna? aktor;
      if (apotekerId != null) {
        aktor = await loadPenggunaInExecutor(txn, apotekerId);
        if (aktor == null) {
          throw const DomainValidationException('Pengguna tidak ditemukan.');
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.siapkanEtiketStokEntri,
          now: now,
        );
      }

      final state = await getSyncStateInExecutor(txn);
      final entry = PembelianPembayaran(
        id: _uuid.v4(),
        pembelianId: pembelianId,
        jenisEntri: JenisEntriUtangPbf.potonganRetur,
        tanggal: cleanTanggal,
        nominal: nominal,
        metode: MetodeBayar.transfer,
        nomorReferensi: nomorBaRetur.trim(),
        nomorFakturSnapshot: pb.nomorFaktur,
        nomorSpSnapshot: summary.nomorSp,
        nomorBaRetur: nomorBaRetur.trim(),
        namaApjSnapshot: namaApj.trim(),
        catatan: catatan,
        apotekerId: aktor?.id,
        createdAt: nowUtcIso,
        sourceDeviceId: state?.deviceId ?? 'local',
      );
      await txn.insert('pembelian_pembayaran', entry.toDbMap());

      // Mesin posting Fase 5: potongan retur PBF mengurangi utang dan
      // persediaan (barang dikembalikan ke PBF), bukan pendapatan.
      if (await hasV9AkuntansiSchema(txn)) {
      await _jurnalRepository.postInTxn(
        txn,
        tipeSumber: 'potongan_retur_pbf',
        sumberId: entry.id,
        peran: 'potongan',
        tanggal: cleanTanggal,
        baris: <JurnalBarisInput>[
          JurnalBarisInput(
            kodeAkun: AkunKode.utangPbf,
            debit: nominal,
            memo: 'Potongan retur ${pb.nomorFaktur}',
          ),
          JurnalBarisInput(
            kodeAkun: AkunKode.persediaan,
            kredit: nominal,
            memo: 'Persediaan dikembalikan ${pb.nomorFaktur}',
          ),
        ],
        keterangan: 'Potongan retur PBF ${pb.nomorFaktur} (BA ${nomorBaRetur.trim()})',
        noBukti: nomorBaRetur.trim(),
        dibuatOleh: aktor?.id,
        now: now,
      );
      }

      final sisaBaru = summary.sisaUtang - nominal;
      if (sisaBaru == 0 &&
          pb.statusPembayaran != StatusPembayaranPembelian.lunas) {
        await txn.update(
          'pembelian',
          <String, Object?>{
            'status_pembayaran': StatusPembayaranPembelian.lunas.dbValue,
            'tanggal_lunas': cleanTanggal,
            'catatan_pelunasan': 'Lunas setelah potongan retur ${nomorBaRetur.trim()}',
            'updated_at': nowUtcIso,
          },
          where: 'id = ?',
          whereArgs: <Object?>[pembelianId],
        );
      }

      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'potongan_retur_utang_pbf',
        entitas: 'pembelian',
        entitasId: pembelianId,
        aktor: aktor,
        detail: <String, Object?>{
          'nomor_faktur': pb.nomorFaktur,
          'nomor_sp': summary.nomorSp,
          'nomor_ba_retur': nomorBaRetur.trim(),
          'nama_apj': namaApj.trim(),
          'nominal': nominal,
          'sisa_baru': sisaBaru,
        },
        uuid: _uuid,
      );

      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pembelian_pembayaran',
          aggregateId: entry.id,
          eventType: 'utang_pbf_payment_recorded',
          payload: <String, Object?>{'pembayaran': entry.toDbMap()},
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getUtangPbfDetail(pembelianId, tanggalAcuan: now))!;
  }

  // =========================================================================
  // 2. BUKU BESAR PIUTANG PELANGGAN (KHUSUS PASIEN)
  // =========================================================================

  Future<List<PiutangDetail>> listPiutang({StatusPiutang? statusFilter}) async {
    final rows = await _db.rawQuery('''
      SELECT p.*, t.nomor_nota
      FROM piutang p
      JOIN transaksi t ON t.id = p.transaksi_id
      ${statusFilter != null ? 'WHERE p.status = ?' : ''}
      ORDER BY p.status ASC, p.jatuh_tempo ASC, p.created_at DESC
    ''', statusFilter != null ? <Object?>[statusFilter.dbValue] : null);

    final list = <PiutangDetail>[];
    for (final row in rows) {
      list.add(await _buildPiutangDetail(_db, row));
    }
    return list;
  }

  Future<PiutangDetail?> getPiutangDetail(String piutangId) async {
    final rows = await _db.rawQuery('''
      SELECT p.*, t.nomor_nota
      FROM piutang p
      JOIN transaksi t ON t.id = p.transaksi_id
      WHERE p.id = ?
      LIMIT 1
    ''', <Object?>[piutangId]);
    if (rows.isEmpty) return null;
    return _buildPiutangDetail(_db, rows.first);
  }

  Future<PiutangDetail> _buildPiutangDetail(
    DatabaseExecutor executor,
    Map<String, Object?> row,
  ) async {
    final piutang = Piutang.fromDbMap(row);
    final payRows = await executor.query(
      'piutang_pembayaran',
      where: 'piutang_id = ?',
      whereArgs: <Object?>[piutang.id],
      orderBy: 'tanggal ASC, created_at ASC',
    );
    final riwayat =
        payRows.map(PiutangPembayaran.fromDbMap).toList(growable: false);
    var dibayar = BigInt.zero;
    for (final p in riwayat) {
      dibayar += BigInt.from(p.nominal);
    }
    return PiutangDetail(
      piutang: piutang,
      nomorNota: (row['nomor_nota'] as String?) ?? '-',
      totalDibayar: dibayar.toInt(),
      riwayat: riwayat,
    );
  }

  Future<PiutangDetail> buatPiutangDariTransaksi({
    required String transaksiId,
    required String namaDebitur,
    required String noHpDebitur,
    required String alamatDebitur,
    required String jatuhTempoInput,
    String? apotekerId,
    String? catatan,
  }) async {
    if (namaDebitur.trim().isEmpty) {
      throw const DomainValidationException(
        'Nama pasien debitur wajib diisi untuk pencatatan piutang.',
      );
    }
    if (noHpDebitur.trim().isEmpty) {
      throw const DomainValidationException(
        'Nomor HP pasien debitur wajib diisi.',
      );
    }
    if (alamatDebitur.trim().isEmpty) {
      throw const DomainValidationException(
        'Alamat pasien debitur wajib diisi.',
      );
    }
    final cleanJt = jatuhTempoInput.trim();
    DateTime jtDate;
    try {
      jtDate = parseStrictIsoDate(cleanJt, fieldLabel: 'Tanggal jatuh tempo');
    } on FormatException catch (e) {
      throw DomainValidationException(e.message);
    }

    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();

    final createdId = await runWithDocNumberRetry<String>(
      docColumnName: 'nomor_piutang',
      () async {
        final piutangId = _uuid.v4();
        await _db.transaction((txn) async {
          final trxRows = await txn.query(
            'transaksi',
            where: 'id = ?',
            whereArgs: <Object?>[transaksiId],
            limit: 1,
          );
          if (trxRows.isEmpty) {
            throw const DomainValidationException(
              'Transaksi penjualan tidak ditemukan.',
            );
          }
          final trxRow = trxRows.first;
          final statusTrx = trxRow['status_transaksi'] as String;
          final statusValid =
              statusTrx == StatusTransaksi.selesai.dbValue ||
                  statusTrx == StatusTransaksi.returSebagian.dbValue;
          if (!statusValid) {
            throw DomainValidationException(
              'Piutang hanya dapat dibuat dari transaksi Selesai atau Retur Sebagian (status saat ini: $statusTrx).',
            );
          }
          final totalBayar = trxRow['total_bayar'] as int;
          if (totalBayar <= 0) {
            throw const DomainValidationException(
              'Total transaksi harus lebih besar dari Rp 0 untuk dibuat piutang.',
            );
          }
          final metodeTrx = MetodeBayar.fromDb(trxRow['metode_bayar'] as String);
          if (metodeTrx != MetodeBayar.tempo) {
            throw const DomainValidationException(
              'Piutang hanya dapat dibuat dari transaksi bermetode Tempo. '
              'Transaksi tunai/transfer/QRIS dianggap sudah lunas dan tidak dapat dijadikan piutang.',
            );
          }
          final sisaTagihan = (trxRow['sisa_piutang'] as int?) ?? totalBayar;
          if (sisaTagihan <= 0) {
            throw const DomainValidationException(
              'Transaksi Tempo ini tidak memiliki sisa tagihan sehingga tidak dapat dijadikan piutang.',
            );
          }
          if (await _hasOpenPiutangRecovery(txn, transaksiId)) {
            throw const DomainValidationException(
              'Piutang nota ini masih dalam pemulihan sinkronisasi. '
              'Periksa Rekonsiliasi sebelum membuat tagihan baru.',
            );
          }
          final waktuTrx = (trxRow['waktu_transaksi'] as String).split(' ').first;
          final trxDate = DateTime.tryParse(waktuTrx) ?? now;
          final trxDay = DateTime(trxDate.year, trxDate.month, trxDate.day);
          if (jtDate.isBefore(trxDay)) {
            throw const DomainValidationException(
              'Tanggal jatuh tempo piutang tidak boleh lebih awal dari tanggal transaksi.',
            );
          }

          final dup = await txn.query(
            'piutang',
            where: 'transaksi_id = ?',
            whereArgs: <Object?>[transaksiId],
            limit: 1,
          );
          if (dup.isNotEmpty) {
            throw const DomainValidationException(
              'Transaksi ini sudah tercatat dalam buku besar piutang.',
            );
          }

          // Pastikan transaksi obat keras/NPP memiliki kepatuhan penyerahan saat transaksi terjadi.
          final kerasItems = await txn.rawQuery('''
            SELECT golongan_obat_snapshot, jenis_sp_snapshot, is_owa_snapshot
            FROM transaksi_item
            WHERE transaksi_id = ?
          ''', <Object?>[transaksiId]);
          final hasKerasWajibResep = kerasItems.any((r) {
            final gol = GolonganObat.fromDb(r['golongan_obat_snapshot'] as String);
            final sp = JenisSp.fromDb(r['jenis_sp_snapshot'] as String);
            final isOwa = ((r['is_owa_snapshot'] as int?) ?? 0) == 1;
            return RbacEvaluator.requiresPharmacistAndPrescription(
              golonganObat: gol,
              jenisSp: sp,
              wajibResep: gol.defaultWajibResep,
              isOwa: isOwa,
            );
          });
          if (hasKerasWajibResep) {
            final infoRows = await txn.query(
              'transaksi_info_farmasi',
              where: 'transaksi_id = ?',
              whereArgs: <Object?>[transaksiId],
              limit: 1,
            );
            final resepId = trxRow['resep_id'] as String?;
            final hasResepInfo = resepId != null ||
                (infoRows.isNotEmpty &&
                    ((infoRows.first['no_resep'] as String?) ?? '')
                        .trim()
                        .isNotEmpty);
            if (!hasResepInfo) {
              throw const DomainValidationException(
                'Transaksi obat keras/NPP wajib memiliki resep sah saat penyerahan sebelum dicatat sebagai piutang.',
              );
            }
          }

          Pengguna? aktor;
          if (apotekerId != null) {
            aktor = await loadPenggunaInExecutor(txn, apotekerId);
            if (aktor == null) {
              throw const DomainValidationException(
                'Petugas pembuat piutang tidak ditemukan.',
              );
            }
          }
          final rbacActive = await hasActivePenggunaInExecutor(txn);
          if (rbacActive) {
            if (aktor == null) {
              throw const AuthorizationException(
                'Piutang wajib dibuat oleh APJ atau Apoteker Pendamping. Pilih petugas pembuat piutang terlebih dahulu.',
              );
            }
            RbacEvaluator.assertAllowed(
              aktor: aktor,
              aksi: AksiRbac.buatPiutang,
              now: now,
            );
          }
          final state = await getSyncStateInExecutor(txn);
          final nomorPiutang = await generateNextFase4DocNumber(
            txn,
            table: 'piutang',
            column: 'nomor_piutang',
            prefix: 'PTG',
            date: now,
          );

          final piutang = Piutang(
            id: piutangId,
            nomorPiutang: nomorPiutang,
            transaksiId: transaksiId,
            namaDebitur: namaDebitur,
            noHpDebitur: noHpDebitur,
            alamatDebitur: alamatDebitur,
            totalPiutang: sisaTagihan,
            sisaPiutang: sisaTagihan,
            returOffsetAwal: totalBayar - sisaTagihan,
            tanggalPiutang: formatIsoDateOnly(trxDay),
            jatuhTempo: cleanJt,
            status: StatusPiutang.aktif,
            apotekerId: aktor?.id,
            dibuatOleh: aktor?.peran,
            catatan: catatan,
            createdAt: nowUtcIso,
            updatedAt: nowUtcIso,
            sourceDeviceId: state?.deviceId ?? 'local',
          );
          await txn.insert('piutang', piutang.toDbMap());

          await insertAuditApotekInTxn(
            txn,
            now: now,
            aksi: 'piutang_dibuat',
            entitas: 'piutang',
            entitasId: piutangId,
            aktor: aktor,
            detail: <String, Object?>{
              'nomor_piutang': nomorPiutang,
              'transaksi_id': transaksiId,
              'total_piutang': sisaTagihan,
            },
            uuid: _uuid,
          );

          if (await hasV5SyncSchema(txn)) {
            await enqueueOutboxEvent(
              txn,
              aggregateType: 'piutang',
              aggregateId: piutangId,
              eventType: 'piutang_created',
              payload: <String, Object?>{'piutang': piutang.toDbMap()},
              now: now,
              uuid: _uuid,
            );
          }
        });
        return piutangId;
      },
    );

    return (await getPiutangDetail(createdId))!;
  }

  Future<bool> _hasOpenPiutangRecovery(
    Transaction txn,
    String transaksiId,
  ) async {
    if (!await hasV5SyncSchema(txn)) return false;
    final conflicts = await txn.rawQuery('''
      SELECT k.detail_json
      FROM sync_konflik k JOIN sync_applied_events e ON e.event_id = k.entitas_id
      WHERE k.tipe_konflik = 'jurnal_beracun' AND k.status = 'terbuka'
        AND e.event_type IN ('piutang_created', 'piutang_payment_recorded',
          'transaksi_voided', 'retur_penjualan_created')
        AND k.detail_json IS NOT NULL
    ''');
    for (final row in conflicts) {
      try {
        final detail = jsonDecode(row['detail_json'] as String);
        if (detail is Map && detail['transaksi_id'] == transaksiId) return true;
      } on FormatException {
        continue;
      }
    }
    return false;
  }

  /// Mencatat pembayaran sebagian/pelunasan piutang secara append-only; menolak overpay.
  Future<PiutangDetail> catatPembayaranPiutang({
    required String piutangId,
    required String tanggalInput,
    required int nominal,
    required MetodeBayar metode,
    String? nomorReferensi,
    String? catatan,
    String? kasirId,
    String? shiftId,
  }) async {
    if (nominal <= 0) {
      throw const DomainValidationException(
        'Nominal pembayaran piutang harus lebih besar dari 0.',
      );
    }
    final cleanTanggal = tanggalInput.trim();
    try {
      parseStrictIsoDate(cleanTanggal, fieldLabel: 'Tanggal pembayaran piutang');
    } on FormatException catch (e) {
      throw DomainValidationException(e.message);
    }

    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'piutang',
        where: 'id = ?',
        whereArgs: <Object?>[piutangId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Piutang pelanggan tidak ditemukan.');
      }
      final piutang = Piutang.fromDbMap(rows.first);
      if (piutang.status != StatusPiutang.aktif) {
        throw DomainValidationException(
          'Piutang ${piutang.nomorPiutang} berstatus ${piutang.status.label} dan tidak dapat menerima pembayaran baru.',
        );
      }

      // Sisa piutang tersimpan adalah sumber kebenaran: dipelihara oleh
      // pelunasan, pemotongan retur Tempo, dan penerapan sinkronisasi.
      final sisaAktual = piutang.sisaPiutang;
      if (sisaAktual <= 0) {
        throw DomainValidationException(
          'Piutang ${piutang.nomorPiutang} sudah lunas.',
        );
      }
      if (nominal > sisaAktual) {
        throw DomainValidationException(
          'Nominal pembayaran ($nominal) melebihi sisa piutang ($sisaAktual). Overpay ditolak.',
        );
      }

      Pengguna? kasir;
      if (kasirId != null) {
        kasir = await loadPenggunaInExecutor(txn, kasirId);
        if (kasir == null) {
          throw const DomainValidationException('Kasir tidak ditemukan.');
        }
        RbacEvaluator.assertAllowed(
          aktor: kasir,
          aksi: AksiRbac.jualObtBebasDanBayar,
          now: now,
        );
      }

      final state = await getSyncStateInExecutor(txn);
      final payment = PiutangPembayaran(
        id: _uuid.v4(),
        piutangId: piutangId,
        tanggal: cleanTanggal,
        nominal: nominal,
        metode: metode,
        nomorReferensi: nomorReferensi,
        catatan: catatan,
        kasirId: kasir?.id,
        diterimaOleh: kasir?.peran,
        shiftId: shiftId,
        createdAt: nowUtcIso,
        sourceDeviceId: state?.deviceId ?? 'local',
      );
      await txn.insert('piutang_pembayaran', payment.toDbMap());

      // Mesin posting Fase 5: pelunasan piutang memindahkan piutang ke
      // kas/bank pada tanggal pembayaran. Legacy pra-v9: lewati.
      if (await hasV9AkuntansiSchema(txn)) {
      await _jurnalRepository.postInTxn(
        txn,
        tipeSumber: 'pelunasan_piutang',
        sumberId: payment.id,
        peran: 'piutang',
        tanggal: cleanTanggal,
        tanggalKas: cleanTanggal,
        baris: <JurnalBarisInput>[
          JurnalBarisInput(
            kodeAkun: metode == MetodeBayar.tunai
                ? AkunKode.kas
                : AkunKode.bank,
            debit: nominal,
            memo: 'Pelunasan ${piutang.nomorPiutang}',
          ),
          JurnalBarisInput(
            kodeAkun: AkunKode.piutang,
            kredit: nominal,
            memo: 'Piutang ${piutang.nomorPiutang}',
          ),
        ],
        keterangan: 'Pelunasan piutang ${piutang.nomorPiutang}',
        noBukti: nomorReferensi,
        dibuatOleh: kasirId,
        now: now,
      );
      }

      final sisaBaru = sisaAktual - nominal;
      final statusBaru =
          sisaBaru == 0 ? StatusPiutang.lunas : StatusPiutang.aktif;
      await txn.update(
        'piutang',
        <String, Object?>{
          'sisa_piutang': sisaBaru,
          'status': statusBaru.dbValue,
          'updated_at': nowUtcIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[piutangId],
      );
      await txn.update(
        'transaksi',
        <String, Object?>{
          'sisa_piutang': sisaBaru,
          'status_bayar': StatusBayar.hitung(
            statusTransaksi: await _statusTransaksiInExecutor(
              txn,
              piutang.transaksiId,
            ),
            metodeBayar: MetodeBayar.tempo,
            sisaPiutang: sisaBaru,
          ).dbValue,
        },
        where: 'id = ?',
        whereArgs: <Object?>[piutang.transaksiId],
      );

      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'pembayaran_piutang',
        entitas: 'piutang',
        entitasId: piutangId,
        aktor: kasir,
        detail: <String, Object?>{
          'nomor_piutang': piutang.nomorPiutang,
          'nominal': nominal,
          'sisa_baru': sisaBaru,
          'status_baru': statusBaru.dbValue,
        },
        uuid: _uuid,
      );

      if (await hasV5SyncSchema(txn)) {
        // Perangkat asal perlu bukti bahwa cicilan ini meneruskan tagihan yang sama.
        final aliases = await txn.query(
          'sync_id_alias',
          columns: ['alias_id'],
          where: "entity_type = 'piutang' AND canonical_id = ?",
          whereArgs: [piutangId],
          orderBy: 'alias_id',
        );
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'piutang_pembayaran',
          aggregateId: payment.id,
          eventType: 'piutang_payment_recorded',
          payload: <String, Object?>{
            'pembayaran': payment.toDbMap(),
            if (piutang.sourceDeviceId == state?.deviceId && aliases.isNotEmpty)
              'piutang_asal_ids': aliases.map((row) => row['alias_id']).toList(),
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getPiutangDetail(piutangId))!;
  }

  Future<StatusTransaksi> _statusTransaksiInExecutor(
    DatabaseExecutor executor,
    String transaksiId,
  ) async {
    final rows = await executor.query(
      'transaksi',
      columns: <String>['status_transaksi'],
      where: 'id = ?',
      whereArgs: <Object?>[transaksiId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException(
        'Transaksi asal piutang tidak ditemukan.',
      );
    }
    return StatusTransaksi.fromDb(rows.first['status_transaksi'] as String);
  }
}
