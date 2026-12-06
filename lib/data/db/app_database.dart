import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'schema.dart';

class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static const int schemaVersion = 5;
  static const String defaultDbFileName = 'apotek_pribadi.db';

  static Future<AppDatabase> openDefault() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dbFolder = await getDatabasesPath();
    final dbPath = p.join(dbFolder, defaultDbFileName);
    return openAtPath(dbPath);
  }

  static Future<AppDatabase> openAtPath(
    String dbPath, {
    DatabaseFactory? factory,
    int version = schemaVersion,
  }) async {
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
      return AppDatabase._(database);
    }
    final database = await openDatabase(
      dbPath,
      version: version,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onOpen: _onOpen,
    );
    return AppDatabase._(database);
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
    return AppDatabase._(database);
  }

  // Foreign keys diaktifkan di onOpen (setelah migrasi tabel v5 selesai) agar rebuild tabel batch_obat aman.
  static Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = OFF');
  }

  static Future<void> _onOpen(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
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

  Future<void> close() => db.close();
}
