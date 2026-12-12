import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/defecta.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/surat_pesanan.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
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
    final rakRows = await _db.rawQuery(
      'SELECT id, nama, is_lemari_terkunci FROM rak',
    );
    final rakById = <String, Map<String, Object?>>{
      for (final r in rakRows) r['id'] as String: r,
    };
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
          namaRak: obat.rakId == null
              ? null
              : rakById[obat.rakId!]?['nama'] as String?,
          rakTerkunci: !obat.golonganObat.isNpp ||
              (obat.rakId != null &&
                  ((rakById[obat.rakId!]?['is_lemari_terkunci'] as int?) ??
                          0) ==
                      1),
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
    JenisSp? jenisSp,
  }) {
    final sorted = items
        .map((e) => '${e.obat.id}:${e.qtyUsul}')
        .toList(growable: false)
      ..sort();
    final payload = sorted.join('|');
    final hash = sha256.convert(utf8.encode(payload)).toString();
    final hari = tanggal.toIso8601String().substring(0, 10);
    final golongan = jenisSp == null ? '' : ':${jenisSp.dbValue}';
    return 'defecta:$hari:$supplierId$golongan:$hash';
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
    return _buatSpSatuGolongan(
      items: items,
      supplierId: supplierId,
      jenisSp: jenisSp,
      today: today,
      namaApoteker: namaApoteker,
      nomorSipa: nomorSipa,
    );
  }

  /// Memecah item defecta menjadi beberapa draf SP, satu per jenis SP.
  /// Narkotika dipecah lagi jadi satu SP per obat (Permenkes 5/2023).
  /// Idempoten per (tanggal, supplier, jenis SP, isi item); menekan tombol
  /// dua kali tidak menggandakan SP mana pun.
  Future<List<SuratPesananDetail>> jadikanSpPerGolongan({
    required List<DefectaItem> items,
    required String supplierId,
    DateTime? tanggal,
    String? namaApoteker,
    String? nomorSipa,
    String? aktorId,
  }) async {
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Tidak ada item defecta untuk dijadikan Surat Pesanan.',
      );
    }
    final aktor =
        aktorId == null ? null : await loadPenggunaInExecutor(_db, aktorId);
    if (aktor != null && !aktor.peran.isApoteker) {
      final npp = items.where((e) => _isNpp(e.obat.jenisSp)).toList();
      if (npp.isNotEmpty) {
        throw AuthorizationException(
          'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak dapat '
          'menerbitkan SP ${npp.first.obat.jenisSp.label}. SP golongan NPP '
          '(narkotika/psikotropika/prekursor) hanya untuk APJ atau Apoteker.',
        );
      }
    }

    final today = tanggal ?? _clock();
    final groups = <JenisSp, List<DefectaItem>>{};
    for (final item in items) {
      groups.putIfAbsent(item.obat.jenisSp, () => <DefectaItem>[]).add(item);
    }
    final hasil = <SuratPesananDetail>[];
    for (final jenis in JenisSp.values) {
      final kelompok = groups[jenis];
      if (kelompok == null || kelompok.isEmpty) continue;
      if (jenis == JenisSp.narkotika) {
        for (final satu in kelompok) {
          hasil.add(
            await _buatSpSatuGolongan(
              items: <DefectaItem>[satu],
              supplierId: supplierId,
              jenisSp: jenis,
              today: today,
              namaApoteker: namaApoteker,
              nomorSipa: nomorSipa,
            ),
          );
        }
        continue;
      }
      hasil.add(
        await _buatSpSatuGolongan(
          items: kelompok,
          supplierId: supplierId,
          jenisSp: jenis,
          today: today,
          namaApoteker: namaApoteker,
          nomorSipa: nomorSipa,
        ),
      );
    }
    return List<SuratPesananDetail>.unmodifiable(hasil);
  }

  bool _isNpp(JenisSp jenisSp) =>
      jenisSp == JenisSp.narkotika ||
      jenisSp == JenisSp.psikotropika ||
      jenisSp == JenisSp.prekursor;

  Future<SuratPesananDetail> _buatSpSatuGolongan({
    required List<DefectaItem> items,
    required String supplierId,
    required JenisSp jenisSp,
    required DateTime today,
    String? namaApoteker,
    String? nomorSipa,
  }) async {
    final kunci = kunciIdempoten(
      tanggal: today,
      supplierId: supplierId,
      items: items,
      jenisSp: jenisSp,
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
