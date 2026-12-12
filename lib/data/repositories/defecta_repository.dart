import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../domain/enums/pembelian_enums.dart';
import '../../domain/models/defecta.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/surat_pesanan.dart';
import '../db/app_database.dart';
import 'obat_repository.dart';
import 'pembelian_repository.dart';

/// Daftar belanja otomatis (defecta) dan pembuatan Surat Pesanan darinya.
///
/// Deterministik: data stok dan tanggal yang sama selalu menghasilkan daftar,
/// urutan, dan qty usul yang sama. Obat tanpa `stok_minimal` (> 0) tidak
/// pernah masuk daftar.
class DefectaRepository {
  DefectaRepository(
    this._appDb, {
    ObatRepository? obatRepository,
    PembelianRepository? pembelianRepository,
    DateTime Function()? clock,
  })  : _obat = obatRepository ?? ObatRepository(_appDb),
        _pembelian = pembelianRepository ?? PembelianRepository(_appDb),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final ObatRepository _obat;
  final PembelianRepository _pembelian;
  final DateTime Function() _clock;

  Database get _db => _appDb.db;

  Future<List<DefectaItem>> listDefecta({DateTime? hariIni}) async {
    final today = hariIni ?? _clock();
    final result = await _obat.listObatSummaries(
      hariIni: today,
      includeArchived: false,
    );
    final items = <DefectaItem>[];
    for (final summary in result.items) {
      final obat = summary.obat;
      if (!obat.isAktif || !obat.statusDijual) continue;
      if (obat.stokMinimal <= 0) continue;
      final qtyUsul = obat.stokMinimal - summary.totalStokLayakJual;
      if (qtyUsul <= 0) continue;
      final satuanDasar = summary.satuanList.firstWhere(
        (s) => s.isSatuanDasar,
        orElse: () => throw DomainValidationException(
          'Obat "${obat.namaObat}" tidak memiliki satuan dasar.',
        ),
      );
      items.add(
        DefectaItem(
          obat: obat,
          satuanDasar: satuanDasar,
          stokLayakJual: summary.totalStokLayakJual,
          stokMinimal: obat.stokMinimal,
          qtyUsul: qtyUsul,
        ),
      );
    }
    items.sort((a, b) {
      final byName =
          a.obat.namaObat.toLowerCase().compareTo(b.obat.namaObat.toLowerCase());
      if (byName != 0) return byName;
      return a.obat.id.compareTo(b.obat.id);
    });
    return List<DefectaItem>.unmodifiable(items);
  }

  /// Kunci idempoten deterministik untuk satu tanggal + supplier + isi item.
  /// Tombol "Jadikan SP" ditekan dua kali pada hari sama tidak membuat SP
  /// kedua karena kunci ini dipakai `surat_pesanan.kunci_idempoten`.
  String kunciIdempoten({
    required DateTime tanggal,
    required String supplierId,
    required List<DefectaItem> items,
  }) {
    final sorted = items
        .map((e) => '${e.obat.id}:${e.qtyUsul}')
        .toList(growable: false)
      ..sort();
    final payload = sorted.join('|');
    final hash = sha256.convert(utf8.encode(payload)).toString();
    final hari = tanggal.toIso8601String().substring(0, 10);
    return 'defecta:$hari:$supplierId:$hash';
  }

  /// Membuat SP draft dari item defecta untuk satu supplier. Semua item wajib
  /// berjenis SP sama. Idempoten terhadap kunci tanggal+supplier+isi.
  Future<SuratPesananDetail> jadikanSp({
    required List<DefectaItem> items,
    required String supplierId,
    required JenisSp jenisSp,
    DateTime? tanggal,
    String? namaApoteker,
    String? nomorSipa,
  }) async {
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Tidak ada item defecta untuk dijadikan Surat Pesanan.',
      );
    }
    for (final item in items) {
      if (item.obat.jenisSp != jenisSp) {
        throw DomainValidationException(
          'Item "${item.obat.namaObat}" berjenis SP ${item.obat.jenisSp.label}, '
          'tidak dapat dicampur ke SP ${jenisSp.label}.',
        );
      }
    }
    final today = tanggal ?? _clock();
    final kunci = kunciIdempoten(
      tanggal: today,
      supplierId: supplierId,
      items: items,
    );
    final existing = await _db.query(
      'surat_pesanan',
      columns: <String>['id'],
      where: 'kunci_idempoten = ?',
      whereArgs: <Object?>[kunci],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      return (await _pembelian
          .getSuratPesananDetail(existing.first['id'] as String))!;
    }
    final nomor = await _pembelian.generateNextNomorSp(
      jenisSp,
      tanggal: today,
    );
    final inputItems = <SuratPesananItemInput>[
      for (final item in items)
        SuratPesananItemInput(
          obat: item.obat,
          satuan: item.satuanDasar,
          qtyPesanInput: item.qtyUsul,
          catatan: 'Defecta otomatis',
        ),
    ];
    return _pembelian.saveDraftSuratPesanan(
      nomorSp: nomor,
      jenisSp: jenisSp,
      supplierId: supplierId,
      tanggalSpInput: today.toIso8601String().substring(0, 10),
      namaApoteker: namaApoteker,
      nomorSipa: nomorSipa,
      catatan: 'Dibuat otomatis dari defecta ${today.toIso8601String().substring(0, 10)}',
      items: inputItems,
      kunciIdempoten: kunci,
    );
  }
}
