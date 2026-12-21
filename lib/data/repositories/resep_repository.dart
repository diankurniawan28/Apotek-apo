import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'pengguna_repository.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/resep.dart';
import '../../domain/utils/alert_evaluator.dart';
import '../../domain/utils/bud_calculator.dart';
import '../../domain/utils/fefo_allocator.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'mutasi_stok_writer.dart';
import 'sync_db_helper.dart';

class ResepRepository {
  ResepRepository(
    this._appDb, {
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  static final _marker = RegExp(r'\n?\[RSP:v1:([a-f0-9-]{36})\]$');

  static String catatanPetugas(String? text) =>
      (text ?? '').replaceFirst(_marker, '');

  static Future<String> _versi(DatabaseExecutor db, Resep resep, String note) async {
    final row = resep.toDbMap();
    const kolom = [
      'id', 'nomor_resep', 'nomor_urut_golongan', 'golongan_arsip', 'tanggal_resep',
      'waktu_terima', 'jenis_resep', 'nama_pasien', 'usia_tahun', 'jenis_kelamin',
      'berat_badan_gram', 'alamat_pasien', 'no_hp_pasien', 'nama_dokter', 'sip_dokter',
      'alamat_dokter', 'telp_dokter', 'paraf_dokter_ada', 'jumlah_iter_dokter',
      'resep_asli_tersimpan', 'tuslah_embalase', 'catatan', 'created_at',
    ];
    final header = {for (final k in kolom) k: k == 'catatan' ? note : row[k]};
    final items = await db.rawQuery('''
      SELECT id, urutan_baris, obat_id, satuan_id, qty_input, qty_dasar,
             signa, aturan_pakai, is_racikan
      FROM resep_item WHERE resep_id = ? ORDER BY urutan_baris, id
    ''', [resep.id]);
    return sha256.convert(utf8.encode(jsonEncode([header, items]))).toString();
  }

  static Future<String?> _audit(DatabaseExecutor db, Resep resep) async {
    final id = _marker.firstMatch(resep.catatan ?? '')?.group(1);
    if (id == null) return null;
    final rows = await db.rawQuery('''
      SELECT detail_json FROM audit_apotek
      WHERE id = ? AND entitas = 'resep' AND entitas_id = ?
        AND aksi = 'konfirmasi_rsp' AND aktor_id IS NOT NULL
        AND aktor_peran IN ('apj','apoteker_pendamping') AND waktu <> ''
    ''', [id, resep.id]);
    return rows.isEmpty ? null : rows.single['detail_json'] as String?;
  }

  Future<String> catatanForm(Resep resep) async =>
      await _audit(_db, resep) == null ? resep.catatan ?? '' : catatanPetugas(resep.catatan);

  static Future<String?> _siklus(DatabaseExecutor db, String id) async {
    final rows = await db.rawQuery('''
      SELECT id FROM audit_apotek
      WHERE entitas = 'resep' AND entitas_id = ?
        AND aksi IN ('skrining_resep_ditangguhkan', 'penyelesaian_konflik_rsp')
      ORDER BY id
    ''', [id]);
    if (rows.isEmpty) return null;
    return sha256.convert(utf8.encode(jsonEncode([for (final row in rows) row['id']]))).toString();
  }

  static Future<bool> buktiValid(DatabaseExecutor db, Resep resep) async {
    if (await konflikResepAktif(db, resep.id) != null) return false;
    final audit = await _audit(db, resep);
    if (audit == null) return false;
    try {
      final data = jsonDecode(audit);
      if (data is! Map || data['siklus_rsp'] != await _siklus(db, resep.id)) {
        return false;
      }
      if (resep.status == StatusResep.ditangguhkan && data['setelah_tunda'] != true) {
        return false;
      }
      return data['nomor'] == resep.nomorResep &&
          data['versi'] == await _versi(db, resep, catatanPetugas(resep.catatan));
    } on FormatException {
      return false;
    }
  }

  Future<bool> sudahDicatat(Resep resep) => buktiValid(_db, resep);

  static Future<void> wajibBukti(DatabaseExecutor db, Resep resep) async {
    if (!await buktiValid(db, resep)) {
      throw const DomainValidationException(
        'Perlu konfirmasi RSP. Minta apoteker memeriksa penanda dan isi resep.',
      );
    }
  }

  Future<String?> alasanTahan(Resep resep) => _alasanTahan(_db, resep);

  Future<String?> _alasanTahan(DatabaseExecutor db, Resep resep) async {
    if (resep.status == StatusResep.diserahkan || resep.status == StatusResep.dibatalkan) {
      return null;
    }
    final pernah = await db.rawQuery('''
      SELECT 1 FROM transaksi WHERE resep_id = ?
      UNION ALL SELECT 1 FROM audit_apotek WHERE entitas_id = ?
      AND aksi = 'penyerahan_resep' LIMIT 1
    ''', [resep.id, resep.id]);
    if (pernah.isNotEmpty) {
      return 'Sudah ada riwayat penyerahan. Minta apoteker memeriksa nota dan resep asli.';
    }
    final tutup = await db.rawQuery('''
      SELECT 1 FROM sync_konflik WHERE id LIKE 'rsp:%' AND entitas_id = ?
      UNION ALL SELECT 1 FROM audit_apotek WHERE entitas_id = ?
      AND aksi = 'penyelesaian_konflik_rsp' LIMIT 1
    ''', [resep.id, resep.id]);
    if (tutup.isNotEmpty) {
      return 'Belum ada bukti keselarasan isi dan status serah. Menutup konflik hanya '
          'memilih isi lokal. Minta apoteker memeriksa resep asli dan riwayat pengambilan di kedua perangkat.';
    }
    final asal = resep.sourceDeviceId;
    if (asal != null && asal.trim().isNotEmpty && asal != 'local' &&
        (await getSyncStateInExecutor(db))?.deviceId == asal) {
      final lokal = await db.query('asal_resep_lokal',
          where: 'resep_id = ? AND perangkat = ? AND instalasi = ?',
          whereArgs: [resep.id, asal, _appDb.instalasiResep]);
      if (lokal.isNotEmpty) {
        if (_appDb.hakSerahTersedia(resep.id)) return null;
        return 'Tidak ada hak serah aktif. Jangan ulangi pembayaran atau penyerahan. '
            'Minta apoteker memeriksa riwayat pengambilan dan nota asli.';
      }
    }
    return 'Tidak ada hak serah di instalasi ini. Gunakan perangkat pembuat yang '
        'terverifikasi. Jika asal tidak jelas, minta apoteker memeriksa resep asli dan riwayat pengambilan.';
  }

  Future<void> periksaSerah(DatabaseExecutor db, Map<String, Object?> row,
      String? versiDiperiksa) async {
    final resep = Resep.fromDbMap(row);
    await wajibBukti(db, resep);
    final alasan = await _alasanTahan(db, resep);
    if (alasan != null) throw DomainValidationException(alasan);
    await _periksaLayar(db, row, versiDiperiksa ?? '');
  }

  static String _waktuRevisi(DateTime now, Resep lama) {
    final t = DateTime.parse(lama.updatedAt).toUtc();
    return (now.isAfter(t) ? now.toUtc() : t.add(const Duration(microseconds: 1)))
        .toIso8601String();
  }

  static Future<String?> _dasarResep(Transaction txn, Map<String, Object?> row) async {
    if (!const {'draft', 'ditangguhkan', 'terskrin'}.contains(row['status'])) return null;
    return versiResepLokal(txn, row);
  }

  Future<String?> konflikRsp(Resep resep) async {
    final tiket = await konflikResepAktif(_db, resep.id);
    if (tiket == null) return null;
    final row = (await _db.query('resep', where: 'id = ?', whereArgs: [resep.id])).single;
    if (row['updated_at'] != resep.updatedAt) {
      throw const DomainValidationException('Resep berubah. Buka kembali detail resep.');
    }
    return _tokenKonflik(_db, row, tiket);
  }

  static Future<String> _tokenKonflik(DatabaseExecutor db, Map<String, Object?> row,
      Map<String, Object?> tiket) async =>
      jsonEncode([tiket['id'], tiket['detail_json'], await versiResepLokal(db, row)]);

  static Future<String> _versiLayar(DatabaseExecutor db, Map<String, Object?> row,
      List<Map<String, Object?>> items) async {
    final bukti = await _audit(db, Resep.fromDbMap(row));
    final konflik = await konflikResepAktif(db, row['id'] as String);
    final data = [
      versiDraf(row, items), bukti, await _siklus(db, row['id'] as String),
      konflik?['id'], konflik?['detail_json'],
    ];
    return sha256.convert(utf8.encode(jsonEncode(data))).toString();
  }

  static Future<void> _periksaLayar(DatabaseExecutor txn, Map<String, Object?> row,
      String versiDiperiksa) async {
    final items = await txn.query('resep_item', where: 'resep_id = ?',
        whereArgs: [row['id']], orderBy: 'urutan_baris, id');
    if (versiDiperiksa != await _versiLayar(txn, row, items)) {
      throw const DomainValidationException(
        'Resep berubah. Muat ulang dan cocokkan kembali dengan resep asli.',
      );
    }
  }

  Future<void> konfirmasiRsp({
    required String versiDiperiksa,
    required String resepId,
    required String nomorPenanda,
    required String apotekerId,
    required String pin,
    String? konfirmasiKonflik,
    String? alasanKonflik,
  }) async {
    final user = await PenggunaRepository(_appDb, clock: _clock)
        .verifikasiPin(penggunaId: apotekerId, pin: pin);
    await _db.transaction((txn) async {
      final now = _clock();
      final aktor = await loadPenggunaInExecutor(txn, apotekerId);
      if (aktor == null || aktor.pinHash != user.pinHash || !aktor.peran.isApoteker) {
        throw const DomainValidationException('Verifikasi ulang akun apoteker.');
      }
      RbacEvaluator.assertAllowed(
        aktor: aktor, aksi: AksiRbac.skriningDanSerahObatKeras, now: now,
      );
      final rows = await txn.query('resep', where: 'id = ?', whereArgs: [resepId]);
      if (rows.isEmpty) throw const DomainValidationException('Resep tidak ditemukan.');
      await _periksaLayar(txn, rows.single, versiDiperiksa);
      final resep = Resep.fromDbMap(rows.single);
      if (resep.status == StatusResep.diserahkan || resep.status == StatusResep.dibatalkan ||
          nomorPenanda.trim().isEmpty || nomorPenanda.trim() != resep.nomorResep) {
        throw const DomainValidationException('Resep sudah final atau RSP tidak cocok.');
      }
      final tiket = await konflikResepAktif(txn, resepId);
      final note = await _audit(txn, resep) == null
          ? resep.catatan ?? '' : catatanPetugas(resep.catatan);
      if (tiket != null) {
        final alasan = alasanKonflik?.trim() ?? '';
        if (alasan.isEmpty || konfirmasiKonflik != await _tokenKonflik(txn, rows.single, tiket)) {
          throw const DomainValidationException('Konflik resep. Periksa ulang kedua perangkat.');
        }
        final revisi = _waktuRevisi(now, resep);
        final bukti = await insertAuditApotekInTxn(
          txn, now: now, aksi: 'penyelesaian_konflik_rsp', entitas: 'resep',
          entitasId: resepId, aktor: aktor, uuid: _uuid,
          detail: {'tiket': tiket['id'], 'alasan': alasan, 'pilihan': 'lokal',
              'versi': await _versi(txn, resep, note),
              'baris': await txn.query('resep_item', columns: ['id', 'qty_input'],
                  where: 'resep_id = ?', whereArgs: [resepId])},
        );
        if (bukti == null) throw const DomainValidationException('Audit konflik RSP gagal.');
        await txn.update('sync_konflik', {
          'status': 'selesai', 'diselesaikan_pada': now.toIso8601String(),
          'diselesaikan_oleh': aktor.id, 'alasan_rekonsiliasi': alasan,
        }, where: 'id = ?', whereArgs: [tiket['id']]);
        await txn.update('resep', {
          'status': 'ditangguhkan', 'catatan': note, 'updated_at': revisi,
          'waktu_skrining': revisi, 'apoteker_skrining_id': aktor.id,
        }, where: 'id = ?', whereArgs: [resepId]);
        return;
      } else if (konfirmasiKonflik != null) {
        throw const DomainValidationException('Muat ulang resep sebelum konfirmasi.');
      } else if (await buktiValid(txn, resep)) {
        return;
      }
      final audit = await insertAuditApotekInTxn(
        txn, now: now, aksi: 'konfirmasi_rsp', entitas: 'resep',
        entitasId: resepId, aktor: aktor, uuid: _uuid,
        detail: {
          'nomor': resep.nomorResep, 'versi': await _versi(txn, resep, note),
          'siklus_rsp': await _siklus(txn, resepId),
          'setelah_tunda': resep.status == StatusResep.ditangguhkan,
        },
      );
      if (audit == null) throw const DomainValidationException('Audit RSP gagal.');
      await txn.update('resep', {
        'catatan': [if (note.isNotEmpty) note, '[RSP:v1:${audit.id}]'].join('\n'),
        'updated_at': _waktuRevisi(now, resep),
      }, where: 'id = ?', whereArgs: [resepId]);
      await wajibBukti(txn, Resep.fromDbMap((await txn.query(
        'resep', where: 'id = ?', whereArgs: [resepId],
      )).single));
      await _kirimResep(txn, resepId, now, dasar: await _dasarResep(txn, rows.single));
    });
  }

  Future<void> _kirimResep(Transaction txn, String resepId, DateTime now,
      {String? dasar}) async {
    if (await hasV5SyncSchema(txn)) {
      final refreshedResep = (await txn.query(
        'resep',
        where: 'id = ?',
        whereArgs: <Object?>[resepId],
        limit: 1,
      ))
          .single;
      final itemRows = await txn.query(
        'resep_item',
        where: 'resep_id = ?',
        whereArgs: <Object?>[resepId],
        orderBy: 'urutan_baris ASC',
      );
      final komRows = await txn.query(
        'resep_komunikasi',
        where: 'resep_id = ?',
        whereArgs: <Object?>[resepId],
      );
      await enqueueOutboxEvent(
        txn,
        aggregateType: 'resep',
        aggregateId: resepId,
        eventType: 'resep_synced',
        payload: <String, Object?>{
          if (refreshedResep['status'] == 'terskrin' && dasar != null)
            'dasar_skrining': dasar,
          if (const {'draft', 'ditangguhkan'}.contains(refreshedResep['status'])) ...{
            'dasar_draf': dasar,
            'versi_draf': versiDraf(refreshedResep, itemRows),
          },
          'resep': Map<String, Object?>.from(refreshedResep),
          'items': itemRows.map(Map<String, Object?>.from).toList(),
          'komunikasi_list': komRows.map(Map<String, Object?>.from).toList(),
        },
        now: now,
        uuid: _uuid,
      );
    }
  }

  Future<int> jumlahSenama(Resep resep) async {
    final rows = await _db.rawQuery('''
      SELECT COUNT(*) AS jumlah FROM resep
      WHERE LOWER(TRIM(nama_pasien)) = LOWER(TRIM(?))
        AND (tanggal_resep = ? OR (? = 1 AND status = ?))
    ''', [
      resep.namaPasien,
      resep.tanggalResep,
      resep.status == StatusResep.terskrin ? 1 : 0,
      StatusResep.terskrin.dbValue,
    ]);
    return rows.single['jumlah'] as int;
  }

  Future<Map<String, int>> jumlahSenamaPerResep() async {
    final rows = await _db.rawQuery('''
      WITH daftar AS (
        SELECT id, LOWER(TRIM(nama_pasien)) AS nama, tanggal_resep,
               status = ? AS terskrin FROM resep
      ), harian AS (
        SELECT nama, tanggal_resep, COUNT(*) AS jumlah, SUM(terskrin) AS aktif
        FROM daftar GROUP BY nama, tanggal_resep
      ), semua AS (
        SELECT nama, SUM(aktif) AS aktif FROM harian GROUP BY nama
      )
      SELECT d.id, h.jumlah + CASE WHEN d.terskrin THEN s.aktif - h.aktif ELSE 0 END AS jumlah
      FROM daftar d
      JOIN harian h USING (nama, tanggal_resep)
      JOIN semua s USING (nama)
      WHERE h.jumlah > 1 OR (d.terskrin AND s.aktif > 1)
    ''', [StatusResep.terskrin.dbValue]);
    return {for (final row in rows) row['id'] as String: row['jumlah'] as int};
  }

  Future<List<Resep>> listResep({
    StatusResep? statusFilter,
    GolonganArsipResep? golonganFilter,
    String? query,
    String? tanggalFilter,
  }) async {
    final whereParts = <String>[];
    final args = <Object?>[];
    if (statusFilter != null) {
      whereParts.add('status = ?');
      args.add(statusFilter.dbValue);
    }
    if (golonganFilter != null) {
      whereParts.add('golongan_arsip = ?');
      args.add(golonganFilter.dbValue);
    }
    if (tanggalFilter != null && tanggalFilter.trim().isNotEmpty) {
      whereParts.add('tanggal_resep = ?');
      args.add(tanggalFilter.trim());
    }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim().toLowerCase()}%';
      whereParts.add(
        '(LOWER(nomor_resep) LIKE ? OR LOWER(nama_pasien) LIKE ? OR LOWER(nama_dokter) LIKE ?)',
      );
      args.addAll(<Object?>[like, like, like]);
    }
    final rows = await _db.query(
      'resep',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'waktu_terima DESC, created_at DESC',
    );
    return rows.map(Resep.fromDbMap).toList(growable: false);
  }

  Future<ResepDetail?> getResepDetail(String resepId) async {
    final rows = await _db.query(
      'resep',
      where: 'id = ?',
      whereArgs: <Object?>[resepId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final resep = Resep.fromDbMap(rows.first);
    final itemRows = await _db.rawQuery('''
      SELECT ri.*, o.nama_obat, s.nama_satuan
      FROM resep_item ri
      JOIN obat o ON o.id = ri.obat_id
      JOIN satuan_obat s ON s.id = ri.satuan_id
      WHERE ri.resep_id = ?
      ORDER BY ri.urutan_baris ASC, ri.created_at ASC
    ''', <Object?>[resepId]);

    final items = <ResepItemDetail>[];
    for (final row in itemRows) {
      final item = ResepItem.fromDbMap(row);
      final racRows = await _db.query(
        'racikan',
        where: 'resep_item_id = ?',
        whereArgs: <Object?>[item.id],
        limit: 1,
      );
      Racikan? racikan;
      var bahanList = const <RacikanBahan>[];
      if (racRows.isNotEmpty) {
        racikan = Racikan.fromDbMap(racRows.first);
        final bahanRows = await _db.query(
          'racikan_bahan',
          where: 'racikan_id = ?',
          whereArgs: <Object?>[racikan.id],
          orderBy: 'urutan_baris ASC',
        );
        bahanList = bahanRows.map(RacikanBahan.fromDbMap).toList(growable: false);
      }
      items.add(
        ResepItemDetail(
          item: item,
          namaObat: row['nama_obat'] as String,
          namaSatuan: row['nama_satuan'] as String,
          racikan: racikan,
          bahanList: bahanList,
        ),
      );
    }

    final komRows = await _db.query(
      'resep_komunikasi',
      where: 'resep_id = ?',
      whereArgs: <Object?>[resepId],
      orderBy: 'waktu DESC, created_at DESC',
    );
    final salRows = await _db.query(
      'salinan_resep',
      where: 'resep_id = ?',
      whereArgs: <Object?>[resepId],
      orderBy: 'waktu_dibuat DESC, created_at DESC',
    );
    Pengguna? apoteker;
    if (resep.apotekerSkriningId != null) {
      apoteker = await loadPenggunaInExecutor(_db, resep.apotekerSkriningId!);
    }

    return ResepDetail(
      versiDiperiksa: await _versiLayar(_db, rows.single, [
        for (final item in itemRows)
          Map<String, Object?>.from(item)..remove('nama_obat')..remove('nama_satuan'),
      ]),
      resep: resep,
      items: items,
      komunikasiList:
          komRows.map(ResepKomunikasi.fromDbMap).toList(growable: false),
      salinanList: salRows.map(SalinanResep.fromDbMap).toList(growable: false),
      namaApotekerSkrining: apoteker?.nama,
      sipaApotekerSkrining: apoteker?.nomorSipa,
    );
  }

  /// Membuat atau memperbarui draft resep.
  /// `tanggalResepInput` wajib diisi manual (YYYY-MM-DD) dan tidak boleh tanggal masa depan.
  Future<ResepDetail> simpanDraftResep({
    String? resepId,
    required String tanggalResepInput,
    required JenisResep jenisResep,
    required String namaPasien,
    int? usiaTahun,
    String? jenisKelamin,
    int? beratBadanGram,
    String? alamatPasien,
    String? noHpPasien,
    required String namaDokter,
    String? sipDokter,
    String? alamatDokter,
    String? telpDokter,
    bool parafDokterAda = false,
    int jumlahIterDokter = 0,
    bool resepAsliTersimpan = true,
    int tuslahEmbalase = 0,
    String? catatan,
    required List<ResepItemInput> items,
    String? aktorId,
  }) async {
    final cleanTanggal = tanggalResepInput.trim();
    if (cleanTanggal.isEmpty) {
      throw const DomainValidationException(
        'Tanggal resep wajib diisi manual sesuai tulisan resep dokter.',
      );
    }
    final now = _clock();
    DateTime parsedTanggal;
    try {
      parsedTanggal = parseStrictIsoDate(
        cleanTanggal,
        fieldLabel: 'Tanggal resep',
      );
    } on FormatException catch (e) {
      throw DomainValidationException(e.message);
    }
    final today = DateTime(now.year, now.month, now.day);
    if (parsedTanggal.isAfter(today)) {
      throw const DomainValidationException(
        'Tanggal resep tidak boleh melebihi tanggal hari ini (tanggal masa depan ditolak).',
      );
    }

    if (namaPasien.trim().isEmpty) {
      throw const DomainValidationException('Nama pasien wajib diisi.');
    }
    if (namaDokter.trim().isEmpty) {
      throw const DomainValidationException('Nama dokter penulis resep wajib diisi.');
    }
    if (usiaTahun != null && usiaTahun < 0) {
      throw const DomainValidationException('Usia pasien tidak boleh negatif.');
    }
    if (beratBadanGram != null && beratBadanGram <= 0) {
      throw const DomainValidationException(
        'Berat badan pasien (gram) harus lebih besar dari 0.',
      );
    }
    if (jumlahIterDokter < 0) {
      throw const DomainValidationException('Jumlah iter dokter tidak boleh negatif.');
    }
    if (tuslahEmbalase < 0) {
      throw const DomainValidationException(
        'Tuslah / embalase tidak boleh negatif.',
      );
    }
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Minimal satu item obat wajib dimasukkan ke resep.',
      );
    }

    final savedId = await runWithDocNumberRetry<String>(
      docColumnName: 'nomor_resep',
      () async {
        final targetId = resepId ?? _uuid.v4();
        final nowUtcIso = now.toUtc().toIso8601String();
        final waktuTerima = formatWaktuMutasi(now);

        await _db.transaction((txn) async {
          Pengguna? aktor;
          if (aktorId != null) {
            aktor = await loadPenggunaInExecutor(txn, aktorId);
            if (aktor == null) {
              throw const DomainValidationException(
                'Pengguna tidak ditemukan.',
              );
            }
            RbacEvaluator.assertAllowed(
              aktor: aktor,
              aksi: AksiRbac.siapkanEtiketStokEntri,
              now: now,
            );
          }

          final state = await getSyncStateInExecutor(txn);
          final localDevice = state?.deviceId;
          if (localDevice == null || localDevice.trim().isEmpty || localDevice == 'local') {
            throw const DomainValidationException('Identitas perangkat belum tersedia.');
          }

          var golonganArsip = GolonganArsipResep.reguler;
          final resolvedItems = <ResepItem>[];
          for (var i = 0; i < items.length; i++) {
            final input = items[i];
            if (input.qtyInput <= 0) {
              throw const DomainValidationException(
                'Jumlah obat pada item resep harus lebih besar dari 0.',
              );
            }
            final obatRows = await txn.query(
              'obat',
              where: 'id = ?',
              whereArgs: <Object?>[input.obatId],
              limit: 1,
            );
            if (obatRows.isEmpty) {
              throw const DomainValidationException(
                'Obat pada item resep tidak ditemukan di master obat.',
              );
            }
            final obat = Obat.fromDbMap(obatRows.first);
            final satRows = await txn.query(
              'satuan_obat',
              where: 'id = ? AND obat_id = ?',
              whereArgs: <Object?>[input.satuanId, input.obatId],
              limit: 1,
            );
            if (satRows.isEmpty) {
              throw const DomainValidationException(
                'Satuan obat tidak valid untuk item resep.',
              );
            }
            final satuan = SatuanObat.fromDbMap(satRows.first);

            final itemGol = _golonganArsipForObat(obat);
            if (itemGol.priority > golonganArsip.priority) {
              golonganArsip = itemGol;
            }

            resolvedItems.add(
              ResepItem(
                id: _uuid.v4(),
                resepId: targetId,
                obatId: obat.id,
                satuanId: satuan.id,
                qtyInput: input.qtyInput,
                qtyDasar: input.qtyInput * satuan.faktorKeDasar,
                aturanPakai: input.aturanPakai,
                signa: input.signa,
                isRacikan: input.isRacikan,
                urutanBaris: i + 1,
                createdAt: nowUtcIso,
                sourceDeviceId: localDevice,
              ),
            );
          }

          String? dasar;
          if (resepId != null) {
            final existingRows = await txn.query(
              'resep',
              where: 'id = ?',
              whereArgs: <Object?>[resepId],
              limit: 1,
            );
            if (existingRows.isEmpty) {
              throw const DomainValidationException('Resep tidak ditemukan.');
            }
            final existing = Resep.fromDbMap(existingRows.first);
            if (existing.status != StatusResep.draft &&
                existing.status != StatusResep.ditangguhkan) {
              throw DomainValidationException(
                'Resep berstatus ${existing.status.label} tidak dapat diubah kembali.',
              );
            }
            final terpakai = await txn.rawQuery('''
              SELECT 1 FROM resep_item i LEFT JOIN racikan r ON r.resep_item_id = i.id
              WHERE i.resep_id = ? AND (r.id IS NOT NULL OR i.qty_disiapkan_dasar > 0
                  OR i.qty_diserahkan_dasar > 0) LIMIT 1
            ''', [resepId]);
            if (terpakai.isNotEmpty) {
              throw const DomainValidationException('Riwayat racikan atau penyerahan tidak boleh diganti.');
            }
            final pernahDikirim = existingRows.single['synced_at'] != null ||
                (await txn.query('sync_outbox', columns: ['id'],
                    where: "event_type = 'resep_synced' AND aggregate_id = ?",
                    whereArgs: [resepId], limit: 1)).isNotEmpty;
            if (pernahDikirim) dasar = await _dasarResep(txn, existingRows.single);
            final updated = Resep(
              id: existing.id,
              nomorResep: existing.nomorResep,
              nomorUrutGolongan: existing.nomorUrutGolongan,
              golonganArsip: golonganArsip,
              tanggalResep: cleanTanggal,
              waktuTerima: existing.waktuTerima,
              jenisResep: jenisResep,
              status: existing.status,
              namaPasien: namaPasien,
              usiaTahun: usiaTahun,
              jenisKelamin: jenisKelamin,
              beratBadanGram: beratBadanGram,
              alamatPasien: alamatPasien,
              noHpPasien: noHpPasien,
              namaDokter: namaDokter,
              sipDokter: sipDokter,
              alamatDokter: alamatDokter,
              telpDokter: telpDokter,
              parafDokterAda: parafDokterAda,
              jumlahIterDokter: jumlahIterDokter,
              resepAsliTersimpan: resepAsliTersimpan,
              skriningAdministratif: existing.skriningAdministratif,
              skriningFarmasetik: existing.skriningFarmasetik,
              skriningKlinis: existing.skriningKlinis,
              catatanAdministratif: existing.catatanAdministratif,
              catatanFarmasetik: existing.catatanFarmasetik,
              catatanKlinis: existing.catatanKlinis,
              apotekerSkriningId: existing.apotekerSkriningId,
              waktuSkrining: existing.waktuSkrining,
              tuslahEmbalase: tuslahEmbalase,
              catatan: catatan,
              createdAt: existing.createdAt,
              updatedAt: _waktuRevisi(now, existing),
              sourceDeviceId: existing.sourceDeviceId,
            );
            await txn.update(
              'resep',
              updated.toDbMap(),
              where: 'id = ?',
              whereArgs: <Object?>[existing.id],
            );
            await txn.delete(
              'resep_item',
              where: 'resep_id = ?',
              whereArgs: <Object?>[existing.id],
            );
          } else {
            final nomorResep = await generateNextFase4DocNumber(
              txn,
              table: 'resep',
              column: 'nomor_resep',
              prefix: 'RSP',
              date: now,
            );
            final maxUrutRows = await txn.rawQuery(
              'SELECT COALESCE(MAX(nomor_urut_golongan), 0) AS m FROM resep WHERE golongan_arsip = ?',
              <Object?>[golonganArsip.dbValue],
            );
            final nextUrut = ((maxUrutRows.first['m'] as int?) ?? 0) + 1;

            final created = Resep(
              id: targetId,
              nomorResep: nomorResep,
              nomorUrutGolongan: nextUrut,
              golonganArsip: golonganArsip,
              tanggalResep: cleanTanggal,
              waktuTerima: waktuTerima,
              jenisResep: jenisResep,
              status: StatusResep.draft,
              namaPasien: namaPasien,
              usiaTahun: usiaTahun,
              jenisKelamin: jenisKelamin,
              beratBadanGram: beratBadanGram,
              alamatPasien: alamatPasien,
              noHpPasien: noHpPasien,
              namaDokter: namaDokter,
              sipDokter: sipDokter,
              alamatDokter: alamatDokter,
              telpDokter: telpDokter,
              parafDokterAda: parafDokterAda,
              jumlahIterDokter: jumlahIterDokter,
              resepAsliTersimpan: resepAsliTersimpan,
              tuslahEmbalase: tuslahEmbalase,
              catatan: catatan,
              createdAt: nowUtcIso,
              updatedAt: nowUtcIso,
              sourceDeviceId: localDevice,
            );
            await txn.insert('resep', created.toDbMap());
            _appDb.buatHakSerah(targetId);
            await txn.insert('asal_resep_lokal', {
              'resep_id': targetId, 'perangkat': localDevice,
              'instalasi': _appDb.instalasiResep,
            });
          }

          for (final item in resolvedItems) {
            await txn.insert('resep_item', item.toDbMap());
          }
          if (dasar != null) {
            await _kirimResep(txn, targetId, now, dasar: dasar);
          }
        });
        return targetId;
      },
    );

    return (await getResepDetail(savedId))!;
  }

  Future<ResepKomunikasi> catatKomunikasiDokter({
    required String resepId,
    required KanalKomunikasiDokter kanal,
    required String lawanBicara,
    required String hasil,
    required String apotekerId,
  }) async {
    if (lawanBicara.trim().isEmpty) {
      throw const DomainValidationException(
        'Nama lawan bicara (dokter/perwakilan) wajib diisi pada log komunikasi.',
      );
    }
    if (hasil.trim().isEmpty) {
      throw const DomainValidationException(
        'Hasil komunikasi dengan dokter wajib diisi.',
      );
    }

    final now = _clock();
    final id = _uuid.v4();
    late ResepKomunikasi saved;

    await _db.transaction((txn) async {
      final apoteker = await loadPenggunaInExecutor(txn, apotekerId);
      if (apoteker == null) {
        throw const DomainValidationException('Akun Apoteker tidak ditemukan.');
      }
      RbacEvaluator.assertAllowed(
        aktor: apoteker,
        aksi: AksiRbac.skriningDanSerahObatKeras,
        now: now,
      );

      final resepRows = await txn.query(
        'resep',
        where: 'id = ?',
        whereArgs: <Object?>[resepId],
        limit: 1,
      );
      if (resepRows.isEmpty) {
        throw const DomainValidationException('Resep tidak ditemukan.');
      }
      final resep = Resep.fromDbMap(resepRows.first);
      final state = await getSyncStateInExecutor(txn);

      saved = ResepKomunikasi(
        id: id,
        resepId: resepId,
        waktu: formatWaktuMutasi(now),
        kanal: kanal,
        lawanBicara: lawanBicara,
        hasil: hasil,
        apotekerId: apoteker.id,
        createdAt: now.toUtc().toIso8601String(),
        sourceDeviceId: state?.deviceId ?? 'local',
      );
      await txn.insert('resep_komunikasi', saved.toDbMap());

      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'komunikasi_dokter_resep',
        entitas: 'resep',
        entitasId: resepId,
        aktor: apoteker,
        detail: <String, Object?>{
          'nomor_resep': resep.nomorResep,
          'kanal': kanal.dbValue,
          'lawan_bicara': lawanBicara.trim(),
        },
        uuid: _uuid,
      );

      if (resep.status != StatusResep.draft && await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'resep_komunikasi',
          aggregateId: saved.id,
          eventType: 'resep_komunikasi_recorded',
          payload: <String, Object?>{'komunikasi': saved.toDbMap()},
          now: now,
          uuid: _uuid,
        );
      }
    });

    return saved;
  }

  /// Menyimpan hasil skrining 3 aspek (administratif, farmasetik, klinis).
  /// Status `terskrin` WAJIB:
  /// - Aktor berwenang (APJ / Apoteker Pendamping ber-SIPA aktif),
  /// - Ketiga aspek != `belum`,
  /// - Setiap aspek `tidak_sesuai` wajib catatan + minimal 1 log komunikasi dokter.
  Future<ResepDetail> simpanSkriningResep({
    required String versiDiperiksa,
    required String resepId,
    required StatusSkrining administratif,
    required StatusSkrining farmasetik,
    required StatusSkrining klinis,
    String? catatanAdministratif,
    String? catatanFarmasetik,
    String? catatanKlinis,
    required StatusResep statusTujuan,
    required String apotekerId,
    String? alasanBatal,
    String? pinBatal,
  }) async {
    if (statusTujuan != StatusResep.terskrin &&
        statusTujuan != StatusResep.ditangguhkan &&
        statusTujuan != StatusResep.dibatalkan) {
      throw const DomainValidationException(
        'Status hasil skrining hanya boleh terskrin, ditangguhkan, atau dibatalkan.',
      );
    }

    if (administratif == StatusSkrining.tidakSesuai &&
        (catatanAdministratif ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Catatan skrining administratif wajib diisi bila status Tidak Sesuai.',
      );
    }
    if (farmasetik == StatusSkrining.tidakSesuai &&
        (catatanFarmasetik ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Catatan skrining farmasetik wajib diisi bila status Tidak Sesuai.',
      );
    }
    if (klinis == StatusSkrining.tidakSesuai &&
        (catatanKlinis ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Catatan skrining klinis wajib diisi bila status Tidak Sesuai.',
      );
    }

    final batal = statusTujuan == StatusResep.dibatalkan;
    if (batal && ((alasanBatal ?? '').trim().isEmpty || (pinBatal ?? '').isEmpty)) {
      throw const DomainValidationException('Isi alasan pembatalan dan PIN apoteker.');
    }
    final pemeriksa = batal
        ? await PenggunaRepository(_appDb, clock: _clock)
            .verifikasiPin(penggunaId: apotekerId, pin: pinBatal!)
        : null;
    final now = _clock();
    final waktuSkrining = formatWaktuMutasi(now);

    await _db.transaction((txn) async {
      final apoteker = await loadPenggunaInExecutor(txn, apotekerId);
      if (apoteker == null || (batal && apoteker.pinHash != pemeriksa?.pinHash)) {
        throw const DomainValidationException('Akun Apoteker tidak ditemukan.');
      }
      RbacEvaluator.assertAllowed(
        aktor: apoteker,
        aksi: AksiRbac.skriningDanSerahObatKeras,
        now: now,
      );

      final rows = await txn.query(
        'resep',
        where: 'id = ?',
        whereArgs: <Object?>[resepId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw const DomainValidationException('Resep tidak ditemukan.');
      }
      await _periksaLayar(txn, rows.single, versiDiperiksa);
      final existing = Resep.fromDbMap(rows.first);
      if (await konflikResepAktif(txn, resepId) != null) {
        throw const DomainValidationException('Konflik resep. Perlu konfirmasi RSP oleh apoteker.');
      }
      final dasar = await _dasarResep(txn, rows.first);
      if (existing.status == StatusResep.diserahkan ||
          existing.status == StatusResep.dibatalkan) {
        throw DomainValidationException(
          'Resep berstatus ${existing.status.label} bersifat final dan tidak dapat diskrining ulang.',
        );
      }

      if (statusTujuan == StatusResep.terskrin) {
        if (administratif == StatusSkrining.belum ||
            farmasetik == StatusSkrining.belum ||
            klinis == StatusSkrining.belum) {
          throw const DomainValidationException(
            'Ketiga aspek skrining (administratif, farmasetik, klinis) wajib diisi sebelum resep menjadi Terskrin.',
          );
        }
        final adaTidakSesuai = administratif == StatusSkrining.tidakSesuai ||
            farmasetik == StatusSkrining.tidakSesuai ||
            klinis == StatusSkrining.tidakSesuai;
        if (adaTidakSesuai) {
          final komRows = await txn.rawQuery(
            'SELECT COUNT(*) AS cnt FROM resep_komunikasi WHERE resep_id = ?',
            <Object?>[resepId],
          );
          final komCount = (komRows.first['cnt'] as int?) ?? 0;
          if (komCount == 0) {
            throw const DomainValidationException(
              'Ditemukan ketidaksesuaian pada skrining. Apoteker wajib menghubungi dokter dan mencatat Log Komunikasi Dokter sebelum resep berstatus Terskrin.',
            );
          }
        }
      }

      if (statusTujuan == StatusResep.terskrin) {
        await wajibBukti(txn, existing);
      }
      await txn.update(
        'resep',
        <String, Object?>{
          'catatan': statusTujuan == StatusResep.ditangguhkan && await _audit(txn, existing) != null
              ? catatanPetugas(existing.catatan) : existing.catatan,
          'status': statusTujuan.dbValue,
          if (batal) 'alasan': alasanBatal!.trim(),
          'skrining_administratif': administratif.dbValue,
          'skrining_farmasetik': farmasetik.dbValue,
          'skrining_klinis': klinis.dbValue,
          'catatan_administratif': _trimOrNull(catatanAdministratif),
          'catatan_farmasetik': _trimOrNull(catatanFarmasetik),
          'catatan_klinis': _trimOrNull(catatanKlinis),
          'apoteker_skrining_id': apoteker.id,
          'waktu_skrining': waktuSkrining,
          'updated_at': _waktuRevisi(now, existing),
        },
        where: 'id = ?',
        whereArgs: <Object?>[resepId],
      );

      final audit = await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'skrining_resep_${statusTujuan.dbValue}',
        entitas: 'resep',
        entitasId: resepId,
        aktor: apoteker,
        detail: <String, Object?>{
          'nomor_resep': existing.nomorResep,
          'administratif': administratif.dbValue,
          'farmasetik': farmasetik.dbValue,
          'klinis': klinis.dbValue,
          'status': statusTujuan.dbValue,
          if (batal) 'alasan': alasanBatal!.trim(),
          if (statusTujuan == StatusResep.ditangguhkan) ...{
            'revisi': _waktuRevisi(now, existing),
            'alasan': [catatanAdministratif, catatanFarmasetik, catatanKlinis],
          },
        },
        uuid: _uuid,
      );

      if (batal && audit == null) {
        throw const DomainValidationException('Pembatalan gagal dicatat dalam audit.');
      }
      await _kirimResep(txn, resepId, now, dasar: dasar);
    });

    return (await getResepDetail(resepId))!;
  }

  /// Mencatat peracikan untuk satu item racikan pada resep terskrin.
  /// Mengurangi stok bahan secara FEFO lewat `mutasi_stok` (`pemakaian_racikan`) append-only,
  /// memblokir bentuk steril, dan menghitung BUD terpendek.
  Future<Racikan> catatPeracikan({
    String? versiDiperiksa,
    required String resepId,
    required String resepItemId,
    required BentukRacikan bentuk,
    SubtipeCairanRacikan? subtipeCairan,
    bool? isTopikal,
    bool? isObatLuarAtauSuntik,
    required int jumlahSediaan,
    required String satuanSediaan,
    int? bobotPerSediaanMg,
    required String aturanPakai,
    int? batasProduksiAwalHari,
    String? caraSimpanOverride,
    bool edukasiHabiskan = false,
    List<RacikanBahanInput>? bahanInputs,
    required String aktorId,
  }) async {
    if (bentuk == BentukRacikan.steril) {
      throw const DomainValidationException(
        'Ditolak: Sediaan steril membutuhkan fasilitas aseptik (PerBPOM 5/2026 butir 2.53) dan tidak diizinkan di apotek ini.',
      );
    }
    if (jumlahSediaan <= 0) {
      throw const DomainValidationException(
        'Jumlah sediaan racikan harus lebih besar dari 0.',
      );
    }
    if (satuanSediaan.trim().isEmpty) {
      throw const DomainValidationException(
        'Satuan sediaan racikan (mis. Bungkus/Kapsul/Pot/Botol) wajib diisi.',
      );
    }
    if (aturanPakai.trim().isEmpty) {
      throw const DomainValidationException(
        'Aturan pakai racikan wajib diisi untuk etiket.',
      );
    }
    if (bobotPerSediaanMg != null && bobotPerSediaanMg <= 0) {
      throw const DomainValidationException(
        'Bobot per sediaan (mg) harus lebih besar dari 0.',
      );
    }

    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();
    final waktuPeracik = formatWaktuMutasi(now);
    final racikanId = _uuid.v4();

    await _db.transaction((txn) async {
      final aktor = await loadPenggunaInExecutor(txn, aktorId);
      if (aktor == null) {
        throw const DomainValidationException('Petugas peracik tidak ditemukan.');
      }
      RbacEvaluator.assertAllowed(
        aktor: aktor,
        aksi: AksiRbac.siapkanEtiketStokEntri,
        now: now,
      );

      final resepRows = await txn.query(
        'resep',
        where: 'id = ?',
        whereArgs: <Object?>[resepId],
        limit: 1,
      );
      if (resepRows.isEmpty) {
        throw const DomainValidationException('Resep tidak ditemukan.');
      }
      final resep = Resep.fromDbMap(resepRows.first);
      if (resep.status != StatusResep.terskrin) {
        throw DomainValidationException(
          'Peracikan hanya dapat dilakukan pada resep berstatus Terskrin (status saat ini: ${resep.status.label}).',
        );
      }

      await periksaSerah(txn, resepRows.first, versiDiperiksa);
      final itemRows = await txn.query(
        'resep_item',
        where: 'id = ? AND resep_id = ?',
        whereArgs: <Object?>[resepItemId, resepId],
        limit: 1,
      );
      if (itemRows.isEmpty) {
        throw const DomainValidationException('Item resep tidak ditemukan.');
      }
      final resepItem = ResepItem.fromDbMap(itemRows.first);
      if (!resepItem.isRacikan) {
        throw const DomainValidationException(
          'Item resep ini tidak ditandai sebagai item racikan.',
        );
      }

      final existingRac = await txn.query(
        'racikan',
        where: 'resep_item_id = ?',
        whereArgs: <Object?>[resepItemId],
        limit: 1,
      );
      if (existingRac.isNotEmpty) {
        throw const DomainValidationException(
          'Item resep ini sudah memiliki catatan peracikan.',
        );
      }

      final effectiveBahan = (bahanInputs != null && bahanInputs.isNotEmpty)
          ? bahanInputs
          : <RacikanBahanInput>[
              RacikanBahanInput(
                obatId: resepItem.obatId,
                qtyDasar: resepItem.qtyDasar,
              ),
            ];

      final hasV5 = await hasV5SyncSchema(txn);
      final state = await getSyncStateInExecutor(txn);
      final localDevice = state?.deviceId ?? 'local';

      DateTime? earliestBatchEd;
      final createdMutasiMaps = <Map<String, Object?>>[];
      final touchedBatchesById = <String, Map<String, Object?>>{};
      final bahanRowsToInsert = <RacikanBahan>[];
      String? lastHlc;
      var urutan = 0;

      // Alokasi FEFO untuk setiap bahan penyusun racikan.
      for (final bahan in effectiveBahan) {
        if (bahan.qtyDasar <= 0) {
          throw const DomainValidationException(
            'Qty bahan racikan harus lebih besar dari 0.',
          );
        }
        final obatRows = await txn.query(
          'obat',
          where: 'id = ?',
          whereArgs: <Object?>[bahan.obatId],
          limit: 1,
        );
        if (obatRows.isEmpty) {
          throw const DomainValidationException(
            'Bahan obat penyusun racikan tidak ditemukan.',
          );
        }
        final obat = Obat.fromDbMap(obatRows.first);
        if (!obat.isAktif) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" sedang diarsipkan dan tidak dapat dipakai meracik.',
          );
        }
        await assertCompanionAllowedForControlledObat(
          txn,
          obat: obat,
          actionLabel: 'Peracikan bahan terkendali',
        );

        final summaries = await _fetchBatchSummariesForFefo(txn, obat.id, now);
        final preview = previewFefoAllocation(
          batches: summaries,
          qtyDasarDiminta: bahan.qtyDasar,
          hariIni: now,
        );
        if (!preview.cukup) {
          throw InsufficientStockException(
            'Stok layak jual "${obat.namaObat}" tidak mencukupi untuk racikan '
            '(butuh ${bahan.qtyDasar} ${obat.satuanDasar}, tersedia ${preview.totalTersediaLayakJual}).',
          );
        }

        final saldoObatRows = await txn.rawQuery(
          'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS s FROM mutasi_stok WHERE obat_id = ?',
          <Object?>[obat.id],
        );
        var runningObatSaldo = (saldoObatRows.first['s'] as int?) ?? 0;

        for (final alloc in preview.items) {
          if (alloc.saldoSesudah < 0) {
            throw InsufficientStockException(
              'Saldo batch ${alloc.batchSummary.batch.nomorBatch} tidak boleh negatif saat peracikan.',
            );
          }
          final edDate = parseIsoDateUtc(alloc.batchSummary.batch.tanggalEd);
          if (earliestBatchEd == null || edDate.isBefore(earliestBatchEd)) {
            earliestBatchEd = edDate;
          }

          runningObatSaldo -= alloc.qtyDasarDiambil;
          final hlcMeta = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          lastHlc = hlcMeta?.hlc ?? lastHlc;

          final mutasiId = _uuid.v4();
          final mutasi = MutasiStok(
            id: mutasiId,
            waktuMutasi: waktuPeracik,
            obatId: obat.id,
            batchId: alloc.batchSummary.batch.id,
            nomorBatchSnapshot: alloc.batchSummary.batch.nomorBatch,
            tanggalEdSnapshot: alloc.batchSummary.batch.tanggalEd,
            jenisMutasi: JenisMutasi.pemakaianRacikan,
            qtyMasuk: 0,
            qtyKeluar: alloc.qtyDasarDiambil,
            efekStokAktif: -alloc.qtyDasarDiambil,
            efekStokKarantina: 0,
            satuanInput: obat.satuanDasar,
            qtyInput: alloc.qtyDasarDiambil,
            faktorKonversiInput: 1,
            hargaSatuanDasar: alloc.batchSummary.batch.hargaBeliSatuanDasar,
            saldoAkhirBatch: alloc.saldoSesudah,
            saldoAkhirObat: runningObatSaldo < 0 ? 0 : runningObatSaldo,
            jenisRef: 'racikan',
            noDokumenRef: resep.nomorResep,
            sumberAtauTujuan: 'Racikan ${resep.namaPasien}',
            petugas: aktor.nama,
            catatan: 'Pemakaian bahan racikan $racikanId (${bentuk.label})',
            sourceDeviceId: hlcMeta?.deviceId ?? localDevice,
            hlcTimestamp: hlcMeta?.hlc,
          );
          final mutasiMap = await insertMutasiStok(
            txn,
            mutasi,
            includeV5: hasV5,
          );
          createdMutasiMaps.add(mutasiMap);
          touchedBatchesById[alloc.batchSummary.batch.id] =
              alloc.batchSummary.batch.toDbMap();

          urutan++;
          bahanRowsToInsert.add(
            RacikanBahan(
              id: _uuid.v4(),
              racikanId: racikanId,
              obatId: obat.id,
              batchId: alloc.batchSummary.batch.id,
              qtyDasar: alloc.qtyDasarDiambil,
              mutasiId: mutasiId,
              urutanBaris: urutan,
              createdAt: nowUtcIso,
              sourceDeviceId: localDevice,
            ),
          );
        }
      }

      final budResult = BudCalculator.hitung(
        bentuk: bentuk,
        subtipeCairan: subtipeCairan,
        tanggalRacik: now,
        batasProduksiAwalHari: batasProduksiAwalHari,
        isObatLuarAtauSuntik: isObatLuarAtauSuntik,
        earliestBatchEd: earliestBatchEd,
      );

      final caraSimpan = (caraSimpanOverride ?? '').trim().isNotEmpty
          ? caraSimpanOverride!.trim()
          : budResult.caraSimpanDefault;

      final racikan = Racikan(
        id: racikanId,
        resepItemId: resepItemId,
        bentuk: bentuk,
        subtipeCairan: subtipeCairan,
        isTopikal: isTopikal ?? bentuk.isTopikalDefault,
        isObatLuarAtauSuntik:
            isObatLuarAtauSuntik ?? bentuk.isTopikalDefault,
        jumlahSediaan: jumlahSediaan,
        satuanSediaan: satuanSediaan,
        bobotPerSediaanMg: bobotPerSediaanMg,
        aturanPakai: aturanPakai,
        budHari: budResult.budHari,
        budTanggal: budResult.budTanggalIso,
        dasarBud: budResult.dasarBud,
        caraSimpan: caraSimpan,
        warnaEtiket: budResult.warnaEtiketOtomatis,
        kocokDahulu: budResult.kocokDahuluOtomatis,
        edukasiHabiskan: edukasiHabiskan,
        statusRacikan: 'selesai',
        apotekerPeracikId: aktor.id,
        waktuPeracik: waktuPeracik,
        createdAt: nowUtcIso,
        updatedAt: nowUtcIso,
        sourceDeviceId: localDevice,
      );

      await txn.insert('racikan', racikan.toDbMap());
      for (final b in bahanRowsToInsert) {
        await txn.insert('racikan_bahan', b.toDbMap());
      }
      await txn.update(
        'resep_item',
        <String, Object?>{'qty_disiapkan_dasar': resepItem.qtyDasar},
        where: 'id = ?',
        whereArgs: <Object?>[resepItemId],
      );

      await insertAuditApotekInTxn(
        txn,
        now: now,
        aksi: 'peracikan_dicatat',
        entitas: 'racikan',
        entitasId: racikanId,
        aktor: aktor,
        detail: <String, Object?>{
          'resep_id': resepId,
          'nomor_resep': resep.nomorResep,
          'bentuk': bentuk.dbValue,
          'bud_tanggal': budResult.budTanggalIso,
          'bud_hari': budResult.budHari,
        },
        uuid: _uuid,
      );

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'racikan',
          aggregateId: racikanId,
          eventType: 'racikan_recorded',
          payload: <String, Object?>{
            'racikan': racikan.toDbMap(),
            'bahan_list': bahanRowsToInsert.map((b) => b.toDbMap()).toList(),
            'batches': touchedBatchesById.values.toList(),
            'mutasi_list': createdMutasiMaps,
          },
          now: now,
          hlcOverride: lastHlc,
          uuid: _uuid,
        );
      }
    });

    final rows = await _db.query(
      'racikan',
      where: 'id = ?',
      whereArgs: <Object?>[racikanId],
      limit: 1,
    );
    return Racikan.fromDbMap(rows.first);
  }

  Future<Racikan> batalkanRacikan({
    required String racikanId,
    required String alasan,
    required String aktorId,
  }) async {
    throw const DomainValidationException(
      'Racikan selesai tidak dapat dibatalkan. Bahan yang sudah dipakai tidak bisa dikembalikan ke stok.',
    );
  }

  /// Membuat Salinan Resep / Iter resmi (khusus APJ) dengan aturan ketat Bagian 3.5:
  /// - Narkotika: iter dilarang; salinan tanpa resep asli tersimpan dilarang.
  /// - Psikotropika/Prekursor keras/Obat keras: iter dilarang sekaligus (harus +1 bertahap) & <= iter dokter.
  /// - OOT: iter wajib memiliki log konfirmasi dokter terlebih dahulu.
  Future<SalinanResep> buatSalinanResep({
    required String resepId,
    required JenisSalinanResep jenis,
    int iterKe = 0,
    required StatusPenyerahanSalinan statusPenyerahan,
    required String apotekerId,
    String? catatan,
  }) async {
    final now = _clock();
    final nowUtcIso = now.toUtc().toIso8601String();
    final waktuDibuat = formatWaktuMutasi(now);

    final createdId = await runWithDocNumberRetry<String>(
      docColumnName: 'nomor_salinan',
      () async {
        final salinanId = _uuid.v4();
        await _db.transaction((txn) async {
          final apoteker = await loadPenggunaInExecutor(txn, apotekerId);
          if (apoteker == null) {
            throw const DomainValidationException(
              'Akun Apoteker tidak ditemukan.',
            );
          }
          RbacEvaluator.assertAllowed(
            aktor: apoteker,
            aksi: AksiRbac.salinanResepDanIter,
            now: now,
          );

          final resepRows = await txn.query(
            'resep',
            where: 'id = ?',
            whereArgs: <Object?>[resepId],
            limit: 1,
          );
          if (resepRows.isEmpty) {
            throw const DomainValidationException('Resep tidak ditemukan.');
          }
          final resep = Resep.fromDbMap(resepRows.first);
          if (resep.status != StatusResep.terskrin &&
              resep.status != StatusResep.diserahkan) {
            throw DomainValidationException(
              'Salinan resep hanya dapat dibuat untuk resep Terskrin atau Diserahkan (status: ${resep.status.label}).',
            );
          }

          final obatRows = await txn.rawQuery('''
            SELECT o.*
            FROM resep_item ri
            JOIN obat o ON o.id = ri.obat_id
            WHERE ri.resep_id = ?
          ''', <Object?>[resepId]);
          final obatList = obatRows.map(Obat.fromDbMap).toList(growable: false);

          final hasNarkotika = obatList.any(
            (o) =>
                o.golonganObat == GolonganObat.narkotika ||
                o.jenisSp == JenisSp.narkotika,
          );
          final hasPsikotropika = obatList.any(
            (o) =>
                o.golonganObat == GolonganObat.psikotropika ||
                o.jenisSp == JenisSp.psikotropika,
          );
          final hasPrekursorKeras = obatList.any(
            (o) =>
                o.jenisSp == JenisSp.prekursor &&
                o.golonganObat == GolonganObat.keras,
          );
          final hasOot = obatList.any((o) => o.jenisSp == JenisSp.oot);

          // Aturan 3.5.2: Narkotika
          if (hasNarkotika) {
            if (jenis == JenisSalinanResep.iter || iterKe > 0) {
              throw const DomainValidationException(
                'Ditolak: Resep Narkotika dilarang diserahkan ulang melalui iter (PerBPOM 5/2026 butir 3.92-3.93).',
              );
            }
            if (!resep.resepAsliTersimpan) {
              throw const DomainValidationException(
                'Ditolak: Penyerahan/salinan Narkotika dilarang bila resep asli tidak tersimpan di apotek (PerBPOM 5/2026 butir 3.92-3.93).',
              );
            }
          }

          // Aturan 3.5.3 - 3.5.6: Iter bertahap & batas iter dokter
          if (jenis == JenisSalinanResep.iter) {
            if (resep.jumlahIterDokter <= 0) {
              throw const DomainValidationException(
                'Resep ini tidak memiliki keterangan iter dari dokter penulis resep.',
              );
            }
            if (iterKe <= 0) {
              throw const DomainValidationException(
                'Nomor iter ke- harus lebih besar dari 0.',
              );
            }
            if (iterKe > resep.jumlahIterDokter) {
              throw DomainValidationException(
                'Jumlah iter ($iterKe) melebihi batas iter tertulis dokter (${resep.jumlahIterDokter}).',
              );
            }
            final existingIterRows = await txn.rawQuery('''
              SELECT COALESCE(MAX(iter_ke), 0) AS max_iter
              FROM salinan_resep
              WHERE resep_id = ? AND jenis = 'iter'
            ''', <Object?>[resepId]);
            final lastIter = (existingIterRows.first['max_iter'] as int?) ?? 0;
            if (iterKe != lastIter + 1) {
              final golonganNote = (hasPsikotropika || hasPrekursorKeras)
                  ? 'Psikotropika/Prekursor golongan keras'
                  : 'Obat resep';
              throw DomainValidationException(
                'Ditolak: $golonganNote dilarang diserahkan sekaligus. Iter berikutnya yang sah adalah iter ke-${lastIter + 1} (bukan iter ke-$iterKe).',
              );
            }

            if (hasOot) {
              final komRows = await txn.rawQuery(
                'SELECT COUNT(*) AS cnt FROM resep_komunikasi WHERE resep_id = ?',
                <Object?>[resepId],
              );
              if (((komRows.first['cnt'] as int?) ?? 0) == 0) {
                throw const DomainValidationException(
                  'Pengulangan iter pada obat OOT wajib disertai log konfirmasi dokter terlebih dahulu.',
                );
              }
            }
          } else if (iterKe != 0) {
            throw const DomainValidationException(
              'Salinan resep non-iter harus memiliki iter_ke = 0.',
            );
          }

          final state = await getSyncStateInExecutor(txn);
          final nomorSalinan = await generateNextFase4DocNumber(
            txn,
            table: 'salinan_resep',
            column: 'nomor_salinan',
            prefix: 'SLR',
            date: now,
          );

          final salinan = SalinanResep(
            id: salinanId,
            nomorSalinan: nomorSalinan,
            resepId: resepId,
            jenis: jenis,
            iterKe: iterKe,
            statusPenyerahan: statusPenyerahan,
            apotekerId: apoteker.id,
            waktuDibuat: waktuDibuat,
            catatan: catatan,
            createdAt: nowUtcIso,
            sourceDeviceId: state?.deviceId ?? 'local',
          );
          await txn.insert('salinan_resep', salinan.toDbMap());

          await insertAuditApotekInTxn(
            txn,
            now: now,
            aksi: jenis == JenisSalinanResep.iter
                ? 'iter_resep_dibuat'
                : 'salinan_resep_dibuat',
            entitas: 'salinan_resep',
            entitasId: salinanId,
            aktor: apoteker,
            detail: <String, Object?>{
              'nomor_salinan': nomorSalinan,
              'nomor_resep': resep.nomorResep,
              'jenis': jenis.dbValue,
              'iter_ke': iterKe,
              'status_penyerahan': statusPenyerahan.dbValue,
            },
            uuid: _uuid,
          );

          if (await hasV5SyncSchema(txn)) {
            await enqueueOutboxEvent(
              txn,
              aggregateType: 'salinan_resep',
              aggregateId: salinanId,
              eventType: 'salinan_resep_created',
              payload: <String, Object?>{'salinan_resep': salinan.toDbMap()},
              now: now,
              uuid: _uuid,
            );
          }
        });
        return salinanId;
      },
    );

    final rows = await _db.query(
      'salinan_resep',
      where: 'id = ?',
      whereArgs: <Object?>[createdId],
      limit: 1,
    );
    return SalinanResep.fromDbMap(rows.first);
  }

  /// Memvalidasi apakah resep siap diserahkan ke Kasir (harus `terskrin` & tidak ada racikan lewat BUD).
  Future<ResepDetail> validasiSiapSerahKeKasir(String resepId, {String? versiDiperiksa}) async {
    final detail = await getResepDetail(resepId);
    if (detail == null) {
      throw const DomainValidationException('Resep tidak ditemukan.');
    }
    if (detail.resep.status != StatusResep.terskrin) {
      throw DomainValidationException(
        'Resep ${detail.resep.nomorResep} berstatus ${detail.resep.status.label}. Hanya resep Terskrin yang boleh diserahkan ke Kasir.',
      );
    }
    await _db.transaction((txn) async {
      final row = (await txn.query('resep', where: 'id = ?', whereArgs: [resepId])).single;
      await periksaSerah(txn, row, versiDiperiksa ?? detail.versiDiperiksa);
    });
    final today = _clock();
    for (final itemDetail in detail.items) {
      final rac = itemDetail.racikan;
      if (itemDetail.item.isRacikan && (rac == null || !rac.isAktif ||
          itemDetail.item.qtyDisiapkanDasar != itemDetail.item.qtyDasar)) {
        throw const DomainValidationException(
          'Racikan belum lengkap atau sudah dibatalkan. Periksa kembali resep.',
        );
      }
      if (rac != null && rac.isAktif && rac.isBudExpiredOn(today)) {
        throw DomainValidationException(
          'Racikan "${itemDetail.namaObat}" telah melewati BUD (${rac.budTanggal}) sehingga tidak boleh diserahkan. Pindahkan batch terkait ke karantina/pemusnahan.',
        );
      }
    }
    return detail;
  }

  EtiketData buildEtiketData({
    required ResepDetail detail,
    required ResepItemDetail itemDetail,
  }) {
    final rac = itemDetail.racikan;
    if (rac != null) {
      return EtiketData(
        namaPasien: detail.resep.namaPasien,
        nomorResep: detail.resep.nomorResep,
        tanggalRacik: rac.waktuPeracik.split(' ').first,
        namaSediaan: '${itemDetail.namaObat} (${rac.bentuk.label})',
        aturanPakai: rac.aturanPakai,
        budTanggal: rac.budTanggal,
        budHari: rac.budHari,
        caraSimpan: rac.caraSimpan,
        warnaEtiket: rac.warnaEtiket,
        kocokDahulu: rac.kocokDahulu,
        edukasiHabiskan: rac.edukasiHabiskan,
        jumlahLabel: '${rac.jumlahSediaan} ${rac.satuanSediaan}',
      );
    }
    return EtiketData(
      namaPasien: detail.resep.namaPasien,
      nomorResep: detail.resep.nomorResep,
      tanggalRacik: detail.resep.tanggalResep,
      namaSediaan: itemDetail.namaObat,
      aturanPakai:
          itemDetail.item.aturanPakai ?? itemDetail.item.signa ?? 'Sesuai resep dokter',
      budTanggal: 'Ikuti ED kemasan',
      budHari: 0,
      caraSimpan: 'Simpan sesuai petunjuk kemasan.',
      warnaEtiket: WarnaEtiket.putih,
      jumlahLabel: '${itemDetail.item.qtyInput} ${itemDetail.namaSatuan}',
    );
  }

  GolonganArsipResep _golonganArsipForObat(Obat obat) {
    if (obat.golonganObat == GolonganObat.narkotika ||
        obat.jenisSp == JenisSp.narkotika) {
      return GolonganArsipResep.narkotika;
    }
    if (obat.golonganObat == GolonganObat.psikotropika ||
        obat.jenisSp == JenisSp.psikotropika) {
      return GolonganArsipResep.psikotropika;
    }
    if (obat.jenisSp == JenisSp.prekursor) {
      return GolonganArsipResep.prekursor;
    }
    return GolonganArsipResep.reguler;
  }

  Future<List<BatchStokSummary>> _fetchBatchSummariesForFefo(
    DatabaseExecutor executor,
    String obatId,
    DateTime hariIni,
  ) async {
    final obatRows = await executor.query(
      'obat',
      where: 'id = ?',
      whereArgs: <Object?>[obatId],
      limit: 1,
    );
    final obat = Obat.fromDbMap(obatRows.first);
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
      final saldoAktif = (row['saldo_aktif'] as int?) ?? 0;
      final saldoKarantina = (row['saldo_karantina'] as int?) ?? 0;
      final edStatus = evaluasiStatusEdBatch(
        tanggalEdIso: batch.tanggalEd,
        hariIni: hariIni,
        statusReturPbf: obat.statusReturPbf,
        batasReturEdHari: obat.batasReturEdHari,
      );
      final sisaHari = hitungSisaHariEd(batch.tanggalEd, hariIni);
      return BatchStokSummary(
        batch: batch,
        saldoAktif: saldoAktif,
        saldoKarantina: saldoKarantina,
        statusEd: edStatus,
        sisaHari: sisaHari,
        ditahanRekonsiliasi: heldIds.contains(batch.id) || saldoAktif < 0,
      );
    }).toList(growable: false);
  }
}

String? _trimOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
