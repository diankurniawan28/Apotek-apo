import 'package:sqflite/sqflite.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';

/// Satu baris Register NPP (obat terkendali) yang sudah diperkaya snapshot
/// immutable dan saldo berjalan.
class RegisterNppRow {
  const RegisterNppRow({
    required this.id,
    required this.waktuMutasi,
    required this.jenisMutasiLabel,
    required this.namaObat,
    required this.bentukSediaan,
    required this.kekuatan,
    required this.golonganLabel,
    required this.nomorBatch,
    required this.tanggalEd,
    required this.qtyMasuk,
    required this.qtyKeluar,
    required this.efekStok,
    required this.masuk,
    required this.nomorDokumen,
    required this.tujuanPenyerahan,
    required this.nomorResep,
    required this.pasien,
    required this.petugas,
    required this.catatan,
    required this.saldoSetelah,
  });

  final String id;
  final String waktuMutasi;
  final String jenisMutasiLabel;
  final String namaObat;
  final String? bentukSediaan;
  final String? kekuatan;
  final String golonganLabel;
  final String nomorBatch;
  final String tanggalEd;
  final int qtyMasuk;
  final int qtyKeluar;

  /// Perubahan saldo bersih (aktif + karantina) pada baris ini.
  final int efekStok;
  final bool masuk;
  final String? nomorDokumen;
  final String? tujuanPenyerahan;
  final String? nomorResep;
  final String? pasien;
  final String petugas;
  final String? catatan;
  final int saldoSetelah;

  String get tanggalMutasi => waktuMutasi.length >= 10
      ? waktuMutasi.substring(0, 10)
      : waktuMutasi;

  /// Qty bertanda sesuai arah mutasi, dipakai pada CSV dan ringkasan.
  int get jumlahBertanda => masuk ? efekStok.abs() : -efekStok.abs();

  String get sediaanKekuatan => <String>[
    if ((bentukSediaan ?? '').trim().isNotEmpty) bentukSediaan!.trim(),
    if ((kekuatan ?? '').trim().isNotEmpty) kekuatan!.trim(),
  ].join(' ');
}

/// Hasil query Register NPP: baris mutasi dalam periode + saldo awal/akhir.
class RegisterNppResult {
  const RegisterNppResult({
    required this.rows,
    required this.saldoAwal,
    required this.saldoAkhir,
    required this.dari,
    required this.sampai,
    required this.kategori,
  });

  final List<RegisterNppRow> rows;
  final int saldoAwal;
  final int saldoAkhir;
  final String dari;
  final String sampai;
  final RegisterNppKategori kategori;

  int get totalMasuk =>
      rows.where((r) => r.masuk).fold<int>(0, (acc, r) => acc + r.efekStok);

  int get totalKeluar => rows
      .where((r) => !r.masuk)
      .fold<int>(0, (acc, r) => acc - r.efekStok);
}

/// Baca-saja Register NPP: menurunkan seluruh baris dari buku mutasi stok
/// (tanpa tabel register terpisah) memakai snapshot immutable v8.
class RegisterNppRepository {
  RegisterNppRepository(this._appDb);

  final AppDatabase _appDb;

  Database get _db => _appDb.db;

  Future<RegisterNppResult> muatRegister({
    required RegisterNppKategori kategori,
    required DateTime dari,
    required DateTime sampai,
  }) async {
    final dariIso = formatIsoDate(dari);
    final sampaiIso = formatIsoDate(sampai);
    if (dariIso.compareTo(sampaiIso) > 0) {
      throw const DomainValidationException(
        'Tanggal awal periode tidak boleh melewati tanggal akhir.',
      );
    }

    final kategoriWhere = _kategoriWhere(kategori);
    final rows = await _db.rawQuery(
      '''
      SELECT
        m.id,
        m.waktu_mutasi,
        m.jenis_mutasi,
        COALESCE(m.nama_obat_snapshot, o.nama_obat) AS nama_obat,
        COALESCE(m.bentuk_sediaan_snapshot, o.bentuk_sediaan) AS bentuk_sediaan,
        COALESCE(m.kekuatan_snapshot, o.kekuatan) AS kekuatan,
        COALESCE(m.golongan_obat_snapshot, o.golongan_obat) AS golongan_obat,
        COALESCE(m.jenis_sp_snapshot, o.jenis_sp) AS jenis_sp,
        m.nomor_batch_snapshot,
        m.tanggal_ed_snapshot,
        m.qty_masuk,
        m.qty_keluar,
        m.efek_stok_aktif,
        m.efek_stok_karantina,
        m.no_dokumen_ref,
        m.sumber_atau_tujuan,
        m.nomor_resep_snapshot,
        m.pasien_snapshot,
        m.petugas,
        m.catatan
      FROM mutasi_stok m
      LEFT JOIN obat o ON o.id = m.obat_id
      WHERE $kategoriWhere
        AND substr(m.waktu_mutasi, 1, 10) <= ?
      ORDER BY m.waktu_mutasi ASC, m.id ASC
      ''',
      <Object?>[sampaiIso],
    );

    var saldo = 0;
    var saldoAwal = 0;
    final hasil = <RegisterNppRow>[];
    for (final row in rows) {
      final efek = _asInt(row['efek_stok_aktif']) +
          _asInt(row['efek_stok_karantina']);
      final tanggal =
          ((row['waktu_mutasi'] as String?) ?? '').substring(0, 10);
      if (tanggal.compareTo(dariIso) < 0) {
        saldo += efek;
        saldoAwal = saldo;
        continue;
      }
      saldo += efek;
      hasil.add(_toRow(row, efek: efek, saldoSetelah: saldo));
    }

    return RegisterNppResult(
      rows: hasil,
      saldoAwal: saldoAwal,
      saldoAkhir: saldo,
      dari: dariIso,
      sampai: sampaiIso,
      kategori: kategori,
    );
  }

  RegisterNppRow _toRow(
    Map<String, Object?> row, {
    required int efek,
    required int saldoSetelah,
  }) {
    final golonganRaw = (row['golongan_obat'] as String?) ?? '';
    final jenisSpRaw = (row['jenis_sp'] as String?) ?? '';
    final qtyMasuk = _asInt(row['qty_masuk']);
    final masuk = efek > 0 || (efek == 0 && qtyMasuk > 0);
    return RegisterNppRow(
      id: row['id'] as String,
      waktuMutasi: (row['waktu_mutasi'] as String?) ?? '',
      jenisMutasiLabel: _labelJenisMutasi(row['jenis_mutasi'] as String?),
      namaObat: _trimOrNull(row['nama_obat'] as String?) ?? '-',
      bentukSediaan: _trimOrNull(row['bentuk_sediaan'] as String?),
      kekuatan: _trimOrNull(row['kekuatan'] as String?),
      golonganLabel: _labelGolongan(golonganRaw, jenisSpRaw),
      nomorBatch: (row['nomor_batch_snapshot'] as String?) ?? '-',
      tanggalEd: (row['tanggal_ed_snapshot'] as String?) ?? '-',
      qtyMasuk: qtyMasuk,
      qtyKeluar: _asInt(row['qty_keluar']),
      efekStok: efek,
      masuk: masuk,
      nomorDokumen: _trimOrNull(row['no_dokumen_ref'] as String?),
      tujuanPenyerahan: _trimOrNull(row['sumber_atau_tujuan'] as String?),
      nomorResep: _trimOrNull(row['nomor_resep_snapshot'] as String?),
      pasien: _trimOrNull(row['pasien_snapshot'] as String?),
      petugas: (row['petugas'] as String?) ?? 'Owner',
      catatan: _trimOrNull(row['catatan'] as String?),
      saldoSetelah: saldoSetelah,
    );
  }

  String _kategoriWhere(RegisterNppKategori kategori) {
    const golongan = 'COALESCE(m.golongan_obat_snapshot, o.golongan_obat)';
    const jenisSp = 'COALESCE(m.jenis_sp_snapshot, o.jenis_sp)';
    switch (kategori) {
      case RegisterNppKategori.semua:
        return "($golongan IN ('narkotika', 'psikotropika') "
            "OR $jenisSp = 'prekursor')";
      case RegisterNppKategori.narkotika:
        return "$golongan = 'narkotika'";
      case RegisterNppKategori.psikotropika:
        return "$golongan = 'psikotropika'";
      case RegisterNppKategori.prekursor:
        return "$jenisSp = 'prekursor'";
    }
  }

  String _labelJenisMutasi(String? raw) {
    if (raw == null) return '-';
    try {
      return JenisMutasi.fromDb(raw).label;
    } on ArgumentError {
      return raw;
    }
  }

  String _labelGolongan(String golongan, String jenisSp) {
    if (golongan == GolonganObat.narkotika.dbValue) {
      return GolonganObat.narkotika.shortLabel;
    }
    if (golongan == GolonganObat.psikotropika.dbValue) {
      return GolonganObat.psikotropika.shortLabel;
    }
    if (jenisSp == JenisSp.prekursor.dbValue) {
      return 'Prekursor';
    }
    try {
      return GolonganObat.fromDb(golongan).shortLabel;
    } on ArgumentError {
      return golongan.isEmpty ? '-' : golongan;
    }
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  static String? _trimOrNull(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
