import 'package:sqflite/sqflite.dart';

import '../../domain/enums/pembelian_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/supplier.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';

class SupplierRepository {
  SupplierRepository(
    this._appDb, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<String> generateNextKodeSupplier() async {
    final rows = await _db.rawQuery(
      "SELECT kode_supplier FROM supplier WHERE kode_supplier LIKE 'SUP-%'",
    );
    var maxNum = 0;
    for (final row in rows) {
      final code = (row['kode_supplier'] as String?) ?? '';
      final match = RegExp(r'^SUP-(\d+)$').firstMatch(code.trim());
      if (match != null) {
        final value = int.tryParse(match.group(1)!) ?? 0;
        if (value > maxNum) maxNum = value;
      }
    }
    return 'SUP-${(maxNum + 1).toString().padLeft(4, '0')}';
  }

  Future<Supplier> saveSupplier(Supplier supplier) async {
    if (supplier.kodeSupplier.trim().isEmpty) {
      throw const DomainValidationException('Kode supplier wajib diisi.');
    }
    if (supplier.namaSupplier.trim().isEmpty) {
      throw const DomainValidationException('Nama supplier wajib diisi.');
    }
    if (supplier.terminHariDefault < 0) {
      throw const DomainValidationException(
        'Termin hari default tidak boleh negatif.',
      );
    }

    String? normalizedCdobDate;
    if ((supplier.tglBerlakuCdob ?? '').trim().isNotEmpty) {
      normalizedCdobDate = parseTanggalEd(supplier.tglBerlakuCdob!.trim());
    }

    final nowIso = _clock().toIso8601String();
    final toSave = supplier.copyWith(
      tglBerlakuCdob: normalizedCdobDate ?? supplier.tglBerlakuCdob,
      updatedAt: nowIso,
    );

    try {
      await _db.transaction((txn) async {
        final existing = await txn.query(
          'supplier',
          columns: <String>['id'],
          where: 'id = ?',
          whereArgs: <Object?>[toSave.id],
          limit: 1,
        );
        final map = toSave.toDbMap();
        if (existing.isEmpty) {
          await txn.insert('supplier', map);
        } else {
          map.remove('created_at');
          await txn.update(
            'supplier',
            map,
            where: 'id = ?',
            whereArgs: <Object?>[toSave.id],
          );
        }
      });
    } on DatabaseException catch (e) {
      final msg = e.toString();
      if (msg.contains('supplier.kode_supplier')) {
        throw DomainValidationException(
          'Kode supplier "${toSave.kodeSupplier.trim()}" sudah digunakan.',
        );
      }
      rethrow;
    }

    return (await getSupplierById(toSave.id))!;
  }

  Future<void> arsipkanSupplier(String supplierId) async {
    final updated = await _db.update(
      'supplier',
      <String, Object?>{
        'is_aktif': 0,
        'updated_at': _clock().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>[supplierId],
    );
    if (updated == 0) {
      throw const DomainValidationException('Supplier tidak ditemukan.');
    }
  }

  Future<void> aktifkanKembaliSupplier(String supplierId) async {
    final updated = await _db.update(
      'supplier',
      <String, Object?>{
        'is_aktif': 1,
        'updated_at': _clock().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>[supplierId],
    );
    if (updated == 0) {
      throw const DomainValidationException('Supplier tidak ditemukan.');
    }
  }

  Future<Supplier?> getSupplierById(String supplierId) async {
    final rows = await _db.query(
      'supplier',
      where: 'id = ?',
      whereArgs: <Object?>[supplierId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Supplier.fromDbMap(rows.first);
  }

  Future<List<Supplier>> listSuppliers({
    String query = '',
    JenisPemasok? jenisFilter,
    bool includeArchived = false,
  }) async {
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (!includeArchived) {
      whereClauses.add('is_aktif = 1');
    }
    if (jenisFilter != null) {
      whereClauses.add('jenis_pemasok = ?');
      args.add(jenisFilter.dbValue);
    }

    final rows = await _db.query(
      'supplier',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'is_aktif DESC, nama_supplier ASC',
    );

    final q = query.trim().toLowerCase();
    final all = rows.map(Supplier.fromDbMap).toList();
    if (q.isEmpty) return all;

    return all.where((s) {
      return s.namaSupplier.toLowerCase().contains(q) ||
          s.kodeSupplier.toLowerCase().contains(q) ||
          (s.noIzinPbf ?? '').toLowerCase().contains(q) ||
          (s.namaSales ?? '').toLowerCase().contains(q);
    }).toList();
  }
}
