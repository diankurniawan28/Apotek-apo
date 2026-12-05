import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'schema.dart';

class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static const int schemaVersion = 1;
  static const String defaultDbFileName = 'apotek_pribadi.db';

  static Future<AppDatabase> openDefault() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dbFolder = await getDatabasesPath();
    final dbPath = p.join(dbFolder, defaultDbFileName);
    final database = await openDatabase(
      dbPath,
      version: schemaVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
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
      ),
    );
    return AppDatabase._(database);
  }

  static Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  static Future<void> _onCreate(Database db, int version) async {
    for (final statement in kSchemaStatements) {
      await db.execute(statement);
    }
  }

  Future<void> close() => db.close();
}
