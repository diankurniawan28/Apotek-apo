import 'dart:convert';

import '../enums/sync_enums.dart';
import '../utils/rupiah.dart';

class SyncState {
  const SyncState({
    this.id = 'default',
    required this.deviceId,
    this.deviceCode = 'A',
    this.deviceName = 'Perangkat Utama',
    this.deviceRole = DeviceRole.utama,
    this.batasiTerkendaliUtama = true,
    this.serverUrl,
    this.authToken,
    this.lastPulledSeq = 0,
    this.lastSyncAt,
    this.lastSyncStatus = SyncStatus.belumPernah,
    this.lastSyncError,
    this.hlcLastMs = 0,
    this.hlcCounter = 0,
    required this.updatedAt,
  });

  final String id;
  final String deviceId;
  final String deviceCode;
  final String deviceName;
  final DeviceRole deviceRole;
  final bool batasiTerkendaliUtama;
  final String? serverUrl;
  final String? authToken;
  final int lastPulledSeq;
  final String? lastSyncAt;
  final SyncStatus lastSyncStatus;
  final String? lastSyncError;
  final int hlcLastMs;
  final int hlcCounter;
  final String updatedAt;

  bool get isPaired =>
      (serverUrl ?? '').trim().isNotEmpty &&
      (authToken ?? '').trim().isNotEmpty;

  bool get isCompanionRestricted =>
      deviceRole == DeviceRole.pendamping && batasiTerkendaliUtama;

  String get shortDeviceId =>
      deviceId.length > 8 ? deviceId.substring(0, 8) : deviceId;

  factory SyncState.fromDbMap(Map<String, Object?> map) {
    return SyncState(
      id: map['id'] as String,
      deviceId: map['device_id'] as String,
      deviceCode: map['device_code'] as String,
      deviceName: map['device_name'] as String,
      deviceRole: DeviceRole.fromDb(map['device_role'] as String),
      batasiTerkendaliUtama: (map['batasi_terkendali_utama'] as int) == 1,
      serverUrl: map['server_url'] as String?,
      authToken: map['auth_token'] as String?,
      lastPulledSeq: map['last_pulled_seq'] as int,
      lastSyncAt: map['last_sync_at'] as String?,
      lastSyncStatus: SyncStatus.fromDb(map['last_sync_status'] as String),
      lastSyncError: map['last_sync_error'] as String?,
      hlcLastMs: map['hlc_last_ms'] as int,
      hlcCounter: map['hlc_counter'] as int,
      updatedAt: map['updated_at'] as String,
    );
  }
}

class SyncOutboxEntry {
  const SyncOutboxEntry({
    required this.id,
    required this.eventId,
    required this.aggregateType,
    required this.aggregateId,
    required this.eventType,
    required this.hlcTimestamp,
    required this.sourceDeviceId,
    required this.payloadJson,
    required this.createdAt,
    this.pushedAt,
    this.serverSeq,
  });

  final int id;
  final String eventId;
  final String aggregateType;
  final String aggregateId;
  final String eventType;
  final String hlcTimestamp;
  final String sourceDeviceId;
  final String payloadJson;
  final String createdAt;
  final String? pushedAt;
  final int? serverSeq;

  factory SyncOutboxEntry.fromDbMap(Map<String, Object?> map) {
    return SyncOutboxEntry(
      id: map['id'] as int,
      eventId: map['event_id'] as String,
      aggregateType: map['aggregate_type'] as String,
      aggregateId: map['aggregate_id'] as String,
      eventType: map['event_type'] as String,
      hlcTimestamp: map['hlc_timestamp'] as String,
      sourceDeviceId: map['source_device_id'] as String,
      payloadJson: map['payload_json'] as String,
      createdAt: map['created_at'] as String,
      pushedAt: map['pushed_at'] as String?,
      serverSeq: map['server_seq'] as int?,
    );
  }
}

class SyncKonflik {
  static const kelebihanCicilanTempoPrefix = 'kelebihan-cicilan-tempo:';

  const SyncKonflik({
    required this.id,
    this.nomorRekonsiliasi,
    required this.tipeKonflik,
    required this.tingkat,
    required this.status,
    this.obatId,
    this.batchId,
    this.entitasId,
    this.isObatTerkendali = false,
    this.saldoGabungan,
    required this.ringkasan,
    this.detailJson,
    this.kategoriTemuan,
    this.qtyFisikAktual,
    this.alasanRekonsiliasi,
    this.hasilInvestigasi,
    this.namaApoteker,
    this.nomorSipa,
    this.mutasiKoreksiId,
    this.diselesaikanOleh,
    this.diselesaikanPada,
    this.sourceDeviceId,
    required this.createdAt,
  });

  final String id;
  final String? nomorRekonsiliasi;
  final TipeKonflikSync tipeKonflik;
  final TingkatKonflikSync tingkat;
  final StatusKonflikSync status;
  final String? obatId;
  final String? batchId;
  final String? entitasId;
  final bool isObatTerkendali;
  final int? saldoGabungan;
  final String ringkasan;
  final String? detailJson;
  final KategoriTemuanSync? kategoriTemuan;
  final int? qtyFisikAktual;
  final String? alasanRekonsiliasi;
  final String? hasilInvestigasi;
  final String? namaApoteker;
  final String? nomorSipa;
  final String? mutasiKoreksiId;
  final String? diselesaikanOleh;
  final String? diselesaikanPada;
  final String? sourceDeviceId;
  final String createdAt;

  bool get holdsBatch =>
      status == StatusKonflikSync.terbuka && tipeKonflik.holdsBatch;

  bool get isRiwayatSaja => _detailFlag('riwayat_saja') == 1;

  bool get isTerbuka => status == StatusKonflikSync.terbuka && !isRiwayatSaja;

  bool get menungguBuktiRefund => _detailFlag('menunggu_bukti_refund') == true;

  static const peringatanBukti = 'Bukti berbeda. Jangan bayar ulang. Periksa kedua bukti bersama APJ.';

  String get ringkasanPemeriksaan {
    if (!isKelebihanCicilanTempo) return ringkasan;
    if (buktiDitahan) return peringatanBukti;
    final bukti = _detailFlag('uang_keluar');
    if (!isTerbuka && bukti is Map && bukti['nominal'] is int) {
      final nota = _detailFlag('nomor_nota') ?? _detailFlag('transaksi_id');
      return 'Nota $nota · Pengeluaran tercatat ${formatRupiah(bukti['nominal'] as int)} '
          'via ${bukti['metode']} · ${bukti['referensi']}\n'
          'Pembayaran asal ${bukti['pembayaran_id']} · ${bukti['waktu']} · ${bukti['perangkat']}';
    }
    return ringkasan;
  }

  String? get waktuVerifikasiApj {
    final bukti = _detailFlag('uang_keluar');
    final waktu = bukti is Map ? bukti['waktu'] : null;
    return waktu is String && waktu.isNotEmpty ? waktu : null;
  }

  bool get buktiDitahan => _detailFlag('tahan_bukti') == true;

  bool get menungguBuktiRetur => _detailFlag('menunggu_bukti_retur') == true;

  bool get isKelebihanRefundRetur =>
      _detailFlag('jenis_selisih') == 'kelebihan_refund';

  bool get isBuktiRefundReturTidakKonsisten =>
      _detailFlag('jenis_selisih') == 'bukti_tidak_konsisten';

  Object? _detailFlag(String key) {
    final raw = detailJson;
    if (raw == null) return null;
    try {
      final detail = jsonDecode(raw);
      return detail is Map ? detail[key] : null;
    } on FormatException {
      return null;
    }
  }

  bool get isKelebihanCicilanTempo =>
      entitasId?.startsWith(kelebihanCicilanTempoPrefix) ?? false;

  bool get isReturPiutang =>
      tipeKonflik == TipeKonflikSync.jurnalBeracun &&
      (entitasId?.startsWith('retur-piutang:') ?? false);

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'nomor_rekonsiliasi': nomorRekonsiliasi,
      'tipe_konflik': tipeKonflik.dbValue,
      'tingkat': tingkat.dbValue,
      'status': status.dbValue,
      'obat_id': obatId,
      'batch_id': batchId,
      'entitas_id': entitasId,
      'is_obat_terkendali': isObatTerkendali ? 1 : 0,
      'saldo_gabungan': saldoGabungan,
      'ringkasan': ringkasan,
      'detail_json': detailJson,
      'kategori_temuan': kategoriTemuan?.dbValue,
      'qty_fisik_aktual': qtyFisikAktual,
      'alasan_rekonsiliasi': alasanRekonsiliasi,
      'hasil_investigasi': hasilInvestigasi,
      'nama_apoteker': namaApoteker,
      'nomor_sipa': nomorSipa,
      'mutasi_koreksi_id': mutasiKoreksiId,
      'diselesaikan_oleh': diselesaikanOleh,
      'diselesaikan_pada': diselesaikanPada,
      'source_device_id': sourceDeviceId,
      'created_at': createdAt,
    };
  }

  factory SyncKonflik.fromDbMap(Map<String, Object?> map) {
    final rawKat = map['kategori_temuan'] as String?;
    return SyncKonflik(
      id: map['id'] as String,
      nomorRekonsiliasi: map['nomor_rekonsiliasi'] as String?,
      tipeKonflik: TipeKonflikSync.fromDb(map['tipe_konflik'] as String),
      tingkat: TingkatKonflikSync.fromDb(map['tingkat'] as String),
      status: StatusKonflikSync.fromDb(map['status'] as String),
      obatId: map['obat_id'] as String?,
      batchId: map['batch_id'] as String?,
      entitasId: map['entitas_id'] as String?,
      isObatTerkendali: (map['is_obat_terkendali'] as int) == 1,
      saldoGabungan: map['saldo_gabungan'] as int?,
      ringkasan: map['ringkasan'] as String,
      detailJson: map['detail_json'] as String?,
      kategoriTemuan:
          rawKat == null ? null : KategoriTemuanSync.fromDb(rawKat),
      qtyFisikAktual: map['qty_fisik_aktual'] as int?,
      alasanRekonsiliasi: map['alasan_rekonsiliasi'] as String?,
      hasilInvestigasi: map['hasil_investigasi'] as String?,
      namaApoteker: map['nama_apoteker'] as String?,
      nomorSipa: map['nomor_sipa'] as String?,
      mutasiKoreksiId: map['mutasi_koreksi_id'] as String?,
      diselesaikanOleh: map['diselesaikan_oleh'] as String?,
      diselesaikanPada: map['diselesaikan_pada'] as String?,
      sourceDeviceId: map['source_device_id'] as String?,
      createdAt: map['created_at'] as String,
    );
  }
}

class SyncAuditLogEntry {
  const SyncAuditLogEntry({
    required this.id,
    required this.waktuLog,
    required this.deviceId,
    required this.aksi,
    required this.petugas,
    this.namaApoteker,
    this.nomorSipa,
    this.catatan,
    this.detailJson,
  });

  final String id;
  final String waktuLog;
  final String deviceId;
  final String aksi;
  final String petugas;
  final String? namaApoteker;
  final String? nomorSipa;
  final String? catatan;
  final String? detailJson;

  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      'id': id,
      'waktu_log': waktuLog,
      'device_id': deviceId,
      'aksi': aksi,
      'petugas': petugas,
      'nama_apoteker': namaApoteker,
      'nomor_sipa': nomorSipa,
      'catatan': catatan,
      'detail_json': detailJson,
    };
  }

  factory SyncAuditLogEntry.fromDbMap(Map<String, Object?> map) {
    return SyncAuditLogEntry(
      id: map['id'] as String,
      waktuLog: map['waktu_log'] as String,
      deviceId: map['device_id'] as String,
      aksi: map['aksi'] as String,
      petugas: map['petugas'] as String,
      namaApoteker: map['nama_apoteker'] as String?,
      nomorSipa: map['nomor_sipa'] as String?,
      catatan: map['catatan'] as String?,
      detailJson: map['detail_json'] as String?,
    );
  }
}

class SyncRunResult {
  const SyncRunResult({
    required this.pushedCount,
    required this.pulledCount,
    required this.appliedCount,
    required this.skippedCount,
    required this.openConflictCount,
    required this.openCriticalConflictCount,
    required this.latestServerSeq,
    this.failedCount = 0,
  });

  final int pushedCount;
  final int pulledCount;
  final int appliedCount;
  final int skippedCount;
  final int failedCount;
  final int openConflictCount;
  final int openCriticalConflictCount;
  final int latestServerSeq;
}

class RegisteredSyncDevice {
  const RegisteredSyncDevice({
    required this.deviceId,
    required this.deviceCode,
    required this.deviceName,
    required this.deviceRole,
    required this.revoked,
    required this.createdAt,
    this.lastSeenAt,
  });

  final String deviceId;
  final String deviceCode;
  final String deviceName;
  final DeviceRole deviceRole;
  final bool revoked;
  final String createdAt;
  final String? lastSeenAt;

  factory RegisteredSyncDevice.fromJson(Map<String, Object?> json) {
    return RegisteredSyncDevice(
      deviceId: json['device_id'] as String,
      deviceCode: json['device_code'] as String,
      deviceName: json['device_name'] as String,
      deviceRole: DeviceRole.fromDb(json['device_role'] as String),
      revoked: json['revoked'] is bool
          ? json['revoked'] as bool
          : ((json['revoked'] as num?)?.toInt() ?? 0) == 1,
      createdAt: json['created_at'] as String,
      lastSeenAt: json['last_seen_at'] as String?,
    );
  }
}

class SyncHealthResponse {
  const SyncHealthResponse({
    required this.status,
    required this.latestServerSeq,
  });

  final String status;
  final int latestServerSeq;
}

class SyncPairingResult {
  const SyncPairingResult({
    required this.deviceId,
    required this.deviceCode,
    required this.deviceRole,
    required this.authToken,
  });

  final String deviceId;
  final String deviceCode;
  final DeviceRole deviceRole;
  final String authToken;
}

class SyncPairingCodeResult {
  const SyncPairingCodeResult({
    required this.pairingCode,
    required this.expiresAt,
  });

  final String pairingCode;
  final String expiresAt;
}

class SyncPushItemResult {
  const SyncPushItemResult({
    required this.eventId,
    required this.serverSeq,
    required this.status,
  });

  final String eventId;
  final int serverSeq;
  final String status;
}

class SyncPushResponse {
  const SyncPushResponse({
    required this.results,
    required this.latestServerSeq,
  });

  final List<SyncPushItemResult> results;
  final int latestServerSeq;
}

class SyncPullEvent {
  const SyncPullEvent({
    required this.serverSeq,
    required this.eventId,
    required this.sourceDeviceId,
    required this.aggregateType,
    required this.aggregateId,
    required this.eventType,
    required this.hlcTimestamp,
    required this.payload,
    required this.createdAt,
    required this.receivedAt,
  });

  final int serverSeq;
  final String eventId;
  final String sourceDeviceId;
  final String aggregateType;
  final String aggregateId;
  final String eventType;
  final String hlcTimestamp;
  final Map<String, Object?> payload;
  final String createdAt;
  final String receivedAt;

  factory SyncPullEvent.fromJson(Map<String, Object?> json) {
    final rawPayload = json['payload'];
    final Map<String, Object?> parsedPayload;
    if (rawPayload is Map) {
      parsedPayload = rawPayload.cast<String, Object?>();
    } else {
      parsedPayload = <String, Object?>{};
    }
    return SyncPullEvent(
      serverSeq: (json['server_seq'] as num).toInt(),
      eventId: json['event_id'] as String,
      sourceDeviceId: json['source_device_id'] as String,
      aggregateType: json['aggregate_type'] as String,
      aggregateId: json['aggregate_id'] as String,
      eventType: json['event_type'] as String,
      hlcTimestamp: json['hlc_timestamp'] as String,
      payload: parsedPayload,
      createdAt: (json['created_at'] as String?) ?? '',
      receivedAt: (json['received_at'] as String?) ?? '',
    );
  }
}

class SyncPullResponse {
  const SyncPullResponse({
    required this.events,
    required this.nextSeq,
    required this.latestServerSeq,
    required this.hasMore,
  });

  final List<SyncPullEvent> events;
  final int nextSeq;
  final int latestServerSeq;
  final bool hasMore;
}
