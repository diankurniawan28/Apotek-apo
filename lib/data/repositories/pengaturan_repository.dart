import 'package:sqflite/sqflite.dart';

import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengaturan_apotek.dart';
import '../db/app_database.dart';
import 'sync_db_helper.dart';

class PengaturanRepository {
  PengaturanRepository(
    this._appDb, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<PengaturanApotek> getPengaturan() async {
    return getPengaturanInExecutor(_db);
  }

  Future<PengaturanApotek> getPengaturanInExecutor(
    DatabaseExecutor executor,
  ) async {
    final rows = await executor.query(
      'pengaturan_apotek',
      where: 'id = ?',
      whereArgs: const <Object?>['default'],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      return PengaturanApotek.fromDbMap(rows.first);
    }
    final hasV7 = await hasV7Fase4Schema(executor);
    final fallback = PengaturanApotek.defaultConfig(
      updatedAt: _clock().toUtc().toIso8601String(),
    );
    await executor.insert(
      'pengaturan_apotek',
      fallback.toDbMap(includeV7: hasV7),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final inserted = await executor.query(
      'pengaturan_apotek',
      where: 'id = ?',
      whereArgs: const <Object?>['default'],
      limit: 1,
    );
    return inserted.isNotEmpty
        ? PengaturanApotek.fromDbMap(inserted.first)
        : fallback;
  }

  Future<PengaturanApotek> savePengaturan(PengaturanApotek input) async {
    if (input.namaApotek.trim().isEmpty) {
      throw const DomainValidationException('Nama apotek wajib diisi.');
    }
    if (input.lebarKertasMm != 58 && input.lebarKertasMm != 80) {
      throw const DomainValidationException(
        'Lebar kertas thermal hanya mendukung 58 mm atau 80 mm.',
      );
    }
    if (input.pembulatanTunaiKelipatan != 0 &&
        input.pembulatanTunaiKelipatan != 100 &&
        input.pembulatanTunaiKelipatan != 500) {
      throw const DomainValidationException(
        'Pembulatan tunai hanya mendukung 0, 100, atau 500.',
      );
    }
    if (input.ambangMaterialitasPersen < 1 ||
        input.ambangMaterialitasPersen > 100) {
      throw const DomainValidationException(
        'Ambang materialitas wajib 1 sampai 100 persen.',
      );
    }

    final now = _clock();
    final updated = input.copyWith(
      updatedAt: now.toUtc().toIso8601String(),
    );

    await _db.transaction((txn) async {
      final hasV7 = await hasV7Fase4Schema(txn);
      final map = updated.toDbMap(includeV7: hasV7);
      final count = await txn.update(
        'pengaturan_apotek',
        map,
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
      if (count == 0) {
        await txn.insert('pengaturan_apotek', map);
      }
      if (await hasV5SyncSchema(txn)) {
        // Printer MAC/nama dan auto-cut bersifat lokal per perangkat dan tidak boleh ikut disinkronkan.
        final syncPayload = Map<String, Object?>.from(map)
          ..remove('printer_mac_address')
          ..remove('printer_nama')
          ..remove('auto_cut_thermal');
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'pengaturan_apotek',
          aggregateId: 'default',
          eventType: 'pengaturan_updated',
          payload: <String, Object?>{'pengaturan': syncPayload},
          now: now,
        );
      }
    });
    return getPengaturan();
  }

  Future<PengaturanApotek> savePrinter({
    required String macAddress,
    required String printerName,
  }) async {
    await _db.transaction((txn) async {
      await getPengaturanInExecutor(txn);
      // Pengaturan printer bersifat lokal per perangkat; jangan ubah updated_at
      // agar tidak mengalahkan pembaruan profil apotek hasil sinkronisasi.
      await txn.update(
        'pengaturan_apotek',
        <String, Object?>{
          'printer_mac_address': macAddress.trim(),
          'printer_nama': printerName.trim(),
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
    });
    return getPengaturan();
  }

  Future<PengaturanApotek> clearPrinter() async {
    await _db.transaction((txn) async {
      await getPengaturanInExecutor(txn);
      await txn.update(
        'pengaturan_apotek',
        <String, Object?>{
          'printer_mac_address': null,
          'printer_nama': null,
        },
        where: 'id = ?',
        whereArgs: const <Object?>['default'],
      );
    });
    return getPengaturan();
  }
}
