import '../enums/akuntansi_enums.dart';

/// Satu akun bagan akun (COA) seed v9.
class Akun {
  const Akun({
    required this.id,
    required this.kode,
    required this.nama,
    required this.tipe,
    required this.saldoNormal,
    required this.isSistem,
    required this.isAktif,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String kode;
  final String nama;

  /// aset, kewajiban, ekuitas, pendapatan, hpp, beban, pendapatan_lain,
  /// beban_lain.
  final String tipe;

  /// 'debit' atau 'kredit'.
  final String saldoNormal;
  final bool isSistem;
  final bool isAktif;
  final String createdAt;
  final String updatedAt;

  bool get saldoNormalDebit => saldoNormal == 'debit';

  factory Akun.fromDb(Map<String, Object?> row) {
    return Akun(
      id: row['id'] as String,
      kode: row['kode'] as String,
      nama: row['nama'] as String,
      tipe: row['tipe'] as String,
      saldoNormal: row['saldo_normal'] as String,
      isSistem: ((row['is_sistem'] as int?) ?? 0) == 1,
      isAktif: ((row['is_aktif'] as int?) ?? 1) == 1,
      createdAt: row['created_at'] as String,
      updatedAt: row['updated_at'] as String,
    );
  }
}

/// Satu baris saldo awal per akun. Draft bebas diedit; setelah final dibekukan
/// trigger dan tidak bisa diubah (koreksi lewat jurnal koreksi).
class SaldoAwalAkun {
  const SaldoAwalAkun({
    required this.id,
    required this.akunId,
    required this.tanggalBukti,
    required this.nominal,
    required this.noBukti,
    this.keterangan,
    required this.status,
    this.dibekukanPada,
    this.namaApoteker,
    this.nomorSipa,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String akunId;
  final String tanggalBukti;
  final int nominal;
  final String noBukti;
  final String? keterangan;
  final StatusSaldoAwal status;
  final String? dibekukanPada;

  /// Jejak apoteker yang memfinalisasi (v0.7.1). Tetap terisi setelah final
  /// dan tidak pernah diubah; koreksi nilai lewat jurnal koreksi.
  final String? namaApoteker;
  final String? nomorSipa;
  final String createdAt;
  final String updatedAt;

  factory SaldoAwalAkun.fromDb(Map<String, Object?> row) {
    return SaldoAwalAkun(
      id: row['id'] as String,
      akunId: row['akun_id'] as String,
      tanggalBukti: row['tanggal_bukti'] as String,
      nominal: (row['nominal'] as int?) ?? 0,
      noBukti: row['no_bukti'] as String,
      keterangan: row['keterangan'] as String?,
      status: StatusSaldoAwal.fromDb(row['status'] as String),
      dibekukanPada: row['dibekukan_pada'] as String?,
      namaApoteker: row['nama_apoteker'] as String?,
      nomorSipa: row['nomor_sipa'] as String?,
      createdAt: row['created_at'] as String,
      updatedAt: row['updated_at'] as String,
    );
  }
}

/// Draf jurnal manual bertemplate sebelum otorisasi kedua APJ.
class JurnalManualDraf {
  const JurnalManualDraf({
    required this.id,
    required this.template,
    required this.akunDebitId,
    required this.akunKreditId,
    required this.nominal,
    required this.tanggal,
    this.noBukti,
    this.keterangan,
    this.jurnalAsalId,
    required this.status,
    this.dibuatOleh,
    this.disetujuiOleh,
    this.disetujuiPada,
    this.jurnalId,
    this.sourceDeviceId,
    required this.createdAt,
  });

  final String id;
  final TemplateJurnalManual template;
  final String akunDebitId;
  final String akunKreditId;
  final int nominal;
  final String tanggal;
  final String? noBukti;
  final String? keterangan;
  final String? jurnalAsalId;
  final StatusJurnalManualDraf status;
  final String? dibuatOleh;
  final String? disetujuiOleh;
  final String? disetujuiPada;
  final String? jurnalId;
  final String? sourceDeviceId;
  final String createdAt;

  factory JurnalManualDraf.fromDb(Map<String, Object?> row) {
    return JurnalManualDraf(
      id: row['id'] as String,
      template: TemplateJurnalManual.fromDb(row['template'] as String),
      akunDebitId: row['akun_debit_id'] as String,
      akunKreditId: row['akun_kredit_id'] as String,
      nominal: (row['nominal'] as int?) ?? 0,
      tanggal: row['tanggal'] as String,
      noBukti: row['no_bukti'] as String?,
      keterangan: row['keterangan'] as String?,
      jurnalAsalId: row['jurnal_asal_id'] as String?,
      status: StatusJurnalManualDraf.fromDb(row['status'] as String),
      dibuatOleh: row['dibuat_oleh'] as String?,
      disetujuiOleh: row['disetujui_oleh'] as String?,
      disetujuiPada: row['disetujui_pada'] as String?,
      jurnalId: row['jurnal_id'] as String?,
      sourceDeviceId: row['source_device_id'] as String?,
      createdAt: row['created_at'] as String,
    );
  }
}

/// Pratinjau saldo awal: sisi debit/kredit tiap akun mengikuti saldo normal
/// plus baris penyeimbang otomatis 3-2000.
class PratinjauSaldoAwal {
  const PratinjauSaldoAwal({
    required this.baris,
    required this.totalDebit,
    required this.totalKredit,
    required this.seimbang,
  });

  final List<PratinjauSaldoAwalBaris> baris;
  final int totalDebit;
  final int totalKredit;
  final bool seimbang;
}

class PratinjauSaldoAwalBaris {
  const PratinjauSaldoAwalBaris({
    required this.akunId,
    required this.kode,
    required this.nama,
    required this.debit,
    required this.kredit,
  });

  final String akunId;
  final String kode;
  final String nama;
  final int debit;
  final int kredit;
}


/// Hasil jurnal koreksi saldo awal. Baris final tidak diubah; yang berubah
/// adalah posisi jurnal (dan dengan itu Neraca).
class KoreksiSaldoAwalResult {
  const KoreksiSaldoAwalResult({
    required this.jurnalId,
    required this.akunId,
    required this.saldoAwalId,
    required this.nilaiLama,
    required this.nilaiBaru,
    required this.selisih,
    required this.tanggal,
    required this.alasan,
    required this.dibuatOleh,
  });

  final String jurnalId;
  final String akunId;
  final String saldoAwalId;
  final int nilaiLama;
  final int nilaiBaru;
  final int selisih;
  final String tanggal;
  final String alasan;
  final String dibuatOleh;
}
