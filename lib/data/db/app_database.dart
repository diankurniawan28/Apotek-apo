import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/hlc_clock.dart';
import '../repositories/putusan_sengketa_retur.dart';
import '../repositories/retur_luar_shift.dart';
import 'schema.dart';

class AppDatabase {
  AppDatabase._(this.db, this.instalasiResep, [this._ruangPerangkat]);

  final Directory? _ruangPerangkat;

  final Database db;
  final String instalasiResep;

  static Future<String> _identitasInstalasi(String path) async {
    if (path == inMemoryDatabasePath) return const Uuid().v4();
    final file = File('$path.instalasi');
    if (!await file.exists()) {
      await file.create(exclusive: true);
      await file.writeAsString('${const Uuid().v4()}\n', flush: true);
    }
    final id = (await file.readAsLines()).firstOrNull ?? '';
    if (id.length != 36) throw StateError('Identitas instalasi resep tidak valid.');
    return id;
  }

  File? _hakSerah(String resepId) {
    if (db.path == inMemoryDatabasePath) return null;
    final nama = sha256.convert(utf8.encode('$instalasiResep:$resepId'));
    return File(p.join('${db.path}.serah', '$nama'));
  }

  File _izinPerangkat(File hak) {
    final ruang = _ruangPerangkat ?? Directory(p.join(p.dirname(db.path), 'izin-perangkat'));
    return File(p.join(ruang.path, p.basename(hak.path)));
  }

  // Jangan menunggu event loop saat koneksi SQLite lain menunggu kunci penulis.
  void buatHakSerah(String resepId) {
    final hak = _hakSerah(resepId);
    if (hak == null) return;
    hak.parent.createSync(recursive: true);
    hak.createSync(exclusive: true);
    final izin = _izinPerangkat(hak);
    izin.parent.createSync(recursive: true);
    izin.createSync(exclusive: true);
  }

  File get _penanda => File('${db.path}.instalasi');

  bool _belumDicoba(String resepId) {
    final baris = _penanda.readAsLinesSync();
    return baris.firstOrNull == instalasiResep &&
        baris.skip(1).every((id) => id.length == 36 && id != resepId);
  }

  bool hakSerahTersedia(String resepId) {
    final hak = _hakSerah(resepId);
    if (hak == null) return true;
    try {
      return hak.existsSync() && _izinPerangkat(hak).existsSync() &&
          !File('${hak.path}.terpakai').existsSync() && _belumDicoba(resepId);
    } on FileSystemException {
      return false;
    }
  }

  // Jika commit SQLite gagal sesudah ini, tahan penyerahan untuk pemeriksaan.
  void gunakanHakSerah(String resepId) {
    final hak = _hakSerah(resepId);
    if (hak == null) return;
    try {
      if (!_belumDicoba(resepId)) {
        throw const DomainValidationException(
          'Riwayat hak serah tidak pasti. Minta apoteker memeriksa nota asli.',
        );
      }
      // Penanda lama hanya berisi UUID tanpa akhir baris. Jejak ini mendahului COMMIT.
      final pemisah = _penanda.readAsStringSync().endsWith('\n') ? '' : '\n';
      _penanda.writeAsStringSync('$pemisah$resepId\n', mode: FileMode.append, flush: true);
      // Izin di luar profil hanya dibuat saat resep lahir, tidak saat pemulihan.
      _izinPerangkat(hak).deleteSync();
      hak.renameSync('${hak.path}.terpakai');
    } on FileSystemException {
      throw const DomainValidationException(
        'Tidak dapat memastikan hak serah. Minta apoteker memeriksa riwayat pengambilan.',
      );
    }
  }

  static const int schemaVersion = 30;

  static Future<bool> hasShiftRefundSchema(DatabaseExecutor db) async {
    return await readSchemaVersion(db) >= 22;
  }

  static Future<int> readSchemaVersion(DatabaseExecutor db) async {
    final rows = await db.rawQuery('PRAGMA user_version');
    return rows.single.values.single as int;
  }

  static const String defaultDbFileName = 'apotek_pribadi.db';

  static Future<AppDatabase> openDefault() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dbFolder = await getDatabasesPath();
    final dbPath = p.join(dbFolder, defaultDbFileName);
    return openAtPath(dbPath, ruangPerangkat: Directory(p.join(
        p.dirname(dbFolder), 'no_backup', 'izin-resep')));
  }

  static Future<AppDatabase> openAtPath(
    String dbPath, {
    DatabaseFactory? factory,
    Directory? ruangPerangkat,
    int version = schemaVersion,
  }) async {
    Future<AppDatabase> selesai(Database database) async {
      try {
        return AppDatabase._(database, await _identitasInstalasi(dbPath), ruangPerangkat);
      } catch (_) {
        await database.close();
        rethrow;
      }
    }

    if (factory != null) {
      final database = await factory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: version,
          singleInstance: false,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
          onOpen: _onOpen,
        ),
      );
      return selesai(database);
    }
    final database = await openDatabase(
      dbPath,
      version: version,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onOpen: _onOpen,
    );
    return selesai(database);
  }

  static Future<AppDatabase> openForTesting({
    DatabaseFactory? factory,
  }) async {
    sqfliteFfiInit();
    final effectiveFactory = factory ?? databaseFactoryFfi;
    final database = await effectiveFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: false,
        onConfigure: _onConfigure,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onOpen: _onOpen,
      ),
    );
    return AppDatabase._(database, const Uuid().v4());
  }

  // Foreign keys diaktifkan di onOpen (setelah migrasi tabel v5 selesai) agar rebuild tabel batch_obat aman.
  static Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = OFF');
  }

  static Future<void> _onOpen(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    await db.rawQuery('PRAGMA busy_timeout = 5000');
    // Jaring kompatibilitas onOpen: basis data kandidat v7 (sebelum nilai
    // 'retur_sebagian' dan kolom snapshot NPP) atau pemulihan backup lama
    // tetap diperbaiki meski user_version sudah terbaca sebagai versi kini.
    final versionRows = await db.rawQuery('PRAGMA user_version');
    final userVersion = versionRows.isEmpty
        ? 0
        : ((versionRows.first.values.first as int?) ?? 0);
    if (userVersion >= 7) {
      await db.execute('''CREATE TABLE IF NOT EXISTS asal_resep_lokal (
        resep_id TEXT PRIMARY KEY, perangkat TEXT NOT NULL, instalasi TEXT NOT NULL
      )''');
    }
    if (userVersion < schemaVersion) return;
    final needsV7Columns = await _needsV7CompatColumns(db);
    final needsStatusBayar = await _needsStatusBayarCompat(db);
    final needsLegacyRepair = needsV7Columns ||
        needsStatusBayar ||
        await _needsNppSnapshotCompat(db) ||
        await _needsV9Compat(db) ||
        await _needsJurnalPembalikanCompat(db);
    if (needsLegacyRepair) {
      await db.execute('PRAGMA foreign_keys = OFF');
      try {
        if (needsV7Columns) await _ensureV7CompatColumns(db);
        if (needsStatusBayar || needsV7Columns) {
          await _ensureStatusBayarReturSebagian(db);
        }
        await _addNppSnapshotColumns(db);
        await applyV9Schema(db, verifyForeignKeys: false);
        await applyV10Schema(db);
        for (final stmt in kSchemaV8NppIndexStatements) {
          await db.execute(stmt);
        }
        await db.execute(
          'DROP TRIGGER IF EXISTS trg_transaksi_immutable_fields',
        );
        await db.execute(kTriggerTransaksiImmutableFieldsV7);
        await applyV12Schema(db);
        await applyV13Schema(db);
      } finally {
        await db.execute('PRAGMA foreign_keys = ON');
      }
    }
    await db.transaction((txn) async {
      await _addObatAnalitikColumns(txn);
      await txn.execute(kSchemaTempoVoidRefundSnapshot);
      await txn.execute('''
        CREATE INDEX IF NOT EXISTS idx_audit_apotek_aksi_entitas
        ON audit_apotek(aksi, entitas, entitas_id)
      ''');
      await _repairTempoSummary(txn);
    });
  }

  static Future<void> _repairTempoSummary(Transaction txn) async {
    final rows = await txn.rawQuery('''
      SELECT t.id, t.status_transaksi
      FROM transaksi t
      JOIN piutang p ON p.transaksi_id = t.id
      WHERE t.metode_bayar = 'tempo'
        AND t.total_bayar > 0 AND t.sisa_piutang = t.total_bayar
        AND p.sisa_piutang = 0
        AND (
          (t.status_transaksi = 'dibatalkan' AND t.status_bayar = 'void'
            AND p.status = 'dibatalkan' AND p.voided_at = t.dibatalkan_pada)
          OR
          (t.status_transaksi IN ('selesai', 'retur_sebagian', 'retur_penuh')
            AND t.status_bayar IN ('belum_lunas', 'retur_sebagian', 'lunas')
            AND p.status = 'lunas'
            AND p.total_piutang + p.retur_offset_awal =
                COALESCE((SELECT SUM(b.nominal) FROM piutang_pembayaran b
                          WHERE b.piutang_id = p.id), 0)
                + COALESCE((SELECT SUM(r.nilai_potong_piutang)
                            FROM retur_penjualan r
                            WHERE r.transaksi_id = t.id), 0))
        )
    ''');
    if (rows.isEmpty) return;
    // Reset ringkasan yang terbukti saja, termasuk nota final yang terkunci.
    await txn.execute('DROP TRIGGER IF EXISTS trg_transaksi_immutable_fields');
    for (final row in rows) {
      await txn.update(
        'transaksi',
        <String, Object?>{
          'sisa_piutang': 0,
          'status_bayar':
              row['status_transaksi'] == 'dibatalkan' ? 'void' : 'lunas',
        },
        where: 'id = ?',
        whereArgs: <Object?>[row['id']],
      );
    }
    await txn.execute(kTriggerTransaksiImmutableFieldsV7);
  }

  static Future<void> _onCreate(Database db, int version) async {
    for (final statement in kSchemaV1Statements) {
      await db.execute(statement);
    }
    if (version >= 2) {
      await applyV2Schema(db);
    }
    if (version >= 3) {
      await applyV3Schema(db);
    }
    if (version >= 4) {
      await applyV4Schema(db);
    }
    if (version >= 5) {
      await applyV5Schema(db);
    }
    if (version >= 6) {
      await applyV6Schema(db);
    }
    if (version >= 7) {
      await applyV7Schema(db);
    }
    if (version >= 8) {
      await applyV8Schema(db);
    }
    if (version >= 9) {
      await applyV9Schema(db);
    }
    if (version >= 10) {
      await applyV10Schema(db);
    }
    if (version >= 11) {
      await applyV11Schema(db);
    }
    if (version >= 12) {
      await applyV12Schema(db);
    }
    if (version >= 13) {
      await applyV13Schema(db);
    }
    if (version >= 14) await _applyV14Schema(db);
    if (version >= 15) await _applyV15Schema(db);
    if (version >= 16) {
      await _applyV16Schema(db);
      if (version >= 18) await _applyV18Schema(db);
      if (version >= 19) await _applyV19Schema(db);
      await _buatViewSetoranKonsinyasi(db, version: version);
    }
    if (version >= 22) await _applyV22Schema(db);
    if (version >= 23) await _applyV23Schema(db);
    if (version >= 24) await _applyV24Schema(db);
    if (version >= 25) await _applyV25Schema(db);
    if (version >= 26) await _applyV26Schema(db);
    if (version >= versiOtorisasiSengketa) await pasangOtorisasiSengketa(db);
    if (version >= 29) await _applyV29Swamedikasi(db);
    if (version >= 30) await _indeksFaktur(db);
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2 && newVersion >= 2) {
      await applyV2Schema(db);
    }
    if (oldVersion < 3 && newVersion >= 3) {
      await applyV3Schema(db);
    }
    if (oldVersion < 4 && newVersion >= 4) {
      await applyV4Schema(db);
    }
    if (oldVersion < 5 && newVersion >= 5) {
      await applyV5Schema(db);
    }
    if (oldVersion < 6 && newVersion >= 6) {
      await applyV6Schema(db);
    }
    if (oldVersion < 7 && newVersion >= 7) {
      await applyV7Schema(db);
    }
    if (oldVersion < 8 && newVersion >= 8) {
      await applyV8Schema(db);
    }
    if (oldVersion < 9 && newVersion >= 9) {
      // Upgrade perangkat lama: FK check dilewati supaya kerusakan warisan
      // (mis. tabel hasil rebuild tanpa PK) tidak menghalangi buka aplikasi;
      // pola sama dengan jaring onOpen.
      await applyV9Schema(db, verifyForeignKeys: false);
    }
    if (oldVersion < 10 && newVersion >= 10) {
      await applyV10Schema(db);
    }
    if (oldVersion < 11 && newVersion >= 11) {
      await applyV11Schema(db);
    }
    if (oldVersion < 12 && newVersion >= 12) {
      await applyV12Schema(db);
    }
    if (oldVersion < 13 && newVersion >= 13) {
      await applyV13Schema(db);
    }
    if (oldVersion < 14 && newVersion >= 14) await _applyV14Schema(db);
    if (oldVersion < 15 && newVersion >= 15) await _applyV15Schema(db);
    final buatReview = oldVersion < 16 && newVersion >= 16;
    final gantiViewReview = oldVersion >= 16 && oldVersion < 21 &&
        newVersion > oldVersion;
    if (buatReview) await _applyV16Schema(db);
    if (gantiViewReview) {
      await db.execute('DROP VIEW jurnal_efektif');
      await db.execute('DROP VIEW konsinyasi_status_setoran');
      await db.execute('DROP VIEW konsinyasi_bukti_setoran');
      await db.execute('DROP VIEW IF EXISTS konsinyasi_jurnal_repost');
    }
    if (oldVersion < 18 && newVersion >= 18) await _applyV18Schema(db);
    if (oldVersion < 19 && newVersion >= 19) await _applyV19Schema(db);
    if (buatReview || gantiViewReview) {
      await _buatViewSetoranKonsinyasi(db, version: newVersion);
    }
    if (oldVersion < 22 && newVersion >= 22) await _applyV22Schema(db);
    if (oldVersion < 23 && newVersion >= 23) await _applyV23Schema(db);
    if (oldVersion < 24 && newVersion >= 24) await _applyV24Schema(db);
    if (oldVersion < 25 && newVersion >= 25) await _applyV25Schema(db);
    if (oldVersion < 26 && newVersion >= 26) await _applyV26Schema(db);
    if (oldVersion < 27 && newVersion >= 27) await _applyV27Schema(db);
    if (oldVersion < versiOtorisasiSengketa && newVersion >= versiOtorisasiSengketa) {
      await pasangOtorisasiSengketa(db);
    }
    if (oldVersion < 29 && newVersion >= 29) await _applyV29Swamedikasi(db);
    if (oldVersion < 30 && newVersion >= 30) await _indeksFaktur(db);
  }

  static Future<void> _indeksFaktur(DatabaseExecutor db) async {
    await db.execute('DROP INDEX IF EXISTS idx_pembelian_supplier_faktur_aktif');
    await db.execute(indeksFakturAktif);
  }

  static Future<void> _applyV29Swamedikasi(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE swamedikasi_lokal (
        id TEXT PRIMARY KEY NOT NULL,
        status TEXT NOT NULL CHECK (status IN (
          'permintaan', 'draf', 'diserahkan', 'tidakDiserahkan', 'dirujuk'
        )),
        revisi INTEGER NOT NULL DEFAULT 0,
        waktu_buka TEXT NOT NULL,
        waktu_ubah TEXT NOT NULL,
        pembuka_id TEXT NOT NULL REFERENCES pengguna(id),
        petugas_draf_id TEXT REFERENCES pengguna(id),
        keluhan TEXT,
        durasi TEXT,
        informasi TEXT,
        kondisi_rujukan TEXT,
        edukasi TEXT,
        alasan TEXT,
        waktu_putusan TEXT,
        apoteker_id TEXT REFERENCES pengguna(id),
        transaksi_id TEXT UNIQUE REFERENCES transaksi(id),
        CHECK ((status = 'diserahkan') = (transaksi_id IS NOT NULL)),
        CHECK (kondisi_rujukan IS NULL OR status IN ('draf', 'dirujuk')),
        CHECK ((status IN ('diserahkan', 'tidakDiserahkan', 'dirujuk'))
          = (waktu_putusan IS NOT NULL AND apoteker_id IS NOT NULL))
      )
    ''');
    await db.execute('''
      CREATE INDEX idx_swamedikasi_lokal_waktu ON swamedikasi_lokal(waktu_ubah DESC, id)
    ''');
  }

  static Future<void> _applyV22Schema(DatabaseExecutor db) async {
    await db.execute('''
      ALTER TABLE retur_penjualan ADD COLUMN shift_refund_id
      TEXT REFERENCES shift_kasir(id)
      CHECK (shift_refund_id IS NULL OR metode_refund IS 'tunai')
    ''');
    await db.execute('''
      CREATE INDEX idx_retur_penjualan_shift_refund
      ON retur_penjualan(shift_refund_id) WHERE shift_refund_id IS NOT NULL
    ''');
  }

  static Future<void> _applyV23Schema(DatabaseExecutor db) async {
    await db.execute('''
      ALTER TABLE sync_applied_events
      ADD COLUMN refund_link_checked INTEGER NOT NULL DEFAULT 1
    ''');
    await db.execute('''
      UPDATE sync_applied_events SET refund_link_checked = 0
      WHERE event_type = 'retur_penjualan_created' AND status = 'applied'
        AND server_seq > 0
    ''');
    await db.execute('''
      CREATE INDEX idx_sync_refund_link_pending ON sync_applied_events(server_seq)
      WHERE refund_link_checked = 0
    ''');
  }

  static Future<void> _applyV24Schema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE shift_retur_transisi (
        shift_id TEXT NOT NULL REFERENCES shift_kasir(id),
        retur_id TEXT NOT NULL REFERENCES retur_penjualan(id),
        PRIMARY KEY (shift_id, retur_id)
      )
    ''');
    await db.execute('''
      INSERT INTO shift_retur_transisi (shift_id, retur_id)
      SELECT s.id, r.id
      FROM shift_kasir s CROSS JOIN retur_penjualan r
      WHERE s.status = 'buka' AND s.source_device_id = COALESCE(
        (SELECT device_id FROM sync_state WHERE id = 'default'), 'local')
        AND r.metode_refund = 'tunai' AND r.shift_refund_id IS NULL
    ''');
  }

  static Future<void> _applyV25Schema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE shift_retur_transisi_laci (
        shift_id TEXT NOT NULL PRIMARY KEY REFERENCES shift_kasir(id)
      )
    ''');
    await db.execute('''
      INSERT INTO shift_retur_transisi_laci (shift_id)
      SELECT s.id FROM shift_kasir s
      WHERE s.status = 'buka' AND s.source_device_id = COALESCE(
        (SELECT device_id FROM sync_state WHERE id = 'default'), 'local')
    ''');
  }

  static Future<void> _applyV26Schema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE retur_tunai_luar_shift (
        retur_id TEXT NOT NULL PRIMARY KEY REFERENCES retur_penjualan(id)
      )
    ''');
    await db.execute('''
      CREATE INDEX idx_retur_tunai_sinkron_tanpa_laci
      ON retur_penjualan(waktu_retur)
      WHERE synced_at IS NOT NULL AND metode_refund = 'tunai'
        AND shift_refund_id IS NULL
    ''');
  }

  static Future<void> _applyV27Schema(DatabaseExecutor db) async {
    await pulihkanPenandaDariAuditLuarShift(db);
    final penanda = await db.query('retur_tunai_luar_shift', columns: ['retur_id']);
    final now = DateTime.now();
    for (final row in penanda) {
      await simpanAuditReturLuarShift(db, row['retur_id'] as String, now);
    }
    await db.execute('''
      UPDATE sync_applied_events SET refund_link_checked = 0
      WHERE event_type = 'retur_penjualan_created' AND status = 'applied'
        AND server_seq > 0
    ''');
  }

  static Future<void> _applyV19Schema(DatabaseExecutor db) => db.execute('''
    ALTER TABLE konsinyasi_keputusan_setoran ADD COLUMN pembanding_id TEXT
  ''');

  static Future<void> _applyV18Schema(DatabaseExecutor db) => db.execute('''
    ALTER TABLE konsinyasi_setoran ADD COLUMN tunggu_apj
      INTEGER NOT NULL DEFAULT 0 CHECK (tunggu_apj IN (0, 1))
  ''');

  static Future<void> _applyV16Schema(DatabaseExecutor db) async {
    // v0.10.0 mencatat event asing sebagai diterapkan tanpa membaca isinya.
    await db.execute('''
      UPDATE sync_applied_events SET status = 'gagal'
      WHERE event_type = 'konsinyasi_keputusan_setoran_recorded' AND status = 'applied'
    ''');
    await db.execute('''
      CREATE TABLE konsinyasi_keputusan_setoran (
        setoran_id TEXT PRIMARY KEY NOT NULL REFERENCES konsinyasi_setoran(id),
        tindakan TEXT NOT NULL CHECK (tindakan IN ('sah', 'ganda')),
        bukti TEXT NOT NULL CHECK (length(trim(bukti)) > 0),
        alasan TEXT NOT NULL CHECK (length(trim(alasan)) > 0),
        petugas TEXT NOT NULL,
        jurnal_koreksi_id TEXT,
        created_at TEXT NOT NULL,
        CHECK ((tindakan = 'ganda') = (jurnal_koreksi_id IS NOT NULL))
      )
    ''');
    for (final operation in ['UPDATE', 'DELETE']) {
      await db.execute('''
        CREATE TRIGGER trg_konsinyasi_keputusan_${operation.toLowerCase()}
        BEFORE $operation ON konsinyasi_keputusan_setoran
        BEGIN SELECT RAISE(ABORT, 'Keputusan setoran sudah tercatat.'); END
      ''');
    }
    await db.execute('''
      CREATE INDEX idx_konsinyasi_nomor_bukti
      ON konsinyasi_setoran(supplier_id, LOWER(TRIM(no_bukti)), created_at, id)
    ''');
  }

  static Future<void> _buatViewSetoranKonsinyasi(
    DatabaseExecutor db, {
    required int version,
  }) async {
    final tahanEksplisit = version >= 18;
    // Jurnal asal repost bisa hanya tersimpan di tiket periode tertutup.
    await db.execute('''
      CREATE VIEW konsinyasi_jurnal_repost AS
      SELECT j.id, j.sumber_id, j.tanggal, j.kunci_idempoten,
             utang.debit AS nominal_setor
      FROM jurnal j
      JOIN jurnal_baris utang ON utang.jurnal_id = j.id
      JOIN akun au ON au.id = utang.akun_id AND au.kode = '2-1400'
      JOIN jurnal_baris kas ON kas.jurnal_id = j.id
      JOIN akun ak ON ak.id = kas.akun_id AND ak.kode IN ('1-1000', '1-1100')
      WHERE j.tipe_sumber = 'koreksi' AND j.sumber_id IS NOT NULL
        AND j.jumlah_baris = 2 AND j.tanggal_kas IS NOT NULL
        AND j.kunci_idempoten GLOB 'koreksi:*:????-??'
        AND SUBSTR(j.kunci_idempoten, -7) = SUBSTR(j.tanggal, 1, 7)
        AND ((utang.debit > 0 AND utang.debit = kas.kredit)
          OR (utang.kredit > 0 AND utang.kredit = kas.debit))
    ''');
    await db.execute('''
      CREATE VIEW konsinyasi_bukti_setoran AS
      SELECT s.*, LOWER(TRIM(s.no_bukti)) AS referensi,
             j.id AS jurnal_id, j.nomor_jurnal, j.source_device_id,
             k.tindakan, k.bukti AS bukti_keputusan, k.alasan, k.petugas AS apj,
             k.jurnal_koreksi_id, koreksi.nomor_jurnal AS nomor_jurnal_koreksi,
             ${version >= 19 ? 'k.pembanding_id,' : ''}
             EXISTS (
               SELECT 1 FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
               WHERE b.jurnal_id = j.id AND b.kredit > 0 AND a.kode = '1-1100'
             ) AS bank
      FROM konsinyasi_setoran s
      LEFT JOIN jurnal j ON j.id = COALESCE((
        SELECT r.id FROM konsinyasi_jurnal_repost r
        WHERE r.sumber_id = s.id AND r.nominal_setor = s.nominal
        ORDER BY r.tanggal DESC, r.kunci_idempoten, r.id LIMIT 1
      ), (
        SELECT asal.id FROM jurnal asal
        WHERE asal.kunci_idempoten = 'setoran_konsinyasi:' || s.id || ':setor'
      ))
      LEFT JOIN konsinyasi_keputusan_setoran k ON k.setoran_id = s.id
      LEFT JOIN jurnal koreksi ON koreksi.id = k.jurnal_koreksi_id
    ''');
    const pendahulu = '''
      SELECT 1 FROM konsinyasi_bukti_setoran lain
      WHERE lain.supplier_id = s.supplier_id AND lain.referensi = s.referensi
        AND (lain.created_at < s.created_at OR
             (lain.created_at = s.created_at AND lain.id < s.id))
    ''';
    final duplikat = version >= 21 ? '''
      CASE
        WHEN EXISTS (
          SELECT 1 FROM pembanding p
          WHERE p.supplier_id = s.supplier_id AND p.referensi = s.referensi
        ) THEN NOT EXISTS (
          SELECT 1 FROM pembanding p
          WHERE p.supplier_id = s.supplier_id AND p.referensi = s.referensi
            AND p.pembanding_id = s.id
        )
        ELSE EXISTS (
          $pendahulu AND lain.tunggu_apj = 0 AND lain.bank = 1
        )
      END
    ''' : version >= 19 ? '''
      CASE
        WHEN EXISTS (
          SELECT 1 FROM konsinyasi_setoran asal
          JOIN konsinyasi_keputusan_setoran koreksi ON koreksi.setoran_id = asal.id
          WHERE asal.supplier_id = s.supplier_id AND LOWER(TRIM(asal.no_bukti)) = s.referensi
            AND asal.tunggu_apj = 0 AND koreksi.tindakan = 'ganda'
            AND sah.ada_pengesahan_lama = 1
        ) THEN 1
        WHEN sah.pembanding_id IS NOT NULL THEN s.id <> sah.pembanding_id
        ELSE EXISTS (
          $pendahulu AND lain.tunggu_apj = 0
            AND lain.bank = 1 AND lain.tindakan IS NOT 'ganda'
        )
      END
    ''' : '''
      EXISTS (
        $pendahulu AND lain.bank = 1 AND lain.tindakan IS NOT 'ganda'
          ${tahanEksplisit ? 'AND lain.tunggu_apj = 0' : ''}
      )
    ''';
    await db.execute('''
      CREATE VIEW konsinyasi_status_setoran AS
      ${version >= 21 ? """
      WITH pembanding AS (
        SELECT s.supplier_id, LOWER(TRIM(s.no_bukti)) AS referensi, k.pembanding_id
        FROM konsinyasi_keputusan_setoran k
        JOIN konsinyasi_setoran s ON s.id IN (k.setoran_id, k.pembanding_id)
      )
      """ : version >= 19 ? """
      WITH sah_manual AS (
        SELECT s.supplier_id, LOWER(TRIM(s.no_bukti)) AS referensi,
               MIN(k.pembanding_id) AS pembanding_id,
               MAX(k.pembanding_id IS NULL) AS ada_pengesahan_lama
        FROM konsinyasi_keputusan_setoran k
        JOIN konsinyasi_setoran s ON s.id = k.setoran_id
        WHERE s.tunggu_apj = 1 AND k.tindakan = 'sah'
        GROUP BY s.supplier_id, LOWER(TRIM(s.no_bukti))
      )
      """ : ''}
      SELECT s.*, CASE
        WHEN s.tindakan = 'ganda' THEN 'dikoreksi'
        WHEN s.jurnal_id IS NULL THEN 'menunggu_jurnal'
        ${tahanEksplisit ? "WHEN s.tunggu_apj = 1 AND s.tindakan IS NULL THEN 'ditahan'" : ''}
        WHEN s.bank = 1 AND s.tindakan IS NULL AND ($duplikat) THEN 'ditahan'
        ELSE 'efektif' END AS status_setoran
      FROM konsinyasi_bukti_setoran s
      ${version >= 19 && version < 21 ? """
      LEFT JOIN sah_manual sah ON sah.supplier_id = s.supplier_id AND sah.referensi = s.referensi
      """ : ''}
    ''');
    await db.execute('''
      CREATE VIEW jurnal_efektif AS
      SELECT j.* FROM jurnal j
      WHERE j.kunci_idempoten NOT LIKE 'koreksi:%:setoran-konsinyasi-ganda'
        AND NOT EXISTS (
          SELECT 1 FROM konsinyasi_keputusan_setoran k
          WHERE k.setoran_id = j.sumber_id AND k.jurnal_koreksi_id IS NOT NULL
            AND j.kunci_idempoten = 'koreksi:' || k.jurnal_koreksi_id || ':' || SUBSTR(j.tanggal, 1, 7)
        )
        AND (
          (j.tipe_sumber <> 'setoran_konsinyasi' AND NOT EXISTS (
            SELECT 1 FROM konsinyasi_jurnal_repost r WHERE r.id = j.id
          )) OR EXISTS (
            SELECT 1 FROM konsinyasi_status_setoran s
            WHERE s.id = j.sumber_id AND s.jurnal_id = j.id AND s.status_setoran = 'efektif'
          )
        )
    ''');
  }

  static Future<void> _applyV15Schema(DatabaseExecutor db) async {
    await db.execute('''
      ALTER TABLE konsinyasi_setoran ADD COLUMN shift_kasir_id
      TEXT REFERENCES shift_kasir(id)
    ''');
    await db.execute('''
      CREATE INDEX idx_konsinyasi_setoran_shift
      ON konsinyasi_setoran(shift_kasir_id) WHERE shift_kasir_id IS NOT NULL
    ''');
  }

  static Future<void> _applyV14Schema(DatabaseExecutor db) async {
    if (await _needsV9Compat(db)) {
      await applyV9Schema(db, verifyForeignKeys: false);
    }
    await db.execute('PRAGMA legacy_alter_table = ON');
    try {
      await _rebuildForKonsinyasi(db, 'batch_obat', (sql) => sql.replaceFirst(
        RegExp(r'UNIQUE\s*\(obat_id, nomor_batch, tanggal_ed\)'),
        'supplier_konsinyasi_id TEXT REFERENCES supplier(id), '
        'setoran_satuan_dasar INTEGER CHECK ('
        '(supplier_konsinyasi_id IS NULL AND setoran_satuan_dasar IS NULL) OR '
        '(supplier_konsinyasi_id IS NOT NULL AND setoran_satuan_dasar IS NOT NULL '
        'AND setoran_satuan_dasar > 0 AND harga_beli_satuan_dasar = 0 '
        'AND hpp_tanpa_ppn = 0 AND ppn_satuan_dasar = 0))',
      ));
      await db.execute('''
        CREATE UNIQUE INDEX idx_batch_milik_apotek
        ON batch_obat(obat_id, nomor_batch, tanggal_ed)
        WHERE supplier_konsinyasi_id IS NULL
      ''');
      await db.execute('''
        CREATE TRIGGER trg_batch_konsinyasi_kesepakatan
        BEFORE UPDATE OF supplier_konsinyasi_id, setoran_satuan_dasar ON batch_obat
        WHEN NEW.supplier_konsinyasi_id IS NOT OLD.supplier_konsinyasi_id
          OR NEW.setoran_satuan_dasar IS NOT OLD.setoran_satuan_dasar
        BEGIN SELECT RAISE(ABORT, 'Kesepakatan konsinyasi sudah tercatat.'); END
      ''');
      await _rebuildForKonsinyasi(db, 'mutasi_stok', (sql) => sql.replaceFirst(
        "'pembelian_pbf'", "'pembelian_pbf', 'titipan_masuk', 'titipan_kembali'",
      ));
      await _rebuildForKonsinyasi(db, 'jurnal', (sql) => sql.replaceFirst(
        "'hpp_penjualan'",
        "'hpp_penjualan', 'konsinyasi_terjual', 'konsinyasi_balik', 'setoran_konsinyasi'",
      ));
      await db.execute('''
        ALTER TABLE transaksi_item_batch ADD COLUMN setoran_satuan_dasar INTEGER
        CHECK (setoran_satuan_dasar > 0)
      ''');
      await db.execute('''
        CREATE TABLE konsinyasi_setoran (
          id TEXT PRIMARY KEY NOT NULL,
          supplier_id TEXT NOT NULL REFERENCES supplier(id),
          nominal INTEGER NOT NULL CHECK (nominal > 0),
          no_bukti TEXT NOT NULL CHECK (length(trim(no_bukti)) > 0),
          petugas TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE INDEX idx_konsinyasi_setoran_supplier
        ON konsinyasi_setoran(supplier_id, created_at, id)
      ''');
      for (final operation in ['UPDATE', 'DELETE']) {
        await db.execute('''
          CREATE TRIGGER trg_konsinyasi_setoran_${operation.toLowerCase()}
          BEFORE $operation ON konsinyasi_setoran
          BEGIN SELECT RAISE(ABORT, 'Setoran sudah tercatat.'); END
        ''');
      }
      final now = DateTime.now().toIso8601String();
      await db.insert('akun', {
        'id': kSchemaV9CoaId(1400),
        'kode': '2-1400',
        'nama': 'Utang Konsinyasi',
        'tipe': 'kewajiban',
        'saldo_normal': 'kredit',
        'is_sistem': 1,
        'is_aktif': 1,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    } finally {
      await db.execute('PRAGMA legacy_alter_table = OFF');
    }
  }

  static Future<void> _rebuildForKonsinyasi(
    DatabaseExecutor db,
    String table,
    String Function(String) updateDefinition,
  ) async {
    final definitions = await db.rawQuery(
      'SELECT type, sql FROM sqlite_master WHERE tbl_name = ? AND sql IS NOT NULL '
      "AND type IN ('table', 'index', 'trigger') ORDER BY type, name",
      [table],
    );
    final source = definitions.singleWhere((row) => row['type'] == 'table');
    final original = source['sql'] as String;
    final updated = updateDefinition(original);
    if (updated == original) throw StateError('Definisi tabel $table tidak cocok.');
    final temp = '${table}_v14';
    final definition = updated.substring(updated.indexOf('('));
    final fields = (await db.rawQuery('PRAGMA table_info($table)'))
        .map((row) => row['name']).join(', ');
    await db.execute('CREATE TABLE $temp $definition');
    await db.execute('INSERT INTO $temp ($fields) SELECT $fields FROM $table');
    await db.execute('DROP TABLE $table');
    await db.execute('ALTER TABLE $temp RENAME TO $table');
    for (final row in definitions.where((row) => row['type'] != 'table')) {
      await db.execute(row['sql'] as String);
    }
  }

  static Future<void> applyV2Schema(
    DatabaseExecutor db, {
    DateTime? now,
  }) async {
    for (final statement in kSchemaV2Statements) {
      await db.execute(statement);
    }
    final ts = (now ?? DateTime.now()).toIso8601String();
    await db.rawInsert(
      '''
      INSERT OR IGNORE INTO pengaturan_apotek (
        id, nama_apotek, footer_struk, lebar_kertas_mm,
        tampilkan_batch_ed_struk, nama_kasir_default,
        mode_pkp, pembulatan_tunai_kelipatan, updated_at
      ) VALUES (
        'default', 'Apotek Pribadi', ?, 58, 0, 'Owner', 0, 0, ?
      )
      ''',
      <Object?>[kDefaultFooterStruk, ts],
    );
  }

  static Future<void> applyV3Schema(DatabaseExecutor db) async {
    final columns = await db.rawQuery(
      'PRAGMA table_info(transaksi_info_farmasi)',
    );
    final hasCol = columns.any(
      (row) => row['name'] == 'item_jumlah_sesuai_resep',
    );
    if (!hasCol) {
      for (final statement in kSchemaV3Statements) {
        await db.execute(statement);
      }
    }
  }

  static Future<void> applyV4Schema(DatabaseExecutor db) async {
    final returCols = await db.rawQuery('PRAGMA table_info(retur_penjualan)');
    final hasMetodeRefund = returCols.any(
      (row) => row['name'] == 'metode_refund',
    );
    if (!hasMetodeRefund) {
      await db.execute(kSchemaV4AlterReturMetodeRefund);
    }
    for (final statement in kSchemaV4Statements) {
      await db.execute(statement);
    }
    // Paksa reset legacy mode_pkp = 1 ke Non-PKP UMKM (mode_pkp = 0) saat migrasi v4.
    await db.execute(
      'UPDATE pengaturan_apotek SET mode_pkp = 0 WHERE mode_pkp != 0',
    );
  }

  static Future<void> applyV5Schema(DatabaseExecutor db) async {
    final batchSchemaRows = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'batch_obat'",
    );
    final batchSql = batchSchemaRows.isNotEmpty
        ? (batchSchemaRows.first['sql'] as String? ?? '')
        : '';
    if (batchSql.isNotEmpty && !batchSql.contains("'karantina_lot'")) {
      for (final statement in kSchemaV5BatchRebuildStatements) {
        await db.execute(statement);
      }
    }

    final infoCols = await db.rawQuery(
      'PRAGMA table_info(transaksi_info_farmasi)',
    );
    final existingInfoCols = infoCols.map((r) => r['name'] as String).toSet();
    for (final entry in kSchemaV5AlterTransaksiInfoColumns.entries) {
      if (!existingInfoCols.contains(entry.key)) {
        await db.execute(entry.value);
      }
    }

    final pembelianCols = await db.rawQuery('PRAGMA table_info(pembelian)');
    final existingPembelianCols =
        pembelianCols.map((r) => r['name'] as String).toSet();
    for (final entry in kSchemaV5AlterPembelianColumns.entries) {
      if (!existingPembelianCols.contains(entry.key)) {
        await db.execute(entry.value);
      }
    }

    for (final statement in kSchemaV5TriggerStatements) {
      await db.execute(statement);
    }

    final fkIssues = await db.rawQuery('PRAGMA foreign_key_check');
    if (fkIssues.isNotEmpty) {
      throw StateError(
        'Pelanggaran foreign key terdeteksi pasca migrasi v5: ${fkIssues.first}',
      );
    }
  }


  static Future<void> applyV6Schema(
    DatabaseExecutor db, {
    DateTime? now,
    Uuid? uuid,
  }) async {
    final effectiveNow = now ?? DateTime.now();
    final nowIso = effectiveNow.toIso8601String();
    final idGen = uuid ?? const Uuid();

    for (final statement in kSchemaV6TablesStatements) {
      await db.execute(statement);
    }
    await db.rawInsert(
      '''
      INSERT OR IGNORE INTO sync_state (
        id, device_id, device_code, device_name, device_role,
        batasi_terkendali_utama, last_pulled_seq, last_sync_status,
        hlc_last_ms, hlc_counter, updated_at
      ) VALUES (
        'default', ?, 'A', 'Perangkat Utama', 'utama',
        1, 0, 'belum_pernah', 0, 0, ?
      )
      ''',
      <Object?>[idGen.v4(), nowIso],
    );

    final syncRows = await db.query(
      'sync_state',
      where: 'id = ?',
      whereArgs: const <Object?>['default'],
      limit: 1,
    );
    final localDeviceId = syncRows.first['device_id'] as String;
    final localDeviceCode = HlcClock.sanitizeDeviceCode(
      syncRows.first['device_code'] as String,
    );
    var hlcLastMs = syncRows.first['hlc_last_ms'] as int;
    var hlcCounter = syncRows.first['hlc_counter'] as int;
    final startHlcMs = hlcLastMs;
    final startHlcCounter = hlcCounter;

    // Tambahkan kolom urutan_baris pada 6 tabel anak untuk menggantikan rowid.
    const childTables = <String>[
      'transaksi_item',
      'transaksi_item_batch',
      'retur_penjualan_item',
      'surat_pesanan_item',
      'pembelian_item',
      'stok_opname_item',
    ];
    for (final table in childTables) {
      await _addColumnIfMissing(
        db,
        table: table,
        column: 'urutan_baris',
        alterSql:
            'ALTER TABLE $table ADD COLUMN urutan_baris INTEGER NOT NULL DEFAULT 0',
      );
    }

    // Tambahkan jejak perangkat & stempel kausal HLC pada mutasi_stok serta dokumen utama.
    await _addColumnIfMissing(
      db,
      table: 'mutasi_stok',
      column: 'source_device_id',
      alterSql: 'ALTER TABLE mutasi_stok ADD COLUMN source_device_id TEXT',
    );
    await _addColumnIfMissing(
      db,
      table: 'mutasi_stok',
      column: 'hlc_timestamp',
      alterSql: 'ALTER TABLE mutasi_stok ADD COLUMN hlc_timestamp TEXT',
    );
    await _addColumnIfMissing(
      db,
      table: 'mutasi_stok',
      column: 'synced_at',
      alterSql: 'ALTER TABLE mutasi_stok ADD COLUMN synced_at TEXT',
    );

    const headerTables = <String>[
      'transaksi',
      'retur_penjualan',
      'surat_pesanan',
      'pembelian',
      'stok_opname',
    ];
    for (final table in headerTables) {
      await _addColumnIfMissing(
        db,
        table: table,
        column: 'source_device_id',
        alterSql: 'ALTER TABLE $table ADD COLUMN source_device_id TEXT',
      );
      await _addColumnIfMissing(
        db,
        table: table,
        column: 'synced_at',
        alterSql: 'ALTER TABLE $table ADD COLUMN synced_at TEXT',
      );
    }

    // Indeks HLC dibuat setelah kolom hlc_timestamp dijamin ada (DB baru maupun upgrade).
    for (final indexSql in kSchemaV6MutasiHlcIndexes) {
      await db.execute(indexSql);
    }

    // Drop sementara trigger immutable agar backfill deterministik aman, lalu recreate persis utuh di finally.
    try {
      for (final triggerName in kSchemaV5MutableTriggersToDropDuringMigration) {
        await db.execute('DROP TRIGGER IF EXISTS $triggerName');
      }

      for (final table in childTables) {
        await db.execute(
          'UPDATE $table SET urutan_baris = rowid WHERE urutan_baris = 0',
        );
      }

      for (final table in headerTables) {
        await db.rawUpdate(
          'UPDATE $table SET source_device_id = ? WHERE source_device_id IS NULL',
          <Object?>[localDeviceId],
        );
      }

      final mutasiRows = await db.rawQuery('''
        SELECT id, waktu_mutasi, source_device_id, hlc_timestamp
        FROM mutasi_stok
        WHERE hlc_timestamp IS NULL OR source_device_id IS NULL
        ORDER BY waktu_mutasi ASC, rowid ASC
      ''');
      for (final row in mutasiRows) {
        final mutasiId = row['id'] as String;
        final existingSource = row['source_device_id'] as String?;
        final existingHlc = row['hlc_timestamp'] as String?;
        String nextHlc;
        if (existingHlc == null) {
          final waktuMs = HlcClock.parseWaktuToEpochMs(
            row['waktu_mutasi'] as String?,
            fallbackMs: effectiveNow.toUtc().millisecondsSinceEpoch,
          );
          final stepped = HlcClock.nextLocal(
            lastMs: hlcLastMs,
            lastCounter: hlcCounter,
            nowMs: waktuMs,
            deviceCode: localDeviceCode,
          );
          hlcLastMs = stepped.lastMs;
          hlcCounter = stepped.lastCounter;
          nextHlc = stepped.hlc;
        } else {
          nextHlc = existingHlc;
        }
        await db.rawUpdate(
          'UPDATE mutasi_stok SET source_device_id = ?, hlc_timestamp = ? WHERE id = ?',
          <Object?>[existingSource ?? localDeviceId, nextHlc, mutasiId],
        );
      }

      if (hlcLastMs != startHlcMs || hlcCounter != startHlcCounter) {
        await db.rawUpdate(
          'UPDATE sync_state SET hlc_last_ms = ?, hlc_counter = ? WHERE id = ?',
          <Object?>[hlcLastMs, hlcCounter, 'default'],
        );
      }
    } finally {
      for (final triggerSql in kSchemaV6RecreateTriggersStatements) {
        await db.execute(triggerSql);
      }
    }
  }

  static Future<void> applyV7Schema(DatabaseExecutor db) async {
    // 1. Pastikan CHECK jenis_mutasi pada mutasi_stok mendukung 'pembatalan_racikan'.
    final mutasiMaster = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'mutasi_stok'",
    );
    final mutasiSql = mutasiMaster.isNotEmpty
        ? ((mutasiMaster.first['sql'] as String?) ?? '')
        : '';
    if (mutasiSql.isNotEmpty && !mutasiSql.contains("'pembatalan_racikan'")) {
      for (final stmt in kSchemaV7MutasiRebuildStatements) {
        await db.execute(stmt);
      }
    }

    // 2. Pastikan CHECK tipe_konflik pada sync_konflik mendukung tipe konflik Fase 4.
    final konflikMaster = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'sync_konflik'",
    );
    final konflikSql = konflikMaster.isNotEmpty
        ? ((konflikMaster.first['sql'] as String?) ?? '')
        : '';
    if (konflikSql.isNotEmpty &&
        !konflikSql.contains("'konflik_shift_ganda'")) {
      for (final stmt in kSchemaV7SyncKonflikRebuildStatements) {
        await db.execute(stmt);
      }
    }

    // 3. Buat 12 tabel baru Fase 4 + indeks + trigger append-only/immutable secara idempoten.
    for (final stmt in kSchemaV7TablesStatements) {
      await db.execute(stmt);
    }

    // 4, 4b, 4c: kolom + CHECK tempo, dipakai ulang oleh migrasi v8 dan jaring
    // onOpen agar urutan ADD COLUMN dulu lalu query terjaga.
    await _ensureV7CompatColumns(db);

    // 4e/4f dipindah ke helper bersama agar dipakai ulang oleh migrasi v8
    // dan jaring kompatibilitas onOpen.
    await _ensureStatusBayarReturSebagian(db);

    // 5. Perbarui trigger immutable transaksi agar juga mengunci kolom v7.
    await db.execute(
      'DROP TRIGGER IF EXISTS trg_transaksi_immutable_fields',
    );
    await db.execute(kTriggerTransaksiImmutableFieldsV7);

    final fkViolations = await db.rawQuery('PRAGMA foreign_key_check');
    if (fkViolations.isNotEmpty) {
      throw StateError(
        'Migrasi skema v7 menemukan pelanggaran foreign_key_check: $fkViolations',
      );
    }
  }

  /// v8: Register NPP. Menutup temuan QA putaran 4 (langkah 4e/4f tidak pernah
  /// berjalan pada basis data yang sudah user_version 7) dan menambah snapshot
  /// immutable nama/bentuk/kekuatan/golongan pada buku mutasi stok.
  static Future<void> applyV8Schema(DatabaseExecutor db) async {
    // Urutan wajib: ADD COLUMN semua kolom v7/v8 sebelum SQL apa pun yang
    // menyebutnya (rebuild 4e, INSERT piutang, SELECT pelunasan sync).
    await _ensureV7CompatColumns(db);
    await _ensureStatusBayarReturSebagian(db);
    await _addNppSnapshotColumns(db);
    for (final stmt in kSchemaV8NppIndexStatements) {
      await db.execute(stmt);
    }
    await db.execute(
      'DROP TRIGGER IF EXISTS trg_transaksi_immutable_fields',
    );
    await db.execute(kTriggerTransaksiImmutableFieldsV7);

    final fkViolations = await db.rawQuery('PRAGMA foreign_key_check');
    if (fkViolations.isNotEmpty) {
      throw StateError(
        'Migrasi skema v8 menemukan pelanggaran foreign_key_check: $fkViolations',
      );
    }
  }

  /// v9: dasar akuntansi Fase 5. Tujuh tabel baru + kolom PPN per satuan +
  /// ambang materialitas + seed COA + trigger. Semua langkah idempoten supaya
  /// bisa dipakai ulang sebagai jaring onOpen pada DB yang user_version-nya
  /// sudah 9 tetapi tabel/kolom/seed-nya belum lengkap.
  static Future<void> applyV9Schema(
    DatabaseExecutor db, {
    bool verifyForeignKeys = true,
  }) async {
    // Kolom dulu: ALTER TABLE tidak boleh menyentuh tabel yang belum ada.
    for (final tableEntry in kSchemaV9AlterColumns.entries) {
      final tableRows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        <Object?>[tableEntry.key],
      );
      if (tableRows.isEmpty) continue;
      final cols = await db.rawQuery('PRAGMA table_info(${tableEntry.key})');
      final existing =
          cols.map((row) => row['name']).whereType<String>().toSet();
      for (final columnEntry in tableEntry.value.entries) {
        if (!existing.contains(columnEntry.key)) {
          await db.execute(columnEntry.value);
        }
      }
    }

    // Jaring CHECK tipe_konflik 'periode_tertutup' (Fase 5) pada basis data
    // yang sudah v8/v9 tetapi sync_konflik masih memakai CHECK lama.
    final konflikMaster = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'sync_konflik'",
    );
    final konflikSql = konflikMaster.isNotEmpty
        ? ((konflikMaster.first['sql'] as String?) ?? '')
        : '';
    if (konflikSql.isNotEmpty &&
        !konflikSql.contains("'periode_tertutup'")) {
      for (final stmt in kSchemaV7SyncKonflikRebuildStatements) {
        await db.execute(stmt);
      }
    }

    // Jaring CHECK tipe_sumber 'pembalikan_bayar' (v0.18) pada basis data
    // yang sudah v9 tetapi CHECK jurnal masih versi sebelum pembalikan.
    final jurnalMaster = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jurnal'",
    );
    final jurnalSql = jurnalMaster.isNotEmpty
        ? ((jurnalMaster.first['sql'] as String?) ?? '')
        : '';
    if (jurnalSql.isNotEmpty && !jurnalSql.contains("'pembalikan_bayar'")) {
      for (final stmt in kSchemaV30JurnalRebuildStatements) {
        await db.execute(stmt);
      }
    }

    for (final statement in kSchemaV9TablesStatements) {
      await db.execute(statement);
    }
    for (final statement in kSchemaV9IndexStatements) {
      await db.execute(statement);
    }
    for (final statement in kSchemaV9TriggerStatements) {
      await db.execute(statement);
    }

    // Seed COA: INSERT OR IGNORE per kode, id deterministik per urutan baris
    // sehingga sama di semua perangkat tanpa generator acak.
    final nowIso = DateTime.now().toIso8601String();
    for (var i = 0; i < kSchemaV9CoaSeedRows.length; i++) {
      final row = kSchemaV9CoaSeedRows[i];
      await db.rawInsert(
        '''
        INSERT OR IGNORE INTO akun (
          id, kode, nama, tipe, saldo_normal, is_sistem, is_aktif,
          created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, 1, 1, ?, ?)
        ''',
        <Object?>[
          kSchemaV9CoaId(i),
          row[0],
          row[1],
          row[2],
          row[3],
          nowIso,
          nowIso,
        ],
      );
    }

    // Backfill retur menyentuh baris lama; trigger append-only retur dilepas
    // sementara dan dipasang lagi setelah backfill selesai.
    await db.execute('DROP TRIGGER IF EXISTS trg_retur_penjualan_no_update');
    for (final statement in kSchemaV9BackfillStatements) {
      await db.rawUpdate(statement);
    }
    await db.execute(kTriggerReturPenjualanNoUpdate);

    // Jalur jaring onOpen memakai verifyForeignKeys: false, konsisten dengan
    // jaring v8 yang tidak memeriksa FK; DB kandidat rusak tetap harus bisa
    // dibuka supaya perbaikan lainnya jalan.
    if (verifyForeignKeys) {
      final fkViolations = await db.rawQuery('PRAGMA foreign_key_check');
      if (fkViolations.isNotEmpty) {
        throw StateError(
          'Migrasi skema v9 menemukan pelanggaran foreign_key_check: $fkViolations',
        );
      }
    }
  }

  /// Backfill v10: batch lama dengan jejak pembelian ber-PPN dihitung ulang
  /// jadi DPP per unit + PPN per unit (idempoten). Batch tanpa jejak
  /// pembelian dibiarkan: fallback harga beli termasuk PPN, perilaku non-PKP.
  /// Aman dipanggil pada DB yang kolomnya belum ditambahkan v9: skip saja,
  /// jaring onOpen akan menjalankan ulang setelah applyV9Schema.
  static Future<void> applyV10Schema(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(batch_obat)');
    final names = cols.map((row) => row['name']).whereType<String>().toSet();
    if (!names.contains('ppn_satuan_dasar') ||
        !names.contains('hpp_tanpa_ppn')) {
      return;
    }
    for (final statement in kSchemaV10BackfillStatements) {
      await db.rawUpdate(statement);
    }
  }

  /// Migrasi v11 (v0.7.0): tabel `akun_kas` dan `rak`, kolom `obat.rak_id`
  /// serta `surat_pesanan.kunci_idempoten`, tipe konflik sync baru, seed
  /// akun kas bawaan, dan backfill rak 1:1 dari `obat.lokasi_rak`.
  /// Seluruh langkah idempoten sehingga aman dijalankan berulang (onCreate,
  /// onUpgrade, maupun jaring onOpen).
  static Future<void> applyV11Schema(DatabaseExecutor db) async {
    // 1. Rebuild CHECK tipe_konflik bila belum mendukung tipe v11.
    final konflikMaster = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'sync_konflik'",
    );
    final konflikSql = konflikMaster.isNotEmpty
        ? ((konflikMaster.first['sql'] as String?) ?? '')
        : '';
    if (konflikSql.isNotEmpty && !konflikSql.contains("'jurnal_beracun'")) {
      for (final statement in kSchemaV11SyncKonflikRebuildStatements) {
        await db.execute(statement);
      }
    }

    // 2. Tabel master baru.
    for (final statement in kSchemaV11TablesStatements) {
      await db.execute(statement);
    }

    // 2b. Rebuild status `gagal` pada sync_applied_events bila belum ada.
    final appliedMaster = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'sync_applied_events'",
    );
    final appliedSql = appliedMaster.isNotEmpty
        ? ((appliedMaster.first['sql'] as String?) ?? '')
        : '';
    if (appliedSql.isNotEmpty && !appliedSql.contains("'gagal'")) {
      for (final statement in kSchemaV11SyncAppliedEventsRebuildStatements) {
        await db.execute(statement);
      }
    }

    // 3. Kolom tambahan pada tabel lama.
    final obatCols = await db.rawQuery('PRAGMA table_info(obat)');
    final obatNames =
        obatCols.map((row) => row['name']).whereType<String>().toSet();
    if (!obatNames.contains('rak_id')) {
      await db.execute(
        'ALTER TABLE obat ADD COLUMN rak_id TEXT REFERENCES rak(id)',
      );
    }
    final spCols = await db.rawQuery('PRAGMA table_info(surat_pesanan)');
    final spNames =
        spCols.map((row) => row['name']).whereType<String>().toSet();
    if (!spNames.contains('kunci_idempoten')) {
      await db.execute(
        'ALTER TABLE surat_pesanan ADD COLUMN kunci_idempoten TEXT',
      );
    }

    // 4. Index (termasuk unique partial untuk akun kas default & kunci SP).
    for (final statement in kSchemaV11IndexStatements) {
      await db.execute(statement);
    }

    // 5. Seed akun kas bawaan (idempoten, hanya bila akun COA tersedia).
    // DB rusak yang user_version-nya sudah tinggi tapi tabel `akun` belum
    // dipulihkan (jaring onOpen) tidak boleh menggagalkan langkah ini.
    final akunMaster = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'akun'",
    );
    final nowIso = DateTime.now().toIso8601String();
    if (akunMaster.isNotEmpty) {
      for (final row in kSchemaV11AkunKasSeedRows) {
        await db.rawInsert(
          '''
          INSERT OR IGNORE INTO akun_kas (
            id, akun_id, kode, nama, jenis, is_default, is_aktif,
            created_at, updated_at
          )
          SELECT ?, a.id, ?, ?, ?, ?, 1, ?, ?
          FROM akun a WHERE a.kode = ?
          ''',
          <Object?>[
            row[0],
            row[1],
            row[2],
            row[3],
            int.parse(row[4]),
            nowIso,
            nowIso,
            row[5],
          ],
        );
      }
    }

    // 6. Backfill rak 1:1 dari nilai `lokasi_rak` yang sudah ada.
    for (final statement in kSchemaV11RakBackfillStatements) {
      await db.rawUpdate(statement);
    }
  }

  /// Skema v12: penanda lemari terkunci pada rak dan jejak apoteker pada
  /// saldo awal. Idempoten untuk jaring onOpen dan percobaan ulang.
  static Future<void> applyV12Schema(DatabaseExecutor db) async {
    final rakCols = await db.rawQuery('PRAGMA table_info(rak)');
    final rakNames =
        rakCols.map((row) => row['name']).whereType<String>().toSet();
    if (rakNames.isNotEmpty && !rakNames.contains('is_lemari_terkunci')) {
      await db.execute(
        'ALTER TABLE rak ADD COLUMN is_lemari_terkunci INTEGER NOT NULL DEFAULT 0',
      );
    }
    final saldoCols = await db.rawQuery('PRAGMA table_info(saldo_awal_akun)');
    final saldoNames =
        saldoCols.map((row) => row['name']).whereType<String>().toSet();
    if (saldoNames.isNotEmpty && !saldoNames.contains('nama_apoteker')) {
      await db.execute(
        'ALTER TABLE saldo_awal_akun ADD COLUMN nama_apoteker TEXT',
      );
    }
    if (saldoNames.isNotEmpty && !saldoNames.contains('nomor_sipa')) {
      await db.execute(
        'ALTER TABLE saldo_awal_akun ADD COLUMN nomor_sipa TEXT',
      );
    }
    final jurnalCols = await db.rawQuery('PRAGMA table_info(jurnal)');
    if (jurnalCols.isNotEmpty) {
      for (final statement in kSchemaV12IndexStatements) {
        await db.execute(statement);
      }
    }
  }

  /// Skema v13: absensi, jadwal kerja, target penjualan, member poin.
  /// Idempoten untuk jaring onOpen dan percobaan ulang. Kolom analitik
  /// (lead time/safety stock per obat) ditambahkan di sini juga, tanpa
  /// menaikkan user_version, sehingga DB v0.8.0 tetap mendapat kolom via
  /// jaring onOpen.
  static Future<void> applyV13Schema(DatabaseExecutor db) async {
    for (final statement in kSchemaV13TablesStatements) {
      await db.execute(statement);
    }
    await _addObatAnalitikColumns(db);
  }

  static Future<void> _addObatAnalitikColumns(DatabaseExecutor db) async {
    final obatCols = await db.rawQuery('PRAGMA table_info(obat)');
    final obatNames =
        obatCols.map((row) => row['name']).whereType<String>().toSet();
    if (obatNames.isNotEmpty) {
      if (!obatNames.contains('lead_time_hari')) {
        await db.execute(kSchemaV13AlterObatLeadTime);
      }
      if (!obatNames.contains('safety_stock')) {
        await db.execute(kSchemaV13AlterObatSafetyStock);
      }
    }
  }

  /// True bila tabel/kolom/seed COA v9 belum lengkap pada DB yang sudah
  /// membaca user_version 9 (jaring kompatibilitas onOpen).
  static Future<bool> _needsV9Compat(DatabaseExecutor db) async {
    const v9Tables = <String>[
      'akun',
      'jurnal',
      'jurnal_baris',
      'periode_akuntansi',
      'periode_tutup_konfirmasi',
      'saldo_awal_akun',
      'jurnal_manual_draf',
    ];
    for (final table in v9Tables) {
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        <Object?>[table],
      );
      if (rows.isEmpty) return true;
    }
    final pengaturanCols = await db.rawQuery(
      'PRAGMA table_info(pengaturan_apotek)',
    );
    if (!pengaturanCols
        .any((row) => row['name'] == 'ambang_materialitas_persen')) {
      return true;
    }
    final coaCount = await db.rawQuery(
      'SELECT COUNT(*) AS jumlah FROM akun WHERE is_sistem = 1',
    );
    return ((coaCount.first['jumlah'] as int?) ?? 0) <
        kSchemaV9CoaSeedRows.length;
  }

  static Future<bool> _needsStatusBayarCompat(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'transaksi'",
    );
    final sql = rows.isEmpty ? '' : ((rows.first['sql'] as String?) ?? '');
    return sql.isNotEmpty &&
        !sql.contains(
          "status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')",
        );
  }

  /// CHECK jurnal belum mendukung 'pembalikan_bayar' (v0.18): perlu rebuild.
  static Future<bool> _needsJurnalPembalikanCompat(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'jurnal'",
    );
    final sql = rows.isEmpty ? '' : ((rows.first['sql'] as String?) ?? '');
    return sql.isNotEmpty && !sql.contains("'pembalikan_bayar'");
  }

  static const Map<String, Map<String, String>> _v7CompatColumns =
      <String, Map<String, String>>{
    'pengaturan_apotek': <String, String>{
      'auto_cut_thermal':
          'ALTER TABLE pengaturan_apotek ADD COLUMN auto_cut_thermal INTEGER NOT NULL DEFAULT 1 CHECK (auto_cut_thermal IN (0, 1))',
      'wajib_pin_shift':
          'ALTER TABLE pengaturan_apotek ADD COLUMN wajib_pin_shift INTEGER NOT NULL DEFAULT 0 CHECK (wajib_pin_shift IN (0, 1))',
      'wajib_apj_aksi_sensitif':
          'ALTER TABLE pengaturan_apotek ADD COLUMN wajib_apj_aksi_sensitif INTEGER NOT NULL DEFAULT 1 CHECK (wajib_apj_aksi_sensitif IN (0, 1))',
      'jam_operasional':
          'ALTER TABLE pengaturan_apotek ADD COLUMN jam_operasional TEXT',
    },
    'transaksi': <String, String>{
      'shift_id':
          'ALTER TABLE transaksi ADD COLUMN shift_id TEXT REFERENCES shift_kasir(id)',
      'petugas_id':
          'ALTER TABLE transaksi ADD COLUMN petugas_id TEXT REFERENCES pengguna(id)',
      'resep_id':
          'ALTER TABLE transaksi ADD COLUMN resep_id TEXT REFERENCES resep(id)',
      'tuslah_embalase':
          'ALTER TABLE transaksi ADD COLUMN tuslah_embalase INTEGER NOT NULL DEFAULT 0 CHECK (tuslah_embalase >= 0)',
      'status_bayar':
          "ALTER TABLE transaksi ADD COLUMN status_bayar TEXT NOT NULL DEFAULT 'lunas' CHECK (status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian'))",
      'total_tagihan':
          'ALTER TABLE transaksi ADD COLUMN total_tagihan INTEGER NOT NULL DEFAULT 0 CHECK (total_tagihan >= 0)',
      'dibayar_dp':
          'ALTER TABLE transaksi ADD COLUMN dibayar_dp INTEGER NOT NULL DEFAULT 0 CHECK (dibayar_dp >= 0)',
      'sisa_piutang':
          'ALTER TABLE transaksi ADD COLUMN sisa_piutang INTEGER NOT NULL DEFAULT 0 CHECK (sisa_piutang >= 0)',
    },
    'retur_penjualan': <String, String>{
      'nilai_potong_piutang':
          'ALTER TABLE retur_penjualan ADD COLUMN nilai_potong_piutang INTEGER NOT NULL DEFAULT 0 CHECK (nilai_potong_piutang >= 0)',
    },
    'piutang': <String, String>{
      'dibuat_oleh':
          "ALTER TABLE piutang ADD COLUMN dibuat_oleh TEXT CHECK (dibuat_oleh IS NULL OR dibuat_oleh IN ('apj', 'apoteker_pendamping', 'ttk', 'kasir'))",
      'voided_at': 'ALTER TABLE piutang ADD COLUMN voided_at TEXT',
      'retur_offset_awal':
          'ALTER TABLE piutang ADD COLUMN retur_offset_awal INTEGER NOT NULL DEFAULT 0 CHECK (retur_offset_awal >= 0)',
    },
    'piutang_pembayaran': <String, String>{
      'diterima_oleh':
          "ALTER TABLE piutang_pembayaran ADD COLUMN diterima_oleh TEXT CHECK (diterima_oleh IS NULL OR diterima_oleh IN ('apj', 'apoteker_pendamping', 'ttk', 'kasir'))",
    },
  };

  /// True bila ada kolom v7 (4, 4b, 4c, 4d) yang hilang pada DB kandidat.
  static Future<bool> _needsV7CompatColumns(DatabaseExecutor db) async {
    for (final entry in _v7CompatColumns.entries) {
      final tableRows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        <Object?>[entry.key],
      );
      if (tableRows.isEmpty) continue;
      final cols = await db.rawQuery('PRAGMA table_info(${entry.key})');
      final existing =
          cols.map((row) => row['name']).whereType<String>().toSet();
      if (entry.value.keys.any((column) => !existing.contains(column))) {
        return true;
      }
    }
    return await _needsTempoCheck(db);
  }

  static Future<bool> _needsTempoCheck(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'transaksi'",
    );
    final sql = rows.isEmpty ? '' : ((rows.first['sql'] as String?) ?? '');
    return sql.isNotEmpty && !sql.contains("'tempo'");
  }

  /// Kolom + CHECK v7 (4, 4b, 4c, 4d) secara idempoten. WAJIB dijalankan
  /// sebelum SQL mana pun yang menyebut kolom-kolom ini (rebuild 4e, INSERT
  /// piutang, SELECT pelunasan sync), agar DB kandidat v7 tidak gagal dibuka.
  static Future<void> _ensureV7CompatColumns(DatabaseExecutor db) async {
    final needsTempoCheck = await _needsTempoCheck(db);
    final transaksiColumns = await db.rawQuery('PRAGMA table_info(transaksi)');
    final needsSisaPiutang = needsTempoCheck ||
        !transaksiColumns.any((row) => row['name'] == 'sisa_piutang');
    for (final tableEntry in _v7CompatColumns.entries) {
      final tableRows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        <Object?>[tableEntry.key],
      );
      if (tableRows.isEmpty) continue;
      final cols = await db.rawQuery('PRAGMA table_info(${tableEntry.key})');
      final existing =
          cols.map((row) => row['name']).whereType<String>().toSet();
      for (final columnEntry in tableEntry.value.entries) {
        if (!existing.contains(columnEntry.key)) {
          await db.execute(columnEntry.value);
        }
      }
    }

    // 4b. CHECK metode_bayar harus mendukung 'tempo' sebelum backfill menulis
    // nilai piutang. Rebuild berjalan setelah semua kolom ditambahkan.
    if (needsTempoCheck) {
      for (final stmt in kSchemaV7TransaksiRebuildStatements) {
        await db.execute(stmt);
      }
    }

    // 4c. Backfill boleh mengubah kolom finansial, jadi trigger immutable
    // dilepas dulu dan dipasang lagi oleh pemanggil setelah semua repair.
    await db.execute(
      'DROP TRIGGER IF EXISTS trg_transaksi_immutable_fields',
    );
    await db.rawUpdate(
      "UPDATE transaksi SET status_bayar = CASE WHEN metode_bayar = 'tempo' THEN 'belum_lunas' WHEN status_transaksi = 'dibatalkan' THEN 'void' ELSE 'lunas' END WHERE status_bayar IS NULL OR status_bayar = ''",
    );
    await db.rawUpdate(
      'UPDATE transaksi SET total_tagihan = total_bayar WHERE total_tagihan = 0',
    );
    await db.rawUpdate(
      "UPDATE transaksi SET dibayar_dp = CASE WHEN metode_bayar = 'tempo' THEN 0 ELSE total_bayar END WHERE dibayar_dp = 0",
    );
    if (needsSisaPiutang) {
      await db.rawUpdate(
        "UPDATE transaksi SET sisa_piutang = CASE WHEN metode_bayar = 'tempo' THEN total_bayar ELSE 0 END WHERE sisa_piutang = 0 AND status_transaksi IN ('selesai', 'retur_sebagian')",
      );
    }

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_transaksi_waktu ON transaksi(waktu_transaksi DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_transaksi_status ON transaksi(status_transaksi, waktu_transaksi DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_transaksi_shift ON transaksi(shift_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_transaksi_resep ON transaksi(resep_id)',
    );
  }

  static Future<bool> _needsNppSnapshotCompat(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'mutasi_stok'",
    );
    if (rows.isEmpty) return false;
    final cols = await db.rawQuery('PRAGMA table_info(mutasi_stok)');
    return !cols.any((row) => row['name'] == 'nama_obat_snapshot');
  }

  static Future<void> _ensureStatusBayarReturSebagian(
    DatabaseExecutor db,
  ) async {
    // 4e. Pastikan CHECK status_bayar mendukung 'retur_sebagian' pada basis data
    // v7 yang dibuat sebelum nilai ini ada. Nilai lama disalin apa adanya.
    if (await _needsStatusBayarCompat(db)) {
      for (final stmt in kSchemaV7StatusBayarRebuildStatements) {
        await db.execute(stmt);
      }
    }

    // 4f. Selaraskan status_bayar lama: Tempo yang pernah diretur sebagian dan
    // masih bersisa tagihan ditandai retur_sebagian. Trigger immutable menolak
    // UPDATE pada transaksi dibatalkan/retur_penuh, jadi keduanya tidak disentuh.
    await db.rawUpdate('''
      UPDATE transaksi
      SET status_bayar = CASE
        WHEN metode_bayar = 'tempo'
          AND sisa_piutang > 0
          AND status_transaksi = 'retur_sebagian' THEN 'retur_sebagian'
        WHEN metode_bayar = 'tempo' AND sisa_piutang > 0 THEN 'belum_lunas'
        ELSE 'lunas'
      END
      WHERE status_transaksi IN ('selesai', 'retur_sebagian')
    ''');
  }

  /// Tambah kolom snapshot NPP bila belum ada, backfill dari dokumen lama, lalu
  /// pasang kembali trigger append-only yang sempat dilepas saat backfill.
  static Future<bool> _addNppSnapshotColumns(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(mutasi_stok)');
    final existing = cols.map((row) => row['name']).whereType<String>().toSet();
    final missing = kSchemaV8NppSnapshotColumns.keys
        .where((column) => !existing.contains(column))
        .toList(growable: false);
    if (missing.isEmpty) return false;

    await db.execute('DROP TRIGGER IF EXISTS trg_mutasi_stok_no_update');
    for (final column in missing) {
      await db.execute(kSchemaV8NppSnapshotColumns[column]!);
    }
    for (final stmt in kSchemaV8NppBackfillStatements) {
      await db.rawUpdate(stmt);
    }
    await db.execute(kTriggerMutasiStokNoUpdate);
    return true;
  }

  static Future<bool> _addColumnIfMissing(
    DatabaseExecutor db, {
    required String table,
    required String column,
    required String alterSql,
  }) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute(alterSql);
      return true;
    }
    return false;
  }

  Future<void> close() => db.close();
}
