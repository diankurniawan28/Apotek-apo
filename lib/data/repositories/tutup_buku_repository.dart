import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../db/app_database.dart';
import 'sync_db_helper.dart';

/// Tutup buku bulanan (brief Bagian 6): APJ meminta tutup, status periode
/// menjadi `menunggu_konfirmasi`, setiap perangkat aktif mengirim
/// konfirmasi, dan bila semua `setuju` dengan outbox kosong periode menjadi
/// `ditutup`. Satu perangkat `tolak` membatalkan permintaan.
class TutupBukuRepository {
  TutupBukuRepository(
    this._appDb, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final DateTime Function() _clock;
  final Uuid _uuid = const Uuid();

  Database get _db => _appDb.db;

  // ---------------------------------------------------------------------------
  // Kueri
  // ---------------------------------------------------------------------------

  Future<List<PeriodeInfo>> listPeriode() async {
    final periodeRows = await _db.query(
      'periode_akuntansi',
      orderBy: 'kode DESC',
    );
    final konfirmasiRows = await _db.query(
      'periode_tutup_konfirmasi',
      orderBy: 'device_id',
    );
    final byPeriode = <String, List<KonfirmasiPerangkat>>{};
    for (final row in konfirmasiRows) {
      byPeriode
          .putIfAbsent(row['periode_id'] as String, () => [])
          .add(KonfirmasiPerangkat(
            deviceId: row['device_id'] as String,
            status: row['status'] as String,
            outboxKosong: ((row['outbox_kosong'] as int?) ?? 0) == 1,
            konfirmasiPada: row['konfirmasi_pada'] as String?,
          ));
    }
    return periodeRows
        .map(
          (row) => PeriodeInfo(
            id: row['id'] as String,
            kode: row['kode'] as String,
            tanggalAwal: row['tanggal_awal'] as String,
            tanggalAkhir: row['tanggal_akhir'] as String,
            status: row['status'] as String,
            dimintaTutupPada: row['diminta_tutup_pada'] as String?,
            ditutupPada: row['ditutup_pada'] as String?,
            ditutupOleh: row['ditutup_oleh'] as String?,
            konfirmasi: byPeriode[row['id']] ?? const [],
          ),
        )
        .toList(growable: false);
  }

  /// Daftar syarat tutup buku dan statusnya, untuk ditampilkan sebelum APJ
  /// menekan tombol tutup.
  Future<List<SyaratTutup>> pratinjauSyarat({required String periodeId}) async {
    final periode = await _periodeById(periodeId);
    final kode = periode['kode'] as String;
    return _evaluasiSyarat(_db, kode);
  }

  // ---------------------------------------------------------------------------
  // Aksi
  // ---------------------------------------------------------------------------

  /// Owner membuka periode manual (brief: dibuat otomatis saat jurnal pertama
  /// di bulan itu, atau saat owner membuka periode).
  Future<PeriodeInfo> bukaPeriode({
    required String kode,
    required String aktorId,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'membuka periode');
    final clean = kode.trim();
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(clean)) {
      throw const DomainValidationException(
        'Kode periode wajib format YYYY-MM.',
      );
    }
    final tahun = int.parse(clean.substring(0, 4));
    final bulan = int.parse(clean.substring(5, 7));
    if (bulan < 1 || bulan > 12) {
      throw const DomainValidationException('Bulan wajib 01 sampai 12.');
    }
    final awal = '$clean-01';
    final akhir = _akhirBulan(tahun, bulan);
    final sudahAda = await _db.query(
      'periode_akuntansi',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[clean],
      limit: 1,
    );
    if (sudahAda.isNotEmpty) {
      throw DomainValidationException(
        'Periode $clean sudah terdaftar; tidak dapat dibuka dua kali.',
      );
    }
    final id = _uuid.v4();
    await _db.insert('periode_akuntansi', <String, Object?>{
      'id': id,
      'kode': clean,
      'tanggal_awal': awal,
      'tanggal_akhir': akhir,
      'status': 'terbuka',
      'created_at': _clock().toIso8601String(),
    });
    final rows = await _db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    final row = rows.first;
    if (await hasV5SyncSchema(_db)) {
      await enqueueOutboxEvent(
        _db,
        aggregateType: 'periode_akuntansi',
        aggregateId: id,
        eventType: 'periode_dibuka',
        payload: <String, Object?>{'periode': row},
        now: _clock(),
        uuid: _uuid,
      );
    }
    return PeriodeInfo(
      id: row['id'] as String,
      kode: row['kode'] as String,
      tanggalAwal: row['tanggal_awal'] as String,
      tanggalAkhir: row['tanggal_akhir'] as String,
      status: row['status'] as String,
      konfirmasi: const [],
    );
  }

  /// APJ meminta tutup: periode jadi `menunggu_konfirmasi` dan setiap
  /// perangkat aktif mendapat baris konfirmasi `menunggu`.
  Future<void> mintatTutup({
    required String periodeId,
    required String aktorId,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'meminta tutup periode');
    final nowIso = _clock().toIso8601String();
    await _db.transaction((txn) async {
      final periode = await _periodeByIdOn(txn, periodeId);
      if (periode['status'] != 'terbuka') {
        throw DomainValidationException(
          'Periode ${periode['kode']} berstatus ${periode['status']}; '
          'hanya periode terbuka yang bisa diminta tutup.',
        );
      }
      await txn.update(
        'periode_akuntansi',
        <String, Object?>{
          'status': 'menunggu_konfirmasi',
          'diminta_tutup_pada': nowIso,
        },
        where: 'id = ?',
        whereArgs: <Object?>[periodeId],
      );
      // Bug v0.6.3 #3: baris konfirmasi dari putaran sebelumnya (setuju/tolak)
      // tidak boleh ikut dihitung di putaran baru. Setiap permintaan tutup
      // memulai putaran konfirmasi bersih.
      await txn.delete(
        'periode_tutup_konfirmasi',
        where: 'periode_id = ?',
        whereArgs: <Object?>[periodeId],
      );
      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'periode_akuntansi',
          aggregateId: periodeId,
          eventType: 'periode_diminta_tutup',
          payload: <String, Object?>{
            'periode_id': periodeId,
            'kode': periode['kode'],
            'diminta_tutup_pada': nowIso,
          },
          now: _clock(),
          uuid: _uuid,
        );
      }
      // Perangkat aktif: satu baris sync_state per database (aplikasi
      // offline-first satu perangkat aktif; perangkat lain masuk lewat sync).
      final devices = await txn.query(
        'sync_state',
        columns: <String>['device_id'],
      );
      for (final device in devices) {
        await txn.insert(
          'periode_tutup_konfirmasi',
          <String, Object?>{
            'periode_id': periodeId,
            'device_id': device['device_id'] as String,
            'status': 'menunggu',
            'outbox_kosong': 0,
            'created_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  /// Perangkat lokal mengirim konfirmasi `setuju` atau `tolak`. Tolak
  /// membatalkan permintaan: periode kembali `terbuka`.
  Future<void> konfirmasiTutup({
    required String periodeId,
    required bool setuju,
    required String aktorId,
    required PeranPengguna aktorPeran,
  }) async {
    if (!aktorPeran.isApoteker) {
      throw const AuthorizationException(
        'Hanya APJ atau Apoteker Pendamping yang dapat mengonfirmasi '
        'tutup periode.',
      );
    }
    if (aktorId.trim().isEmpty) {
      throw const DomainValidationException(
        'Pengguna yang mengonfirmasi wajib tercatat.',
      );
    }
    final nowIso = _clock().toIso8601String();
    await _db.transaction((txn) async {
      final periode = await _periodeByIdOn(txn, periodeId);
      if (periode['status'] != 'menunggu_konfirmasi') {
        throw DomainValidationException(
          'Periode ${periode['kode']} tidak sedang menunggu konfirmasi.',
        );
      }
      final deviceId = await _deviceIdLokal(txn);
      final outboxKosong = await _outboxKosong(txn);
      final konfirmasiRow = <String, Object?>{
        'periode_id': periodeId,
        'device_id': deviceId,
        'status': setuju ? 'setuju' : 'tolak',
        'outbox_kosong': outboxKosong ? 1 : 0,
        'konfirmasi_pada': nowIso,
        'created_at': nowIso,
      };
      await txn.insert(
        'periode_tutup_konfirmasi',
        konfirmasiRow,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'periode_tutup_konfirmasi',
          aggregateId: '$periodeId:$deviceId',
          eventType: 'periode_konfirmasi_perangkat',
          payload: <String, Object?>{'konfirmasi': konfirmasiRow},
          now: _clock(),
          uuid: _uuid,
        );
      }
      if (!setuju) {
        await txn.update(
          'periode_akuntansi',
          <String, Object?>{
            'status': 'terbuka',
            'diminta_tutup_pada': null,
          },
          where: 'id = ?',
          whereArgs: <Object?>[periodeId],
        );
      }
    });
  }

  /// APJ menutup periode. Semua syarat wajib hijau: jurnal seimbang dan
  /// jumlah baris cocok, tidak ada saldo awal draft, tidak ada shift buka,
  /// semua perangkat konfirmasi `setuju`, outbox kosong.
  Future<void> tutupPeriode({
    required String periodeId,
    required String aktorId,
    required PeranPengguna aktorPeran,
  }) async {
    _wajibApj(aktorPeran, 'menutup periode');
    final nowIso = _clock().toIso8601String();
    await _db.transaction((txn) async {
      final periode = await _periodeByIdOn(txn, periodeId);
      if (periode['status'] != 'menunggu_konfirmasi') {
        throw DomainValidationException(
          'Periode ${periode['kode']} berstatus ${periode['status']}; '
          'tutup hanya dari status menunggu_konfirmasi.',
        );
      }
      final gagal = await _evaluasiSyaratGagal(txn, periode['kode'] as String);
      if (gagal.isNotEmpty) {
        throw DomainValidationException(
          'Syarat tutup buku belum terpenuhi: ${gagal.join('; ')}.',
        );
      }
      await txn.update(
        'periode_akuntansi',
        <String, Object?>{
          'status': 'ditutup',
          'ditutup_pada': nowIso,
          'ditutup_oleh': aktorId.trim(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[periodeId],
      );
      if (await hasV5SyncSchema(txn)) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'periode_akuntansi',
          aggregateId: periodeId,
          eventType: 'periode_ditutup',
          payload: <String, Object?>{
            'periode_id': periodeId,
            'ditutup_pada': nowIso,
            'ditutup_oleh': aktorId.trim(),
          },
          now: _clock(),
          uuid: _uuid,
        );
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Syarat tutup buku
  // ---------------------------------------------------------------------------

  Future<List<String>> _evaluasiSyaratGagal(
    DatabaseExecutor txn,
    String kode,
  ) async {
    final syarat = await _evaluasiSyarat(txn, kode);
    return syarat.where((s) => !s.terpenuhi).map((s) => s.nama).toList();
  }

  Future<List<SyaratTutup>> _evaluasiSyarat(
    DatabaseExecutor txn,
    String kode,
  ) async {
    final syarat = <SyaratTutup>[];

    // 1. Semua jurnal seimbang dan jumlah baris sama dengan kepala.
    final jurnalRusak = await txn.rawQuery(
      'SELECT COUNT(*) AS c FROM jurnal WHERE jumlah_baris != '
      '(SELECT COUNT(*) FROM jurnal_baris b WHERE b.jurnal_id = jurnal.id) '
      'OR total_debit != total_kredit',
    );
    final cJurnalRusak = (jurnalRusak.first['c'] as int?) ?? 0;
    syarat.add(
      SyaratTutup(
        nama: 'Semua jurnal seimbang dan jumlah baris cocok',
        terpenuhi: cJurnalRusak == 0,
        detail: cJurnalRusak == 0
            ? null
            : '$cJurnalRusak jurnal tidak konsisten',
      ),
    );

    // 2. Tidak ada saldo awal draft.
    final draft = await txn.rawQuery(
      "SELECT COUNT(*) AS c FROM saldo_awal_akun WHERE status = 'draft'",
    );
    final cDraft = (draft.first['c'] as int?) ?? 0;
    syarat.add(
      SyaratTutup(
        nama: 'Tidak ada saldo awal draft',
        terpenuhi: cDraft == 0,
        detail: cDraft == 0 ? null : '$cDraft baris masih draft',
      ),
    );

    // 3. Tidak ada shift buka.
    final shift = await txn.rawQuery(
      "SELECT COUNT(*) AS c FROM shift_kasir WHERE status = 'buka'",
    );
    final cShift = (shift.first['c'] as int?) ?? 0;
    syarat.add(
      SyaratTutup(
        nama: 'Tidak ada shift kasir yang masih buka',
        terpenuhi: cShift == 0,
        detail: cShift == 0 ? null : '$cShift shift masih buka',
      ),
    );

    // 4. Semua perangkat konfirmasi setuju dan outbox kosong.
    final periodeRows = await txn.query(
      'periode_akuntansi',
      columns: <String>['id'],
      where: 'kode = ?',
      whereArgs: <Object?>[kode],
      limit: 1,
    );
    var semuaSetuju = false;
    var detailKonfirmasi = 'Belum ada baris konfirmasi perangkat';
    if (periodeRows.isNotEmpty) {
      final periodeId = periodeRows.first['id'] as String;
      final konf = await txn.rawQuery(
        'SELECT status, outbox_kosong, COUNT(*) AS c '
        'FROM periode_tutup_konfirmasi WHERE periode_id = ? '
        'GROUP BY status, outbox_kosong',
        <Object?>[periodeId],
      );
      var jumlah = 0;
      var setujuKosong = 0;
      for (final row in konf) {
        final c = (row['c'] as int?) ?? 0;
        jumlah += c;
        if (row['status'] == 'setuju' &&
            ((row['outbox_kosong'] as int?) ?? 0) == 1) {
          setujuKosong += c;
        }
      }
      semuaSetuju = jumlah > 0 && setujuKosong == jumlah;
      if (jumlah > 0) {
        detailKonfirmasi = '$setujuKosong dari $jumlah perangkat setuju '
            'dengan outbox kosong';
      }
    }
    final outboxPending = await txn.rawQuery(
      'SELECT COUNT(*) AS c FROM sync_outbox WHERE pushed_at IS NULL',
    );
    final cOutbox = (outboxPending.first['c'] as int?) ?? 0;
    syarat.add(
      SyaratTutup(
        nama: 'Semua perangkat menyetujui dan outbox kosong',
        terpenuhi: semuaSetuju && cOutbox == 0,
        detail: cOutbox == 0
            ? (semuaSetuju ? null : detailKonfirmasi)
            : '$cOutbox event outbox belum terkirim',
      ),
    );

    return syarat;
  }

  // ---------------------------------------------------------------------------
  // Helper
  // ---------------------------------------------------------------------------

  void _wajibApj(PeranPengguna peran, String aksi) {
    if (peran != PeranPengguna.apj) {
      throw AuthorizationException(
        'Hanya APJ yang dapat $aksi.',
      );
    }
  }

  Future<Map<String, Object?>> _periodeById(String periodeId) async {
    final rows = await _db.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException('Periode tidak ditemukan.');
    }
    return rows.first;
  }

  Future<Map<String, Object?>> _periodeByIdOn(
    DatabaseExecutor txn,
    String periodeId,
  ) async {
    final rows = await txn.query(
      'periode_akuntansi',
      where: 'id = ?',
      whereArgs: <Object?>[periodeId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException('Periode tidak ditemukan.');
    }
    return rows.first;
  }

  Future<String> _deviceIdLokal(DatabaseExecutor txn) async {
    final rows = await txn.query(
      'sync_state',
      columns: <String>['device_id'],
      where: 'id = ?',
      whereArgs: <Object?>['default'],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const DomainValidationException(
        'Perangkat lokal belum terdaftar di sync_state.',
      );
    }
    return rows.first['device_id'] as String;
  }

  Future<bool> _outboxKosong(DatabaseExecutor txn) async {
    final rows = await txn.rawQuery(
      'SELECT COUNT(*) AS c FROM sync_outbox WHERE pushed_at IS NULL',
    );
    return ((rows.first['c'] as int?) ?? 0) == 0;
  }

  String _akhirBulan(int tahun, int bulan) {
    final next = bulan == 12 ? DateTime(tahun + 1, 1, 1) : DateTime(tahun, bulan + 1, 1);
    final last = next.subtract(const Duration(days: 1));
    final b = last.month.toString().padLeft(2, '0');
    final d = last.day.toString().padLeft(2, '0');
    return '${last.year}-$b-$d';
  }

}

class PeriodeInfo {
  const PeriodeInfo({
    required this.id,
    required this.kode,
    required this.tanggalAwal,
    required this.tanggalAkhir,
    required this.status,
    this.dimintaTutupPada,
    this.ditutupPada,
    this.ditutupOleh,
    this.konfirmasi = const [],
  });

  final String id;
  final String kode;
  final String tanggalAwal;
  final String tanggalAkhir;

  /// terbuka, menunggu_konfirmasi, ditutup.
  final String status;
  final String? dimintaTutupPada;
  final String? ditutupPada;
  final String? ditutupOleh;
  final List<KonfirmasiPerangkat> konfirmasi;

  bool get semuaPerangkatSetuju =>
      konfirmasi.isNotEmpty &&
      konfirmasi.every((k) => k.status == 'setuju' && k.outboxKosong);
}

class KonfirmasiPerangkat {
  const KonfirmasiPerangkat({
    required this.deviceId,
    required this.status,
    required this.outboxKosong,
    this.konfirmasiPada,
  });

  final String deviceId;

  /// menunggu, setuju, tolak.
  final String status;
  final bool outboxKosong;
  final String? konfirmasiPada;
}

class SyaratTutup {
  const SyaratTutup({
    required this.nama,
    required this.terpenuhi,
    this.detail,
  });

  final String nama;
  final bool terpenuhi;
  final String? detail;
}
