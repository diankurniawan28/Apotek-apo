import 'dart:async';
import 'package:material_ui/material_ui.dart' show MaterialApp, SizedBox, Size;
import 'package:apotek_app/ui/screens/sync_reconciliation_screen.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:path/path.dart' as p;
import 'package:apotek_app/data/repositories/absensi_repository.dart';
import 'package:apotek_app/data/repositories/buku_kas_repository.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/data/repositories/fase4_db_helper.dart';
import 'package:apotek_app/data/repositories/jadwal_shift_repository.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/member_repository.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/konsinyasi_repository.dart';
import 'package:apotek_app/data/repositories/laporan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/register_npp_repository.dart';
import 'package:apotek_app/data/repositories/resep_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/sync_db_helper.dart';
import 'package:apotek_app/data/repositories/auto_sync_coordinator.dart';
import 'package:apotek_app/data/repositories/target_penjualan_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/akuntansi_enums.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/buku_kas.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/models/shift_kasir.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/models/target_penjualan.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/etiket_and_docs_pdf_layout.dart';
import 'package:apotek_app/domain/utils/hlc_clock.dart';
import 'package:apotek_app/domain/utils/laporan_csv.dart';
import 'package:apotek_app/domain/utils/obat_rules.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/domain/utils/rupiah.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Hanya operasi akhir berkas sasaran yang gagal, tanpa bergantung pada izin OS runner.
class _BerkasGagal extends Fake implements File {
  _BerkasGagal(this.asli);

  final File asli;
  int percobaan = 0;

  @override
  String get path => asli.path;

  @override
  bool existsSync() => asli.existsSync();

  @override
  void deleteSync({bool recursive = false}) {
    percobaan++;
    throw FileSystemException('Uji gagal hapus', path);
  }

  @override
  File renameSync(String newPath) {
    percobaan++;
    throw FileSystemException('Uji gagal ganti nama', path);
  }
}

enum _LanjutanPiutang {
  voidAsal,
  voidLama,
  cicilanBalik,
  voidBalik,
  returBalik,
  voidSebelumPemetaan,
  cicilanSebelumPemetaan,
  voidSetelahPemetaan,
  cicilanSetelahPemetaan,
  voidSemuaCicilanDikenal,
  returOfflineDikirimDulu,
  cicilanOfflineDikirimDulu,
  returSetelahCicilanTiba,
  returDenganRefundDikirimDulu,
  cicilanDikirimDuluDenganRefundRetur,
  returDenganRefundSetelahCicilanTiba,
}

class _DeviceEnv {
  _DeviceEnv({
    required this.appDb,
    required this.clock,
    SyncApiClient? syncClient,
  })  : obatRepo = ObatRepository(appDb, clock: clock),
        stokRepo = StokRepository(appDb, clock: clock),
        pengaturanRepo = PengaturanRepository(appDb, clock: clock),
        supplierRepo = SupplierRepository(appDb, clock: clock),
        pembelianRepo = PembelianRepository(appDb, clock: clock),
        syncRepo = SyncRepository(
          appDb,
          client: syncClient ?? HttpSyncClient(),
          clock: clock,
          jurnalRepository: JurnalRepository(appDb, clock: clock),
        ) {
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: clock,
    );
    soRepo = StokOpnameRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: clock,
    );
    // Salt tetap hanya untuk data sintetis. Biaya verifikasi PIN tetap sama.
    penggunaRepo = PenggunaRepository(appDb, clock: clock, random: Random(1));
    keuanganRepo = KeuanganRepository(appDb, clock: clock);
    resepRepo = ResepRepository(appDb, clock: clock);
    shiftRepo = ShiftRepository(
      appDb,
      penggunaRepository: penggunaRepo,
      clock: clock,
    );
    syncRepo.perbaikiJurnalRepository(keuanganRepo.jurnalRepository);
  }

  final AppDatabase appDb;
  final DateTime Function() clock;
  final ObatRepository obatRepo;
  final StokRepository stokRepo;
  final PengaturanRepository pengaturanRepo;
  final SupplierRepository supplierRepo;
  final PembelianRepository pembelianRepo;
  final SyncRepository syncRepo;

  String? deviceCode;
  String? deviceId;
  late final TransaksiRepository trxRepo;
  late final StokOpnameRepository soRepo;
  late final PenggunaRepository penggunaRepo;
  late final KeuanganRepository keuanganRepo;
  late final ResepRepository resepRepo;
  late final ShiftRepository shiftRepo;

  Future<void> close() => appDb.close();
}

/// Server HTTP lokal (loopback 127.0.0.1) yang mengimplementasikan kontrak REST
/// sync_server/server.py untuk pengujian end-to-end 2 perangkat dengan HttpSyncClient nyata.
class _LocalSyncTestServer {
  _LocalSyncTestServer();

  final String bootstrapSecret = 'secret-uji-fase3';
  late HttpServer _server;

  final Map<String, Map<String, Object?>> _devicesById =
      <String, Map<String, Object?>>{};
  final Map<String, String> _tokenToDeviceId = <String, String>{};
  final Map<String, bool> _pairingCodes = <String, bool>{};
  final List<Map<String, Object?>> _events = <Map<String, Object?>>[];
  final Map<String, int> _eventSeqById = <String, int>{};
  final sembunyikan = <String>{};
  String? idTarikRekonsiliasi;
  bool ubahTarikBiasa = false;
  int tarikanDiubah = 0;
  final replayOverrides = <String, Map<String, Object?>>{};
  final unavailableForReplay = <String>{};
  int Function(Map<String, Object?>)? urutanPushBerikutnya;
  void Function(int sinceSeq, int limit)? saatPull;

  int _nextCodeIndex = 1; // 1 -> B, 2 -> C, ...
  int _tokenCounter = 0;

  String? pythonUrl;
  String get baseUrl => pythonUrl ?? 'http://127.0.0.1:${_server.port}';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> stop() async {
    await _server.close(force: true);
  }

  Future<void> _sendJson(
    HttpResponse res,
    int statusCode,
    Map<String, Object?> body,
  ) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  Map<String, Object?>? _authenticate(HttpRequest req) {
    final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!auth.startsWith('Bearer ')) return null;
    final token = auth.substring(7).trim();
    final deviceId = _tokenToDeviceId[token];
    if (deviceId == null) return null;
    final device = _devicesById[deviceId];
    if (device == null || device['revoked'] == true) return null;
    return device;
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    final method = req.method;

    if (method == 'GET' && path == '/health') {
      await _sendJson(req.response, 200, <String, Object?>{
        'status': 'ok',
        'latest_server_seq': _events.length,
      });
      return;
    }

    Map<String, Object?> body = <String, Object?>{};
    if (method == 'POST') {
      final raw = await utf8.decoder.bind(req).join();
      if (raw.trim().isNotEmpty) {
        body = (jsonDecode(raw) as Map<Object?, Object?>).cast<String, Object?>();
      }
    }

    if (method == 'POST' && path == '/v1/pairing/bootstrap') {
      if (body['bootstrap_secret'] != bootstrapSecret) {
        await _sendJson(req.response, 403, <String, Object?>{
          'error': 'Bootstrap secret salah.',
        });
        return;
      }
      final deviceId = body['device_id'] as String;
      final deviceName = (body['device_name'] as String?) ?? 'Perangkat Utama';
      final token = 'tok-${++_tokenCounter}';
      _devicesById[deviceId] = <String, Object?>{
        'device_id': deviceId,
        'device_code': 'A',
        'device_name': deviceName,
        'device_role': 'utama',
        'revoked': false,
        'created_at': '2026-12-06T10:00:00Z',
        'last_seen_at': '2026-12-06T10:00:00Z',
      };
      _tokenToDeviceId[token] = deviceId;
      await _sendJson(req.response, 200, <String, Object?>{
        'device_id': deviceId,
        'device_code': 'A',
        'device_role': 'utama',
        'auth_token': token,
      });
      return;
    }

    if (method == 'POST' && path == '/v1/pairing/create') {
      final dev = _authenticate(req);
      if (dev == null || dev['device_role'] != 'utama') {
        await _sendJson(req.response, 401, <String, Object?>{
          'error': 'Unauthorized',
        });
        return;
      }
      final code = 'PAIR${_pairingCodes.length + 101}';
      _pairingCodes[code] = false;
      await _sendJson(req.response, 200, <String, Object?>{
        'pairing_code': code,
        'expires_at': '2026-12-06T10:10:00Z',
      });
      return;
    }

    if (method == 'POST' && path == '/v1/pairing/claim') {
      final code = ((body['pairing_code'] as String?) ?? '').toUpperCase();
      if (!_pairingCodes.containsKey(code) || _pairingCodes[code] == true) {
        await _sendJson(req.response, 400, <String, Object?>{
          'error': 'Kode pairing tidak valid atau sudah dipakai.',
        });
        return;
      }
      _pairingCodes[code] = true;
      final deviceId = body['device_id'] as String;
      final deviceName =
          (body['device_name'] as String?) ?? 'Perangkat Pendamping';
      final assignedCode = String.fromCharCode(65 + _nextCodeIndex++);
      final token = 'tok-${++_tokenCounter}';
      _devicesById[deviceId] = <String, Object?>{
        'device_id': deviceId,
        'device_code': assignedCode,
        'device_name': deviceName,
        'device_role': 'pendamping',
        'revoked': false,
        'created_at': '2026-12-06T10:01:00Z',
        'last_seen_at': '2026-12-06T10:01:00Z',
      };
      _tokenToDeviceId[token] = deviceId;
      await _sendJson(req.response, 200, <String, Object?>{
        'device_id': deviceId,
        'device_code': assignedCode,
        'device_role': 'pendamping',
        'auth_token': token,
      });
      return;
    }

    if (method == 'POST' && path == '/v1/sync/push') {
      final dev = _authenticate(req);
      if (dev == null) {
        await _sendJson(req.response, 401, <String, Object?>{
          'error': 'Token dicabut atau tidak valid.',
        });
        return;
      }
      final rawEvents = (body['events'] as List<Object?>?) ?? const <Object?>[];
      final prioritas = urutanPushBerikutnya;
      urutanPushBerikutnya = null;
      final urutan = rawEvents.cast<Map<String, Object?>>().indexed.toList();
      if (prioritas != null) {
        urutan.sort((a, b) {
          final hasil = prioritas(a.$2).compareTo(prioritas(b.$2));
          return hasil == 0 ? a.$1.compareTo(b.$1) : hasil;
        });
      }
      final results = <Map<String, Object?>>[];
      for (final (_, ev) in urutan) {
        final eventId = ev['event_id'] as String;
        if (_eventSeqById.containsKey(eventId)) {
          results.add(<String, Object?>{
            'event_id': eventId,
            'server_seq': _eventSeqById[eventId],
            'status': 'duplicate',
          });
        } else {
          final seq = _events.length + 1;
          _eventSeqById[eventId] = seq;
          _events.add(<String, Object?>{
            'server_seq': seq,
            'event_id': eventId,
            'source_device_id': ev['source_device_id'] ?? dev['device_id'],
            'aggregate_type': ev['aggregate_type'],
            'aggregate_id': ev['aggregate_id'],
            'event_type': ev['event_type'],
            'hlc_timestamp': ev['hlc_timestamp'],
            'payload': ev['payload'],
            'created_at': ev['created_at'] ?? '2026-12-06T10:00:00Z',
            'received_at': '2026-12-06T10:00:00Z',
          });
          results.add(<String, Object?>{
            'event_id': eventId,
            'server_seq': seq,
            'status': 'inserted',
          });
        }
      }
      await _sendJson(req.response, 200, <String, Object?>{
        'results': results,
        'latest_server_seq': _events.length,
      });
      return;
    }

    if (method == 'GET' && path == '/v1/sync/pull') {
      final dev = _authenticate(req);
      if (dev == null) {
        await _sendJson(req.response, 401, <String, Object?>{
          'error': 'Token dicabut atau tidak valid.',
        });
        return;
      }
      final sinceSeq = int.tryParse(req.uri.queryParameters['since_seq'] ?? '0') ?? 0;
      final limit = int.tryParse(req.uri.queryParameters['limit'] ?? '100') ?? 100;
      saatPull?.call(sinceSeq, limit);
      final matched = _events
          .where((e) =>
              (e['server_seq'] as int) > sinceSeq &&
              !sembunyikan.contains(e['event_id']) &&
              (limit != 1 || !unavailableForReplay.contains(e['event_id'])))
          .take(limit)
          .toList();
      if (idTarikRekonsiliasi != null) {
        for (var i = 0; i < matched.length; i++) {
          if (matched[i]['event_type'] == 'rekonsiliasi_sync_selesai') {
            matched[i] = {...matched[i], 'event_id': idTarikRekonsiliasi};
          }
        }
      }
      if (limit > 1 && ubahTarikBiasa) {
        for (var i = 0; i < matched.length; i++) {
          final override = replayOverrides[matched[i]['event_id']];
          if (override != null) {
            matched[i] = {...matched[i], ...override};
            tarikanDiubah++;
          }
        }
      }
      if (limit == 1 && matched.isNotEmpty) {
        final override = replayOverrides[matched.first['event_id']];
        if (override != null) matched[0] = {...matched.first, ...override};
      }
      final nextSeq = matched.isEmpty
          ? sinceSeq
          : (matched.last['server_seq'] as int);
      await _sendJson(req.response, 200, <String, Object?>{
        'events': matched,
        'next_seq': nextSeq,
        'latest_server_seq': _events.length,
        'has_more': nextSeq < _events.length,
      });
      return;
    }

    if (method == 'GET' && path == '/v1/devices') {
      final dev = _authenticate(req);
      if (dev == null || dev['device_role'] != 'utama') {
        await _sendJson(req.response, 401, <String, Object?>{
          'error': 'Unauthorized',
        });
        return;
      }
      await _sendJson(req.response, 200, <String, Object?>{
        'devices': _devicesById.values.toList(),
      });
      return;
    }

    if (method == 'POST' &&
        path.startsWith('/v1/devices/') &&
        path.endsWith('/revoke')) {
      final dev = _authenticate(req);
      if (dev == null || dev['device_role'] != 'utama') {
        await _sendJson(req.response, 401, <String, Object?>{
          'error': 'Unauthorized',
        });
        return;
      }
      final targetId = Uri.decodeComponent(
        path.substring('/v1/devices/'.length, path.length - '/revoke'.length),
      );
      if (_devicesById.containsKey(targetId)) {
        _devicesById[targetId]!['revoked'] = true;
      }
      await _sendJson(req.response, 200, <String, Object?>{'status': 'revoked'});
      return;
    }

    await _sendJson(req.response, 404, <String, Object?>{'error': 'Not found'});
  }

  /// Suntik event mentah untuk uji kasus ekstrem (mis. payload dimusnahkan ilegal).
  void injectRawEvent({
    required String eventId,
    required String sourceDeviceId,
    required String aggregateType,
    required String aggregateId,
    required String eventType,
    required String hlcTimestamp,
    required Map<String, Object?> payload,
  }) {
    final seq = _events.length + 1;
    _eventSeqById[eventId] = seq;
    _events.add(<String, Object?>{
      'server_seq': seq,
      'event_id': eventId,
      'source_device_id': sourceDeviceId,
      'aggregate_type': aggregateType,
      'aggregate_id': aggregateId,
      'event_type': eventType,
      'hlc_timestamp': hlcTimestamp,
      'payload': payload,
      'created_at': '2026-12-06T12:00:00Z',
      'received_at': '2026-12-06T12:00:00Z',
    });
  }
}

// Uji layar migrasi memakai server v1 yang hanya mendengarkan di loopback.
class _BindingLokal extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  if (Platform.isLinux) _BindingLokal();
  sqfliteFfiInit();

  group('Fase 3 — End-to-End Sinkronisasi 2 Perangkat & Kepatuhan Farmasi RI', () {
    late _LocalSyncTestServer server;
    late _DeviceEnv devA;
    late _DeviceEnv devB;
    late DateTime clockA;
    late DateTime clockB;
    late List<Directory> databaseDirs;

    Future<Directory> createDatabaseDirectory(String prefix) async {
      final dir = await Directory.systemTemp.createTemp(prefix);
      databaseDirs.add(dir);
      return dir;
    }

    Future<void> pairAandB() async {
      final health = await devA.syncRepo.testConnection(server.baseUrl);
      expect(health.status, 'ok');

      final stateA = await devA.syncRepo.bootstrapAsPrimary(
        serverUrl: server.baseUrl,
        bootstrapSecret: server.bootstrapSecret,
        deviceName: 'HP Kasir Utama',
      );
      expect(stateA.deviceCode, 'A');
      expect(stateA.deviceRole, DeviceRole.utama);

      final code = await devA.syncRepo.createPairingCode();
      final stateB = await devB.syncRepo.claimAsCompanion(
        serverUrl: server.baseUrl,
        pairingCode: code.pairingCode,
        deviceName: 'HP Kasir Pendamping',
      );
      expect(stateB.deviceCode, 'B');
      expect(stateB.deviceRole, DeviceRole.pendamping);
      expect(stateB.batasiTerkendaliUtama, isTrue);
    }

    final persiapanV26 = Stopwatch();
    final langsungV26 = Stopwatch();
    final penutupanV26 = Stopwatch();
    final tutupV26 = <Future<void> Function()>[];

    final waktuSync = Stopwatch();
    Future<void> ukurRetur(String nama, Future<void> Function() uji) async {
      final total = Stopwatch()..start();
      waktuSync.reset();
      final berjalan = uji();
      var selesai = false;
      // Timeout penguji tidak membatalkan Future yang masih memakai kedua SQLite.
      addTearDown(() async {
        if (!selesai) await berjalan;
      });
      try {
        await berjalan;
      } finally {
        selesai = true;
        stdout.writeln('Durasi $nama: total=${total.elapsedMilliseconds}ms '
            'syncBothDirections=${waktuSync.elapsedMilliseconds}ms');
      }
    }

    Future<void> syncBothDirections() async {
      waktuSync.start();
      try {
        await devA.syncRepo.syncNow();
        await devB.syncRepo.syncNow();
        await devA.syncRepo.syncNow();
      } finally {
        waktuSync.stop();
      }
    }

    setUp(() async {
      databaseDirs = [];
      clockA = DateTime(2026, 12, 6, 10, 0);
      clockB = DateTime(2026, 12, 6, 10, 1);
      server = _LocalSyncTestServer();
      await server.start();

      final dbA = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      final dbB = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      devA = _DeviceEnv(appDb: dbA, clock: () => clockA);
      devB = _DeviceEnv(appDb: dbB, clock: () => clockB);
    });

    tearDown(() async {
      await devA.close();
      await devB.close();
      await server.stop();
      // addTearDown runs before this hook, while device databases are still open.
      for (final dir in databaseDirs) {
        await dir.delete(recursive: true);
      }
      if (penutupanV26.isRunning) {
        penutupanV26.stop();
        stdout.writeln('Tahap sengketa v26 ms: setup=${persiapanV26.elapsedMilliseconds} '
            'duaArah=${waktuSync.elapsedMilliseconds} langsung=${langsungV26.elapsedMilliseconds} '
            'teardown=${penutupanV26.elapsedMilliseconds}');
      }
    });

    const satuanObatPatch = [
      SatuanObat(
        id: 'patch-tablet', obatId: 'obat-patch', namaSatuan: 'Tablet',
        faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 500,
        isSatuanJualDefault: true,
      ),
      SatuanObat(
        id: 'patch-strip', obatId: 'obat-patch', namaSatuan: 'Strip',
        faktorKeDasar: 10, isSatuanDasar: false, hargaJual: 5000,
      ),
    ];
    const obatPatch = Obat(
      id: 'obat-patch', kodeSku: 'SKU-PATCH', namaObat: 'Obat Uji Patch',
      golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
      wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
      hargaJualDasar: 500, hargaBeliReferensi: 400,
      createdAt: '2026-12-01T10:00:00Z', updatedAt: '2026-12-01T10:00:00Z',
    );

    Map<String, Object?> payloadObat(Map<String, Object?> obat) => {
      'obat': obat,
      'satuan_list': [for (final satuan in satuanObatPatch) satuan.toDbMap()],
    };

    Map<String, Object?> rakPatch() => {
      'id': 'rak-patch', 'kode': 'RAK-PATCH', 'nama': 'Rak Uji Patch',
      'created_at': '2026-12-01T10:00:00Z',
      'updated_at': '2026-12-01T10:00:00Z',
    };

    Map<String, Object?> eventUji(
      String id, String tipe, String agregat, Map<String, Object?> payload,
    ) => {
      'event_id': id, 'event_type': tipe, 'aggregate_type': agregat,
      'aggregate_id': 'patch-$agregat', 'payload': payload,
      'hlc_timestamp': HlcClock.nextLocal(
        lastMs: 0, lastCounter: 0, nowMs: 1796551200000, deviceCode: 'A',
      ).hlc,
    };

    Future<void> kirimEventLama(List<Map<String, Object?>> events) async {
      final stateA = await devA.syncRepo.getSyncState();
      await HttpSyncClient().pushEvents(
        serverUrl: server.baseUrl, authToken: stateA.authToken!, events: events,
      );
    }

    Map<String, Object?> eventDariOutbox(Map<String, Object?> row) => {
      ...row,
      'payload': jsonDecode(row['payload_json'] as String),
    };

    Future<void> buatStokPatch() async {
      await devA.obatRepo.saveObat(
        obat: obatPatch.copyWith(leadTimeHari: 7, safetyStock: 12),
        satuanList: satuanObatPatch,
      );
      await devA.stokRepo.catatStokMasuk(
        obatId: obatPatch.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'PATCH-A',
        tanggalEdInput: '12/2027',
        satuan: satuanObatPatch.last,
        qtyInput: 2,
        hargaBeliSatuanInput: 4000,
      );
    }

    Future<TransaksiDetail> jualLimaUnit([
      _DeviceEnv? perangkat,
      MetodeBayar metode = MetodeBayar.tunai,
    ]) =>
        (perangkat ?? devA).trxRepo.simpanPenjualan(
      items: [
        CartItemRequest(
          obat: obatPatch,
          satuan: satuanObatPatch.first,
          qtyInput: 5,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: metode,
      nominalDiterima: metode == MetodeBayar.tunai ? 2500 : null,
    );

    const bukuMutasiPatch = '''
      SELECT id, batch_id, efek_stok_aktif, efek_stok_karantina
      FROM mutasi_stok ORDER BY id
    ''';

    const saldoBatchPatch = '''
      SELECT SUM(efek_stok_aktif) AS aktif, SUM(efek_stok_karantina) AS karantina
      FROM mutasi_stok GROUP BY batch_id
    ''';

    Future<void> bayarSepuluhRibuPiutang(_DeviceEnv dev, String id) async {
      await dev.keuanganRepo.catatPembayaranPiutang(
        piutangId: id,
        tanggalInput: '2026-12-06',
        nominal: 10000,
        metode: MetodeBayar.tunai,
      );
    }

    Future<void> periksaVoidDanCicilanOffline({
      required String notaId,
      required String piutangIdA,
      required String piutangIdB,
      required bool sudahDipetakan,
      required bool voidDikirimDulu,
      required bool adaCicilanOffline,
    }) async {
      final dbA = devA.appDb.db;
      final dbB = devB.appDb.db;
      if (sudahDipetakan) {
        await bayarSepuluhRibuPiutang(devB, piutangIdB);
      } else {
        await bayarSepuluhRibuPiutang(devA, piutangIdA);
      }
      await syncBothDirections();
      expect(await dbA.query('sync_id_alias',
          where: "entity_type = 'piutang' AND alias_id = ?",
          whereArgs: [piutangIdB]), hasLength(sudahDipetakan ? 1 : 0));
      expect(await dbB.query('sync_id_alias',
          where: "entity_type = 'piutang' AND alias_id = ?",
          whereArgs: [piutangIdA]), hasLength(1));
      for (final dev in [devA, devB]) {
        final piutang = (await dev.keuanganRepo.listPiutang()).single;
        expect(piutang.totalDibayar, 45000);
        expect(piutang.piutang.sisaPiutang, 55000);
      }

      if (adaCicilanOffline) await bayarSepuluhRibuPiutang(devA, piutangIdA);
      final pembayaranAsli = (await devA.keuanganRepo.listPiutang()).single
          .riwayat.map((p) => (p.id, p.nominal)).toList();
      expect(pembayaranAsli.map((p) => p.$2),
          unorderedEquals([35000, 10000, if (adaCicilanOffline) 10000]));
      await devB.trxRepo.batalkanTransaksi(
        transaksiId: notaId,
        alasanBatal: 'Void dengan refund Rp45.000',
        konfirmasiFisikBelumKeluar: true,
        tujuanRefund: TujuanRefundVoid.kas,
      );
      final mutasiVoid = (await dbB.query('mutasi_stok',
          where: "jenis_ref = 'void_transaksi'")).single;
      final refundAsli = (await dbB.query('jurnal',
          where: 'kunci_idempoten = ?',
          whereArgs: ['void_penjualan:$notaId:pendapatan'])).single;

      final urutan = voidDikirimDulu ? [devB, devA] : [devA, devB];
      for (final dev in [...urutan, urutan.first]) {
        await dev.syncRepo.syncNow();
      }

      const jurnal = 'SELECT id, kunci_idempoten FROM jurnal ORDER BY id';
      final arsipJurnal = await dbA.rawQuery(jurnal);
      final arsipBaris = await dbA.query('jurnal_baris', orderBy: 'id');
      expect(arsipJurnal.where((j) =>
          (j['kunci_idempoten'] as String).startsWith('pelunasan_piutang:')),
          hasLength(pembayaranAsli.length));
      for (final (dev, id) in [(devA, piutangIdA), (devB, piutangIdB)]) {
        final db = dev.appDb.db;
        final ditahan = adaCicilanOffline && dev == devA;
        final cursor = (await dev.syncRepo.getSyncState()).lastPulledSeq;
        for (var i = 0; i < 2; i++) {
          expect((await dev.syncRepo.syncNow()).appliedCount, 0);
          expect((await dev.syncRepo.getSyncState()).lastPulledSeq, cursor);
          final nota = (await dev.trxRepo.listTransaksiSummaries()).single.transaksi;
          final piutang = (await dev.keuanganRepo.listPiutang()).single;
          expect(nota.statusTransaksi,
              ditahan ? StatusTransaksi.selesai : StatusTransaksi.dibatalkan);
          expect(nota.sisaPiutang, ditahan ? 45000 : 0);
          expect(piutang.piutang.id, id);
          expect(piutang.piutang.sisaPiutang, nota.sisaPiutang);
          expect(piutang.piutang.status,
              ditahan ? StatusPiutang.aktif : StatusPiutang.dibatalkan);
          expect(piutang.riwayat.map((p) => (p.id, p.nominal)),
              unorderedEquals(pembayaranAsli));
          expect(await db.rawQuery(saldoBatchPatch),
              [{'aktif': ditahan ? 15 : 20, 'karantina': 0}]);
          final stokVoid = await db.query('mutasi_stok', columns: ['id'],
              where: "jenis_ref = 'void_transaksi'");
          expect(stokVoid, ditahan ? isEmpty : [{'id': mutasiVoid['id']}]);
          expect(await db.rawQuery(jurnal), arsipJurnal);
          expect(await db.query('jurnal_baris', orderBy: 'id'), arsipBaris);
          expect(await db.rawQuery('''
            SELECT b.kredit FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
            WHERE b.jurnal_id = ? AND a.kode = ? AND b.kredit > 0
          ''', [refundAsli['id'], AkunKode.kas]), [{'kredit': 45000}]);
          final konflik = await db.query('sync_konflik',
              where: "status = 'terbuka' AND ringkasan LIKE '%Pengembalian tercatat%'");
          expect(konflik, hasLength(adaCicilanOffline ? 1 : 0));
          if (adaCicilanOffline) {
            final tiket = konflik.single;
            final detail = jsonDecode(tiket['detail_json'] as String) as Map;
            expect(detail['transaksi_id'], notaId);
            expect(detail['event_type'],
                ditahan ? 'transaksi_voided' : 'piutang_payment_recorded');
            expect(tiket['ringkasan'], allOf(
              contains('Pembayaran Piutang Rp 55.000'),
              contains('Pengembalian tercatat Rp 45.000'),
              contains('Selisih Rp 10.000'),
            ));
          }
          expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        }
      }
    }

    Future<void> periksaReturDanCicilanOffline({
      required TransaksiDetail penjualan,
      required String piutangIdA,
      required String piutangIdB,
      required bool returDikirimDulu,
      required bool cicilanTibaSebelumRetur,
      required int qtyRetur,
    }) async {
      final notaId = penjualan.transaksi.id;
      final dbA = devA.appDb.db;
      final dbB = devB.appDb.db;
      await bayarSepuluhRibuPiutang(devB, piutangIdB);
      await syncBothDirections();
      for (final (dev, alias, canonical) in
          [(devA, piutangIdB, piutangIdA), (devB, piutangIdA, piutangIdB)]) {
        final db = dev.appDb.db;
        final kaitan = await db.query('sync_id_alias',
            where: "entity_type = 'piutang' AND alias_id = ?",
            whereArgs: [alias]);
        expect(kaitan.single['canonical_id'], canonical);
        final piutang = (await dev.keuanganRepo.listPiutang()).single;
        expect(piutang.totalDibayar, 45000);
        expect(piutang.piutang.sisaPiutang, 55000);
      }

      await bayarSepuluhRibuPiutang(devA, piutangIdA);
      if (cicilanTibaSebelumRetur) await syncBothDirections();
      final pembayaranAsli = (await devA.keuanganRepo.listPiutang()).single
          .riwayat.map((p) => (p.id, p.nominal)).toList();
      expect(pembayaranAsli.map((p) => p.$2),
          unorderedEquals([35000, 10000, 10000]));

      final item = penjualan.items.single;
      final totalRetur = qtyRetur == 2 ? 40000 : 60000;
      final potongPiutang = qtyRetur == 2
          ? 40000
          : cicilanTibaSebelumRetur ? 45000 : 55000;
      final refund = totalRetur - potongPiutang;
      final adaKonflik = qtyRetur == 3 && !cicilanTibaSebelumRetur;
      final sisaAkhir = qtyRetur == 2 ? 5000 : 0;
      await devB.trxRepo.catatReturPenjualan(
        transaksiId: notaId,
        alasanRetur: 'Retur Tempo bersamaan dengan cicilan',
        metodeRefund: refund > 0 ? MetodeBayar.tunai : null,
        items: [
          ReturItemRequest(
            transaksiItemId: item.item.id,
            batchId: item.batches.single.batchId,
            qtyDasar: qtyRetur,
          ),
        ],
      );
      const kolomRetur = [
        'id', 'transaksi_id', 'total_nilai_retur', 'nilai_potong_piutang',
      ];
      final returAsli =
          (await dbB.query('retur_penjualan', columns: kolomRetur)).single;
      expect(returAsli['total_nilai_retur'], totalRetur);
      expect(returAsli['nilai_potong_piutang'], potongPiutang);
      expect((await devB.keuanganRepo.listPiutang()).single.piutang.sisaPiutang,
          (cicilanTibaSebelumRetur ? 45000 : 55000) - potongPiutang);
      final mutasiAsli = await dbB.rawQuery(bukuMutasiPatch);
      expect(mutasiAsli, hasLength(3));

      const kolomJurnal = ['id', 'tipe_sumber', 'kunci_idempoten'];
      final jurnalAsli = {
        for (final db in [dbA, dbB])
          for (final row in await db.query('jurnal', columns: kolomJurnal))
            row['id']: row,
      }.values.toList();
      final barisAsli = {
        for (final db in [dbA, dbB])
          for (final row in await db.query('jurnal_baris')) row['id']: row,
      }.values.toList();
      expect(jurnalAsli.where((j) => j['tipe_sumber'] == 'pelunasan_piutang'),
          hasLength(3));
      expect(jurnalAsli.where((j) => j['tipe_sumber'] == 'retur_penjualan'),
          isNotEmpty);

      final urutan = returDikirimDulu ? [devB, devA] : [devA, devB];
      for (final dev in [...urutan, urutan.first]) {
        expect((await dev.syncRepo.syncNow()).failedCount, 0);
      }
      for (final (dev, id) in [(devA, piutangIdA), (devB, piutangIdB)]) {
        final db = dev.appDb.db;
        final cursor = (await dev.syncRepo.getSyncState()).lastPulledSeq;
        final tiketAsli = await db.query('sync_konflik', where: "status = 'terbuka'");
        expect(tiketAsli, hasLength(adaKonflik ? 1 : 0));
        if (adaKonflik) {
          final tiket = tiketAsli.single;
          final detail = jsonDecode(tiket['detail_json'] as String) as Map;
          expect(detail['transaksi_id'], notaId);
          expect(detail['piutang_lokal_id'], id);
          expect(detail['selisih_refund'], 10000);
          expect(detail['refund_tercatat'], 5000);
          expect(tiket['ringkasan'], allOf(
            contains('Kelebihan pembayaran Rp 10.000'),
            contains('Pengembalian dana tercatat Rp 5.000'),
          ));
        }
        for (var i = 0; i < 3; i++) {
          final nota =
              (await dev.trxRepo.listTransaksiSummaries()).single.transaksi;
          final piutang = (await dev.keuanganRepo.listPiutang()).single;
          expect(nota.id, notaId);
          expect(nota.statusTransaksi, StatusTransaksi.returSebagian);
          expect(nota.statusBayar,
              sisaAkhir == 0 ? StatusBayar.lunas : StatusBayar.returSebagian);
          expect(nota.sisaPiutang, sisaAkhir);
          expect(piutang.piutang.id, id);
          expect(piutang.piutang.status,
              sisaAkhir == 0 ? StatusPiutang.lunas : StatusPiutang.aktif);
          expect(piutang.piutang.sisaPiutang, sisaAkhir);
          expect(piutang.riwayat.map((p) => (p.id, p.nominal)),
              unorderedEquals(pembayaranAsli));
          expect(await db.query('retur_penjualan', columns: kolomRetur),
              [returAsli]);
          expect(await db.rawQuery(bukuMutasiPatch), mutasiAsli);
          expect(await db.rawQuery(saldoBatchPatch),
              [{'aktif': 15, 'karantina': qtyRetur}]);
          expect(await db.query('jurnal', columns: kolomJurnal),
              unorderedEquals(jurnalAsli));
          expect(await db.query('jurnal_baris'), unorderedEquals(barisAsli));
          final kasRefund = await db.rawQuery('''
            SELECT b.kredit FROM jurnal_baris b
            JOIN jurnal j ON j.id = b.jurnal_id
            JOIN akun a ON a.id = b.akun_id
            WHERE j.kunci_idempoten = ? AND a.kode = ? AND b.kredit > 0
          ''', ['retur_penjualan:${returAsli['id']}:nilai', AkunKode.kas]);
          expect(kasRefund, [if (refund > 0) {'kredit': refund}]);
          expect(await db.query('sync_konflik', where: "status = 'terbuka'"),
              tiketAsli);
          if (i == 2) break;
          final ulang = await dev.syncRepo.syncNow();
          expect(ulang.appliedCount, 0);
          expect(ulang.failedCount, 0);
          expect((await dev.syncRepo.getSyncState()).lastPulledSeq, cursor);
        }
      }
    }

    Future<void> catatKegagalanVersiLama(
      SyncPullEvent event,
      String tabel,
      Object? data, {
      String sebab = 'FOREIGN KEY constraint failed',
    }) async {
      final db = devB.appDb.db;
      try {
        await db.insert(tabel, (data as Map).cast<String, Object?>());
        fail('Event ${event.eventType} seharusnya gagal di SQLite lama.');
      } on DatabaseException catch (error) {
        expect(error.toString(), contains(sebab));
        await db.insert('sync_applied_events', {
          'event_id': event.eventId,
          'server_seq': event.serverSeq,
          'source_device_id': event.sourceDeviceId,
          'event_type': event.eventType,
          'applied_at': '2026-12-06T10:00:00Z',
          'status': 'gagal',
        });
        await db.insert('sync_konflik', {
          'id': 'konflik-${event.eventId}',
          'tipe_konflik': 'jurnal_beracun',
          'tingkat': 'sedang',
          'status': 'terbuka',
          'entitas_id': event.eventId,
          'ringkasan': error.toString(),
          'created_at': '2026-12-06T10:00:00Z',
        });
        server.unavailableForReplay.add(event.eventId);
      }
    }

    for (final (skenario, notaTertinggal, nominal, qtyRetur, voided, sisa,
        pengganti, pembayaranLokal, dataBeda, lanjutan) in [
      ('v0.8.0: master hingga pelunasan tertinggal', true, 100000, 0, false, 0, false, 0, false, null),
      ('v0.9.1: nota pulih, pelunasan tertinggal', false, 100000, 0, false, 0, false, 0, false, null),
      ('belum lunas', false, 0, 0, false, 100000, false, 0, false, null),
      ('pembayaran parsial', false, 35000, 0, false, 65000, false, 0, false, null),
      ('retur parsial dan pembayaran', false, 10000, 2, false, 50000, false, 0, false, null),
      ('retur penuh', false, 0, 5, false, 0, false, 0, false, null),
      ('void setelah pembayaran parsial', false, 35000, 0, true, 0, false, 0, false, null),
      ('pengganti kosong, tagihan asli sudah ditandai applied',
          false, 100000, 0, false, 0, true, 0, false, null),
      ('void tiba setelah tagihan pengganti dibuat',
          false, 0, 0, false, 100000, true, 0, false, _LanjutanPiutang.voidAsal),
      ('void versi lama sudah diterapkan kecuali ke tagihan pengganti',
          false, 0, 0, false, 100000, true, 0, false, _LanjutanPiutang.voidLama),
      ('cicilan pengganti dikirim balik ke tagihan asal',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.cicilanBalik),
      ('void pengganti dikirim balik setelah cicilan pulih',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.voidBalik),
      ('retur sebagian pengganti dikirim balik setelah cicilan pulih',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.returBalik),
      ('void dikirim dulu sebelum alias balik tersimpan',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.voidSebelumPemetaan),
      ('cicilan dikirim dulu sebelum alias balik tersimpan',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.cicilanSebelumPemetaan),
      ('void dikirim dulu setelah alias tersimpan di kedua perangkat',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.voidSetelahPemetaan),
      ('cicilan dikirim dulu setelah alias tersimpan di kedua perangkat',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.cicilanSetelahPemetaan),
      ('void dengan semua cicilan dikenal dan alias tersimpan',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.voidSemuaCicilanDikenal),
      ('retur offline dikirim sebelum cicilan',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.returOfflineDikirimDulu),
      ('cicilan offline dikirim sebelum retur',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.cicilanOfflineDikirimDulu),
      ('retur dibuat setelah cicilan tiba',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.returSetelahCicilanTiba),
      ('retur Rp60.000 dengan refund dikirim sebelum cicilan',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.returDenganRefundDikirimDulu),
      ('cicilan dikirim sebelum retur Rp60.000 dengan refund',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.cicilanDikirimDuluDenganRefundRetur),
      ('retur Rp60.000 dengan refund dibuat setelah cicilan tiba',
          false, 35000, 0, false, 65000, true, 0, false, _LanjutanPiutang.returDenganRefundSetelahCicilanTiba),
      ('pengganti dengan pembayaran sendiri',
          false, 100000, 0, false, 0, true, 25000, false, null),
      ('pengganti dengan data tagihan yang berbeda',
          false, 100000, 0, false, 0, true, 0, true, null),
    ]) {
      test('pemulihan Piutang Tempo $skenario', () async {
        await pairAandB();
        final obat = obatPatch.copyWith(
          hargaJualDasar: 20000,
          leadTimeHari: 7,
          safetyStock: 12,
        );
        final tablet = satuanObatPatch.first.copyWith(hargaJual: 20000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [tablet]);
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'TEMPO-UJI',
          tanggalEdInput: '12/2027',
          satuan: tablet,
          qtyInput: 20,
          hargaBeliSatuanInput: 4000,
        );
        final penjualan = await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: tablet, qtyInput: 5)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
        );
        final notaId = penjualan.transaksi.id;
        expect(penjualan.transaksi.totalBayar, 100000);
        final tagihan = await devA.keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: notaId,
          namaDebitur: 'Contoh Uji',
          noHpDebitur: '080000000000',
          alamatDebitur: 'Alamat Dummy',
          jatuhTempoInput: '2026-12-31',
        );
        final piutangId = tagihan.piutang.id;
        if (nominal > 0) {
          await devA.keuanganRepo.catatPembayaranPiutang(
            piutangId: piutangId,
            tanggalInput: '2026-12-06',
            nominal: nominal,
            metode: MetodeBayar.tunai,
          );
        }
        if (qtyRetur > 0) {
          final item = penjualan.items.single;
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: notaId,
            alasanRetur: 'Retur sintetis',
            items: [
              ReturItemRequest(
                transaksiItemId: item.item.id,
                batchId: item.batches.single.batchId,
                qtyDasar: qtyRetur,
              ),
            ],
          );
        }
        if (voided) {
          await devA.trxRepo.batalkanTransaksi(
            transaksiId: notaId,
            alasanBatal: 'Void sintetis',
            konfirmasiFisikBelumKeluar: true,
          );
        }

        final dbA = devA.appDb.db;
        final dbB = devB.appDb.db;
        if (notaTertinggal) {
          final outbox = await dbA.query(
            'sync_outbox',
            where: "event_type != 'obat_upserted'",
            orderBy: 'id',
          );
          await kirimEventLama([
            eventUji('obat-tempo-lama', 'obat_upserted', 'obat', {
              'obat': obat.toDbMap(),
              'satuan_list': [tablet.toDbMap()],
            }),
            ...outbox.map(eventDariOutbox),
          ]);
          await dbB.execute('ALTER TABLE obat DROP COLUMN lead_time_hari');
          await dbB.execute('ALTER TABLE obat DROP COLUMN safety_stock');
        } else {
          await devA.syncRepo.syncNow();
        }
        final authB = (await devB.syncRepo.getSyncState()).authToken!;
        final kiriman = await HttpSyncClient().pullEvents(
          serverUrl: server.baseUrl,
          authToken: authB,
          sinceSeq: 0,
        );
        final pulihkan = <String>[];
        for (final event in kiriman.events) {
          final payload = event.payload;
          switch (event.eventType) {
            case 'obat_upserted' when notaTertinggal:
              await catatKegagalanVersiLama(
                event, 'obat', payload['obat'],
                sebab: 'no column named lead_time_hari',
              );
            case 'stok_masuk_recorded' when notaTertinggal:
              await catatKegagalanVersiLama(event, 'batch_obat', payload['batch']);
            case 'transaksi_created' when notaTertinggal:
              await catatKegagalanVersiLama(
                event, 'batch_obat', (payload['batches'] as List).single,
              );
            case 'piutang_created' when pengganti:
              await dbB.insert('sync_applied_events', {
                'event_id': event.eventId,
                'server_seq': event.serverSeq,
                'source_device_id': event.sourceDeviceId,
                'event_type': event.eventType,
                'applied_at': '2026-12-06T10:00:00Z',
                'status': 'applied',
              });
              continue;
            case 'piutang_created':
              await catatKegagalanVersiLama(event, 'piutang', payload['piutang']);
            case 'piutang_payment_recorded':
              await catatKegagalanVersiLama(
                event, 'piutang_pembayaran', payload['pembayaran'],
              );
            default:
              continue;
          }
          pulihkan.add(event.eventId);
        }
        if (notaTertinggal) await AppDatabase.applyV13Schema(dbB);

        // Versi sebelumnya sudah melanjutkan posisi tarik dan menerapkan jurnal.
        await devB.syncRepo.syncNow();
        var cursor = (await devB.syncRepo.getSyncState()).lastPulledSeq;
        expect(cursor, kiriman.nextSeq);
        expect(await devB.keuanganRepo.listPiutang(), isEmpty);
        final riwayatSebelum = await devB.trxRepo.listTransaksiSummaries();
        expect(riwayatSebelum, hasLength(notaTertinggal ? 0 : 1));
        if (!notaTertinggal && qtyRetur == 0 && !voided) {
          expect(riwayatSebelum.single.transaksi.sisaPiutangEfektif, 100000);
        }
        final konflikLama = await dbB.query('sync_konflik');
        expect(konflikLama.map((r) => r['entitas_id']), unorderedEquals(pulihkan));
        expect(konflikLama.map((r) => r['status']), everyElement('terbuka'));
        var piutangIdB = piutangId;
        if (pengganti) {
          final dibuat = await devB.keuanganRepo.buatPiutangDariTransaksi(
            transaksiId: notaId,
            namaDebitur: 'Contoh Uji',
            noHpDebitur: '080000000000',
            alamatDebitur: 'Alamat Dummy',
            jatuhTempoInput: dataBeda ? '2027-01-02' : '2026-12-31',
          );
          piutangIdB = dibuat.piutang.id;
          expect(piutangIdB, isNot(piutangId));
          if (pembayaranLokal > 0) {
            await devB.keuanganRepo.catatPembayaranPiutang(
              piutangId: piutangIdB,
              tanggalInput: '2026-12-06',
              nominal: pembayaranLokal,
              metode: MetodeBayar.tunai,
            );
          }
          await devB.syncRepo.syncNow();
          cursor = (await devB.syncRepo.getSyncState()).lastPulledSeq;
        }
        server.unavailableForReplay.clear();

        if (pembayaranLokal > 0 || dataBeda) {
          final sebelum = {
            for (final table in ['piutang', 'piutang_pembayaran', 'jurnal',
              'jurnal_baris', 'mutasi_stok'])
              table: await dbB.query(table, orderBy: 'id'),
          };
          for (var i = 0; i < 2; i++) {
            expect((await devB.syncRepo.syncNow()).appliedCount, 0);
            expect((await devB.syncRepo.getSyncState()).lastPulledSeq, cursor);
            for (final entry in sebelum.entries) {
              expect(await dbB.query(entry.key, orderBy: 'id'), entry.value);
            }
            final tiket = (await dbB.query('sync_konflik')).single;
            expect(tiket['status'], 'terbuka');
            expect(tiket['ringkasan'], contains('Piutang pengganti'));
            final bukti = jsonDecode(tiket['detail_json'] as String) as Map;
            expect(bukti['transaksi_id'], notaId);
            expect(bukti['piutang_asal_id'], piutangId);
            expect(bukti['piutang_lokal_id'], piutangIdB);
            expect(await dbB.query('sync_id_alias',
                where: "entity_type = 'piutang'"), isEmpty);
            final p = (await devB.keuanganRepo.listPiutang()).single;
            expect(p.totalDibayar, pembayaranLokal);
            expect(p.piutang.sisaPiutang, 100000 - pembayaranLokal);
            expect((await devB.trxRepo.listTransaksiSummaries()).single
                .transaksi.sisaPiutang, p.piutang.sisaPiutang);
          }
          return;
        }

        final jurnalA = await dbA.query('jurnal', columns: ['id', 'tipe_sumber'],
            orderBy: 'id');
        final barisJurnalA = await dbA.query('jurnal_baris', orderBy: 'id');
        expect(jurnalA, isNotEmpty);
        expect(jurnalA.where((r) => r['tipe_sumber'] == 'pelunasan_piutang'),
            hasLength(nominal > 0 ? 1 : 0));
        final finalNota = (await devA.trxRepo.listTransaksiSummaries())
            .single.transaksi;
        final finalPiutang = (await devA.keuanganRepo.listPiutang()).single;
        final statusNota = voided
            ? StatusTransaksi.dibatalkan
            : switch (qtyRetur) {
                5 => StatusTransaksi.returPenuh,
                0 => StatusTransaksi.selesai,
                _ => StatusTransaksi.returSebagian,
              };
        expect(finalNota.statusTransaksi, statusNota);
        final statusBayar = voided
            ? StatusBayar.voided
            : sisa == 0
                ? StatusBayar.lunas
                : qtyRetur > 0 ? StatusBayar.returSebagian : StatusBayar.belumLunas;
        final statusPiutang = voided
            ? StatusPiutang.dibatalkan
            : sisa == 0 ? StatusPiutang.lunas : StatusPiutang.aktif;
        expect(finalNota.statusBayar, statusBayar);
        expect(finalNota.sisaPiutang, sisa);
        expect(finalPiutang.piutang.status, statusPiutang);
        expect(finalPiutang.piutang.sisaPiutang, sisa);
        expect(finalPiutang.riwayat, hasLength(nominal > 0 ? 1 : 0));
        expect(finalPiutang.totalDibayar, nominal);
        final mutasiA = await dbA.rawQuery(bukuMutasiPatch);
        final saldo = [{'aktif': voided ? 20 : 15, 'karantina': qtyRetur}];
        expect(await dbA.rawQuery(saldoBatchPatch), saldo);

        for (var i = 0; i < 2; i++) {
          final hasil = await devB.syncRepo.syncNow();
          expect(hasil.appliedCount, i == 0 ? pulihkan.length : 0);
          expect(hasil.failedCount, 0);
          expect((await devB.syncRepo.getSyncState()).lastPulledSeq, cursor);
          final nota = (await devB.trxRepo.listTransaksiSummaries()).single.transaksi;
          expect(nota.id, notaId);
          expect(nota.statusTransaksi, statusNota);
          expect(nota.statusBayar, statusBayar);
          expect(nota.sisaPiutang, sisa);
          final piutang = (await devB.keuanganRepo.listPiutang()).single;
          expect(piutang.nomorNota, nota.nomorNota);
          expect(piutang.piutang.id, piutangIdB);
          expect(piutang.piutang.transaksiId, notaId);
          expect(piutang.piutang.status, statusPiutang);
          expect(piutang.piutang.sisaPiutang, sisa);
          expect(piutang.piutang.voidedAt, finalPiutang.piutang.voidedAt);
          expect(piutang.riwayat.map((r) => (r.id, r.nominal)),
              finalPiutang.riwayat.map((r) => (r.id, r.nominal)));
          expect(await dbB.query('jurnal', columns: ['id', 'tipe_sumber'],
              orderBy: 'id'), jurnalA);
          expect(await dbB.query('jurnal_baris', orderBy: 'id'), barisJurnalA);
          expect(await dbB.rawQuery(bukuMutasiPatch), mutasiA);
          expect(await dbB.rawQuery(saldoBatchPatch), saldo);
          expect(await dbB.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          final tiket = await dbB.query('sync_konflik');
          expect(tiket.map((r) => r['entitas_id']), unorderedEquals(pulihkan));
          expect(tiket.map((r) => r['status']), everyElement('selesai'));
          final events = await dbB.query('sync_applied_events');
          expect(events.where((r) => pulihkan.contains(r['event_id']))
              .map((r) => r['status']), everyElement('applied'));
          if (pengganti && nominal > 0) {
            final alias = (await dbB.query('sync_id_alias',
                where: "entity_type = 'piutang'")).single;
            expect(alias['alias_id'], piutangId);
            expect(alias['canonical_id'], piutangIdB);
          }
        }

        if (lanjutan == null) return;
        if (lanjutan == _LanjutanPiutang.voidAsal ||
            lanjutan == _LanjutanPiutang.voidLama) {
          await devA.trxRepo.batalkanTransaksi(
            transaksiId: notaId,
            alasanBatal: 'Void setelah tagihan pengganti',
            konfirmasiFisikBelumKeluar: true,
          );
          await devA.syncRepo.syncNow();
          if (lanjutan == _LanjutanPiutang.voidLama) {
            final ditarik = await HttpSyncClient().pullEvents(
              serverUrl: server.baseUrl,
              authToken: authB,
              sinceSeq: cursor,
            );
            final event = ditarik.events.singleWhere(
              (event) => event.eventType == 'transaksi_voided',
            );
            final payload = event.payload;
            const appliedAt = '2026-12-06T10:00:00Z';
            await dbB.transaction((txn) async {
              for (final row in payload['mutasi_list'] as List) {
                await txn.insert('mutasi_stok', {
                  ...Map<String, Object?>.from(row as Map),
                  'synced_at': appliedAt,
                });
              }
              await txn.update('transaksi', {
                for (final key in ['status_transaksi', 'status_bayar',
                  'sisa_piutang', 'dibatalkan_pada', 'alasan_batal',
                  'dibatalkan_oleh'])
                  key: payload[key],
              }, where: 'id = ?', whereArgs: [notaId]);
              await txn.insert('sync_applied_events', {
                'event_id': event.eventId,
                'server_seq': event.serverSeq,
                'source_device_id': event.sourceDeviceId,
                'event_type': event.eventType,
                'applied_at': appliedAt,
                'status': 'applied',
              });
            });
            expect((await devB.keuanganRepo.listPiutang())
                .single.piutang.sisaPiutang, 100000);
          }
        } else {
          await devA.syncRepo.syncNow();
          expect(await devA.syncRepo.countOpenConflicts(), 1);
          final offlineCase = switch (lanjutan) {
            _LanjutanPiutang.voidSebelumPemetaan => (false, true, true),
            _LanjutanPiutang.cicilanSebelumPemetaan => (false, false, true),
            _LanjutanPiutang.voidSetelahPemetaan => (true, true, true),
            _LanjutanPiutang.cicilanSetelahPemetaan => (true, false, true),
            _LanjutanPiutang.voidSemuaCicilanDikenal => (true, true, false),
            _ => null,
          };
          if (offlineCase != null) {
            final (dipetakan, voidDulu, adaCicilanOffline) = offlineCase;
            await periksaVoidDanCicilanOffline(
              notaId: notaId,
              piutangIdA: piutangId,
              piutangIdB: piutangIdB,
              sudahDipetakan: dipetakan,
              voidDikirimDulu: voidDulu,
              adaCicilanOffline: adaCicilanOffline,
            );
            return;
          }
          final returCase = switch (lanjutan) {
            _LanjutanPiutang.returOfflineDikirimDulu => (2, true, false),
            _LanjutanPiutang.cicilanOfflineDikirimDulu => (2, false, false),
            _LanjutanPiutang.returSetelahCicilanTiba => (2, false, true),
            _LanjutanPiutang.returDenganRefundDikirimDulu => (3, true, false),
            _LanjutanPiutang.cicilanDikirimDuluDenganRefundRetur => (3, false, false),
            _LanjutanPiutang.returDenganRefundSetelahCicilanTiba => (3, false, true),
            _ => null,
          };
          if (returCase != null) {
            final (qtyRetur, returDulu, cicilanSudahTiba) = returCase;
            await periksaReturDanCicilanOffline(
              penjualan: penjualan,
              piutangIdA: piutangId,
              piutangIdB: piutangIdB,
              returDikirimDulu: returDulu,
              cicilanTibaSebelumRetur: cicilanSudahTiba,
              qtyRetur: qtyRetur,
            );
            return;
          }
          switch (lanjutan) {
            case _LanjutanPiutang.cicilanBalik:
              final dibayar = await devB.keuanganRepo.catatPembayaranPiutang(
                piutangId: piutangIdB,
                tanggalInput: '2026-12-06',
                nominal: 65000,
                metode: MetodeBayar.tunai,
              );
              expect(dibayar.riwayat.map((row) => row.id),
                  contains(finalPiutang.riwayat.single.id));
              expect(dibayar.riwayat.map((row) => row.nominal),
                  unorderedEquals([35000, 65000]));
            case _LanjutanPiutang.voidBalik:
              await devB.trxRepo.batalkanTransaksi(
                transaksiId: notaId,
                alasanBatal: 'Void setelah cicilan dipulihkan',
                konfirmasiFisikBelumKeluar: true,
                tujuanRefund: TujuanRefundVoid.kas,
              );
            case _LanjutanPiutang.returBalik:
              final item = penjualan.items.single;
              await devB.trxRepo.catatReturPenjualan(
                transaksiId: notaId,
                alasanRetur: 'Retur Rp40.000 memotong sisa Rp65.000',
                items: [
                  ReturItemRequest(
                    transaksiItemId: item.item.id,
                    batchId: item.batches.single.batchId,
                    qtyDasar: 2,
                  ),
                ],
              );
            default:
              fail('Skenario lanjutan tidak dikenal: $lanjutan');
          }
          await devB.syncRepo.syncNow();
          expect((await devA.syncRepo.syncNow()).failedCount, 0);
        }
        await devB.syncRepo.syncNow();

        final arsipA = await dbA.query('jurnal', columns: ['id', 'tipe_sumber'],
            orderBy: 'id');
        final arsipBarisA = await dbA.query('jurnal_baris', orderBy: 'id');
        final mutasiAkhirA = await dbA.rawQuery(bukuMutasiPatch);
        final pembayaranB = (await devB.keuanganRepo.listPiutang())
            .single.riwayat.map((row) => (row.id, row.nominal)).toList();
        expect(pembayaranB, containsAll(finalPiutang.riwayat
            .map((row) => (row.id, row.nominal))));
        expect(pembayaranB, hasLength(finalPiutang.riwayat.length +
            (lanjutan == _LanjutanPiutang.cicilanBalik ? 1 : 0)));
        expect(arsipA.map((row) => row['id']),
            containsAll(jurnalA.map((row) => row['id'])));
        expect(arsipBarisA, containsAll(barisJurnalA));
        expect(mutasiAkhirA, containsAll(mutasiA));
        final (statusNotaAkhir, statusBayarAkhir, statusPiutangAkhir,
            sisaAkhir, aktif, karantina) = switch (lanjutan) {
          _LanjutanPiutang.cicilanBalik => (StatusTransaksi.selesai,
              StatusBayar.lunas, StatusPiutang.lunas, 0, 15, 0),
          _LanjutanPiutang.returBalik => (StatusTransaksi.returSebagian,
              StatusBayar.returSebagian, StatusPiutang.aktif, 25000, 15, 2),
          _ => (StatusTransaksi.dibatalkan, StatusBayar.voided,
              StatusPiutang.dibatalkan, 0, 20, 0),
        };
        for (final (device, idTagihan) in
            [(devA, piutangId), (devB, piutangIdB)]) {
          final sync = device.syncRepo;
          final db = device.appDb.db;
          final cursorAkhir = (await sync.getSyncState()).lastPulledSeq;
          expect((await sync.syncNow()).appliedCount, 0);
          expect((await sync.getSyncState()).lastPulledSeq, cursorAkhir);
          expect(await sync.countOpenConflicts(), 0);
          final nota = (await device.trxRepo.listTransaksiSummaries())
              .single.transaksi;
          final piutang = (await device.keuanganRepo.listPiutang()).single;
          expect(nota.id, notaId);
          expect(nota.statusTransaksi, statusNotaAkhir);
          expect(nota.statusBayar, statusBayarAkhir);
          expect(nota.sisaPiutang, sisaAkhir);
          expect(piutang.piutang.id, idTagihan);
          expect(piutang.piutang.transaksiId, notaId);
          expect(piutang.piutang.status, statusPiutangAkhir);
          expect(piutang.piutang.sisaPiutang, sisaAkhir);
          expect(piutang.riwayat.map((row) => (row.id, row.nominal)),
              unorderedEquals(pembayaranB));
          expect(await db.query('jurnal', columns: ['id', 'tipe_sumber'],
              orderBy: 'id'), arsipA);
          expect(await db.query('jurnal_baris', orderBy: 'id'), arsipBarisA);
          expect(await db.rawQuery(bukuMutasiPatch), mutasiAkhirA);
          expect(await db.rawQuery(saldoBatchPatch),
              [{'aktif': aktif, 'karantina': karantina}]);
          expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        }
      });
    }

    final obatTempo = obatPatch.copyWith(hargaJualDasar: 20000);
    final tabletTempo = satuanObatPatch.first.copyWith(hargaJual: 20000);

    Future<void> siapkanStokTempo({int hargaSatuan = 20000}) async {
      await devA.obatRepo.saveObat(
        obat: obatTempo.copyWith(hargaJualDasar: hargaSatuan),
        satuanList: [tabletTempo.copyWith(hargaJual: hargaSatuan)],
      );
      await devA.stokRepo.catatStokMasuk(
        obatId: obatTempo.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'CICILAN-UJI',
        tanggalEdInput: '12/2027',
        satuan: tabletTempo,
        qtyInput: 30,
        hargaBeliSatuanInput: 4000,
      );
    }

    Future<({TransaksiDetail nota, String piutangId})> buatNotaCicilan({
      int hargaSatuan = 20000,
    }) async {
      final nota = await devA.trxRepo.simpanPenjualan(
        items: [
          CartItemRequest(
            obat: obatTempo.copyWith(hargaJualDasar: hargaSatuan),
            satuan: tabletTempo.copyWith(hargaJual: hargaSatuan),
            qtyInput: 100000 ~/ hargaSatuan,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo,
      );
      final tagihan = await devA.keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: nota.transaksi.id,
        namaDebitur: 'Contoh Uji',
        noHpDebitur: '080000000000',
        alamatDebitur: 'Alamat Dummy',
        jatuhTempoInput: '2026-12-31',
      );
      return (nota: nota, piutangId: tagihan.piutang.id);
    }

    Future<String> catatCicilan(_DeviceEnv dev, String id, int nominal) async {
      final pembayaran = await dev.keuanganRepo.catatPembayaranPiutang(
        piutangId: id,
        tanggalInput: '2026-12-06',
        nominal: nominal,
        metode: MetodeBayar.tunai,
        nomorReferensi: identical(dev, devA) ? 'BUKTI-A' : 'BUKTI-B',
      );
      return pembayaran.riwayat.single.id;
    }

    for (final (penandaDulu, qtyRetur) in [(false, 5), (true, 5), (false, 4)]) {
      test('penyelesaian retur Tempo, penanda dulu: $penandaDulu, retur: $qtyRetur',
          () async {
        await pairAandB();
        await siapkanStokTempo(hargaSatuan: 10000);
        final (:nota, :piutangId) = await buatNotaCicilan(hargaSatuan: 10000);
        await syncBothDirections();
        final dbA = devA.appDb.db;
        final dbB = devB.appDb.db;
        final notaId = nota.transaksi.id;
        final entitas = 'retur-piutang:$notaId';
        final item = nota.items.single;
        await devA.trxRepo.catatReturPenjualan(
          transaksiId: notaId,
          alasanRetur: 'Retur sebelum pembayaran dari perangkat lain.',
          items: [
            ReturItemRequest(
              transaksiItemId: item.item.id,
              batchId: item.batches.single.batchId,
              qtyDasar: qtyRetur,
            ),
          ],
        );
        final retur = (await dbA.query('retur_penjualan')).single;
        expect(retur['nilai_potong_piutang'], qtyRetur * 10000);
        final idCicilan = await catatCicilan(devB, piutangId, 60000);

        Future<List<SyncKonflik>> aktif(_DeviceEnv dev) => dev.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        );

        Future<void> kirim(_DeviceEnv dev) async {
          expect((await dev.syncRepo.syncNow()).failedCount, 0);
        }

        if (qtyRetur == 4) {
          await syncBothDirections();
          expect(await aktif(devA), isEmpty);
          expect(await aktif(devB), isEmpty);
          return;
        }

        const jejak = [
          ('piutang_pembayaran', ['id', 'piutang_id', 'nominal']),
          ('retur_penjualan', ['id', 'transaksi_id', 'nilai_potong_piutang']),
          ('jurnal', ['id', 'tipe_sumber', 'kunci_idempoten']),
          ('jurnal_baris', ['id', 'jurnal_id', 'akun_id', 'debit', 'kredit']),
        ];
        final mutasi = await dbA.rawQuery(bukuMutasiPatch);
        final buku = {
          for (final (table, columns) in jejak)
            table: {
              for (final db in [dbA, dbB])
                for (final row in await db.query(table, columns: columns))
                  row['id']: row,
            }.values,
        };
        expect(buku['piutang_pembayaran']!.single['id'], idCicilan);
        final tiketLama = SyncKonflik(
          id: 'tiket-v094-b',
          tipeKonflik: TipeKonflikSync.jurnalBeracun,
          tingkat: TingkatKonflikSync.sedang,
          status: penandaDulu ? StatusKonflikSync.selesai : StatusKonflikSync.terbuka,
          entitasId: entitas,
          ringkasan: 'Tiket lama untuk retur Rp50.000.',
          detailJson: jsonEncode({
            'transaksi_id': notaId,
            'nomor_nota': nota.transaksi.nomorNota,
            'piutang_lokal_id': piutangId,
            'selisih_refund': 10000,
            'refund_tercatat': 0,
            'cakupan': 'retur',
          }),
          createdAt: '2026-12-06T09:00:00Z',
          alasanRekonsiliasi: penandaDulu ? 'Catatan lama tanpa bukti pasangan.' : null,
        );
        await dbB.insert('sync_konflik', tiketLama.toDbMap());
        if (penandaDulu) {
          expect(await dbA.update(
            'sync_outbox', {'pushed_at': '2026-12-06T12:00:00Z'},
            where: 'aggregate_id = ?', whereArgs: [retur['id']],
          ), 1);
        }
        await syncBothDirections();

        final tiketA = (await aktif(devA)).single;
        final detail = jsonDecode(tiketA.detailJson!) as Map<String, Object?>;
        expect(detail['selisih_refund'], 10000);
        expect(tiketA.id, isNot(tiketLama.id));
        if (!penandaDulu) {
          final lokal = (await aktif(devB)).single;
          expect(lokal.id, tiketLama.id);
          expect(jsonDecode(lokal.detailJson!)['bukti_retur'], detail['bukti_retur']);

          for (final (id, transaksiId, nominal, bukti) in [
            ('salah-nominal', notaId, 9000, detail['bukti_retur']),
            ('salah-nota', 'nota-lain', 10000, detail['bukti_retur']),
            ('salah-bukti', notaId, 10000, 'sidik-bukti-lain'),
          ]) {
            await dbB.insert('sync_konflik', {
              ...tiketLama.toDbMap(),
              'id': id,
              'status': 'selesai',
              'entitas_id': 'retur-piutang:$transaksiId',
              'detail_json': jsonEncode({
                ...detail,
                'transaksi_id': transaksiId,
                'selisih_refund': nominal,
                'bukti_retur': bukti,
              }),
            });
            expect((await aktif(devB)).single.id, tiketLama.id);
          }
        }
        const alasan = 'Bukti cicilan dan retur sudah diperiksa.';
        await devA.syncRepo.selesaikanKonflikNonStok(
          konflikId: tiketA.id,
          alasanRekonsiliasi: alasan,
        );
        expect(await aktif(devA), isEmpty);
        await kirim(devA);
        await kirim(devB);
        if (penandaDulu) {
          expect(await dbB.query('retur_penjualan'), isEmpty);
          expect((await aktif(devB)).single.menungguBuktiRetur, isTrue);
          expect(await dbA.update(
            'sync_outbox', {'pushed_at': null},
            where: 'aggregate_id = ?', whereArgs: [retur['id']],
          ), 1);
          await kirim(devA);
          await kirim(devB);
        }

        for (var putaran = 0; putaran <= 3; putaran++) {
          for (final dev in [devA, devB]) {
            final db = dev.appDb.db;
            expect(await aktif(dev), isEmpty);
            final selesai = (await dev.syncRepo.getConflictById(tiketA.id))!;
            expect(selesai.status, StatusKonflikSync.selesai);
            expect(selesai.alasanRekonsiliasi, alasan);
            expect(jsonDecode(selesai.detailJson!)['bukti_retur'], detail['bukti_retur']);
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            for (final (table, columns) in jejak) {
              expect(await db.query(table, columns: columns), unorderedEquals(buku[table]!));
            }
          }
          final riwayat = (await devB.syncRepo.getConflictById(tiketLama.id))!;
          expect(riwayat.status, StatusKonflikSync.selesai);
          expect(riwayat.alasanRekonsiliasi, penandaDulu
              ? tiketLama.alasanRekonsiliasi : alasan);
          if (putaran < 3) await syncBothDirections();
        }
      });
    }

    Future<List<SyncKonflik>> temuanCicilan(_DeviceEnv dev) async =>
        (await dev.syncRepo.listConflicts())
            .where((ticket) =>
                ticket.isKelebihanCicilanTempo && !ticket.isRiwayatSaja)
            .toList();

    Future<({_LocalSyncTestServer server, _DeviceEnv penerima})>
        inisialisasiTempo({_DeviceEnv? sumber}) async {
      final pengirim = sumber ?? devA;
      final serverBaru = _LocalSyncTestServer();
      await serverBaru.start();
      addTearDown(serverBaru.stop);
      final penerima = _DeviceEnv(
        appDb: await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        ),
        clock: () => clockB,
      );
      addTearDown(penerima.close);
      await pengirim.syncRepo.bootstrapAsPrimary(
        serverUrl: serverBaru.baseUrl,
        bootstrapSecret: serverBaru.bootstrapSecret,
        deviceName: 'Utama dengan Rekonsiliasi',
      );
      final pairing = await pengirim.syncRepo.createPairingCode();
      await penerima.syncRepo.claimAsCompanion(
        serverUrl: serverBaru.baseUrl,
        pairingCode: pairing.pairingCode,
        deviceName: 'Penerima kosong',
      );
      await pengirim.syncRepo.enqueueInitialSnapshot();
      expect((await pengirim.syncRepo.syncNow()).failedCount, 0);
      return (server: serverBaru, penerima: penerima);
    }

    Future<void> periksaKasCicilan(
      Database db, String piutangId, {
      required int potongan,
      required int refund,
      int totalDibayar = 130000,
    }) async {
      final bukti = (await db.rawQuery('''
        SELECT p.total_piutang + p.retur_offset_awal AS tagihan,
               SUM(b.nominal) AS dibayar,
               COALESCE((SELECT SUM(r.nilai_potong_piutang)
                 FROM retur_penjualan r WHERE r.transaksi_id = p.transaksi_id), 0) AS retur
        FROM piutang p JOIN piutang_pembayaran b ON b.piutang_id = p.id
        WHERE p.id = ? GROUP BY p.id
      ''', [piutangId])).single;
      expect(bukti, {'tagihan': 100000, 'dibayar': totalDibayar, 'retur': potongan});
      final saldo = (await db.rawQuery('''
        SELECT SUM(CASE WHEN a.kode = ? THEN b.debit - b.kredit ELSE 0 END) AS kas,
               SUM(CASE WHEN a.kode = ? THEN b.debit - b.kredit ELSE 0 END) AS piutang
        FROM jurnal j JOIN jurnal_baris b ON b.jurnal_id = j.id
        JOIN akun a ON a.id = b.akun_id
        WHERE j.tipe_sumber IN ('pelunasan_piutang', 'pembalikan_bayar')
          AND j.sumber_id IN (SELECT id FROM piutang_pembayaran WHERE piutang_id = ?)
      ''', [AkunKode.kas, AkunKode.piutang, piutangId])).single;
      final tagihan = bukti['tagihan'] as int;
      final dibayar = bukti['dibayar'] as int;
      final sisa = (dibayar - tagihan + potongan - refund).clamp(0, dibayar - tagihan);
      expect(saldo['kas'], dibayar - sisa);
      expect(saldo['piutang'], sisa - dibayar);
      expect((saldo['kas'] as int) - refund, tagihan - (refund < potongan ? refund : potongan),
          reason: 'Kas bersih setelah refund yang terkait dengan nota ini');
    }

    const jejakCicilan = [
      ('piutang_pembayaran', ['id', 'piutang_id', 'nominal', 'nomor_referensi']),
      ('jurnal', ['id', 'kunci_idempoten', 'tipe_sumber']),
      ('jurnal_baris', null),
    ];

    for (final (label, aDulu, nominalB) in [
      ('A dikirim dulu', true, 60000),
      ('B dikirim dulu', false, 60000),
      ('jumlah tepat', true, 40000),
      ('di bawah tagihan', true, 30000),
    ]) {
      test('kelebihan cicilan Tempo antarperangkat: $label', () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        final notaId = nota.transaksi.id;
        await syncBothDirections();

        final cicilanA = await catatCicilan(devA, piutangId, 60000);
        final cicilanB = await catatCicilan(devB, piutangId, nominalB);
        expect(cicilanA, isNot(cicilanB));
        final mutasi = await devA.appDb.db.rawQuery(bukuMutasiPatch);
        final bukuAsli = {
          for (final (table, columns) in jejakCicilan)
            table: {
              for (final dev in [devA, devB])
                for (final row in await dev.appDb.db.query(
                  table, columns: columns,
                ))
                  row['id']: row,
            }.values,
        };
        final urutan = aDulu ? [devA, devB, devA] : [devB, devA, devB];
        for (final dev in urutan) {
          expect((await dev.syncRepo.syncNow()).failedCount, 0);
        }

        final totalDibayar = 60000 + nominalB;
        final sisa = totalDibayar >= 100000 ? 0 : 100000 - totalDibayar;
        final adaKelebihan = totalDibayar > 100000;
        // Kelebihan dibalik otomatis sejak v0.18: satu jurnal balik per
        // bukti terakhir pembayaran ganda.
        final buktiTerakhir = bukuAsli['piutang_pembayaran']!
            .map((row) => row['id'] as String)
            .reduce((a, b) => a.compareTo(b) > 0 ? a : b);
        final jurnalDiharapkan = [
          ...bukuAsli['jurnal']!.map((row) => {
            'id': row['id'],
            'kunci_idempoten': row['kunci_idempoten'],
            'tipe_sumber': row['tipe_sumber'],
          }),
          if (adaKelebihan)
            {
              'id': anything,
              'kunci_idempoten': 'pembalikan_bayar:$buktiTerakhir:piutang',
              'tipe_sumber': 'pembalikan_bayar',
            },
        ];
        for (var i = 0; i < 3; i++) {
          for (final dev in [devA, devB]) {
            final db = dev.appDb.db;
            final ringkasan =
                (await dev.trxRepo.listTransaksiSummaries()).single.transaksi;
            final piutang = (await dev.keuanganRepo.listPiutang()).single;
            expect(ringkasan.id, notaId);
            expect(ringkasan.sisaPiutang, sisa);
            expect(ringkasan.statusBayar,
                sisa == 0 ? StatusBayar.lunas : StatusBayar.belumLunas);
            expect(piutang.piutang.sisaPiutang, sisa);
            expect(piutang.piutang.status,
                sisa == 0 ? StatusPiutang.lunas : StatusPiutang.aktif);
            expect(piutang.totalDibayar, totalDibayar);
            expect(piutang.riwayat.map((p) => p.id),
                unorderedEquals([cicilanA, cicilanB]));
            final tickets = await temuanCicilan(dev);
            expect(tickets, hasLength(adaKelebihan ? 1 : 0));
            expect(await dev.syncRepo.countOpenConflicts(), tickets.length);
            if (adaKelebihan) {
              final temuan = tickets.single;
              expect(temuan.status, StatusKonflikSync.terbuka);
              expect(temuan.ringkasan, allOf(
                contains('Rp 20.000'),
                contains(ringkasan.nomorNota),
                contains('BUKTI-A'),
                contains('BUKTI-B'),
              ));
              for (final pembayaran in piutang.riwayat) {
                expect(temuan.ringkasan,
                    contains('Bukti ${pembayaran.kodeBukti}'));
              }
              final detail = jsonDecode(temuan.detailJson!) as Map;
              expect(detail['transaksi_id'], notaId);
              expect(detail['selisih_refund'], 20000);
              final bukti = detail['pembayaran'] as List;
              expect(bukti.map((p) => (p as Map)['id']),
                  unorderedEquals([cicilanA, cicilanB]));
              expect(bukti.map((p) => (p as Map)['nominal']), [60000, 60000]);
              expect(temuan.id, (await temuanCicilan(devA)).single.id);
            }
            for (final (table, columns) in jejakCicilan) {
              final rows = await db.query(table, columns: columns);
              if (table == 'jurnal' && adaKelebihan) {
                expect(rows, unorderedEquals(jurnalDiharapkan));
              } else if (table == 'jurnal_baris' && adaKelebihan) {
                expect(rows.length, (bukuAsli[table]!.length) + 2,
                    reason: 'dua baris jurnal balik tambahan');
                final balik = rows.where((row) =>
                    (row['debit'] as int? ?? 0) == 100000 ||
                    (row['kredit'] as int? ?? 0) == 100000);
                expect(balik, hasLength(2));
              } else {
                expect(rows, unorderedEquals(bukuAsli[table]!));
              }
            }
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            if (i < 2) {
              // Putaran konvergen: pembalikan peer dari siklus sebelumnya
              // adalah event baru yang sah; setelah terserap, sync ulang
              // tidak boleh lagi menerapkan apa pun.
              await devA.syncRepo.syncNow();
              await devB.syncRepo.syncNow();
              final ulang = await dev.syncRepo.syncNow();
              expect(ulang.appliedCount, 0);
              expect(ulang.failedCount, 0);
            }
          }
        }
      });
    }

    for (final metode in ['Kas', 'Bank']) {
      for (final aDulu in [true, false]) {
        for (final kasus in ['berbeda', 'senomor', 'identik', 'ID sama', 'ID kiriman sama',
          if (Platform.isLinux) ...['inisialisasi Python', 'migrasi kandidat v1'],
        ]) {
          Future<void> jalankan() async {
            final benturan = kasus == 'ID kiriman sama';
            final migrasi = kasus == 'migrasi kandidat v1';
            final python = migrasi || kasus == 'inisialisasi Python';
            final salinan = kasus == 'ID sama' || benturan || python;
            const idGanda = 'kiriman-sama';
            if (benturan) server.idTarikRekonsiliasi = idGanda;
            final total = salinan ? 20000 : 30000;
            final dir = await createDatabaseDirectory('tempo-bukti-');
            if (python) {
              final proses = await Process.start('python3', [
                '-c',
                '''
import sys
from pathlib import Path
from sync_server.server import ServerConfig, create_server
s, db = create_server(ServerConfig(port=0, db_path=sys.argv[1],
                                  bootstrap_secret=sys.argv[2], quiet=True))
push = db.push_events
def simulate_ack(*, actor_token, events):
    marker = Path(sys.argv[3])
    if marker.exists():
        seq, status = marker.read_text().split()
        return dict(latest_server_seq=int(seq), results=[
            dict(event_id=e['event_id'], server_seq=int(seq), status=status)
            for e in events])
    return push(actor_token=actor_token, events=events)
db.push_events = simulate_ack
print(s.server_port, flush=True)
s.serve_forever()
''',
                p.join(dir.path, 'server.db'), server.bootstrapSecret,
                p.join(dir.path, 'jawaban'),
              ]);
              addTearDown(() async {
                proses.kill();
                await proses.exitCode;
              });
              final port = await proses.stdout.transform(utf8.decoder)
                  .transform(const LineSplitter()).first;
              server.pythonUrl = 'http://127.0.0.1:$port';
            }
            var namaA = 'a.db';
            var namaB = 'b.db';
            Future<void> bukaUlang({bool pulihkan = false}) async {
              await devA.close();
              await devB.close();
              if (pulihkan) {
                final cadangan = await File(p.join(dir.path, namaA))
                    .copy(p.join(dir.path, 'cadangan.db'));
                namaA = 'salinan-a.db';
                namaB = 'salinan-b.db';
                await cadangan.copy(p.join(dir.path, namaA));
                await cadangan.copy(p.join(dir.path, namaB));
              }
              devA = _DeviceEnv(appDb: await AppDatabase.openAtPath(
                  p.join(dir.path, namaA), factory: databaseFactoryFfiNoIsolate), clock: () => clockA);
              devB = _DeviceEnv(appDb: await AppDatabase.openAtPath(
                  p.join(dir.path, namaB), factory: databaseFactoryFfiNoIsolate), clock: () => clockB);
            }
            await bukaUlang();
            await pairAandB();
            await siapkanStokTempo();
            final (:piutangId, :nota) = await buatNotaCicilan();
            await syncBothDirections();
            final asal = await catatCicilan(devA, piutangId, 60000);
            final kedua = await catatCicilan(devB, piutangId, 40000 + total);
            final tunda = <Map<String, Object?>>[];
            final pengirim = await devB.syncRepo.getSyncState();
            String? susulan;
            if (migrasi) {
              final hasil = await devB.keuanganRepo.catatPembayaranPiutang(
                  piutangId: piutangId, tanggalInput: '2026-12-06', nominal: 10000,
                  metode: MetodeBayar.tunai, nomorReferensi: 'SUSULAN');
              susulan = hasil.riwayat.singleWhere((r) => r.nomorReferensi == 'SUSULAN').id;
              final db = devB.appDb.db;
              final jurnal = (await db.query('jurnal', where: 'kunci_idempoten = ?',
                  whereArgs: ['pelunasan_piutang:$susulan:piutang'])).single['id'];
              const where = 'aggregate_id IN (?, ?)';
              final args = [susulan, jurnal];
              tunda.addAll((await db.query('sync_outbox', where: where, whereArgs: args))
                  .map(eventDariOutbox));
              expect(tunda, hasLength(2));
              await db.update('sync_outbox', {'pushed_at': clockB.toIso8601String()},
                  where: where, whereArgs: args);
            }
            final sumberBalik = total == 20000 && kedua.compareTo(asal) > 0 ? kedua : asal;
            if (migrasi) {
              await devA.syncRepo.syncNow();
              await devB.syncRepo.syncNow();
              await devA.syncRepo.syncNow();
            } else {
              await syncBothDirections();
              await syncBothDirections();
            }
            if (salinan) {
              final sumber = await devA.syncRepo.getSyncState();
              expect(sumber.deviceRole, DeviceRole.utama);
              expect(sumber.deviceId, isNotEmpty);
              await bukaUlang(pulihkan: true);
              for (final dev in [devA, devB]) {
                final db = dev.appDb.db;
                expect((await db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
                final pulih = await dev.syncRepo.getSyncState();
                expect(pulih.deviceRole, DeviceRole.utama);
                expect(pulih.deviceId, sumber.deviceId);
              }
            }
            final tiket = (await temuanCicilan(devA)).single.id;
            expect((await temuanCicilan(devB)).single.id, tiket);
            final mutasi = await devA.appDb.db.rawQuery(bukuMutasiPatch);
            final saldo = await devA.appDb.db.rawQuery(
                'SELECT akun_id, SUM(debit - kredit) AS saldo FROM jurnal_baris GROUP BY akun_id');
            final ulang = <_DeviceEnv, BuktiKeluarTempo>{};
            final jejak = <String>[];
            for (final dev in [devA, devB]) {
              final a = identical(dev, devA);
              final nama = a ? 'APJ A' : 'APJ B';
              final apj = await dev.penggunaRepo.buatPengguna(
                  nama: nama, peran: PeranPengguna.apj, pin: '123456',
                  nomorSipa: a ? 'UJI-A' : 'UJI-B');
              final akses = await dev.penggunaRepo.verifikasiAksesLaporan(
                  penggunaId: apj.id, pin: '123456');
              Future<SyncKonflik> catat() => dev.syncRepo.selesaikanKonflikNonStok(
                konflikId: tiket, alasanRekonsiliasi: 'Verifikasi $nama',
                buktiKeluar: (
                  transaksiId: nota.transaksi.id, pembayaranId: asal,
                  nominal: salinan ? 20000 : !a && kasus == 'senomor' ? 10000 : 15000,
                  metode: metode, referensi: !a && (salinan || kasus == 'berbeda') ? 'UJI-B' : 'UJI-A',
                  apj: akses,
                ),
              );
              ulang[dev] = (transaksiId: nota.transaksi.id, pembayaranId: asal,
                  nominal: 10000, metode: metode, referensi: 'UJI-ULANG', apj: akses);
              if (!a && !salinan) {
                await expectLater(catat(), throwsA(isA<DomainValidationException>()));
                // Simulasi dua ID berbeda setelah memastikan pendamping ditolak.
                await dev.appDb.db.update('sync_state', {'device_role': 'utama'});
              }
              final selesai = await catat();
              if (python) {
                final db = dev.appDb.db;
                final did = (await dev.syncRepo.getSyncState()).deviceId;
                final init = 'init-$did-rec-$tiket';
                await dev.syncRepo.enqueueInitialSnapshot();
                expect(await db.query('sync_outbox', where: 'event_id = ? AND pushed_at IS NULL',
                    whereArgs: [init]), hasLength(1));
                // Selebihnya sudah ada di server sebelum penyalinan SQLite.
                await db.delete('sync_outbox', where: 'pushed_at IS NULL AND event_id <> ?',
                    whereArgs: [init]);
              }
              if (benturan) {
                expect(await dev.appDb.db.update('sync_outbox', {'event_id': idGanda},
                    where: "event_type = 'rekonsiliasi_sync_selesai' AND aggregate_id = ?",
                    whereArgs: [tiket]), 1);
              }
              jejak.add(jsonEncode(jsonDecode(selesai.detailJson!)['uang_keluar']));
            }
            expect(jejak.toSet(), hasLength(2));
            if (python) {
              final pertama = aDulu ? devA : devB;
              final berikut = aDulu ? devB : devA;
              final marker = File(p.join(dir.path, 'jawaban'));
              final state = await pertama.syncRepo.getSyncState();
              final init = 'init-${state.deviceId}-rec-$tiket';
              Future<Map<String, Object?>> antrean(_DeviceEnv dev) async =>
                  (await dev.appDb.db.query('sync_outbox', where: 'event_id = ?',
                      whereArgs: [init])).single;
              final pending = await antrean(berikut);
              expect(pending['pushed_at'], isNull);
              if (migrasi) {
                final client = HttpSyncClient();
                final asli = await antrean(pertama);
                final seq = <int>[];
                for (final dev in [pertama, berikut]) {
                  final row = await antrean(dev);
                  final res = await client.pushEvents(serverUrl: server.baseUrl,
                      authToken: state.authToken!, events: [
                    {
                      for (final key in ['event_id', 'source_device_id', 'aggregate_type',
                        'aggregate_id', 'event_type', 'hlc_timestamp', 'created_at'])
                        key: row[key],
                      'payload': jsonDecode(row['payload_json'] as String),
                    },
                  ]);
                  final ack = res.results.single;
                  expect(ack.eventId, init);
                  expect(ack.status, seq.isEmpty ? 'inserted' : 'duplicate');
                  seq.add(ack.serverSeq);
                  // Kandidat lama menyimpan tanda terkirim tanpa membaca isi di server.
                  expect(await dev.appDb.db.update('sync_outbox', {
                    'pushed_at': row['created_at'], 'server_seq': ack.serverSeq,
                  }, where: 'event_id = ?', whereArgs: [init]), 1);
                }
                expect(seq.first, seq.last);
                await bukaUlang();
                final terlambat = aDulu ? devB : devA;
                final sebelum = await antrean(terlambat);
                expect(sebelum['pushed_at'], isNotNull);
                expect(sebelum['payload_json'], pending['payload_json']);
                expect(sebelum['server_seq'], seq.first);
                expect(await antrean(terlambat), sebelum);
                final page = await client.pullEvents(serverUrl: server.baseUrl,
                    authToken: state.authToken!, sinceSeq: seq.first - 1, limit: 500);
                expect(page.hasMore, isFalse);
                final event = page.events.where((e) => e.aggregateId == tiket &&
                    e.eventType == 'rekonsiliasi_sync_selesai').single;
                expect(event.serverSeq, seq.first);
                final detail = (event.payload['konflik'] as Map)['detail_json'];
                expect(detail, jsonDecode(asli['payload_json'] as String)['konflik']['detail_json']);
                expect(detail, isNot(jsonDecode(pending['payload_json'] as String)['konflik']['detail_json']));
                await client.pushEvents(serverUrl: server.baseUrl,
                    authToken: pengirim.authToken!, events: tunda);
                for (var putaran = 0; putaran < 3; putaran++) {
                  if (putaran == 1) {
                    await bukaUlang();
                    for (final dev in [devA, devB]) {
                      await dev.appDb.db.update('sync_state', {'last_pulled_seq': 0});
                    }
                  }
                  for (final dev in aDulu ? [devA, devB, devA] : [devB, devA, devB]) {
                    expect((await dev.syncRepo.syncNow()).failedCount, 0);
                  }
                  await bukaUlang();
                  expect(await antrean(aDulu ? devB : devA), sebelum);
                  final pulih = await client.pullEvents(serverUrl: server.baseUrl,
                      authToken: state.authToken!, sinceSeq: seq.first - 1, limit: 500);
                  expect(pulih.hasMore, isFalse);
                  expect(pulih.events.where((e) => e.aggregateId == tiket &&
                      e.eventType == 'rekonsiliasi_sync_selesai').map((e) =>
                        jsonEncode(jsonDecode((e.payload['konflik'] as Map)['detail_json'] as String)['uang_keluar'])),
                      unorderedEquals(jejak));
                  for (final dev in [devA, devB]) {
                    final db = dev.appDb.db;
                    final daftar = await temuanCicilan(dev);
                    final aktif = daftar.singleWhere((t) => t.isTerbuka);
                    expect(aktif.buktiDitahan, isTrue);
                    expect(aktif.ringkasanPemeriksaan, isNot(contains('Sisa')));
                    expect(jsonDecode(aktif.detailJson!)['total_kelebihan'], 30000);
                    final user = (await db.query('pengguna', where: 'nama = ?',
                        whereArgs: [dev == devA ? 'APJ A' : 'APJ B'])).single;
                    final akses = await dev.penggunaRepo.verifikasiAksesLaporan(
                        penggunaId: user['id'] as String, pin: '123456');
                    for (final bayar in [false, true]) {
                      await expectLater(dev.syncRepo.selesaikanKonflikNonStok(
                          konflikId: aktif.id, alasanRekonsiliasi: 'Coba ulang',
                          buktiKeluar: !bayar ? null : (transaksiId: nota.transaksi.id,
                            pembayaranId: asal, nominal: 10000, metode: metode,
                            referensi: 'ULANG', apj: akses)),
                          throwsA(isA<DomainValidationException>().having(
                              (e) => e.toString(), 'alasan', contains('Bukti bertentangan'))));
                    }
                    if (putaran == 0) {
                      await dev.syncRepo.catatPenahananTempo(aktif.id, akses,
                          'Dua riwayat berbeda dengan bukti aktual dan server');
                    }
                    expect((await dev.syncRepo.listAuditLogs()).where((l) =>
                        l.aksi == 'tahan_bukti_tempo' && l.detailJson!.contains(aktif.id)), isNotEmpty);
                    expect(await db.rawQuery('''
                      SELECT kunci_idempoten, COUNT(*) AS jumlah, SUM(total_debit) AS debit,
                      SUM(total_kredit) AS kredit FROM jurnal
                      WHERE tipe_sumber = 'pembalikan_bayar' GROUP BY kunci_idempoten
                    '''), unorderedEquals([
                      for (final e in {sumberBalik: 20000, susulan!: 10000}.entries)
                        {'kunci_idempoten': 'pembalikan_bayar:${e.key}:piutang',
                          'jumlah': 1, 'debit': e.value, 'kredit': e.value},
                    ]));
                    await periksaKasCicilan(db, piutangId, potongan: 0, refund: 0, totalDibayar: 130000);
                    expect(await db.rawQuery(bukuMutasiPatch), mutasi);
                  }
                }
                return;
              }
              expect((await pertama.syncRepo.syncNow()).failedCount, 0);
              final terkirim = await antrean(pertama);
              expect(terkirim['pushed_at'], isNotNull);
              for (final status in ['duplicate', 'inserted', 'duplicate']) {
                await marker.writeAsString("${terkirim['server_seq']} $status", flush: true);
                if (status == 'inserted') {
                  final aksesA = ulang[devA]!;
                  final aksesB = ulang[devB]!;
                  await bukaUlang();
                  ulang[devA] = aksesA;
                  ulang[devB] = aksesB;
                }
                final tertunda = aDulu ? devB : devA;
                await expectLater(tertunda.syncRepo.syncNow(), throwsA(isA<SyncClientException>()
                    .having((e) => e.toString(), 'alasan', contains('Bukti APJ di server tidak cocok'))));
                expect(await antrean(tertunda), pending);
                expect(await antrean(aDulu ? devA : devB), terkirim);
                expect((await tertunda.syncRepo.getConflictById(tiket))!.detailJson,
                    jsonDecode(pending['payload_json'] as String)['konflik']['detail_json']);
                final page = await HttpSyncClient().pullEvents(serverUrl: server.baseUrl,
                    authToken: state.authToken!, sinceSeq: 0, limit: 500);
                expect(page.hasMore, isFalse);
                final stored = page.events.where((e) =>
                    e.eventType == 'rekonsiliasi_sync_selesai' && e.aggregateId == tiket).single;
                expect(stored.serverSeq, terkirim['server_seq']);
                expect((stored.payload['konflik'] as Map)['detail_json'],
                    jsonDecode(terkirim['payload_json'] as String)['konflik']['detail_json']);
              }
              await marker.delete();
            }
            String? aktif;
            for (var i = 0; i < 3; i++) {
              if (i == 1) {
                for (final dev in [devA, devB]) {
                  await dev.appDb.db.update('sync_state', {'last_pulled_seq': 0});
                  if (salinan) {
                    expect(await dev.appDb.db.update('sync_outbox', {'pushed_at': null},
                        where: "event_type = 'rekonsiliasi_sync_selesai' AND aggregate_id = ?",
                        whereArgs: [tiket]), 1);
                  }
                }
              }
              if (benturan && i == 1) {
                final dua = server._events.where((e) => e['aggregate_id'] == tiket &&
                    e['event_type'] == 'rekonsiliasi_sync_selesai').toList();
                final pertama = aDulu ? devA : devB;
                final asli = dua.first['payload'];
                dua.first['payload'] = dua.last['payload'];
                await expectLater(pertama.syncRepo.syncNow(), throwsA(isA<SyncClientException>()
                    .having((e) => e.toString(), 'alasan', contains('Bukti APJ di server tidak cocok'))));
                expect(await pertama.appDb.db.query('sync_outbox',
                    where: 'event_id = ? AND pushed_at IS NULL', whereArgs: [idGanda]), hasLength(1));
                dua.first['payload'] = asli;
              }
              for (final dev in aDulu ? [devA, devB, devA] : [devB, devA, devB]) {
                expect((await dev.syncRepo.syncNow()).failedCount, 0);
              }
              if (python) {
                final state = await devA.syncRepo.getSyncState();
                final page = await HttpSyncClient().pullEvents(serverUrl: server.baseUrl,
                    authToken: state.authToken!, sinceSeq: 0, limit: 500);
                expect(page.hasMore, isFalse);
                final records = page.events.where((e) => e.aggregateId == tiket &&
                    e.eventType == 'rekonsiliasi_sync_selesai');
                expect(records, hasLength(2));
                expect(records.map((e) => e.eventId).toSet(), hasLength(2));
                expect(records.map((e) {
                  final row = e.payload['konflik'] as Map;
                  return jsonEncode(jsonDecode(row['detail_json'] as String)['uang_keluar']);
                }), unorderedEquals(jejak));
                for (final dev in [devA, devB]) {
                  final row = (await dev.appDb.db.query('sync_outbox',
                      where: 'event_id = ?', whereArgs: ['init-${state.deviceId}-rec-$tiket'])).single;
                  final stored = records.singleWhere((e) => e.serverSeq == row['server_seq']);
                  expect((stored.payload['konflik'] as Map)['detail_json'],
                      jsonDecode(row['payload_json'] as String)['konflik']['detail_json']);
                }
              } else if (salinan) {
                final tersimpan = server._events.where((e) =>
                    e['event_type'] == 'rekonsiliasi_sync_selesai' && e['aggregate_id'] == tiket);
                expect(tersimpan, hasLength(2));
                expect(tersimpan.map((e) => e['event_id']).toSet(), hasLength(2));
              }
              if (i == 2) await bukaUlang();
              for (final dev in [devA, devB]) {
                final db = dev.appDb.db;
                final balik = await db.rawQuery('''
                  SELECT sumber_id, kunci_idempoten, COUNT(*) AS jumlah,
                         SUM(total_debit) AS debit, SUM(total_kredit) AS kredit
                  FROM jurnal WHERE tipe_sumber = 'pembalikan_bayar'
                  GROUP BY sumber_id, kunci_idempoten
                ''');
                expect(balik, [
                  {'sumber_id': sumberBalik, 'kunci_idempoten': 'pembalikan_bayar:$sumberBalik:piutang',
                   'jumlah': 1, 'debit': total, 'kredit': total},
                ]);
                final semua = await dev.syncRepo.listConflicts();
                final bukti = semua.where((t) => t.isKelebihanCicilanTempo &&
                    t.status == StatusKonflikSync.selesai);
                expect(bukti.map((t) => jsonEncode(jsonDecode(t.detailJson!)['uang_keluar'])),
                    unorderedEquals(jejak));
                expect(bukti.map((t) => t.alasanRekonsiliasi),
                    unorderedEquals(['Verifikasi APJ A', 'Verifikasi APJ B']));
                final open = semua.where((t) => t.isTerbuka).single;
                aktif ??= open.id;
                expect(open.id, aktif);
                final detail = jsonDecode(open.detailJson!) as Map;
                final tahan = kasus != 'identik';
                expect(detail['tahan_bukti'] == true, tahan);
                expect(detail['total_kelebihan'], total);
                expect(detail['terverifikasi'], tahan ? 0 : 15000);
                expect(detail['selisih_refund'], tahan ? total : 15000);
                if (salinan) {
                  expect(open.buktiDitahan, isTrue);
                  final nomor = bukti.map((t) => t.nomorRekonsiliasi!).toSet();
                  expect(nomor, hasLength(2));
                  final salinanBa = bukti.singleWhere((t) => t.id != tiket);
                  expect(jsonDecode(salinanBa.detailJson!)['nomor_rekonsiliasi_asal'],
                      bukti.singleWhere((t) => t.id == tiket).nomorRekonsiliasi);
                  expect(await db.query('sync_applied_events',
                      where: "event_type = 'rekonsiliasi_sync_selesai' AND status = 'skipped_self'"),
                      hasLength(1));
                  final antre = (await db.query('sync_outbox',
                      where: "event_type = 'rekonsiliasi_sync_selesai' AND aggregate_id = ?",
                      whereArgs: [tiket])).single;
                  if (benturan) expect(antre['event_id'], idGanda);
                  expect(antre['pushed_at'], isNotNull);
                  expect(await db.rawQuery(
                      'SELECT akun_id, SUM(debit - kredit) AS saldo FROM jurnal_baris GROUP BY akun_id'),
                      unorderedEquals(saldo));
                  expect(await db.query('sync_applied_events',
                      where: "event_type = 'rekonsiliasi_sync_selesai' AND status = 'applied'"),
                      hasLength(1));
                  if (i == 0) {
                    await expectLater(dev.syncRepo.selesaikanKonflikNonStok(
                      konflikId: open.id, alasanRekonsiliasi: 'Bayar ulang',
                      buktiKeluar: ulang[dev]!,
                    ), throwsA(isA<DomainValidationException>().having(
                        (e) => e.toString(), 'alasan', contains('Bukti bertentangan'))));
                  }
                }
                if (tahan) {
                  expect(open.ringkasanPemeriksaan,
                      'Bukti berbeda. Jangan bayar ulang. Periksa kedua bukti bersama APJ.');
                  expect(open.ringkasan, isNot(contains('Sisa')));
                  await expectLater(dev.syncRepo.selesaikanKonflikNonStok(
                    konflikId: open.id, alasanRekonsiliasi: 'Tidak boleh ditutup',
                  ), throwsA(isA<DomainValidationException>()));
                }
                await periksaKasCicilan(db, piutangId, potongan: 0, refund: 0, totalDibayar: 100000 + total);
                expect((await dev.keuanganRepo.listPiutang()).single.piutang.sisaPiutang, 0);
                expect(await db.rawQuery(bukuMutasiPatch), mutasi);
              }
            }
          }
          final nama = 'Tempo simulasi dua utama $metode $kasus A dulu $aDulu';
          if (kasus != 'migrasi kandidat v1') {
            test(nama, jalankan);
          } else {
            testWidgets(nama, (tester) async {
              tester.view.physicalSize = const Size(1000, 1600);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.resetPhysicalSize);
              addTearDown(tester.view.resetDevicePixelRatio);
              await tester.runAsync(jalankan);
              if (tester.takeException() case final Object e) throw e;
              for (final dev in [devA, devB]) {
                await tester.pumpWidget(MaterialApp(
                    home: SyncReconciliationScreen(syncRepository: dev.syncRepo)));
                await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
                await tester.pumpAndSettle();
                expect(find.textContaining('Jangan bayar ulang'), findsOneWidget);
                expect(find.textContaining('Sisa'), findsNothing);
                expect(find.textContaining('Catat Penyelesaian'), findsNothing);
                expect(find.text('Catat pemeriksaan APJ'), findsOneWidget);
                await tester.tap(find.text('Lihat riwayat bukti'));
                await tester.pumpAndSettle();
                for (final ref in ['UJI-A', 'UJI-B']) {
                  expect(find.textContaining(ref), findsWidgets);
                }
                await tester.pumpWidget(const SizedBox.shrink());
              }
            });
          }
        }
      }
    }

    for (final aDulu in [true, false]) {
      for (final kasus in ['lintas nota', 'susulan parsial', 'susulan identik',
        if (aDulu) 'susulan identik alasan beda']) {
        test('Tempo salinan tiket berbeda $kasus A dulu $aDulu', () async {
          final lintas = kasus == 'lintas nota';
          final identik = kasus.startsWith('susulan identik');
          final dir = await createDatabaseDirectory('tempo-salinan-');
          Future<void> buka({bool salin = false}) async {
            await devA.close();
            await devB.close();
            final a = p.join(dir.path, 'a.db');
            final b = p.join(dir.path, 'b.db');
            if (salin) await File(a).copy(b);
            devA = _DeviceEnv(appDb: await AppDatabase.openAtPath(a,
                factory: databaseFactoryFfiNoIsolate), clock: () => clockA);
            devB = _DeviceEnv(appDb: await AppDatabase.openAtPath(b,
                factory: databaseFactoryFfiNoIsolate), clock: () => clockB);
          }

          await buka();
          await pairAandB();
          await siapkanStokTempo();
          final nota = [await buatNotaCicilan(), if (lintas) await buatNotaCicilan()];
          await syncBothDirections();
          final asal = <String>[];
          final koreksi = <String, int>{};
          for (final n in nota) {
            final a = await catatCicilan(devA, n.piutangId, 60000);
            final b = await catatCicilan(devB, n.piutangId, 60000);
            asal.add(a);
            koreksi[a.compareTo(b) > 0 ? a : b] = 20000;
          }
          final pengirim = await devB.syncRepo.getSyncState();
          final tunda = <Map<String, Object?>>[];
          if (!lintas) {
            final detail = await devB.keuanganRepo.catatPembayaranPiutang(
                piutangId: nota.first.piutangId, tanggalInput: '2026-12-06',
                nominal: 10000, metode: MetodeBayar.tunai, nomorReferensi: 'SUSULAN');
            final id = detail.riwayat.singleWhere((r) => r.nomorReferensi == 'SUSULAN').id;
            koreksi[id] = 10000;
            final db = devB.appDb.db;
            final jurnal = (await db.query('jurnal', where: 'kunci_idempoten = ?',
                whereArgs: ['pelunasan_piutang:$id:piutang'])).single['id'];
            const where = 'aggregate_id IN (?, ?)';
            final args = [id, jurnal];
            tunda.addAll((await db.query('sync_outbox', where: where, whereArgs: args))
                .map(eventDariOutbox));
            expect(tunda, hasLength(2));
            await db.update('sync_outbox', {'pushed_at': clockB.toIso8601String()},
                where: where, whereArgs: args);
          }
          await devA.syncRepo.syncNow();
          await devB.syncRepo.syncNow();
          await devA.syncRepo.syncNow();
          final mutasi = await devA.appDb.db.rawQuery(bukuMutasiPatch);
          final utama = await devA.syncRepo.getSyncState();
          await buka(salin: true);
          for (final dev in [devA, devB]) {
            final state = await dev.syncRepo.getSyncState();
            expect(state.deviceId, utama.deviceId);
            expect(state.deviceRole, DeviceRole.utama);
          }
          if (!lintas) {
            await HttpSyncClient().pushEvents(serverUrl: server.baseUrl,
                authToken: pengirim.authToken!, events: tunda);
            await devB.syncRepo.syncNow();
          }
          final jejak = <String, String>{};
          for (final dev in [devA, devB]) {
            final a = identical(dev, devA);
            final n = a ? nota.first : nota.last;
            final nama = a ? 'APJ A' : 'APJ B';
            final tiket = (await temuanCicilan(dev)).singleWhere((r) =>
                r.isTerbuka && jsonDecode(r.detailJson!)['transaksi_id'] == n.nota.transaksi.id);
            expect(jsonDecode(tiket.detailJson!)['total_kelebihan'], a || lintas ? 20000 : 30000);
            final apj = await dev.penggunaRepo.buatPengguna(nama: nama,
                peran: PeranPengguna.apj, pin: '123456', nomorSipa: 'UJI-$nama');
            final akses = await dev.penggunaRepo.verifikasiAksesLaporan(
                penggunaId: apj.id, pin: '123456');
            final alasan = kasus == 'susulan identik alasan beda'
                ? 'Periksa ulang $nama' : 'Periksa $nama';
            final hasil = await dev.syncRepo.selesaikanKonflikNonStok(
              konflikId: tiket.id, alasanRekonsiliasi: alasan,
              buktiKeluar: (transaksiId: n.nota.transaksi.id,
                pembayaranId: a ? asal.first : asal.last, nominal: a || identik || lintas ? 10000 : 15000,
                metode: 'Bank', referensi: 'REF-SAMA', apj: akses),
            );
            expect(hasil.waktuVerifikasiApj, (a ? clockA : clockB).toIso8601String());
            jejak[tiket.id] = hasil.detailJson!;
          }
          expect(jejak, hasLength(2));
          for (var i = 0; i < 3; i++) {
            if (i == 1) {
              for (final dev in [devA, devB]) {
                await dev.appDb.db.update('sync_state', {'last_pulled_seq': 0});
                expect(await dev.appDb.db.update('sync_outbox', {'pushed_at': null},
                    where: "event_type = 'rekonsiliasi_sync_selesai'"), 1);
              }
            }
            for (final dev in aDulu ? [devA, devB, devA] : [devB, devA, devB]) {
              expect((await dev.syncRepo.syncNow()).failedCount, 0);
            }
            if (i == 2) await buka();
            for (final dev in [devA, devB]) {
              final db = dev.appDb.db;
              final semua = await temuanCicilan(dev);
              final selesai = semua.where((r) => r.status == StatusKonflikSync.selesai);
              expect({for (final r in selesai) r.id: r.detailJson}, jejak);
              final aktif = semua.where((r) => r.isTerbuka);
              expect(aktif, hasLength(nota.length));
              for (final r in aktif) {
                final data = jsonDecode(r.detailJson!);
                expect(r.buktiDitahan, !identik);
                expect(data['terverifikasi'], identik ? 10000 : 0);
                expect(data['selisih_refund'], lintas || identik ? 20000 : 30000);
              }
              final balik = await db.rawQuery('''
                SELECT kunci_idempoten, COUNT(*) AS jumlah, SUM(total_debit) AS debit,
                       SUM(total_kredit) AS kredit FROM jurnal
                WHERE tipe_sumber = 'pembalikan_bayar' GROUP BY kunci_idempoten
              ''');
              expect(balik, unorderedEquals([
                for (final e in koreksi.entries)
                  {'kunci_idempoten': 'pembalikan_bayar:${e.key}:piutang',
                   'jumlah': 1, 'debit': e.value, 'kredit': e.value},
              ]));
              for (final n in nota) {
                await periksaKasCicilan(db, n.piutangId, potongan: 0, refund: 0,
                    totalDibayar: lintas ? 120000 : 130000);
              }
              expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            }
          }
        });
      }
    }

    for (final (selesaiDulu, jurnalDulu, aktual) in [
      (false, false, false), (true, false, false),
      (false, true, false), (true, true, false),
      (true, false, true), (true, true, true),
    ]) {
      test('cicilan susulan memperbarui temuan, penyelesaian lama: $selesaiDulu, '
          'jurnal dulu: $jurnalDulu, refund aktual: $aktual',
          () async {
        final dir = await createDatabaseDirectory('tempo-bukti-');
        Future<void> bukaUlang() async {
          await devA.close();
          await devB.close();
          devA = _DeviceEnv(appDb: await AppDatabase.openAtPath(
              '${dir.path}/a.db', factory: databaseFactoryFfiNoIsolate), clock: () => clockA);
          devB = _DeviceEnv(appDb: await AppDatabase.openAtPath(
              '${dir.path}/b.db', factory: databaseFactoryFfiNoIsolate), clock: () => clockB);
        }
        await bukaUlang();
        await pairAandB();
        await siapkanStokTempo();
        final (:piutangId, :nota) = await buatNotaCicilan();
        await syncBothDirections();
        final cicilanA = await catatCicilan(devA, piutangId, 60000);
        final cicilanB = await catatCicilan(devB, piutangId, 60000);
        final detail = await devB.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutangId,
          tanggalInput: '2026-12-06',
          nominal: 10000,
          metode: MetodeBayar.tunai,
          nomorReferensi: 'BUKTI-B-SUSULAN',
        );
        final cicilanSusulan = detail.riwayat
            .singleWhere((bayar) => bayar.nomorReferensi == 'BUKTI-B-SUSULAN')
            .id;
        final dbB = devB.appDb.db;
        final jurnalSusulan = (await dbB.query(
          'jurnal',
          columns: ['id'],
          where: 'kunci_idempoten = ?',
          whereArgs: ['pelunasan_piutang:$cicilanSusulan:piutang'],
        )).single['id'];
        const kirimanSusulan = 'aggregate_id IN (?, ?)';
        final argumen = [cicilanSusulan, jurnalSusulan];
        expect(await dbB.update(
          'sync_outbox', {'pushed_at': '2026-12-06T12:00:00Z'},
          where: kirimanSusulan, whereArgs: argumen,
        ), 2);
        await syncBothDirections();
        final awal = (await temuanCicilan(devA)).single;
        expect(jsonDecode(awal.detailJson!)['selisih_refund'], 20000);
        final mutasi = await devA.appDb.db.rawQuery(bukuMutasiPatch);

        final balikSusulan = (await dbB.query('jurnal',
            where: "tipe_sumber = 'pembalikan_bayar' AND sumber_id = ?",
            whereArgs: [cicilanSusulan])).single['id'];
        expect(await dbB.update('sync_outbox', {'pushed_at': '2026-12-06T12:00:00Z'},
            where: 'aggregate_id = ?', whereArgs: [balikSusulan]), 1);
        BuktiKeluarTempo? bukti;
        if (aktual) {
          final apj = await devA.penggunaRepo.buatPengguna(
              nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456', nomorSipa: 'UJI-1');
          final akses = await devA.penggunaRepo.verifikasiAksesLaporan(
              penggunaId: apj.id, pin: '123456');
          BuktiKeluarTempo buat(int n, String trx, String asal) => (
            transaksiId: trx, pembayaranId: asal, nominal: n, metode: 'Bank',
            referensi: 'REF-UJI', apj: akses,
          );
          for (final salah in [
            buat(0, nota.transaksi.id, cicilanA),
            buat(20001, nota.transaksi.id, cicilanA),
            buat(10000, 'nota-lain', cicilanA),
            buat(10000, nota.transaksi.id, 'lain'),
          ]) {
            await expectLater(devA.syncRepo.selesaikanKonflikNonStok(
              konflikId: awal.id, alasanRekonsiliasi: 'Ditolak', buktiKeluar: salah,
            ), throwsA(isA<DomainValidationException>()));
          }
          bukti = buat(20000, nota.transaksi.id, cicilanA);
        }
        if (selesaiDulu) {
          await devA.syncRepo.selesaikanKonflikNonStok(
            konflikId: awal.id, buktiKeluar: bukti,
            alasanRekonsiliasi: 'Periksa dua cicilan awal.',
          );
          await syncBothDirections();
        }
        if (aktual) {
          for (final dev in [devA, devB]) {
            final lama = await dev.syncRepo.getConflictById(awal.id);
            expect(jsonDecode(lama!.detailJson!)['uang_keluar']['nominal'], 20000);
          }
          expect(await devA.syncRepo.countOpenConflicts(), 0);
        }
        await bukaUlang();
        final buku = {
          for (final (table, columns) in jejakCicilan)
            table: await devB.appDb.db.query(table, columns: columns),
        };
        final buktiAwal = cicilanA.compareTo(cicilanB) > 0 ? cicilanA : cicilanB;
        final bagian = {buktiAwal: 20000, cicilanSusulan: 10000};
        final lama = await devA.appDb.db.query('jurnal',
            where: "tipe_sumber = 'pembalikan_bayar'");
        expect(lama.single['sumber_id'], buktiAwal);
        expect(lama.single['total_kredit'], 20000);
        final barisLama = await devA.appDb.db.query('jurnal_baris',
            where: 'jurnal_id = ?', whereArgs: [lama.single['id']], orderBy: 'id');
        expect(barisLama, hasLength(2));
        // Kedua perangkat menghitung sendiri sebelum bertukar jurnal balik.
        for (final id in jurnalDulu ? argumen.reversed : argumen) {
          expect(await devB.appDb.db.update('sync_outbox', {'pushed_at': null},
              where: 'aggregate_id = ?', whereArgs: [id]), 1);
          expect((await devB.syncRepo.syncNow()).failedCount, 0);
          expect((await devA.syncRepo.syncNow()).failedCount, 0);
          final jumlah = await devA.appDb.db.query('jurnal',
              where: "tipe_sumber = 'pembalikan_bayar'");
          expect(jumlah, hasLength(id == (jurnalDulu ? cicilanSusulan : jurnalSusulan) ? 2 : 1));
        }
        expect(await devB.appDb.db.update('sync_outbox', {'pushed_at': null},
            where: 'aggregate_id = ?', whereArgs: [balikSusulan]), 1);
        for (var i = 0; i < 3; i++) {
          await syncBothDirections();
          if (i == 2) await bukaUlang();
          for (final dev in [devA, devB]) {
            final db = dev.appDb.db;
            final piutang = (await dev.keuanganRepo.listPiutang()).single;
            expect(piutang.piutang.transaksiId, nota.transaksi.id);
            expect(piutang.piutang.sisaPiutang, 0);
            expect(piutang.riwayat.map((bayar) => bayar.id),
                unorderedEquals([cicilanA, cicilanB, cicilanSusulan]));
            await periksaKasCicilan(db, piutangId, potongan: 0, refund: 0);
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            for (final (table, columns) in jejakCicilan) {
              final rows = await db.query(table, columns: columns);
              expect(rows, unorderedEquals(buku[table]!));
            }
            final balik = await db.query('jurnal', where: "tipe_sumber = 'pembalikan_bayar'");
            expect(balik, hasLength(2));
            for (final j in balik) {
              final id = j['sumber_id'];
              expect(j['kunci_idempoten'], 'pembalikan_bayar:$id:piutang');
              expect(j['total_kredit'], bagian[id]);
              expect(j['total_debit'], bagian[id]);
              expect(await db.query('jurnal_baris', where: 'jurnal_id = ?',
                  whereArgs: [j['id']]), hasLength(2));
            }
            expect(await db.query('jurnal_baris', where: 'jurnal_id = ?',
                whereArgs: [lama.single['id']], orderBy: 'id'), barisLama);
            if (identical(dev, devA)) {
              expect(await db.query('jurnal', where: 'id = ?',
                  whereArgs: [lama.single['id']]), lama);
            }
            final tickets = await temuanCicilan(dev);
            final akt = tickets.where((ticket) => ticket.isTerbuka).single;
            expect(akt.id, isNot(awal.id));
            final detail = jsonDecode(akt.detailJson!) as Map;
            expect(detail['total_kelebihan'], 30000);
            expect(detail['terverifikasi'], aktual ? 20000 : 0);
            expect(detail['selisih_refund'], aktual ? 10000 : 30000);
            if (aktual) {
              final riwayat = (await dev.syncRepo.listConflicts())
                  .where((t) => t.isKelebihanCicilanTempo && !t.isTerbuka)
                  .map((t) => jsonDecode(t.detailJson!)['uang_keluar']).whereType<Map>();
              expect(riwayat.single['nominal'], 20000);
              expect(riwayat.single['referensi'], 'REF-UJI');
              expect(riwayat.single['pembayaran_id'], cicilanA);
            }
            expect((detail['pembayaran'] as List).map((p) => (p as Map)['id']),
                unorderedEquals([cicilanA, cicilanB, cicilanSusulan]));
            expect(await dev.syncRepo.countOpenConflicts(), 1);
            if (identical(dev, devA) || selesaiDulu) {
              final histori = (await dev.syncRepo.listConflicts())
                  .singleWhere((t) => t.id == awal.id);
              if (!selesaiDulu) expect(histori.isRiwayatSaja, isTrue);
              expect(histori.isTerbuka, isFalse);
              expect(histori.status, selesaiDulu
                  ? StatusKonflikSync.selesai : StatusKonflikSync.terbuka);
              expect(histori.alasanRekonsiliasi,
                  selesaiDulu ? 'Periksa dua cicilan awal.' : null);
            }
          }
        }
      }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);
    }

    Future<String> catatBuktiRefund(
      _DeviceEnv dev, String jurnalAsalId, int nominal, {
      String peran = 'refund',
    }) {
      final jurnal = JurnalRepository(dev.appDb, clock: () => clockA);
      return dev.appDb.db.transaction((txn) => jurnal.postInTxn(
        txn,
        tipeSumber: 'koreksi',
        sumberId: jurnalAsalId,
        peran: peran,
        tanggal: '2026-12-06',
        tanggalKas: '2026-12-06',
        jurnalAsalId: jurnalAsalId,
        noBukti: 'REFUND-TAMBAHAN-UJI',
        baris: [
          JurnalBarisInput(kodeAkun: AkunKode.piutang, debit: nominal),
          JurnalBarisInput(kodeAkun: AkunKode.kas, kredit: nominal),
        ],
      ));
    }

    for (final (label, sama, lokal, bukaLaci, lewatBank, riwayatLama, campuran, konfirmasiSebelumBukti) in [
      ('shift berikutnya pada HP yang sama', false, true, true, false, false, false, false),
      ('shift pendamping, retur tiba sebelum shift', false, false, true, false, false, false, false),
      ('shift asal masih aktif', true, true, false, false, false, false, false),
      ('pengembalian melalui bank', false, false, true, true, false, false, false),
      ('tanpa laci aktif pada HP pembayar', false, false, false, false, false, false, false),
      ('retur SQLite v21 tanpa tautan setelah migrasi', false, false, true, false, true, false, false),
      ('retur v22 diterima v21, tautan pulih setelah pembaruan', false, true, true, false, false, true, false),
      ('retur asli v21 tanpa tautan tetap kosong', false, true, false, false, false, true, false),
      ('konfirmasi penerima v21 bertentangan dengan bukti v22', false, true, true, false, false, true, true),
    ]) {
      test('Laci retur penjualan lintas dua SQLite: $label', () async {
        String? pathLama;
        if (riwayatLama || campuran) {
          final dir = await createDatabaseDirectory('apotek-refund-v21-');
          if (campuran) {
            await devA.close();
            devA = _DeviceEnv(
              appDb: await AppDatabase.openAtPath(
                '${dir.path}/utama.db', factory: databaseFactoryFfiNoIsolate,
                version: bukaLaci ? 22 : 21,
              ),
              clock: () => clockA,
            );
          }
          pathLama = '${dir.path}/pendamping.db';
          await devB.close();
          devB = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              pathLama, factory: databaseFactoryFfiNoIsolate, version: 21,
            ),
            clock: () => clockB,
          );
        }
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Retur Kas Uji',
          peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-RETUR-KAS',
          sipaKadaluarsa: '2027-12-31',
          pin: '123456',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        final stok = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'LOT-RETUR-LACI',
          tanggalEdInput: '12/2027',
          satuan: satuan,
          qtyInput: 5,
          hargaBeliSatuanInput: 4000,
        );
        final shiftA = await devA.shiftRepo.bukaShift(
          penggunaId: apj.id, modalAwal: 0,
        );
        final nota = await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 2)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
          shiftId: shiftA.id,
          petugasId: apj.id,
        );
        if (!sama) {
          await devA.shiftRepo.tutupShift(
            shiftId: shiftA.id, aktorId: apj.id, kasFisik: 20000,
          );
        }
        await syncBothDirections();
        if (!sama) {
          clockA = clockA.add(const Duration(days: 1));
          clockB = clockB.add(const Duration(days: 1));
        }

        if (konfirmasiSebelumBukti) clockB = clockA;
        final laciPenerima = konfirmasiSebelumBukti
            ? await devB.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 20000)
            : null;
        final pembayar = lokal ? devA : devB;
        final shiftB = bukaLaci
            ? await pembayar.shiftRepo.bukaShift(
                penggunaId: apj.id, modalAwal: 20000,
              )
            : null;
        final detail = await pembayar.trxRepo.catatReturPenjualan(
          transaksiId: nota.transaksi.id,
          alasanRetur: 'Retur satu unit',
          metodeRefund: lewatBank ? MetodeBayar.transfer : MetodeBayar.tunai,
          items: [
            ReturItemRequest(
              transaksiItemId: nota.items.single.item.id,
              batchId: stok.batch.id,
              qtyDasar: 1,
            ),
          ],
        );
        final shiftRefundId =
            lewatBank || riwayatLama ? null : (sama ? shiftA.id : shiftB?.id);
        final retur = detail.returList.single.retur;
        expect(retur.shiftRefundId, shiftRefundId);

        final shiftDibayar = sama ? shiftA : shiftB;
        final kasSaatTutup = shiftRefundId == null ? 20000 : 10000;
        if (shiftDibayar != null) {
          final ringkasan = await pembayar.shiftRepo.hitungRingkasanShift(
            shiftDibayar.id,
          );
          expect(ringkasan.ekspektasiKas, kasSaatTutup);
          if (!konfirmasiSebelumBukti) {
            final tutup = await pembayar.shiftRepo.tutupShift(
              shiftId: shiftDibayar.id, aktorId: apj.id, kasFisik: kasSaatTutup,
            );
            expect(tutup.shift.selisihKas, 0);
          }
        }

        if (campuran) {
          await syncBothDirections();
          final before = (await devB.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
          expect(before.returList.single.retur.shiftRefundId, isNull);
          if (shiftB != null) {
            final beforeShift = await devB.shiftRepo.hitungRingkasanShift(shiftB.id);
            expect(beforeShift.totalReturTunai, 0);
          }
        }
        if (pathLama != null) {
          await devB.close();
          devB = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              pathLama, factory: databaseFactoryFfiNoIsolate,
            ),
            clock: () => clockB,
          );
        }
        if (campuran) {
          final afterUpgrade = (await devB.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
          expect(afterUpgrade.returList.single.retur.shiftRefundId, isNull);
        }
        if (laciPenerima != null) {
          final shiftPembayar = shiftB!;
          final kandidat = await devB.shiftRepo.kandidatReturTunaiTransisi(laciPenerima.id);
          expect(kandidat.single.id, retur.id);
          final snapshot = await devB.shiftRepo.tutupShift(
            shiftId: laciPenerima.id,
            aktorId: apj.id,
            kasFisik: 20000,
            catatan: 'Kas fisik saat shift penerima ditutup',
            konfirmasiRetur: (
              ditinjau: {retur.id}, dibayarDariLaci: {retur.id},
              alasan: 'Bukti dicocokkan sebelum perangkat menerima tautan pembayar',
            ),
          );
          expect((snapshot.ekspektasiKas, snapshot.shift.kasFisik, snapshot.shift.selisihKas),
              (10000, 20000, 10000));
          expect(await devB.shiftRepo.sengketaReturTransisi(), isEmpty);

          final jurnalAwal = <_DeviceEnv, String>{};
          Future<void> periksa(
            _DeviceEnv dev, {
            required bool diputuskan,
            bool ditutup = false,
          }) async {
            final sengketa = await dev.shiftRepo.sengketaReturTransisi();
            final kasus = sengketa.single;
            final alokasi = diputuskan ? shiftPembayar.id : null;
            expect((kasus.perluKeputusan, kasus.shiftPembayar, kasus.shiftBuktiSinkron),
                (!diputuskan, alokasi, shiftPembayar.id));
            expect(kasus.shiftTerkait, {laciPenerima.id, shiftPembayar.id});
            expect(kasus.keputusanAktif, hasLength(diputuskan ? 1 : 0));
            final riwayat = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
            expect(riwayat.transaksi.shiftId, shiftA.id);
            expect(riwayat.returList.single.retur.shiftRefundId, shiftPembayar.id);
            final penerima = await dev.shiftRepo.hitungRingkasanShift(laciPenerima.id);
            final pembayar = await dev.shiftRepo.hitungRingkasanShift(shiftPembayar.id);
            expect((penerima.totalReturTunai, pembayar.totalReturTunai),
                (0, diputuskan ? 10000 : 0));
            expect(pembayar.ekspektasiKas, diputuskan ? 10000 : 20000);
            expect(pembayar.shift.status, ditutup ? StatusShift.ditutup : StatusShift.buka);
            if (ditutup) {
              expect((pembayar.shift.kasFisik, pembayar.shift.selisihKas), (10000, 0));
              final cetakPembayar = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
                ringkasan: pembayar,
                pengaturan: await dev.pengaturanRepo.getPengaturan(),
                sengketaRetur: sengketa,
              ).map((line) => line.text);
              expect(cetakPembayar, containsAll([
                'Ekspektasi Kas    : Rp 10.000',
                'Kas Fisik         : Rp 10.000',
                'Selisih Kas       : Rp 0',
              ]));
            }
            final cetak = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: penerima,
              pengaturan: await dev.pengaturanRepo.getPengaturan(),
              sengketaRetur: sengketa,
            ).map((line) => line.text);
            expect(cetak, containsAll([
              'Ekspektasi Kas    : Rp 10.000',
              'Kas Fisik         : Rp 20.000',
              'Selisih Kas       : Rp 10.000',
            ]));
            final statusCetak = diputuskan
                ? 'Sengketa retur telah ditinjau' : 'Sengketa retur setelah sinkronisasi';
            expect(cetak.any((line) => line.startsWith(statusCetak)), isTrue);

            const tanggal = '2026-12-07';
            final bukuKas = BukuKasRepository(dev.appDb);
            final buku = await bukuKas.bukuKas(
              akunKasId: 'akunkas-kas-kecil',
              tanggalAwal: tanggal, tanggalAkhir: tanggal, aktorId: apj.id,
            );
            final ref = buku.baris.singleWhere((baris) => baris.tipeSumber == 'retur_penjualan');
            expect((ref.shiftId, ref.kredit, ref.nomorBuktiSumber),
                (alokasi, 10000, nota.transaksi.nomorNota));
            expect((ref.tanggal, ref.tanggalJurnal), (tanggal, tanggal));
            expect(ref.jurnalId, jurnalAwal.putIfAbsent(dev, () => ref.jurnalId));
            final serahTerima = await bukuKas.bukuKasShift(
              akunKasId: 'akunkas-kas-kecil',
              tanggalAwal: tanggal, tanggalAkhir: tanggal, aktorId: apj.id,
            );
            expect(serahTerima.totalKeluar, 10000);
            expect(serahTerima.baris.singleWhere((baris) => baris.totalKeluar > 0).shiftId,
                alokasi);
            final arus = await LaporanRepository(dev.appDb).arusKas(
              tanggalAwal: tanggal, tanggalAkhir: tanggal, aktorId: apj.id,
            );
            expect(arus.baris.where((baris) => !baris.masuk).fold(0, (total, baris) => total + baris.kas),
                10000);
            final batch = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
            expect((batch.saldoAktif, batch.saldoKarantina), (3, 1));
            final audit = await dev.penggunaRepo.listAuditLogs();
            expect(audit.where((baris) => baris.aksi == 'konfirmasi_retur_tunai_transisi'),
                hasLength(1));
            final putusan = audit.where((baris) => baris.aksi == 'putus_sengketa_retur_tunai');
            expect(putusan, hasLength(diputuskan ? 1 : 0));
            if (diputuskan) {
              expect(putusan.single.aktorId, apj.id);
              final detail = jsonDecode(putusan.single.detailJson!) as Map<String, dynamic>;
              expect(detail['shift_pembayar_id'], shiftPembayar.id);
              expect(detail['shift_bukti_sinkron_id'], shiftPembayar.id);
              expect(detail['alasan'], contains('BUKTI-UJI-24'));
            }
          }

          await syncBothDirections();
          await periksa(devA, diputuskan: false);
          await periksa(devB, diputuskan: false);
          final jurnalPembayar = jurnalAwal.remove(devA)!;
          await devA.close();
          devA = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              '${File(pathLama!).parent.path}/utama.db', factory: databaseFactoryFfiNoIsolate,
            ),
            clock: () => clockA,
          );
          jurnalAwal[devA] = jurnalPembayar;
          await syncBothDirections();
          await periksa(devA, diputuskan: false);
          await periksa(devB, diputuskan: false);

          await expectLater(
            devA.shiftRepo.tutupShift(
              shiftId: shiftPembayar.id,
              aktorId: apj.id,
              kasFisik: 10000,
              catatan: 'Kas fisik saat shift pembayar dihitung',
            ),
            throwsA(isA<DomainValidationException>().having(
              (error) => error.message, 'pesan',
              contains('Selesaikan sengketa retur tunai'),
            )),
          );
          final masihBuka = (await devA.shiftRepo.getShiftById(shiftPembayar.id))!;
          expect((masihBuka.status, masihBuka.waktuTutup, masihBuka.kasFisik, masihBuka.selisihKas),
              (StatusShift.buka, null, null, null));
          final auditSetelahDitolak = await devA.penggunaRepo.listAuditLogs();
          expect(auditSetelahDitolak.where((entry) =>
              entry.aksi == 'tutup_shift' && entry.entitasId == shiftPembayar.id), isEmpty);
          expect(await devA.appDb.db.query(
            'sync_outbox',
            where: 'event_type = ? AND aggregate_id = ?',
            whereArgs: ['shift_closed', shiftPembayar.id],
          ), isEmpty);

          await devB.shiftRepo.putusSengketaReturTunai(
            sengketa: (await devB.shiftRepo.sengketaReturTransisi()).single,
            shiftPembayarId: shiftPembayar.id,
            aktorId: apj.id,
            pin: '123456',
            alasan: 'BUKTI-UJI-24 mencatat uang keluar dari laci pembayar',
          );
          await periksa(devB, diputuskan: true);
          for (var putaran = 0; putaran < 3; putaran++) {
            await syncBothDirections();
            await periksa(devA, diputuskan: true);
            await periksa(devB, diputuskan: true);
          }

          final ditutup = await devA.shiftRepo.tutupShift(
            shiftId: shiftPembayar.id, aktorId: apj.id, kasFisik: 10000,
          );
          expect((ditutup.ekspektasiKas, ditutup.shift.kasFisik, ditutup.shift.selisihKas),
              (10000, 10000, 0));
          for (var putaran = 0; putaran < 3; putaran++) {
            await syncBothDirections();
            await periksa(devA, diputuskan: true, ditutup: true);
            await periksa(devB, diputuskan: true, ditutup: true);
          }
          return;
        }
        if (!lokal && shiftRefundId != null) {
          server.urutanPushBerikutnya =
              (e) => e['event_type'] == 'retur_penjualan_created' ? 0 : 1;
        }
        final tanggalRetur = sama ? '2026-12-06' : '2026-12-07';
        for (var putaran = 0; putaran < 3; putaran++) {
          await syncBothDirections();
          for (final dev in [devA, devB]) {
            final riwayat = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
            expect(riwayat.transaksi.shiftId, shiftA.id);
            expect(riwayat.returList.single.retur.shiftRefundId, shiftRefundId);

            final asal = await dev.shiftRepo.hitungRingkasanShift(shiftA.id);
            final beritaAcara = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: asal,
              pengaturan: await dev.pengaturanRepo.getPengaturan(),
            ).map((line) => line.text);
            final kasAsal = sama ? 10000 : 20000;
            expect(asal.totalReturTunai, sama ? 10000 : 0);
            expect(beritaAcara, containsAll([
              'Ekspektasi Kas    : ${formatRupiah(kasAsal)}',
              'Kas Fisik         : ${formatRupiah(kasAsal)}',
              'Selisih Kas       : Rp 0',
              'Total Retur       : ${formatRupiah(sama ? 10000 : 0)}',
            ]));
            if (shiftB != null) {
              final kasB = await dev.shiftRepo.hitungRingkasanShift(shiftB.id);
              expect(kasB.ekspektasiKas, kasSaatTutup);
              expect(kasB.totalReturTunai, shiftRefundId == null ? 0 : 10000);
              expect(kasB.shift.kasFisik, kasSaatTutup);
              expect(kasB.shift.selisihKas, 0);
            }

            final arus = await LaporanRepository(dev.appDb).arusKas(
              tanggalAwal: tanggalRetur, tanggalAkhir: tanggalRetur, aktorId: apj.id,
            );
            final keluar = arus.baris.where((baris) => !baris.masuk);
            expect(keluar.fold(0, (total, baris) => total + baris.kas),
                lewatBank ? 0 : 10000);
            expect(keluar.fold(0, (total, baris) => total + baris.bank),
                lewatBank ? 10000 : 0);
            final buku = await BukuKasRepository(dev.appDb).bukuKas(
              akunKasId: lewatBank ? 'akunkas-bank' : 'akunkas-kas-kecil',
              tanggalAwal: tanggalRetur, tanggalAkhir: tanggalRetur, aktorId: apj.id,
            );
            final ref = buku.baris.singleWhere((b) => b.tipeSumber == 'retur_penjualan');
            expect((ref.tanggal, ref.tanggalJurnal), (tanggalRetur, tanggalRetur));
            expect((ref.kredit, ref.shiftId, ref.nomorBuktiSumber),
                (10000, shiftRefundId, nota.transaksi.nomorNota));
            final batch = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
            expect((batch.saldoAktif, batch.saldoKarantina), (3, 1));
          }
          if (campuran) {
            final checked = await devB.appDb.db.query(
              'sync_applied_events',
              columns: ['refund_link_checked'],
              where: "event_type = 'retur_penjualan_created' AND status = 'applied'",
            );
            expect(checked, [{'refund_link_checked': 1}]);
          }
        }
      });
    }

    for (final (label, lintasTengahMalam, dalamDetikSama) in [
      ('retur sebelum pergantian tanggal', false, false),
      ('shift lintas tengah malam', true, false),
      ('retur dan buka laci dalam detik yang sama', false, true),
    ]) {
      test('Kandidat retur lama mengikuti jam buka laci: $label', () async {
        final dir = await createDatabaseDirectory('apotek-jam-laci-');
        final path = '${dir.path}/utama.db';
        await devA.close();
        devA = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(
            path, factory: databaseFactoryFfiNoIsolate, version: 21,
          ),
          clock: () => clockA,
        );
        clockA = DateTime(2026, 12, 6, 23, 55);
        clockB = clockA;
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Jam Laci Uji',
          peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-JAM-LACI',
          sipaKadaluarsa: '2027-12-31',
          pin: '123456',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        final stok = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'LOT-JAM-LACI',
          tanggalEdInput: '12/2027',
          satuan: satuan,
          qtyInput: 5,
          hargaBeliSatuanInput: 4000,
        );
        final lama = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
        final nota = await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 2)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
          shiftId: lama.id,
          petugasId: apj.id,
        );
        Future<String> catatRetur() async {
          final detail = await devA.trxRepo.catatReturPenjualan(
            transaksiId: nota.transaksi.id,
            alasanRetur: 'Retur satu unit',
            metodeRefund: MetodeBayar.tunai,
            items: [
              ReturItemRequest(
                transaksiItemId: nota.items.single.item.id,
                batchId: stok.batch.id,
                qtyDasar: 1,
              ),
            ],
          );
          final waktu = clockA.toIso8601String();
          return detail.returList.singleWhere(
            (bukti) => bukti.retur.createdAt == waktu,
          ).retur.id;
        }
        clockA = dalamDetikSama
            ? DateTime(2026, 12, 7, 0, 1, 0, 100)
            : DateTime(2026, 12, 6, 23, 58);
        final returLama = await catatRetur();
        clockA = dalamDetikSama
            ? DateTime(2026, 12, 7, 0, 1, 0, 500)
            : DateTime(2026, 12, 6, 23, 59);
        await devA.shiftRepo.tutupShift(
          shiftId: lama.id, aktorId: apj.id, kasFisik: 15000,
          catatan: 'Kas fisik saat shift lama ditutup',
        );
        Future<List<String>> cetakLama(_DeviceEnv dev) async =>
            EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: await dev.shiftRepo.hitungRingkasanShift(lama.id),
              pengaturan: await dev.pengaturanRepo.getPengaturan(),
            ).map((line) => line.text).toList();
        final beritaAcaraLama = await cetakLama(devA);
        clockA = switch ((lintasTengahMalam, dalamDetikSama)) {
          (true, _) => DateTime(2026, 12, 6, 23, 59, 59),
          (_, true) => DateTime(2026, 12, 7, 0, 1, 0, 900),
          _ => DateTime(2026, 12, 7, 0, 0, 30),
        };
        final shift = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 20000);
        clockA = DateTime(2026, 12, 7, 0, 1, 0, dalamDetikSama ? 950 : 0);
        final adaReturSah = lintasTengahMalam || dalamDetikSama;
        final returSah = adaReturSah ? await catatRetur() : null;
        const awal = '2026-12-06';
        const akhir = '2026-12-07';
        Future<List<BukuKasBaris>> barisRetur(_DeviceEnv dev) async {
          final buku = await BukuKasRepository(dev.appDb).bukuKas(
            akunKasId: 'akunkas-kas-kecil',
            tanggalAwal: awal, tanggalAkhir: akhir, aktorId: apj.id,
          );
          return buku.baris.where((r) => r.tipeSumber == 'retur_penjualan').toList();
        }
        (String, String, String, String?, int) buktiJurnal(BukuKasBaris baris) => (
          baris.jurnalId, baris.tanggal, baris.tanggalJurnal,
          baris.nomorBuktiSumber, baris.kredit,
        );
        final jurnalAwal = await barisRetur(devA);
        expect(jurnalAwal, hasLength(adaReturSah ? 2 : 1));
        await syncBothDirections();
        await devA.close();
        devA = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate),
          clock: () => clockA,
        );
        final kandidat = await devA.shiftRepo.kandidatReturTunaiTransisi(shift.id);
        final kandidatSah = <String>{?returSah};
        expect(kandidat.map((bukti) => bukti.id), unorderedEquals(kandidatSah));
        final kasFisik = adaReturSah ? 10000 : 20000;
        await expectLater(
          devA.shiftRepo.tutupShift(
            shiftId: shift.id, aktorId: apj.id, kasFisik: kasFisik,
            konfirmasiRetur: (
              ditinjau: {returLama, ...kandidatSah}, dibayarDariLaci: {returLama},
              alasan: 'Pilihan lama dari dialog sebelum pembaruan',
            ),
          ),
          throwsA(isA<DomainValidationException>()),
        );
        final tutup = await devA.shiftRepo.tutupShift(
          shiftId: shift.id, aktorId: apj.id, kasFisik: kasFisik,
          konfirmasiRetur: adaReturSah
              ? (ditinjau: kandidatSah, dibayarDariLaci: kandidatSah, alasan: 'Bukti kas selepas tengah malam')
              : null,
        );
        expect((tutup.ekspektasiKas, tutup.shift.kasFisik, tutup.shift.selisihKas),
            (kasFisik, kasFisik, 0));
        for (var putaran = 0; putaran < 3; putaran++) {
          await syncBothDirections();
          for (final dev in [devA, devB]) {
            final baris = await barisRetur(dev);
            expect(baris.map(buktiJurnal), unorderedEquals(jurnalAwal.map(buktiJurnal)));
            expect(baris.map((r) => (r.tanggal, r.kredit, r.shiftId)), unorderedEquals([
              (dalamDetikSama ? akhir : awal, 10000, null),
              if (adaReturSah) (akhir, 10000, shift.id),
            ]));
            final batch = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
            expect((batch.saldoAktif, batch.saldoKarantina), (3, adaReturSah ? 2 : 1));
            expect(await cetakLama(dev), beritaAcaraLama);
          }
        }
      });
    }

    final jamTutupPecahan = DateTime(2026, 12, 7, 0, 2, 0, 950, 10);
    final jamTutupMundur = DateTime(2026, 12, 7, 0, 2, 0, 950, 9);
    for (final (label, lintasMalam, setelahBuka, shiftDitutup, pilihBukti,
        versiPengirim, versiPenerima, bukaSebelumMigrasi, overrideWaktu) in [
      ('laci lintas tengah malam', true, true, false, true, 21, 21, true, null),
      ('retur 50 ms setelah buka', false, true, false, true, 21, 21, true, null),
      ('retur 800 ms sebelum buka', false, false, false, false, 21, 21, true, null),
      ('petugas tidak menemukan bukti', false, true, false, false, 21, 21, true, null),
      ('laci sudah ditutup saat menerima retur', false, true, true, false, 21, 21, true, null),
      ('laci v24 masih terbuka saat diperbarui', false, true, false, true, 21, 24, true, null),
      ('retur tanpa laci dari v24 tiba di shift baru', false, true, false, false, 24, 24, false, null),
      ('retur v24 ambigu tetap memerlukan bukti', false, true, false, true, 24, 24, true, null),
      ('retur v25 ambigu tetap memerlukan bukti', false, true, false, true, 25, 24, true, null),
      ('retur v26 eksplisit di luar laci', false, false, false, false, 26, 24, true, null),
      ('retur v27 dengan bukti audit', false, false, false, false, 27, 24, true, null),
      ('jam pengirim lebih cepat satu jam', false, false, false, false, 21, 21, true, (
        retur: DateTime(2026, 12, 7, 1, 1, 0, 950),
        tutup: DateTime(2026, 12, 7, 0, 2),
        pratinjau: null,
      )),
      ('retur tepat pada pecahan detik tutup', false, true, false, true, 21, 21, true, (
        retur: jamTutupPecahan, tutup: jamTutupPecahan, pratinjau: null,
      )),
      ('retur satu mikrodetik setelah tutup saat jam mundur', false, false, false, false, 21, 24, true, (
        retur: jamTutupPecahan, tutup: jamTutupMundur, pratinjau: jamTutupPecahan,
      )),
      ('retur dengan zona, tepat saat tutup', false, true, false, true, 21, 24, true, (
        retur: jamTutupPecahan.toUtc(), tutup: jamTutupPecahan, pratinjau: null,
      )),
      ('retur dengan zona, satu mikrodetik setelah tutup', false, false, false, false, 21, 24, true, (
        retur: jamTutupPecahan.toUtc(), tutup: jamTutupMundur, pratinjau: null,
      )),
    ]) {
      Future<void> ujiRetur(List<int> penerimaLama) async {
        final dir = await createDatabaseDirectory('apotek-retur-terlambat-');
        Future<_DeviceEnv> buka(String nama, int versi, DateTime Function() clock) async =>
            _DeviceEnv(
              appDb: await AppDatabase.openAtPath(
                '${dir.path}/$nama.db', factory: databaseFactoryFfiNoIsolate,
                version: versi,
              ),
              clock: clock,
            );
        final eksplisit = versiPengirim >= 26;
        final versiTujuan = versiPengirim == 26 ? 26 : AppDatabase.schemaVersion;
        await devA.close();
        await devB.close();
        devA = await buka('utama', versiPengirim, () => clockA);
        devB = await buka('pendamping', versiPenerima, () => clockB);
        clockA = clockB = DateTime(2026, 12, 6, 23, 55);
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Retur Terlambat', peran: PeranPengguna.apj, pin: '123456',
          nomorSipa: 'SIPA-RETUR-TERLAMBAT', sipaKadaluarsa: '2027-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        final stok = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'LOT-RETUR-TERLAMBAT', tanggalEdInput: '12/2027',
          satuan: satuan, qtyInput: 5, hargaBeliSatuanInput: 4000,
        );
        final shiftA = await devA.shiftRepo.bukaShift(
          penggunaId: apj.id, modalAwal: 5000,
        );
        final nota = await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 2)],
          infoFarmasi: const InfoFarmasiInput(), metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000, shiftId: shiftA.id, petugasId: apj.id,
        );
        await devA.shiftRepo.tutupShift(
          shiftId: shiftA.id, aktorId: apj.id, kasFisik: 25000,
        );
        await syncBothDirections();
        clockB = lintasMalam
            ? DateTime(2026, 12, 6, 23, 59, 59)
            : DateTime(2026, 12, 7, 0, 1, 0, 900);
        Future<void> migrasiPenerima() async {
          await devB.close();
          devB = await buka('pendamping', versiTujuan, () => clockB);
        }
        if (!bukaSebelumMigrasi) await migrasiPenerima();
        final shiftB = await devB.shiftRepo.bukaShift(
          penggunaId: apj.id, modalAwal: 20000,
        );
        if (bukaSebelumMigrasi) await migrasiPenerima();
        final laciMigrasi = await devB.appDb.db.query('shift_retur_transisi_laci');
        expect(laciMigrasi.map((row) => row['shift_id']),
            bukaSebelumMigrasi ? [shiftB.id] : isEmpty);
        expect(await devB.appDb.db.query('shift_retur_transisi'), isEmpty);
        expect(await devB.shiftRepo.kandidatReturTunaiTransisi(shiftB.id), isEmpty);

        Future<List<String>> cetak(_DeviceEnv dev, String shiftId) async =>
            EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: await dev.shiftRepo.hitungRingkasanShift(shiftId),
              pengaturan: await dev.pengaturanRepo.getPengaturan(),
            ).map((line) => line.text).toList();
        final cetakAwalA = await cetak(devB, shiftA.id);
        clockA = overrideWaktu?.retur ??
            DateTime(2026, 12, 7, 0, 1, 0, setelahBuka || eksplisit ? 950 : 100);
        final detail = await devA.trxRepo.catatReturPenjualan(
          transaksiId: nota.transaksi.id, alasanRetur: 'Retur tunai satu unit',
          metodeRefund: MetodeBayar.tunai,
          items: [
            ReturItemRequest(
              transaksiItemId: nota.items.single.item.id, batchId: stok.batch.id,
              qtyDasar: 1,
            ),
          ],
        );
        final retur = detail.returList.single.retur;
        expect(retur.shiftRefundId, isNull);
        clockB = overrideWaktu?.pratinjau ?? overrideWaktu?.tutup ?? DateTime(2026, 12, 7, 0, 2);
        if (shiftDitutup) {
          await devB.shiftRepo.tutupShift(
            shiftId: shiftB.id, aktorId: apj.id, kasFisik: 20000,
          );
        }
        final cetakAwalB = shiftDitutup ? await cetak(devB, shiftB.id) : null;
        await syncBothDirections();
        await devB.close();
        devB = await buka('pendamping', versiTujuan, () => clockB);

        final tanggal = retur.waktuRetur.substring(0, 10);
        final eventRetur = server._events.singleWhere(
          (e) => e['event_type'] == 'retur_penjualan_created',
        );
        final payload = eventRetur['payload'] as Map<String, Object?>;
        expect(payload.containsKey('shift_refund_id'), eksplisit);
        expect(payload['shift_refund_id'], isNull);
        final penanda = await devB.appDb.db.query('retur_tunai_luar_shift');
        expect(penanda.map((row) => row['retur_id']),
            eksplisit ? [retur.id] : isEmpty);
        Future<BukuKasBaris> barisRetur(_DeviceEnv dev, String? shiftId) async {
          final buku = await BukuKasRepository(dev.appDb).bukuKas(
            akunKasId: 'akunkas-kas-kecil', tanggalAwal: tanggal,
            tanggalAkhir: tanggal, aktorId: apj.id,
          );
          final baris = buku.baris.where((r) => r.tipeSumber == 'retur_penjualan').single;
          expect((baris.tanggal, baris.tanggalJurnal), (tanggal, tanggal));
          expect((baris.kredit, baris.nomorBuktiSumber, baris.shiftId),
              (10000, nota.transaksi.nomorNota, shiftId));
          return baris;
        }
        final jurnalAwalA = (await barisRetur(devA, null)).jurnalId;
        final jurnalAwalB = (await barisRetur(devB, null)).jurnalId;
        final kandidat = await devB.shiftRepo.kandidatReturTunaiTransisi(shiftB.id);
        final layak = bukaSebelumMigrasi && setelahBuka && !shiftDitutup;
        final ditinjau = <String>{if (layak) retur.id};
        final pratinjauLayak = layak || overrideWaktu?.pratinjau != null;
        expect(kandidat.map((bukti) => bukti.id),
            unorderedEquals({if (pratinjauLayak) retur.id}));
        clockB = overrideWaktu?.tutup ?? clockB;
        expect(await devB.shiftRepo.kandidatReturTunaiTransisi(shiftA.id), isEmpty);
        expect(await devA.shiftRepo.kandidatReturTunaiTransisi(shiftB.id), isEmpty);
        if (!shiftDitutup) {
          expect((await devB.shiftRepo.hitungRingkasanShift(shiftB.id)).ekspektasiKas, 20000);
          await expectLater(
            devB.shiftRepo.tutupShift(
              shiftId: shiftB.id, aktorId: apj.id, kasFisik: 20000,
              konfirmasiRetur: layak
                  ? null
                  : (ditinjau: {retur.id}, dibayarDariLaci: {retur.id}, alasan: 'Bukti tidak memenuhi syarat'),
            ),
            throwsA(isA<DomainValidationException>()),
          );
          final kasFisik = pilihBukti ? 10000 : 20000;
          final tutup = await devB.shiftRepo.tutupShift(
            shiftId: shiftB.id, aktorId: apj.id, kasFisik: kasFisik,
            konfirmasiRetur: layak
                ? (ditinjau: ditinjau, dibayarDariLaci: pilihBukti ? ditinjau : <String>{},
                    alasan: pilihBukti ? 'Kas keluar cocok dengan nota' : 'Belum ada bukti dari laci B')
                : null,
          );
          expect((tutup.ekspektasiKas, tutup.shift.kasFisik, tutup.shift.selisihKas),
              (kasFisik, kasFisik, 0));
        }
        final cetakSimpanB = cetakAwalB ?? await cetak(devB, shiftB.id);
        if (versiPengirim < 26) {
          await devA.close();
          devA = await buka('utama', AppDatabase.schemaVersion, () => clockA);
        }
        for (var putaran = 0; putaran < 3; putaran++) {
          await syncBothDirections();
          for (final (dev, jurnal) in [(devA, jurnalAwalA), (devB, jurnalAwalB)]) {
            expect((await barisRetur(dev, pilihBukti ? shiftB.id : null)).jurnalId, jurnal);
            expect(await dev.shiftRepo.kandidatReturTunaiTransisi(shiftB.id), isEmpty);
            expect(await dev.shiftRepo.sengketaReturTransisi(), isEmpty);
            final batch = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
            expect((batch.saldoAktif, batch.saldoKarantina), (3, 1));
            expect(await cetak(dev, shiftA.id), cetakAwalA);
            expect(await cetak(dev, shiftB.id), cetakSimpanB);
          }
        }

        if (eksplisit) {
          Future<void> terimaPadaPerangkatLama(_DeviceEnv legacy, int versi) async {
            final pairing = await devA.syncRepo.createPairingCode();
            await legacy.syncRepo.claimAsCompanion(
              serverUrl: server.baseUrl, pairingCode: pairing.pairingCode,
              deviceName: 'Penerima lama v$versi',
            );
            expect((await legacy.syncRepo.syncNow()).failedCount, 0);
            expect((await barisRetur(legacy, null)).jurnalId, jurnalAwalA);
          }

          final jalurLama = <(int, String)>[];
          DateTime waktuBukaLama() => DateTime(2026, 12, 7, 0, 1, 0, 900);
          for (final versiLama in penerimaLama) {
            final nama = 'penerima-v$versiLama';
            var legacy = await buka(nama, versiLama == 25 ? 24 : versiLama, waktuBukaLama);
            try {
              await terimaPadaPerangkatLama(legacy, versiLama);
              final shiftLama = await legacy.shiftRepo.bukaShift(
                penggunaId: apj.id, modalAwal: 20000,
              );
              jalurLama.add((versiLama, shiftLama.id));
              if (versiLama == 25) {
                await legacy.close();
                legacy = await buka(nama, 25, waktuBukaLama);
              }
              final auditSebelum = await legacy.appDb.db.query(
                'audit_apotek',
                where: 'entitas_id = ? AND aksi = ?',
                whereArgs: [retur.id, 'retur_tunai_dicatat_luar_shift'],
              );
              expect(auditSebelum, versiPengirim >= 27 ? hasLength(1) : isEmpty);
              if (versiLama == 24 && versiPengirim == 26) {
                await legacy.close();
                legacy = await buka(nama, 26, waktuBukaLama);
                await legacy.syncRepo.syncNow();
                expect(await legacy.appDb.db.query('retur_tunai_luar_shift'), isEmpty);
              }
            } finally {
              await legacy.close();
            }

            final relay = await buka('relay-v$versiLama', versiLama, () => clockB);
            try {
              await terimaPadaPerangkatLama(relay, versiLama);
            } finally {
              await relay.close();
            }
          }
          for (final (versiLama, shiftLamaId) in jalurLama) {
            final legacy = await buka('penerima-v$versiLama', AppDatabase.schemaVersion, () => clockB);
            try {
              final sebelumSync = await legacy.shiftRepo.kandidatReturTunaiTransisi(shiftLamaId);
              expect(sebelumSync.map((bukti) => bukti.id),
                  versiPengirim >= 27 ? isEmpty : [retur.id]);
              for (var putaran = 0; putaran < 3; putaran++) {
                expect((await legacy.syncRepo.syncNow()).failedCount, 0);
                expect(await legacy.appDb.db.query('retur_tunai_luar_shift'),
                    [{'retur_id': retur.id}]);
                expect(await legacy.shiftRepo.kandidatReturTunaiTransisi(shiftLamaId), isEmpty);
                expect((await barisRetur(legacy, null)).jurnalId, jurnalAwalA);
                expect(await cetak(legacy, shiftA.id), cetakAwalA);
                final batch = (await legacy.stokRepo.listBatchSummaries(obat.id)).single;
                expect((batch.saldoAktif, batch.saldoKarantina), (3, 1));
              }
              final tutup = await legacy.shiftRepo.tutupShift(
                shiftId: shiftLamaId, aktorId: apj.id, kasFisik: 20000,
              );
              expect((tutup.ekspektasiKas, tutup.shift.kasFisik, tutup.shift.selisihKas),
                  (20000, 20000, 0));
              expect((await legacy.trxRepo.getTransaksiDetail(nota.transaksi.id))
                  ?.returList.single.retur.id, retur.id);
            } finally {
              await legacy.close();
            }

            final relay = await buka('relay-v$versiLama', versiLama, () => clockB);
            try {
              final snapshot = await inisialisasiTempo(sumber: relay);
              final eventSnapshot = snapshot.server._events.singleWhere(
                (e) => e['event_type'] == 'retur_penjualan_created',
              );
              final payloadSnapshot = eventSnapshot['payload'] as Map<String, Object?>;
              expect(payloadSnapshot.containsKey('shift_refund_id'), isFalse);
              for (var putaran = 0; putaran < 3; putaran++) {
                expect((await snapshot.penerima.syncRepo.syncNow()).failedCount, 0);
                expect(await snapshot.penerima.appDb.db.query('retur_tunai_luar_shift'),
                    versiPengirim >= 27 ? [{'retur_id': retur.id}] : isEmpty);
                final notaHasil = await snapshot.penerima.trxRepo.getTransaksiDetail(nota.transaksi.id);
                final returHasil = notaHasil!.returList.single.retur;
                expect((returHasil.id, returHasil.totalNilaiRetur, returHasil.shiftRefundId),
                    (retur.id, 10000, null));
              }
            } finally {
              await relay.close();
            }
          }
          if (versiPengirim == 26) {
            await devB.close();
            devB = await buka('pendamping', AppDatabase.schemaVersion, () => clockB);
            final bukti = await devB.appDb.db.query(
              'audit_apotek',
              where: 'entitas_id = ? AND aksi = ?',
              whereArgs: [retur.id, 'retur_tunai_dicatat_luar_shift'],
            );
            expect(bukti, hasLength(1));
            expect((await devB.syncRepo.syncNow()).failedCount, 0);
          }
        }
      }

      const versiLama = [21, 24, 25];
      final pisah = Platform.isWindows && versiPengirim >= 26;
      final jalur = pisah ? [for (final v in versiLama) [v]] : [versiLama];
      for (final penerima in jalur) {
        final tujuan = pisah ? ' ke v${penerima.single}' : '';
        final nama = 'Retur sinkron tanpa tautan laci: $label$tujuan';
        test(nama, () => ukurRetur(nama, () => ujiRetur(penerima)),
            timeout: Platform.isWindows
                ? const Timeout(Duration(minutes: 2))
                : null);
        if (Platform.isWindows && const {24, 26, 27}.contains(versiPengirim)) {
          test('$nama (ulangan)', () => ukurRetur(nama, () => ujiRetur(penerima)),
              timeout: const Timeout(Duration(minutes: 2)));
        }
      }
    }

    Future<T> ukurSyncV26<T>(Future<T> Function() sinkron) async {
      langsungV26.start();
      try {
        return await sinkron();
      } finally {
        langsungV26.stop();
      }
    }

    Future<void> ujiSengketaV26() async {
      persiapanV26.start();
      final dir = await createDatabaseDirectory('apotek-sengketa-luar-shift-');
      Future<_DeviceEnv> buka(String nama, int versi, DateTime Function() clock) async =>
          _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              '${dir.path}/$nama.db', factory: databaseFactoryFfiNoIsolate, version: versi,
            ),
            clock: clock,
          );
      await devA.close();
      await devB.close();
      devA = await buka('utama', 26, () => clockA);
      devB = await buka('pendamping', 24, () => clockB);
      await pairAandB();
      final apj = await devA.penggunaRepo.buatPengguna(
        nama: 'APJ Sengketa Luar Shift', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'SIPA-SENGKETA-LUAR', sipaKadaluarsa: '2027-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final pendamping = await devA.penggunaRepo.buatPengguna(
        nama: 'Apoteker Lama', peran: PeranPengguna.apotekerPendamping,
        pin: '234567', aktorId: apj.id, nomorSipa: 'SIPA-UJI-LAMA',
        sipaKadaluarsa: '2027-12-31',
      );
      final obat = obatTempo.copyWith(hargaJualDasar: 10000);
      final satuan = tabletTempo.copyWith(hargaJual: 10000);
      await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
      final stok = await devA.stokRepo.catatStokMasuk(
        obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'LOT-SENGKETA-LUAR', tanggalEdInput: '12/2027',
        satuan: satuan, qtyInput: 5, hargaBeliSatuanInput: 4000,
      );
      final shiftA = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
      final nota = await devA.trxRepo.simpanPenjualan(
        items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: 20000,
        shiftId: shiftA.id, petugasId: apj.id,
      );
      await devA.shiftRepo.tutupShift(shiftId: shiftA.id, aktorId: apj.id, kasFisik: 25000);
      persiapanV26.stop();
      await syncBothDirections();
      final shiftB = await devB.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 20000);
      clockA = clockB.add(const Duration(seconds: 20));
      final detail = await devA.trxRepo.catatReturPenjualan(
        transaksiId: nota.transaksi.id, alasanRetur: 'Retur Rp10.000 di luar laci',
        metodeRefund: MetodeBayar.tunai,
        items: [ReturItemRequest(
          transaksiItemId: nota.items.single.item.id, batchId: stok.batch.id, qtyDasar: 1,
        )],
      );
      final retur = detail.returList.single.retur;
      clockB = clockB.add(const Duration(minutes: 1));
      await syncBothDirections();
      await devB.close();
      devB = await buka('pendamping', 26, () => clockB);
      expect((await devB.shiftRepo.kandidatReturTunaiTransisi(shiftB.id)).single.id, retur.id);
      final tutup = await devB.shiftRepo.tutupShift(
        shiftId: shiftB.id, aktorId: apj.id, kasFisik: 20000,
        catatan: 'Kas fisik saat shift ditutup',
        konfirmasiRetur: (
          ditinjau: {retur.id}, dibayarDariLaci: {retur.id},
          alasan: 'Konfirmasi tersimpan sebelum bukti asal pulih',
        ),
      );
      expect((tutup.ekspektasiKas, tutup.shift.kasFisik, tutup.shift.selisihKas),
          (10000, 20000, 10000));
      expect((await ukurSyncV26(devB.syncRepo.syncNow)).failedCount, 0);

      final tanggal = retur.waktuRetur.substring(0, 10);
      Future<BukuKasBaris> barisRetur(_DeviceEnv dev, {String? aktor}) async {
        final buku = await BukuKasRepository(dev.appDb).bukuKas(
          akunKasId: 'akunkas-kas-kecil', tanggalAwal: tanggal,
          tanggalAkhir: tanggal, aktorId: aktor ?? apj.id,
        );
        return buku.baris.where((baris) => baris.tipeSumber == 'retur_penjualan').single;
      }

      Future<List<String>> cetak(_DeviceEnv dev, {SengketaReturTunaiTransisi? sengketa}) async =>
          EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
            ringkasan: await dev.shiftRepo.hitungRingkasanShift(shiftB.id),
            pengaturan: await dev.pengaturanRepo.getPengaturan(),
            sengketaRetur: [?sengketa],
          ).map((baris) => baris.text).toList();
      final cetakAsli = await cetak(devB);
      final jurnalAsli = (await barisRetur(devB)).jurnalId;
      expect((await barisRetur(devB)).shiftId, shiftB.id);
      await devB.close();
      devB = await buka('pendamping', AppDatabase.schemaVersion, () => clockB);

      final index = server._events.indexWhere((e) => e['event_type'] == 'retur_penjualan_created');
      final event = server._events[index];
      final seq = event['server_seq'] as int;
      var halamanBukti = 0;
      server.saatPull = (sinceSeq, limit) {
        if (sinceSeq == seq - 1 && limit == 100) halamanBukti++;
      };
      server._events[index] = {...event, 'event_id': 'id-bukti-berbeda'};
      for (var putaran = 1; putaran <= 2; putaran++) {
        expect((await ukurSyncV26(devB.syncRepo.syncNow)).failedCount, 0);
        expect(await devB.appDb.db.query('retur_tunai_luar_shift'), isEmpty);
        expect(await devB.shiftRepo.sengketaReturTransisi(), isEmpty);
        expect((await barisRetur(devB)).shiftId, shiftB.id);
        expect(halamanBukti, putaran);
        if (putaran == 1) server._events.removeAt(index);
      }
      server._events.insert(index, event);
      expect((await ukurSyncV26(devB.syncRepo.syncNow)).failedCount, 0);
      expect(halamanBukti, 3);
      expect((await devB.shiftRepo.sengketaReturTransisi()).single.perluKeputusan, isTrue);
      await devA.close();
      devA = await buka('utama', 27, () => clockA);
      expect(await devA.appDb.db.query('retur_tunai_luar_shift'), [{'retur_id': retur.id}]);

      Future<void> periksa(_DeviceEnv dev, {required bool diputuskan}) async {
        final kasus = (await dev.shiftRepo.sengketaReturTransisi()).single;
        expect((kasus.buktiLuarShift, kasus.perluKeputusan, kasus.shiftPembayar,
            kasus.keputusanAktif.length), (true, !diputuskan, null, diputuskan ? 1 : 0));
        expect(kasus.shiftTerkait, {shiftB.id});
        final ref = await barisRetur(dev);
        expect((ref.shiftId, ref.kredit, ref.tanggal, ref.tanggalJurnal,
            ref.nomorBuktiSumber, ref.jurnalId),
            (null, 10000, tanggal, tanggal, nota.transaksi.nomorNota, jurnalAsli));
        final serahTerima = await BukuKasRepository(dev.appDb).bukuKasShift(
          akunKasId: 'akunkas-kas-kecil', tanggalAwal: tanggal,
          tanggalAkhir: tanggal, aktorId: apj.id,
        );
        expect((serahTerima.totalKeluar,
            serahTerima.baris.singleWhere((baris) => baris.totalKeluar > 0).shiftId),
            (10000, null));
        final arus = await LaporanRepository(dev.appDb).arusKas(
          tanggalAwal: tanggal, tanggalAkhir: tanggal, aktorId: apj.id,
        );
        expect(arus.baris.where((baris) => !baris.masuk).single.kas, 10000);
        final ringkasan = await dev.shiftRepo.hitungRingkasanShift(shiftB.id);
        expect((ringkasan.totalReturTunai, ringkasan.ekspektasiKas,
            ringkasan.shift.kasFisik, ringkasan.shift.selisihKas), (0, 10000, 20000, 10000));
        expect(await cetak(dev), cetakAsli);
        final cetakTerkini = await cetak(dev, sengketa: kasus);
        expect(cetakTerkini.take(cetakAsli.length), cetakAsli);
        expect(cetakTerkini.last, startsWith(diputuskan
            ? 'Sengketa retur telah ditinjau' : 'Sengketa retur setelah sinkronisasi'));
        final notaTerkini = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
        expect(notaTerkini.returList.single.retur.id, retur.id);
        final batch = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
        expect((batch.saldoAktif, batch.saldoKarantina), (3, 1));
        final audit = await dev.penggunaRepo.listAuditLogs();
        expect(audit.where((baris) => baris.aksi == 'konfirmasi_retur_tunai_transisi'), hasLength(1));
        final keputusan = audit.where((baris) =>
            baris.aksi == 'putus_sengketa_retur_tunai' && baris.aktorId == apj.id);
        expect(keputusan, hasLength(diputuskan ? 1 : 0));
        if (diputuskan) {
          expect(keputusan.single.aktorId, apj.id);
          final bukti = jsonDecode(keputusan.single.detailJson!) as Map;
          expect(bukti, containsPair('shift_pembayar_id', null));
          expect(bukti, containsPair('bukti_luar_shift', true));
          expect(bukti, containsPair('alasan', 'Bukti kas keluar di luar laci'));
        }
      }

      for (var putaran = 0; putaran < 3; putaran++) {
        await syncBothDirections();
        await periksa(devA, diputuskan: false);
        await periksa(devB, diputuskan: false);
      }
      expect(halamanBukti, 3);

      // Bentuk audit dari versi lama dikirim melalui outbox dan API sinkronisasi biasa.
      final putusanLama = <String>[];
      for (final selisih in [3, -3]) {
        await devA.appDb.db.transaction((txn) async {
          final audit = (await insertAuditApotekInTxn(
            txn, now: clockA.add(Duration(days: selisih)),
            aksi: 'putus_sengketa_retur_tunai', entitas: 'retur_penjualan',
            entitasId: retur.id, aktor: pendamping,
            detail: {
              'shift_pembayar_id': shiftB.id, 'shift_bukti_sinkron_id': null,
              'bukti_luar_shift': true, 'menggantikan': putusanLama.toList(),
              'alasan': 'Putusan dari versi lama',
            },
          ))!;
          putusanLama.add(audit.id);
        });
      }
      expect((await devA.shiftRepo.sengketaReturTransisi()).single.keputusanAktif,
          {putusanLama.last});
      expect((await ukurSyncV26(devA.syncRepo.syncNow)).failedCount, 0);
      expect((await ukurSyncV26(devB.syncRepo.syncNow)).failedCount, 0);
      await periksa(devB, diputuskan: false);
      expect(await devB.appDb.db.query(
        'audit_apotek', where: "aksi = 'putus_sengketa_retur_tunai'",
      ), hasLength(2));
      expect(await devB.appDb.db.query('putusan_sengketa_diterima'), isEmpty);

      await devA.close();
      devA = await buka('utama', AppDatabase.schemaVersion, () => clockA);
      expect(await devA.appDb.db.query('putusan_sengketa_diterima'),
          [{'audit_id': putusanLama.last, 'historis': 1, 'penerbit_lokal': 0}]);
      expect((await barisRetur(devA)).shiftId, shiftB.id);
      expect((await barisRetur(devB)).shiftId, isNull);
      await devA.appDb.db.transaction((txn) async {
        final audit = (await txn.query(
          'audit_apotek', where: 'id = ?', whereArgs: [putusanLama.last],
        )).single;
        await enqueueOutboxEvent(
          txn, aggregateType: 'audit_apotek', aggregateId: 'klaim-apj',
          eventType: 'audit_apotek_recorded', now: clockA,
          payload: {'audit_apotek': {...audit, 'id': 'klaim-apj', 'aktor_peran': 'apj'}},
        );
      });
      expect((await ukurSyncV26(devA.syncRepo.syncNow)).failedCount, 0);
      expect((await ukurSyncV26(devB.syncRepo.syncNow)).failedCount, 0);
      await periksa(devB, diputuskan: false);
      expect(await devB.appDb.db.query(
        'audit_apotek', where: "id = 'klaim-apj'",
      ), hasLength(1));
      expect(await devB.appDb.db.query('putusan_sengketa_diterima'), isEmpty);
      final sengketa = (await devB.shiftRepo.sengketaReturTransisi()).single;
      await expectLater(devB.shiftRepo.putusSengketaReturTunai(
        sengketa: sengketa, shiftPembayarId: shiftA.id, aktorId: apj.id, pin: '123456',
        alasan: 'Shift ini tidak terkait',
      ), throwsA(isA<DomainValidationException>()));
      await devB.shiftRepo.putusSengketaReturTunai(
        sengketa: sengketa, shiftPembayarId: null, aktorId: apj.id, pin: '123456',
        alasan: 'Bukti kas keluar di luar laci',
      );
      await periksa(devB, diputuskan: true);
      for (var putaran = 0; putaran < 3; putaran++) {
        await syncBothDirections();
        await periksa(devA, diputuskan: true);
        await periksa(devB, diputuskan: true);
      }

      final lama = (await devB.shiftRepo.sengketaReturTransisi()).single;
      await devB.shiftRepo.putusSengketaReturTunai(
        sengketa: lama, shiftPembayarId: shiftB.id, aktorId: apj.id, pin: '123456',
        alasan: 'APJ meninjau ulang bukti dan menetapkan laci B',
      );
      final ditetapkan = (await devB.shiftRepo.sengketaReturTransisi()).single;
      final apjBaru = await devB.penggunaRepo.buatPengguna(
        nama: 'APJ Pengganti Uji', peran: PeranPengguna.apj, pin: '456789',
        aktorId: apj.id, nomorSipa: 'SIPA-PENGGANTI-UJI', sipaKadaluarsa: '2027-12-31',
      );
      await devB.penggunaRepo.ubahPengguna(
        penggunaId: apj.id, isAktif: false, aktorId: apjBaru.id,
      );
      await syncBothDirections();
      expect((await barisRetur(devB, aktor: apjBaru.id)).shiftId, shiftB.id);
      expect(ditetapkan.keputusanAktif, hasLength(1));
      expect(ditetapkan.keputusanAktif, isNot(lama.keputusanAktif));
      Map<String, Object?> payloadJurnal(_LocalSyncTestServer tujuan) {
        final event = tujuan._events.singleWhere((e) =>
            e['event_type'] == 'jurnal_posted' && e['aggregate_id'] == jurnalAsli);
        return Map<String, Object?>.from(event['payload'] as Map);
      }
      final jurnalReturAsli = payloadJurnal(server);

      final serverAwal = _LocalSyncTestServer();
      await serverAwal.start();
      tutupV26.add(serverAwal.stop);
      await devB.syncRepo.bootstrapAsPrimary(
        serverUrl: serverAwal.baseUrl, bootstrapSecret: serverAwal.bootstrapSecret,
        deviceName: 'Pembuat data awal uji',
      );
      expect(await devB.syncRepo.enqueueInitialSnapshot(), greaterThan(0));
      expect((await ukurSyncV26(devB.syncRepo.syncNow)).failedCount, 0);
      final buktiServerAwal = serverAwal._events.singleWhere((e) =>
          (e['payload'] as Map).containsKey('penerimaan_putusan_apj_v1'));
      for (var putaran = 0; putaran < 3; putaran++) {
        expect(await devB.syncRepo.enqueueInitialSnapshot(), 0);
        expect((await ukurSyncV26(devB.syncRepo.syncNow)).pushedCount, 0);
      }
      expect(payloadJurnal(serverAwal), jurnalReturAsli);
      final jumlahServerAwal = serverAwal._events.length;

      for (final (sumber, penerbitAsli) in [(devB, true), (devA, false)]) {
        final serverPulih = _LocalSyncTestServer();
        await serverPulih.start();
        tutupV26.add(serverPulih.stop);
        await sumber.syncRepo.bootstrapAsPrimary(
          serverUrl: serverPulih.baseUrl, bootstrapSecret: serverPulih.bootstrapSecret,
          deviceName: 'Pembuat data awal uji',
        );
        expect(await sumber.syncRepo.enqueueInitialSnapshot(), greaterThan(0));
        expect((await ukurSyncV26(sumber.syncRepo.syncNow)).failedCount, 0);
        expect(serverPulih._events.every((e) => (e['event_id'] as String).startsWith('init-')),
            isTrue);
        for (var putaran = 0; putaran < 3; putaran++) {
          expect(await sumber.syncRepo.enqueueInitialSnapshot(), 0);
          expect((await ukurSyncV26(sumber.syncRepo.syncNow)).pushedCount, 0);
        }
        expect(serverAwal._events, hasLength(jumlahServerAwal));
        final denganBukti = serverPulih._events.indexWhere((e) =>
            (e['payload'] as Map).containsKey('penerimaan_putusan_apj_v1'));
        if (penerbitAsli) {
          expect(denganBukti, greaterThanOrEqualTo(0));
          expect(serverPulih._events[denganBukti]['aggregate_id'], ditetapkan.keputusanAktif.single);
          expect(serverPulih._events[denganBukti]['event_id'], buktiServerAwal['event_id']);
          expect(serverPulih._events.where((e) => e['event_id'] == buktiServerAwal['event_id']), hasLength(1));
        } else {
          expect(denganBukti, -1);
        }
        expect(payloadJurnal(serverPulih), jurnalReturAsli);
        for (final kondisi in penerbitAsli ? ['sah', 'hilang', 'berbeda'] : ['perantara']) {
          if (denganBukti >= 0 && kondisi != 'sah') {
            final event = serverPulih._events[denganBukti];
            final payload = Map<String, Object?>.from(event['payload'] as Map);
            if (kondisi == 'hilang') {
              payload.remove('penerimaan_putusan_apj_v1');
            } else {
              payload['penerimaan_putusan_apj_v1'] = 'sidik-putusan-lain';
            }
            serverPulih._events[denganBukti] = {...event, 'payload': payload};
          }
          final pulih = await buka('pulih-$kondisi', AppDatabase.schemaVersion, () => clockB);
          tutupV26.add(pulih.close);
          final pairing = await sumber.syncRepo.createPairingCode();
          await pulih.syncRepo.claimAsCompanion(
            serverUrl: serverPulih.baseUrl, pairingCode: pairing.pairingCode,
            deviceName: 'HP kosong $kondisi',
          );
          for (var putaran = 0; putaran < 3; putaran++) {
            expect((await ukurSyncV26(pulih.syncRepo.syncNow)).failedCount, 0);
            final pulihKasus = (await pulih.shiftRepo.sengketaReturTransisi()).single;
            expect(pulihKasus.keputusanAktif, kondisi == 'sah' ? ditetapkan.keputusanAktif : isEmpty);
            expect(pulihKasus.perluKeputusan, kondisi != 'sah');
            expect((await pulih.penggunaRepo.getPenggunaById(apj.id))!.isAktif, isFalse);
            final shift = await pulih.shiftRepo.hitungRingkasanShift(shiftB.id);
            expect(shift.totalReturTunai, kondisi == 'sah' ? 10000 : 0);
            expect(await cetak(pulih), cetakAsli);
            final ref = await barisRetur(pulih, aktor: apjBaru.id);
            expect((ref.shiftId, ref.kredit, ref.jurnalId, ref.tanggal, ref.nomorBuktiSumber),
                (kondisi == 'sah' ? shiftB.id : null, 10000, jurnalAsli, tanggal, nota.transaksi.nomorNota));
          }
        }
      }
    }
    const sengketaV26 = 'Bukti Luar Shift yang pulih membuka sengketa atas konfirmasi v26';
    test(sengketaV26, () async {
      persiapanV26.reset();
      langsungV26.reset();
      penutupanV26.reset();
      tutupV26.clear();
      // Daftarkan sebelum ukurRetur agar penantian skenario dijalankan lebih dulu (LIFO).
      addTearDown(() async {
        penutupanV26.start();
        for (final tutup in tutupV26.reversed) {
          await tutup();
        }
      });
      await ukurRetur(sengketaV26, ujiSengketaV26);
    }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 3)) : null);

    for (final (label, dipilih, buktiShiftSama) in [
      ('konfirmasi lalu bukti shift yang sama', true, true),
      ('konfirmasi lalu bukti shift berbeda', true, false),
      ('konfirmasi nihil lalu bukti shift yang sama', false, true),
    ]) {
      test('Tutup shift setelah migrasi dengan retur lama: $label', () async {
        final dir = await createDatabaseDirectory('apotek-transisi-shift-');
        final path = '${dir.path}/utama.db';
        await devA.close();
        devA = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(
            path, factory: databaseFactoryFfiNoIsolate, version: 21,
          ),
          clock: () => clockA,
        );
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Transisi Shift Uji',
          peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-TRANSISI-LACI',
          sipaKadaluarsa: '2027-12-31',
          pin: '123456',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final lama = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
        await devA.shiftRepo.tutupShift(shiftId: lama.id, aktorId: apj.id, kasFisik: 5000);
        final shift = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 20000);
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        final stok = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'LOT-TRANSISI-LACI',
          tanggalEdInput: '12/2027',
          satuan: satuan,
          qtyInput: 5,
          hargaBeliSatuanInput: 4000,
        );
        final nota = await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 2)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
          shiftId: shift.id,
          petugasId: apj.id,
        );
        final detail = await devA.trxRepo.catatReturPenjualan(
          transaksiId: nota.transaksi.id,
          alasanRetur: 'Retur satu unit',
          metodeRefund: MetodeBayar.tunai,
          items: [
            ReturItemRequest(
              transaksiItemId: nota.items.single.item.id,
              batchId: stok.batch.id,
              qtyDasar: 1,
            ),
          ],
        );
        final retur = detail.returList.single.retur;
        expect(retur.shiftRefundId, isNull);
        await syncBothDirections();
        await devA.close();
        devA = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate),
          clock: () => clockA,
        );
        final kandidat = await devA.shiftRepo.kandidatReturTunaiTransisi(shift.id);
        expect(await devA.shiftRepo.kandidatReturTunaiTransisi(lama.id), isEmpty);
        expect(kandidat.single.id, retur.id);
        expect(kandidat.single.nominal, 10000);
        expect(kandidat.single.nomorNota, nota.transaksi.nomorNota);
        final kasFisik = dipilih ? 30000 : 40000;
        await expectLater(
          devA.shiftRepo.tutupShift(shiftId: shift.id, aktorId: apj.id, kasFisik: kasFisik),
          throwsA(isA<DomainValidationException>()),
        );
        expect((await devA.shiftRepo.getShiftById(shift.id))!.waktuTutup, isNull);
        await devA.shiftRepo.tutupShift(
          shiftId: shift.id,
          aktorId: apj.id,
          kasFisik: kasFisik,
          konfirmasiRetur: (
            ditinjau: {retur.id},
            dibayarDariLaci: dipilih ? {retur.id} : <String>{},
            alasan: 'Cocokkan nota retur uji dengan bukti pembayaran',
          ),
        );
        final shiftTerbukti = buktiShiftSama
            ? shift
            : await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 20000);
        await syncBothDirections();
        final awal = server._events.singleWhere(
          (e) => e['event_type'] == 'retur_penjualan_created',
        );
        server.injectRawEvent(
          eventId: 'bukti-laci-transisi-lanjutan',
          sourceDeviceId: 'perangkat-uji-tambahan',
          aggregateType: awal['aggregate_type'] as String,
          aggregateId: awal['aggregate_id'] as String,
          eventType: 'retur_penjualan_created',
          hlcTimestamp: awal['hlc_timestamp'] as String,
          payload: {
            ...awal['payload'] as Map<String, Object?>,
            'shift_refund_id': shiftTerbukti.id,
          },
        );
        for (var putaran = 0; putaran < 3; putaran++) {
          await syncBothDirections();
          for (final dev in [devA, devB]) {
            final tertutup = await dev.shiftRepo.hitungRingkasanShift(shift.id);
            expect(tertutup.ekspektasiKas, kasFisik);
            expect(tertutup.shift.kasFisik, kasFisik);
            expect(tertutup.shift.selisihKas, 0);
            expect(tertutup.totalReturTunai, dipilih && buktiShiftSama ? 10000 : 0);
            if (!buktiShiftSama) {
              final shiftLain = await dev.shiftRepo.hitungRingkasanShift(shiftTerbukti.id);
              expect(shiftLain.totalReturTunai, 0);
              expect(shiftLain.ekspektasiKas, 20000);
            }
            final pengaturan = await dev.pengaturanRepo.getPengaturan();
            final sejarah = await dev.shiftRepo.hitungRingkasanShift(lama.id);
            final cetak = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: sejarah, pengaturan: pengaturan,
            ).map((line) => line.text);
            expect(cetak, contains('Ekspektasi Kas    : Rp 5.000'));
            final konflik = await dev.shiftRepo.sengketaReturTransisi();
            expect(
              konflik.any((item) => item.shiftTerkait.contains(shift.id)),
              !dipilih || !buktiShiftSama,
            );
            if (konflik.isNotEmpty) {
              expect(konflik.single.perluKeputusan, isTrue);
              expect(konflik.single.shiftPembayar, isNull);
            }
            final audit = (await dev.penggunaRepo.listAuditLogs()).singleWhere(
              (entry) => entry.aksi == 'konfirmasi_retur_tunai_transisi',
            );
            expect(audit.aktorId, apj.id);
            expect(audit.entitasId, shift.id);
            final keputusan = jsonDecode(audit.detailJson!) as Map<String, dynamic>;
            expect(keputusan['nominal_dari_laci'], dipilih ? 10000 : 0);
            expect(keputusan['alasan'], contains('bukti pembayaran'));
            final bukti = (keputusan['bukti'] as List).single as Map<String, dynamic>;
            expect(bukti['nomor_retur'], retur.nomorRetur);
            expect(bukti['dibayar_dari_laci'], dipilih);
            final riwayat = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
            expect(riwayat.returList.single.retur.shiftRefundId, shiftTerbukti.id);
            final batch = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
            expect((batch.saldoAktif, batch.saldoKarantina), (3, 1));
          }
        }

        if (!buktiShiftSama) {
          await devA.shiftRepo.putusSengketaReturTunai(
            sengketa: (await devA.shiftRepo.sengketaReturTransisi()).single,
            shiftPembayarId: shift.id,
            aktorId: apj.id,
            pin: '123456',
            alasan: 'Bukti kas keluar UJI-43 menunjukkan laci shift semula',
          );
          for (var putaran = 0; putaran < 3; putaran++) {
            await syncBothDirections();
            for (final dev in [devA, devB]) {
              final riwayat = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
              expect(riwayat.returList.single.retur.shiftRefundId, shiftTerbukti.id);
              final asal = await dev.shiftRepo.hitungRingkasanShift(shift.id);
              final lain = await dev.shiftRepo.hitungRingkasanShift(shiftTerbukti.id);
              expect((asal.totalReturTunai, lain.totalReturTunai), (10000, 0));
              expect((asal.ekspektasiKas, asal.shift.kasFisik, asal.shift.selisihKas),
                  (kasFisik, kasFisik, 0));
              const tanggal = '2026-12-06';
              final serahTerima = await BukuKasRepository(dev.appDb).bukuKasShift(
                akunKasId: 'akunkas-kas-kecil',
                tanggalAwal: tanggal,
                tanggalAkhir: tanggal,
                aktorId: apj.id,
              );
              final keluar = serahTerima.baris.singleWhere((baris) => baris.totalKeluar > 0);
              expect((keluar.shiftId, serahTerima.totalKeluar), (shift.id, 10000));
            }
          }
        }
      });
    }

    for (final utamaKirimDulu in [true, false]) {
      test('Dua shift offline mengklaim retur lama yang sama: utama dulu $utamaKirimDulu', () async {
        final dir = await createDatabaseDirectory('apotek-sengketa-retur-');
        Future<_DeviceEnv> buka(String nama, int versi, DateTime Function() clock) async =>
            _DeviceEnv(
              appDb: await AppDatabase.openAtPath(
                '${dir.path}/$nama.db', factory: databaseFactoryFfiNoIsolate,
                version: versi,
              ),
              clock: clock,
            );
        await devA.close();
        await devB.close();
        devA = await buka('utama', 21, () => clockA);
        devB = await buka('pendamping', 21, () => clockB);
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Sengketa Uji', peran: PeranPengguna.apj, pin: '123456',
          nomorSipa: 'SIPA-SENGKETA-LACI', sipaKadaluarsa: '2027-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final kasir = await devA.penggunaRepo.buatPengguna(
          nama: 'Kasir Sengketa Uji', peran: PeranPengguna.kasir, pin: '654321',
          aktorId: apj.id, pinIterationsOverride: PinHasher.minIterations,
        );
        final pendamping = await devA.penggunaRepo.buatPengguna(
          nama: 'Apoteker Pendamping Uji', peran: PeranPengguna.apotekerPendamping,
          pin: '234567', aktorId: apj.id, nomorSipa: 'SIPA-PENDAMPING-UJI',
          sipaKadaluarsa: '2027-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        final stok = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'LOT-SENGKETA-LACI', tanggalEdInput: '12/2027',
          satuan: satuan, qtyInput: 10, hargaBeliSatuanInput: 4000,
        );
        await syncBothDirections();
        final shiftA = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 20000);
        final shiftB = await devB.shiftRepo.bukaShift(penggunaId: kasir.id, modalAwal: 20000);
        clockA = clockB;
        Future<TransaksiDetail> jual(_DeviceEnv dev, ShiftKasir shift, Pengguna user) =>
            dev.trxRepo.simpanPenjualan(
              items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 2)],
              infoFarmasi: const InfoFarmasiInput(),
              metodeBayar: MetodeBayar.tunai,
              nominalDiterima: 20000, shiftId: shift.id, petugasId: user.id,
            );
        final nota = await jual(devA, shiftA, apj);
        await jual(devB, shiftB, kasir);
        final detail = await devA.trxRepo.catatReturPenjualan(
          transaksiId: nota.transaksi.id, alasanRetur: 'Retur satu unit',
          metodeRefund: MetodeBayar.tunai,
          items: [
            ReturItemRequest(
              transaksiItemId: nota.items.single.item.id, batchId: stok.batch.id,
              qtyDasar: 1,
            ),
          ],
        );
        final retur = detail.returList.single.retur;
        if (utamaKirimDulu) await syncBothDirections();
        await devA.close();
        await devB.close();
        devA = await buka('utama', AppDatabase.schemaVersion, () => clockA);
        devB = await buka('pendamping', AppDatabase.schemaVersion, () => clockB);
        if (!utamaKirimDulu) {
          expect(await devB.appDb.db.query('shift_retur_transisi'), isEmpty);
          await syncBothDirections();
        }

        for (final (dev, shift, petugas) in [(devA, shiftA, apj), (devB, shiftB, kasir)]) {
          expect((await dev.shiftRepo.hitungRingkasanShift(shift.id)).ekspektasiKas, 40000);
          final kandidat = await dev.shiftRepo.kandidatReturTunaiTransisi(shift.id);
          expect(kandidat.single.id, retur.id);
          final tutup = await dev.shiftRepo.tutupShift(
            shiftId: shift.id, aktorId: petugas.id, kasFisik: 30000,
            konfirmasiRetur: (
              ditinjau: {retur.id}, dibayarDariLaci: {retur.id},
              alasan: 'Bukti retur uji diklaim oleh shift ini',
            ),
          );
          expect(tutup.totalReturTunai, 10000);
          expect(await dev.shiftRepo.sengketaReturTransisi(), isEmpty);
        }

        final jurnalAwal = <_DeviceEnv, String>{};
        Future<void> periksaBukuKas(_DeviceEnv dev, String? shiftPembayar) async {
          final bukuKas = BukuKasRepository(dev.appDb);
          const tanggal = '2026-12-06';
          final buku = await bukuKas.bukuKas(
            akunKasId: 'akunkas-kas-kecil',
            tanggalAwal: tanggal,
            tanggalAkhir: tanggal,
            aktorId: apj.id,
          );
          final ref = buku.baris.singleWhere((baris) => baris.tipeSumber == 'retur_penjualan');
          expect((ref.shiftId, ref.kredit, ref.nomorBuktiSumber),
              (shiftPembayar, 10000, nota.transaksi.nomorNota));
          expect((ref.tanggal, ref.tanggalJurnal), (tanggal, tanggal));
          expect(ref.jurnalId, jurnalAwal.putIfAbsent(dev, () => ref.jurnalId));
          expect((buku.totalDebit, buku.totalKredit, buku.saldoAkhir), (40000, 10000, 30000));

          final serahTerima = await bukuKas.bukuKasShift(
            akunKasId: 'akunkas-kas-kecil',
            tanggalAwal: tanggal,
            tanggalAkhir: tanggal,
            aktorId: apj.id,
          );
          final keluar = serahTerima.baris.singleWhere((baris) => baris.totalKeluar > 0);
          expect((keluar.shiftId, keluar.isLuarShift, keluar.totalKeluar),
              (shiftPembayar, shiftPembayar == null, 10000));
          expect((serahTerima.totalMasuk, serahTerima.totalKeluar, serahTerima.saldoAkhir),
              (buku.totalDebit, buku.totalKredit, buku.saldoAkhir));
        }

        final urutan = utamaKirimDulu ? [devA, devB] : [devB, devA];
        for (var putaran = 0; putaran < 3; putaran++) {
          for (final dev in [...urutan, urutan.first]) {
            await dev.syncRepo.syncNow();
          }
          for (final dev in [devA, devB]) {
            final sengketa = await dev.shiftRepo.sengketaReturTransisi();
            expect(sengketa.single.nomorRetur, retur.nomorRetur);
            expect(sengketa.single.nomorNota, nota.transaksi.nomorNota);
            expect(sengketa.single.nominal, 10000);
            expect(sengketa.single.shiftTerkait, {shiftA.id, shiftB.id});
            expect(sengketa.single.shiftPembayar, isNull);
            await periksaBukuKas(dev, null);
            for (final shift in [shiftA, shiftB]) {
              final closed = await dev.shiftRepo.hitungRingkasanShift(shift.id);
              expect(closed.totalReturTunai, 0);
              expect((closed.ekspektasiKas, closed.shift.kasFisik, closed.shift.selisihKas),
                  (30000, 30000, 0));
              final cetak = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
                ringkasan: closed,
                pengaturan: await dev.pengaturanRepo.getPengaturan(),
                sengketaRetur: sengketa,
              ).map((line) => line.text);
              expect(cetak, contains('Ekspektasi Kas    : Rp 30.000'));
              expect(cetak.any((line) => line.contains('Sengketa retur setelah sinkronisasi')), isTrue);
            }
            final audits = (await dev.penggunaRepo.listAuditLogs()).where(
              (entry) => entry.aksi == 'konfirmasi_retur_tunai_transisi',
            );
            expect(audits.map((entry) => entry.aktorId).toSet(), {apj.id, kasir.id});
            final terima = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
            expect(terima.returList.single.retur.shiftRefundId, isNull);
          }
        }
        Future<void> putus(
          _DeviceEnv dev,
          String shiftId, {
          Pengguna? pemeriksa,
          String pin = '123456',
          SengketaReturTunaiTransisi? bukti,
        }) async {
          await dev.shiftRepo.putusSengketaReturTunai(
            sengketa: bukti ?? (await dev.shiftRepo.sengketaReturTransisi()).single,
            shiftPembayarId: shiftId,
            aktorId: (pemeriksa ?? apj).id,
            pin: pin,
            alasan: 'Bukti kas keluar UJI-42 dicocokkan dengan nota retur',
          );
        }

        final awal = (await devA.shiftRepo.sengketaReturTransisi()).single;
        expect(awal.perluKeputusan, isTrue);
        for (final (aktor, pin) in [(kasir, '654321'), (pendamping, '234567')]) {
          await expectLater(
            putus(devB, shiftB.id, pemeriksa: aktor, pin: pin),
            throwsA(isA<AuthorizationException>().having(
              (error) => error.message, 'izin', contains('Memutus sengketa retur tunai'),
            )),
          );
        }
        await expectLater(
          putus(devB, shiftB.id, pin: '654320'),
          throwsA(isA<DomainValidationException>()),
        );
        expect(await devB.appDb.db.query(
          'audit_apotek', where: "aksi = 'putus_sengketa_retur_tunai'",
        ), isEmpty);
        await putus(urutan.first, shiftB.id);
        await periksaBukuKas(urutan.first, shiftB.id);
        await periksaBukuKas(urutan.last, null);
        await expectLater(
          putus(urutan.first, shiftA.id, bukti: awal),
          throwsA(isA<DomainValidationException>()),
        );

        if (utamaKirimDulu) {
          await putus(urutan.last, shiftA.id);
          await syncBothDirections();
          for (final dev in urutan) {
            final bentrok = (await dev.shiftRepo.sengketaReturTransisi()).single;
            expect(bentrok.perluKeputusan, isTrue);
            expect(bentrok.keputusanAktif, hasLength(2));
            expect(bentrok.shiftPembayar, isNull);
            await periksaBukuKas(dev, null);
            for (final shift in [shiftA, shiftB]) {
              expect((await dev.shiftRepo.hitungRingkasanShift(shift.id)).totalReturTunai, 0);
            }
          }
          await putus(urutan.last, shiftB.id);
        }

        for (var putaran = 0; putaran < 3; putaran++) {
          for (final dev in [...urutan, urutan.first]) {
            await dev.syncRepo.syncNow();
          }
          for (final dev in urutan) {
            final sengketa = await dev.shiftRepo.sengketaReturTransisi();
            final selesai = sengketa.single;
            expect(selesai.perluKeputusan, isFalse);
            expect(selesai.shiftPembayar, shiftB.id);
            await periksaBukuKas(dev, shiftB.id);
            expect(selesai.shiftBuktiSinkron, isNull);
            expect(selesai.keputusanAktif, hasLength(1));
            expect(selesai.shiftTerkait, {shiftA.id, shiftB.id});
            for (final (shift, nominal) in [(shiftA, 0), (shiftB, 10000)]) {
              final closed = await dev.shiftRepo.hitungRingkasanShift(shift.id);
              expect(closed.totalReturTunai, nominal);
              expect((closed.ekspektasiKas, closed.shift.kasFisik, closed.shift.selisihKas),
                  (30000, 30000, 0));
              final cetak = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
                ringkasan: closed,
                pengaturan: await dev.pengaturanRepo.getPengaturan(),
                sengketaRetur: sengketa,
              ).map((line) => line.text);
              expect(cetak, contains('Ekspektasi Kas    : Rp 30.000'));
              expect(cetak.any((line) => line.contains('Sengketa retur telah ditinjau')), isTrue);
            }
            final logs = await dev.penggunaRepo.listAuditLogs();
            expect(logs.where((entry) => entry.aksi == 'konfirmasi_retur_tunai_transisi'),
                hasLength(2));
            final keputusan = logs.where((entry) => entry.aksi == 'putus_sengketa_retur_tunai');
            expect(keputusan, hasLength(utamaKirimDulu ? 3 : 1));
            final aktif = keputusan.singleWhere((entry) => selesai.keputusanAktif.contains(entry.id));
            expect(aktif.aktorId, apj.id);
            expect(aktif.entitasId, retur.id);
            final detail = jsonDecode(aktif.detailJson!) as Map<String, dynamic>;
            expect(detail['shift_pembayar_id'], shiftB.id);
            expect(detail['alasan'], contains('UJI-42'));
            expect(detail['nominal'], 10000);
            expect(detail['menggantikan'], hasLength(utamaKirimDulu ? 2 : 0));
            final terima = (await dev.trxRepo.getTransaksiDetail(nota.transaksi.id))!;
            expect(terima.returList.single.retur.shiftRefundId, isNull);
          }
        }
      });
    }

    for (final (label, aDulu, bentrok, bank, voidLunas) in [
      ('setoran laci, tutup shift, dan retur pelanggan', true, false, false, false),
      ('setoran bank dan tutup shift', true, false, true, false),
      ('void setelah setoran lunas', true, false, false, true),
      ('A dikirim dulu', true, true, false, false),
      ('B dikirim dulu', false, true, false, false),
    ]) {
      test('Konsinyasi lintas dua SQLite: $label', () async {
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Konsinyasi Uji', peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-KONSINYASI-UJI', sipaKadaluarsa: '2027-12-31',
          pin: '123456', pinIterationsOverride: PinHasher.minIterations,
        );
        Future<AksesLaporan> verifikasi(_DeviceEnv dev) =>
            dev.penggunaRepo.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
        final aksesA = await verifikasi(devA);
        final repoA = KonsinyasiRepository(devA.appDb, clock: devA.clock);
        final repoB = KonsinyasiRepository(devB.appDb, clock: devB.clock);
        const supplierId = 'penitip-uji';
        await devA.supplierRepo.saveSupplier(Supplier(
          id: supplierId, kodeSupplier: 'TITIPAN-UJI', namaSupplier: 'Penitip Contoh',
          jenisPemasok: JenisPemasok.nonPbfLainnya,
          createdAt: clockA.toIso8601String(), updatedAt: clockA.toIso8601String(),
        ));
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);

        final dbA = devA.appDb.db;
        final penerimaan = await repoA.terima(
          akses: aksesA, supplierId: supplierId, obatId: obat.id,
          satuanId: satuan.id, qty: 10, nomorBatch: 'LOT-SAMA', ed: '12/2027',
          setoranSatuanDasar: 7000, bukti: 'TERIMA-UJI',
        );
        final awal = await repoA.ringkasan(supplierId, aksesA);
        expect(awal.batch.single['aktif'], 10);
        expect(awal.nilaiTerjual, 0);
        expect(await dbA.query('pembelian'), isEmpty);
        expect(await dbA.query('jurnal'), isEmpty);
        final laporan = LaporanRepository(devA.appDb);
        Future<int> nilaiPersediaan() async {
          final data = await laporan.diagnostikSubledger(
            tanggal: '2026-12-06', ambangPersen: 2, aktorId: apj.id,
          );
          return data.baris.singleWhere((r) => r.nama.startsWith('Persediaan')).nilaiSubledger;
        }
        expect(await nilaiPersediaan(), 0);

        clockA = clockA.add(const Duration(seconds: 10));
        final milik = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'LOT-SAMA', tanggalEdInput: '12/2027',
          satuan: satuan, qtyInput: 3, hargaBeliSatuanInput: 4000,
        );
        expect(milik.batch.id, isNot(penerimaan));
        expect(await nilaiPersediaan(), 12000);

        final shift = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
        Future<TransaksiDetail> jual(int qty) =>
            devA.trxRepo.simpanPenjualan(
              items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: qty)],
              infoFarmasi: const InfoFarmasiInput(),
              metodeBayar: MetodeBayar.tunai, nominalDiterima: 10000 * qty,
              shiftId: shift.id, petugasId: apj.id,
            );

        Future<void> voidTitipan(TransaksiDetail transaksi) async {
          await devA.trxRepo.batalkanTransaksi(
            transaksiId: transaksi.transaksi.id,
            alasanBatal: 'Void barang titipan belum keluar.',
            konfirmasiFisikBelumKeluar: true,
          );
        }

        final notaVoidAwal = bentrok ? null : await jual(1);
        if (notaVoidAwal != null) {
          expect((await repoA.ringkasan(supplierId, aksesA)).nilaiTerjual, 7000);
          await voidTitipan(notaVoidAwal);
          final hasil = await repoA.ringkasan(supplierId, aksesA);
          expect(hasil.nilaiTerjual, 0);
          expect(hasil.totalSetor, 0);
          expect(hasil.batch.single['aktif'], 10);
        }

        final nota = await jual(3);
        expect(nota.transaksi.totalBayar, 30000);
        expect(nota.items.single.batches.single.batchId, penerimaan);
        expect(nota.items.single.batches.single.setoranSatuanDasar, 7000);
        final terjual = await repoA.ringkasan(supplierId, aksesA);
        expect(terjual.batch.single['aktif'], 7);
        expect(terjual.batch.single['terjual'], 3);
        expect(terjual.nilaiTerjual, 21000);
        await syncBothDirections();
        final aksesB = await verifikasi(devB);
        expect((await repoB.ringkasan(supplierId, aksesB)).nilaiTerjual, 21000);

        final shiftB = await devB.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
        final setorA = await repoA.setor(
          akses: aksesA, supplierId: supplierId, nominal: 10000,
          bukti: 'SETOR-A', lewatBank: bank,
        );
        final sesudahA = await repoA.ringkasan(supplierId, aksesA);
        expect(sesudahA.nilaiTerjual - sesudahA.totalSetor, 11000);
        final notaVoidSebagian = voidLunas ? await jual(1) : null;
        if (notaVoidSebagian != null) {
          await voidTitipan(notaVoidSebagian);
          final hasil = await repoA.ringkasan(supplierId, aksesA);
          expect(hasil.nilaiTerjual - hasil.totalSetor, 11000);
          expect(hasil.batch.single['aktif'], 7);
        }
        final setorB = await (bentrok ? repoB : repoA).setor(
          akses: bentrok ? aksesB : aksesA,
          supplierId: supplierId, nominal: 11000,
          bukti: 'SETOR-B', lewatBank: bank,
        );
        if (!bentrok) {
          final lunas = await repoA.ringkasan(supplierId, aksesA);
          expect(lunas.nilaiTerjual - lunas.totalSetor, 0);
          if (!voidLunas) {
            final kasFisik = bank ? 30000 : 9000;
            final tutup = await devA.shiftRepo.tutupShift(
              shiftId: shift.id, aktorId: apj.id, kasFisik: kasFisik,
            );
            expect(tutup.ekspektasiKas, kasFisik);
            expect(tutup.shift.kasFisik, kasFisik);
            expect(tutup.shift.selisihKas, 0);

            final pengaturan = await devA.pengaturanRepo.getPengaturan();
            final lines = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: tutup,
              pengaturan: pengaturan,
            ).map((line) => line.text).toList();
            final setoran = lines.where((line) => line.startsWith('Setoran titipan dari laci'));
            expect(setoran, bank ? isEmpty : ['Setoran titipan dari laci: Rp 21.000']);
            expect(lines, contains('Ekspektasi Kas    : ${formatRupiah(kasFisik)}'));
            expect(lines, contains('Selisih Kas       : Rp 0'));

            final thermal = ascii.decode(EtiketAndDocsPdfLayout.encodeBeritaAcaraShiftEscPos(
              ringkasan: tutup,
              pengaturan: pengaturan,
            )).replaceAll(RegExp(r'\s+'), ' ');
            expect(thermal, bank
                ? isNot(contains('Setoran titipan dari laci'))
                : contains('Setoran titipan dari laci: Rp 21.000'));
          }
        }
        await expectLater(repoB.returKePenitip(
          akses: aksesB, batchId: penerimaan, qtyDasar: 8,
          bukti: 'TERLALU-BANYAK', dariKarantina: false,
        ), throwsA(isA<DomainValidationException>()));

        final notaTambahan = bentrok ? await jual(8) : null;
        if (notaTambahan != null) {
          final alokasi = notaTambahan.items.single.batches;
          expect(alokasi.map((b) => (b.batchId, b.qtyDasar, b.setoranSatuanDasar)),
              [(penerimaan, 7, 7000), (milik.batch.id, 1, null)]);
        }
        await repoB.returKePenitip(
          akses: aksesB, batchId: penerimaan, qtyDasar: bentrok ? 7 : 2,
          bukti: 'KEMBALI-UJI', dariKarantina: false,
        );
        final pertama = aDulu ? devA : devB;
        final kedua = aDulu ? devB : devA;
        for (final dev in [pertama, kedua, pertama]) {
          expect((await dev.syncRepo.syncNow()).failedCount, 0);
        }

        for (var putaran = 0; putaran <= 3; putaran++) {
          for (final (dev, repo, akses) in [
            (devA, repoA, aksesA), (devB, repoB, aksesB),
          ]) {
            final summary = await repo.ringkasan(supplierId, akses);
            expect(summary.nilaiTerjual, bentrok ? 70000 : 21000);
            expect(summary.totalSetor, 21000);
            expect(summary.batch.single['aktif'], bentrok ? 0 : 5);
            expect(summary.batch.single['ditahan'], bentrok);
            final batchStok = (await dev.stokRepo.listBatchSummaries(obat.id))
                .singleWhere((s) => s.batch.id == penerimaan);
            expect(batchStok.saldoAktif, bentrok ? 0 : 5);
            expect(batchStok.ditahanRekonsiliasi, bentrok);
            expect(summary.batch.single['terjual'], bentrok ? 10 : 3);
            expect(summary.riwayat.where((r) => r['jenis'] == 'titipan_masuk'), hasLength(1));
            expect(summary.riwayat.where((r) => r['jenis'] == 'titipan_kembali'), hasLength(1));
            expect(summary.riwayat.where((r) => r['jenis'] == 'setoran').map((r) => r['id']),
                unorderedEquals([setorA, setorB]));
            final rowKas = await dev.appDb.db.rawQuery('''
              SELECT s.id, s.shift_kasir_id, b.kredit, a.kode
              FROM konsinyasi_setoran s JOIN jurnal j ON j.sumber_id = s.id
              JOIN jurnal_baris b ON b.jurnal_id = j.id
              JOIN akun a ON a.id = b.akun_id
              WHERE j.tipe_sumber = 'setoran_konsinyasi' AND b.kredit > 0
            ''');
            final akun = bank ? AkunKode.bank : AkunKode.kas;
            expect(rowKas.map((r) => (r['id'], r['shift_kasir_id'], r['kredit'], r['kode'])),
                unorderedEquals([
              (setorA, bank ? null : shift.id, 10000, akun),
              (setorB, bank ? null : (bentrok ? shiftB.id : shift.id), 11000, akun),
            ]));
            final ringkasanA = await dev.shiftRepo.hitungRingkasanShift(shift.id);
            final ringkasanB = await dev.shiftRepo.hitungRingkasanShift(shiftB.id);
            expect(ringkasanA.totalSetoranKonsinyasiTunai, bank ? 0 : (bentrok ? 10000 : 21000));
            expect(ringkasanB.totalSetoranKonsinyasiTunai, bentrok ? 11000 : 0);
            final konflik = (await dev.syncRepo.listConflicts(
              statusFilter: StatusKonflikSync.terbuka,
            )).where((k) => k.batchId == penerimaan &&
                k.tipeKonflik == TipeKonflikSync.stokNegatifGabungan);
            expect(konflik, hasLength(bentrok ? 1 : 0));
            if (bentrok) expect(konflik.single.saldoGabungan, -7);
            expect(await dev.appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          }
          if (putaran < 3) await syncBothDirections();
        }

        if (bentrok) {
          for (final (dev, repo, akses) in [
            (devA, repoA, aksesA), (devB, repoB, aksesB),
          ]) {
            await expectLater(repo.returKePenitip(
              akses: akses, batchId: penerimaan, qtyDasar: 1,
              bukti: 'BATAL-DITAHAN', dariKarantina: false,
            ), throwsA(isA<DomainValidationException>()));
            final detail = (await dev.stokRepo.listBatchSummaries(obat.id))
                .singleWhere((batch) => batch.batch.id == penerimaan);
            expect(detail.bisaDijualFefo, isFalse);
            if (identical(dev, devA)) {
              await expectLater(jual(3), throwsA(isA<InsufficientStockException>()));
            }
          }
          final awal = (await dbA.query(
            'mutasi_stok', where: 'batch_id = ?', whereArgs: [penerimaan],
          )).toList();
          final konflik = (await devA.syncRepo.listConflicts(
            statusFilter: StatusKonflikSync.terbuka,
          )).singleWhere((k) => k.batchId == penerimaan);
          final selesai = await devA.syncRepo.selesaikanRekonsiliasiStok(
            konflikId: konflik.id,
            qtyFisikAktual: 4,
            kategoriTemuan: KategoriTemuanSync.selisihAdministratifSync,
            alasanRekonsiliasi: 'Stok fisik 4 setelah bukti jual dan retur diperiksa.',
            namaApoteker: apj.nama,
            nomorSipa: 'SIPA-KONSINYASI-UJI',
          );
          expect(selesai.mutasiKoreksiId, isNotNull);
          await syncBothDirections();
          for (final (dev, repo, akses) in [
            (devA, repoA, aksesA), (devB, repoB, aksesB),
          ]) {
            final hasil = await repo.ringkasan(supplierId, akses);
            expect(hasil.batch.single['aktif'], 4);
            expect(hasil.batch.single['ditahan'], isFalse);
            expect(hasil.nilaiTerjual - hasil.totalSetor, 49000);
            final buku = await dev.appDb.db.query(
              'mutasi_stok', where: 'batch_id = ?', whereArgs: [penerimaan],
            );
            expect(buku.map((m) => m['id']), unorderedEquals([
              ...awal.map((m) => m['id']),
              selesai.mutasiKoreksiId,
            ]));
            expect(buku.fold<int>(0, (total, m) => total + (m['efek_stok_aktif'] as int)), 4);
            expect((await dev.syncRepo.listConflicts(
              statusFilter: StatusKonflikSync.terbuka,
            )).where((k) => k.batchId == penerimaan), isEmpty);
          }

          expect((await jual(1)).items.single.batches.single.batchId, penerimaan);
          await syncBothDirections();
          Future<Iterable<SyncKonflik>> tiketBatch(_DeviceEnv dev) async =>
              (await dev.syncRepo.listConflicts()).where((k) =>
                  k.batchId == penerimaan && k.tipeKonflik == TipeKonflikSync.stokNegatifGabungan);
          final riwayatTiket = <_DeviceEnv, List<String>>{};
          for (final (dev, repo, akses) in [(devA, repoA, aksesA), (devB, repoB, aksesB)]) {
            final pulih = (await repo.ringkasan(supplierId, akses)).batch.single;
            expect((pulih['aktif'], pulih['ditahan']), (3, false));
            final tiket = await tiketBatch(dev);
            expect(tiket.where((k) => k.isTerbuka), isEmpty);
            riwayatTiket[dev] = tiket.map((k) => k.id).toList();
            expect(riwayatTiket[dev], contains(selesai.id));
          }
          final jualBaru = await jual(2);
          expect(jualBaru.items.single.batches.single.batchId, penerimaan);
          await repoB.returKePenitip(
            akses: aksesB, batchId: penerimaan, qtyDasar: 2,
            bukti: 'BENTURAN-BARU', dariKarantina: false,
          );
          for (final dev in [pertama, kedua, pertama]) {
            expect((await dev.syncRepo.syncNow()).failedCount, 0);
          }
          final idTiketBaru = <_DeviceEnv, String>{};
          for (var putaran = 0; putaran <= 3; putaran++) {
            for (final (dev, repo, akses) in [(devA, repoA, aksesA), (devB, repoB, aksesB)]) {
              final stok = (await repo.ringkasan(supplierId, akses)).batch.single;
              expect((stok['aktif'], stok['ditahan']), (0, true));
              final tiket = await tiketBatch(dev);
              expect(tiket.where((k) => !k.isTerbuka).map((k) => k.id),
                  unorderedEquals(riwayatTiket[dev]!));
              final aktif = tiket.singleWhere((k) => k.isTerbuka);
              expect(aktif.saldoGabungan, -1);
              expect(aktif.id, idTiketBaru.putIfAbsent(dev, () => aktif.id));
              final buktiBaru = await dev.appDb.db.query('mutasi_stok',
                where: 'batch_id = ? AND no_dokumen_ref IN (?, ?)',
                whereArgs: [penerimaan, jualBaru.transaksi.nomorNota, 'BENTURAN-BARU'],
              );
              expect(buktiBaru.map((m) => (m['no_dokumen_ref'], m['efek_stok_aktif'])),
                  unorderedEquals([(jualBaru.transaksi.nomorNota, -2), ('BENTURAN-BARU', -2)]));
            }
            if (putaran < 3) await syncBothDirections();
          }

          return;
        }

        if (voidLunas) {
          await voidTitipan(nota);
        } else {
          clockA = clockA.add(const Duration(minutes: 2));
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: nota.transaksi.id,
            alasanRetur: 'Retur pelanggan uji.',
            items: [
              ReturItemRequest(
                transaksiItemId: nota.items.single.item.id,
                batchId: penerimaan,
                qtyDasar: 1,
              ),
            ],
          );
        }
        await syncBothDirections();
        for (final (dev, repo, akses) in [(devA, repoA, aksesA), (devB, repoB, aksesB)]) {
          final hasil = await repo.ringkasan(supplierId, akses);
          expect(hasil.nilaiTerjual - hasil.totalSetor, voidLunas ? -21000 : -7000);
          expect(hasil.batch.single['karantina'], voidLunas ? 0 : 1);
          expect(hasil.batch.single['aktif'], voidLunas ? 8 : 5);
          expect(hasil.batch.single['terjual'], voidLunas ? 0 : 2);
          if (!voidLunas) {
            final kasSaatTutup = bank ? 30000 : 9000;
            final riwayat = await dev.shiftRepo.hitungRingkasanShift(shift.id);
            expect(riwayat.totalRetur, 10000);
            expect(riwayat.totalReturTunai, 0);
            expect(riwayat.ekspektasiKas, kasSaatTutup);

            final lines = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
              ringkasan: riwayat,
              pengaturan: await dev.pengaturanRepo.getPengaturan(),
            ).map((line) => line.text);
            expect(lines, containsAll([
              'Total Retur       : Rp 0',
              'Ekspektasi Kas    : ${formatRupiah(kasSaatTutup)}',
              'Kas Fisik         : ${formatRupiah(kasSaatTutup)}',
              'Selisih Kas       : Rp 0',
            ]));
            expect(
              lines.where((line) => line.startsWith('Setoran titipan dari laci')),
              bank ? isEmpty : ['Setoran titipan dari laci: Rp 21.000'],
            );
          }
          final sumberVoid = [
            notaVoidAwal!.transaksi,
            if (notaVoidSebagian != null) notaVoidSebagian.transaksi,
            if (voidLunas) nota.transaksi,
          ];
          final pembalikan = await dev.appDb.db.rawQuery('''
            SELECT balik.sumber_id FROM jurnal balik JOIN jurnal asal
              ON asal.id = balik.jurnal_asal_id AND asal.sumber_id = balik.sumber_id
            WHERE balik.tipe_sumber = 'konsinyasi_balik'
              AND asal.tipe_sumber = 'konsinyasi_terjual'
          ''');
          expect(pembalikan.map((r) => r['sumber_id']),
              containsAll(sumberVoid.map((notaVoid) => notaVoid.id)));
          for (final notaVoid in sumberVoid) {
            final buktiVoid = await dev.appDb.db.query('mutasi_stok',
              where: 'batch_id = ? AND efek_stok_aktif > 0 AND no_dokumen_ref = ?',
              whereArgs: [penerimaan, notaVoid.nomorNota],
            );
            expect(buktiVoid, hasLength(1));
          }
          final kasBalik = await dev.appDb.db.rawQuery('''
            SELECT b.id FROM jurnal_baris b JOIN jurnal j ON j.id = b.jurnal_id
            JOIN akun a ON a.id = b.akun_id WHERE j.tipe_sumber = 'konsinyasi_balik'
            AND a.kode IN (?, ?)
          ''', [AkunKode.kas, AkunKode.bank]);
          expect(kasBalik, isEmpty);
          expect(hasil.riwayat.where((r) => r['jenis'] == 'setoran'), hasLength(2));
          final kewajiban = await dev.appDb.db.rawQuery('''
            SELECT SUM(b.kredit - b.debit) AS saldo
            FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id WHERE a.kode = ?
          ''', [AkunKode.utangKonsinyasi]);
          expect(kewajiban.single['saldo'], voidLunas ? -21000 : -7000);
        }
      });
    }

    for (final (label, aDulu, legacy, referensiSama, ambigu, repost, tunggal, perangkatPencatat, buktiTerlambat) in [
      ('bukti ganda A dulu', true, false, true, false, false, false, null, false),
      ('bukti ganda B dulu', false, false, true, false, false, false, null, false),
      ('bukti ganda sudah tersimpan di v0.10.0', true, true, true, false, false, false, null, false),
      ('nomor berbeda dan dua pembayaran sah', true, false, false, false, false, false, null, false),
      ('nomor sama dan dua pembayaran sah', false, false, true, true, false, false, null, false),
      ('posting ulang bukti ganda A dulu', true, false, true, false, true, false, null, false),
      ('posting ulang bukti ganda B dulu', false, false, true, false, true, false, null, false),
      ('posting ulang nomor sama dan dua pembayaran sah', true, false, true, true, true, false, null, false),
      ('posting ulang satu pembayaran sah', true, false, false, false, true, true, null, false),
      ('catat bukti kedua di A setelah migrasi v17 lalu sahkan', false, false, true, true, false, false, 'A', false),
      ('catat di B setelah menerima bukti A lalu koreksi', false, false, true, false, false, false, 'B', false),
      ('catat di B setelah menerima bukti A lalu posting ulang', true, false, true, true, true, false, 'B', false),
      ('dua transfer offline, koreksi lalu bukti terlambat', true, false, true, true, false, false, null, true),
      ('dua transfer offline, B lebih dulu dan posting ulang', false, false, true, true, true, false, null, true),
    ]) {
      test('Rekonsiliasi setoran bank Konsinyasi: $label', () async {
        Directory? legacyDir;
        if (legacy) {
          legacyDir = await createDatabaseDirectory('apotek-setoran-v15-');
          await devA.close();
          await devB.close();
          final dbA = await AppDatabase.openAtPath(
            '${legacyDir.path}/a.db', factory: databaseFactoryFfiNoIsolate, version: 15,
          );
          final dbB = await AppDatabase.openAtPath(
            '${legacyDir.path}/b.db', factory: databaseFactoryFfiNoIsolate, version: 15,
          );
          devA = _DeviceEnv(appDb: dbA, clock: () => clockA);
          devB = _DeviceEnv(appDb: dbB, clock: () => clockB);
        }
        String? pathV17;
        if (perangkatPencatat == 'A') {
          final dir = await createDatabaseDirectory('apotek-setoran-v17-');
          pathV17 = '${dir.path}/a.db';
          await devA.close();
          devA = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              pathV17, factory: databaseFactoryFfiNoIsolate, version: 17,
            ),
            clock: () => clockA,
          );
        }
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Bukti Bank', peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-BANK-UJI', sipaKadaluarsa: '2027-12-31',
          pin: '123456', pinIterationsOverride: PinHasher.minIterations,
        );
        Future<AksesLaporan> verifikasi(_DeviceEnv dev) =>
            dev.penggunaRepo.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
        var aksesA = await verifikasi(devA);
        var repoA = devA.syncRepo.konsinyasi;
        var repoB = devB.syncRepo.konsinyasi;
        const supplierId = 'penitip-bank-uji';
        await devA.supplierRepo.saveSupplier(Supplier(
          id: supplierId, kodeSupplier: 'TITIPAN-BANK', namaSupplier: 'Penitip Bank',
          jenisPemasok: JenisPemasok.nonPbfLainnya,
          createdAt: clockA.toIso8601String(), updatedAt: clockA.toIso8601String(),
        ));
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        await repoA.terima(
          akses: aksesA, supplierId: supplierId, obatId: obat.id,
          satuanId: satuan.id, qty: 10, nomorBatch: 'LOT-BANK', ed: '12/2027',
          setoranSatuanDasar: 7000, bukti: 'TERIMA-BANK-UJI',
        );
        final shift = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
        await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 3)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai, nominalDiterima: 30000,
          shiftId: shift.id, petugasId: apj.id,
        );
        await syncBothDirections();
        var aksesB = await verifikasi(devB);
        final setorA = tunggal ? null : await repoA.setor(
          akses: aksesA, supplierId: supplierId, nominal: 10000,
          bukti: 'BANK-001', lewatBank: true,
        );
        if (pathV17 != null) {
          await devA.close();
          devA = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(pathV17, factory: databaseFactoryFfiNoIsolate),
            clock: () => clockA,
          );
          aksesA = await verifikasi(devA);
          repoA = devA.syncRepo.konsinyasi;
          expect((await repoA.ringkasan(supplierId, aksesA)).totalSetor, 10000);
        }
        final sudahTahuBukti = perangkatPencatat != null;
        final pencatatB = perangkatPencatat == 'A' ? devA : devB;
        final repoPencatat = pencatatB.syncRepo.konsinyasi;
        final aksesPencatat = perangkatPencatat == 'A' ? aksesA : aksesB;
        if (perangkatPencatat == 'B') await syncBothDirections();
        if (perangkatPencatat == 'A') clockA = clockA.subtract(const Duration(minutes: 1));
        final nominalB = ambigu ? 6000 : 10000;
        Future<String> simpanB({bool menungguApj = false}) => repoPencatat.setor(
          akses: aksesPencatat, supplierId: supplierId, nominal: nominalB,
          bukti: referensiSama ? ' bank-001 ' : 'BANK-002', lewatBank: true,
          simpanMenungguApj: menungguApj,
        );
        if (sudahTahuBukti) {
          final sebelum = await pencatatB.appDb.db.query('konsinyasi_setoran');
          await expectLater(simpanB(), throwsA(isA<BuktiBankKonsinyasiSamaException>()));
          expect(await pencatatB.appDb.db.query('konsinyasi_setoran'), sebelum);
        }
        final setorB = await simpanB(menungguApj: sudahTahuBukti);
        expect(setorA, isNot(setorB));
        expect((await repoA.ringkasan(supplierId, aksesA)).totalSetor, tunggal ? 0 : 10000);
        expect((await repoB.ringkasan(supplierId, aksesB)).totalSetor,
            perangkatPencatat == 'A' ? 0 : (sudahTahuBukti ? 10000 : nominalB));
        final asalB = (await pencatatB.appDb.db.query(
          'jurnal', where: "tipe_sumber = 'setoran_konsinyasi' AND sumber_id = ?",
          whereArgs: [setorB],
        )).single;
        if (repost) {
          expect(await devA.appDb.db.update(
            'periode_akuntansi', {'status': 'ditutup'},
            where: 'kode = ?', whereArgs: ['2026-12'],
          ), 1);
          await devA.appDb.db.insert('periode_akuntansi', {
            'id': 'periode-setoran-2027-01', 'kode': '2027-01',
            'tanggal_awal': '2027-01-01', 'tanggal_akhir': '2027-01-31',
            'status': 'terbuka', 'created_at': '2027-01-06T10:00:00',
          });
        }
        for (final dev in aDulu ? [devA, devB, devA] : [devB, devA, devB]) {
          expect((await dev.syncRepo.syncNow()).failedCount, 0);
        }

        if (legacyDir != null) {
          expect((await repoA.ringkasan(supplierId, aksesA)).totalSetor, 20000);
          expect((await repoB.ringkasan(supplierId, aksesB)).totalSetor, 20000);
          await devB.appDb.db.execute('VACUUM INTO ?', ['${legacyDir.path}/b-v15.db']);
          await devA.close();
          await devB.close();
          final dbA = await AppDatabase.openAtPath(
            '${legacyDir.path}/a.db', factory: databaseFactoryFfiNoIsolate,
          );
          final dbB = await AppDatabase.openAtPath(
            '${legacyDir.path}/b.db', factory: databaseFactoryFfiNoIsolate,
          );
          devA = _DeviceEnv(appDb: dbA, clock: () => clockA);
          devB = _DeviceEnv(appDb: dbB, clock: () => clockB);
          aksesA = await verifikasi(devA);
          aksesB = await verifikasi(devB);
          repoA = devA.syncRepo.konsinyasi;
          repoB = devB.syncRepo.konsinyasi;
        }

        String kirimSalinan(String id, int nominal, String waktu, String nomor) {
          final source = server._events.singleWhere((e) =>
              e['event_type'] == 'konsinyasi_setoran_recorded' &&
              e['aggregate_id'] == setorA);
          final sourceJurnal = server._events.singleWhere((e) =>
              e['event_type'] == 'jurnal_posted' &&
              ((e['payload'] as Map)['jurnal'] as Map)['sumber_id'] == setorA);
          final setoran = ((source['payload'] as Map)['setoran'] as Map)
              .cast<String, Object?>();
          final payloadJurnal = sourceJurnal['payload'] as Map;
          final jurnalId = 'jurnal-$id';
          final jurnal = (payloadJurnal['jurnal'] as Map).cast<String, Object?>();
          final tanggal = repost ? '2027-01-06' : waktu.substring(0, 10);
          server.injectRawEvent(
            eventId: 'setoran-$id', sourceDeviceId: 'hp-offline-uji',
            aggregateType: 'konsinyasi_setoran', aggregateId: id,
            eventType: 'konsinyasi_setoran_recorded', hlcTimestamp: source['hlc_timestamp'] as String,
            payload: {'setoran': {...setoran, 'id': id, 'nominal': nominal, 'created_at': waktu}},
          );
          server.injectRawEvent(
            eventId: 'buku-$id', sourceDeviceId: 'hp-offline-uji',
            aggregateType: 'jurnal', aggregateId: jurnalId,
            eventType: 'jurnal_posted', hlcTimestamp: sourceJurnal['hlc_timestamp'] as String,
            payload: {
              'jurnal': {
                ...jurnal, 'id': jurnalId, 'sumber_id': id, 'nomor_jurnal': nomor,
                'tanggal': tanggal, 'tanggal_kas': tanggal,
                'waktu_posting': waktu, 'created_at': waktu,
                'kunci_idempoten': 'setoran_konsinyasi:$id:setor',
                'total_debit': nominal, 'total_kredit': nominal,
              },
              'peran': 'setor',
              'baris': [
                for (final row in (payloadJurnal['baris'] as List).cast<Map>())
                  {
                    ...row.cast<String, Object?>(), 'id': '$jurnalId-${row['urutan']}',
                    'jurnal_id': jurnalId, 'debit': row['debit'] == 0 ? 0 : nominal,
                    'kredit': row['kredit'] == 0 ? 0 : nominal,
                  },
              ],
            },
          );
          return jurnalId;
        }

        String? jurnalRepostId;
        if (repost) {
          final konflik = (await devA.syncRepo.listConflicts())
              .where((c) => c.tipeKonflik == TipeKonflikSync.periodeTertutup).single;
          final sebelumRepost = await repoA.ringkasan(supplierId, aksesA);
          expect(sebelumRepost.totalSetor, tunggal ? 0 : 10000);
          expect(sebelumRepost.riwayat.singleWhere((r) => r['id'] == setorB)['status_setoran'],
              'menunggu_jurnal');
          clockA = DateTime(2027, 1, 6, 10);
          clockB = DateTime(2027, 1, 6, 10, 1);
          aksesA = await verifikasi(devA);
          aksesB = await verifikasi(devB);
          await devA.syncRepo.selesaikanKonflikPeriodeTertutup(
            konflikId: konflik.id, periodeTujuanId: 'periode-setoran-2027-01',
            alasanRekonsiliasi: 'Jurnal tiba setelah Desember ditutup.', aktorId: apj.id,
          );
          final jurnalRepost = (await devA.appDb.db.query(
            'jurnal', where: 'kunci_idempoten = ?',
            whereArgs: ["koreksi:${asalB['id']}:2027-01"],
          )).single;
          jurnalRepostId = jurnalRepost['id'] as String;
          expect(jurnalRepost['sumber_id'], setorB);
          expect(jurnalRepost['no_bukti'], asalB['no_bukti']);
          expect(jurnalRepost['tanggal_kas'], '2027-01-06');
          for (final dev in [devA, devB, devA]) {
            expect((await dev.syncRepo.syncNow()).failedCount, 0);
          }
        }

        Future<void> periksa({required int efektif, required bool ditahan}) async {
          for (final (dev, repo, akses) in [(devA, repoA, aksesA), (devB, repoB, aksesB)]) {
            final db = dev.appDb.db;
            final summary = await repo.ringkasan(supplierId, akses);
            expect(summary.nilaiTerjual - summary.totalSetor, 21000 - efektif);
            expect(summary.buktiDitahan, ditahan ? 1 : 0);
            expect(await dev.syncRepo.countKonflikSetoranKonsinyasi(), ditahan ? 1 : 0);
            expect(summary.riwayat.where((r) => r['jenis'] == 'setoran').map((r) => r['id']),
                unorderedEquals([?setorA, setorB]));
            final jurnalAsli = await db.query('jurnal', where: "tipe_sumber = 'setoran_konsinyasi'");
            if (sudahTahuBukti) {
              final bukti = (await db.query('konsinyasi_setoran',
                where: 'id = ?', whereArgs: [setorB],
              )).single;
              expect(bukti['tunggu_apj'], 1);
            }
            expect(jurnalAsli.map((r) => r['sumber_id']),
                unorderedEquals([?setorA, if (!repost || dev == devB) setorB]));
            if (repost) {
              final bukti = (await db.query('konsinyasi_status_setoran',
                where: 'id = ?', whereArgs: [setorB],
              )).single;
              expect(bukti['jurnal_id'], jurnalRepostId);
              final jurnalAktif = await db.query('jurnal_efektif',
                where: 'sumber_id = ?', whereArgs: [setorB],
              );
              expect(jurnalAktif.map((r) => r['id']),
                  tunggal || (ambigu && !ditahan) ? [jurnalRepostId] : isEmpty);
              final tiketPeriode = (await dev.syncRepo.listConflicts()).where(
                (c) => c.tipeKonflik == TipeKonflikSync.periodeTertutup,
              );
              if (dev == devA) {
                expect(tiketPeriode.single.status, StatusKonflikSync.selesai);
              } else {
                expect(tiketPeriode, isEmpty);
                expect(jurnalAsli.singleWhere((r) => r['sumber_id'] == setorB), asalB);
              }
            }
            const tanggal = '2026-12-06';
            final tanggalAkhir = repost ? '2027-01-31' : tanggal;
            final laporan = LaporanRepository(dev.appDb);
            final jurnalEfektif = await laporan.drilldownJurnal(
              akunKode: [AkunKode.utangKonsinyasi], tanggalAwal: tanggal,
              tanggalAkhir: tanggalAkhir, aktorId: apj.id,
            );
            expect(jurnalEfektif.fold<int>(0, (total, baris) => total + baris.kredit - baris.debit),
                21000 - efektif);
            final arus = await laporan.arusKas(tanggalAwal: tanggal, tanggalAkhir: tanggalAkhir, aktorId: apj.id);
            expect(arus.arusBersihBank, -efektif);
            expect(arus.baris.where((b) => !b.masuk).fold<int>(0, (total, b) => total + b.bank), efektif);
            expect(arus.arusBersihKas, 30000);
            final bukuKas = BukuKasRepository(dev.appDb);
            expect(await bukuKas.saldoSampai('akunkas-bank'), -efektif);
            expect(await bukuKas.saldoSampai('akunkas-kas-kecil'), 30000);
            expect((await dev.shiftRepo.hitungRingkasanShift(shift.id)).totalSetoranKonsinyasiTunai, 0);
            expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          }
        }

        for (var putaran = 0; putaran <= 3; putaran++) {
          await periksa(efektif: referensiSama || tunggal ? 10000 : 20000, ditahan: referensiSama);
          if (putaran < 3) await syncBothDirections();
        }
        final tutup = await devA.shiftRepo.tutupShift(
          shiftId: shift.id, aktorId: apj.id, kasFisik: 30000,
        );
        expect((tutup.ekspektasiKas, tutup.shift.selisihKas), (30000, 0));
        if (!referensiSama) return;

        final bukti = await repoA.buktiSetoranUntukApj(aksesA);
        expect({for (final row in bukti) row['id']: row['status_setoran']},
            {setorA: 'efektif', setorB: 'ditahan'});
        await expectLater(repoB.putuskanSetoran(
          akses: aksesB, setoranId: setorB, ganda: !ambigu,
          bukti: 'MUTASI-REKENING', alasan: 'Mencocokkan mutasi bank.',
        ), throwsA(isA<AuthorizationException>()));
        await expectLater(repoA.setor(
          akses: aksesA, supplierId: supplierId, nominal: 1000,
          bukti: 'BANK-003', lewatBank: true,
        ), throwsA(isA<DomainValidationException>()));
        if (buktiTerlambat) {
          final dbA = devA.appDb.db;
          expect((await dbA.query('konsinyasi_setoran',
              where: 'id = ?', whereArgs: [setorB])).single['tunggu_apj'], 0);
          final jurnalD = kirimSalinan('salinan-d', 10000,
              '2026-12-06T10:02:00',
              repost ? 'JU-2027-01-C-001' : 'JU-2026-12-C-001');
          await syncBothDirections();
          clockA = clockA.add(const Duration(minutes: 5));
          await expectLater(repoA.putuskanSetoran(
            akses: aksesA, setoranId: 'salinan-d', ganda: true,
            bukti: 'MUTASI-REKENING', alasan: 'Salinan pembayaran Rp10.000.',
            pembandingDiperiksa: (id: setorB),
          ), throwsA(isA<DomainValidationException>()));
          await repoA.putuskanSetoran(
            akses: aksesA, setoranId: 'salinan-d', ganda: true,
            bukti: 'MUTASI-REKENING', alasan: 'Salinan pembayaran Rp10.000.',
          );
          clockA = clockA.subtract(const Duration(minutes: 2));
          await repoA.putuskanSetoran(
            akses: aksesA, setoranId: setorB, ganda: false,
            bukti: 'MUTASI-REKENING', alasan: 'Pembayaran terpisah Rp6.000.',
          );
          expect((await repoA.ringkasan(supplierId, aksesA)).totalSetor, 16000);
          await syncBothDirections();
          final jurnalC = kirimSalinan('salinan-c', 4000,
              '2026-12-06T09:58:00',
              repost ? 'JU-2027-01-C-002' : 'JU-2026-12-C-002');
          await syncBothDirections();
          for (var putaran = 0; putaran <= 3; putaran++) {
            for (final (dev, akses) in [(devA, aksesA), (devB, aksesB)]) {
              final db = dev.appDb.db;
              final status = await db.query('konsinyasi_status_setoran');
              expect({for (final row in status) row['id']: row['status_setoran']},
                  {setorA: 'efektif', setorB: 'efektif',
                   'salinan-d': 'dikoreksi', 'salinan-c': 'ditahan'});
              final hasil = await dev.syncRepo.konsinyasi.ringkasan(supplierId, akses);
              expect((hasil.totalSetor, hasil.nilaiTerjual - hasil.totalSetor, hasil.nominalDitahan),
                  (16000, 5000, 4000));
              final arus = await LaporanRepository(dev.appDb).arusKas(
                tanggalAwal: '2026-12-06', tanggalAkhir: '2027-01-31', aktorId: apj.id,
              );
              expect((arus.arusBersihBank, arus.setoranBankDitahan), (-16000, 4000));
              expect(await BukuKasRepository(dev.appDb).saldoSampai('akunkas-bank'), -16000);
              final keputusan = await db.query('konsinyasi_keputusan_setoran');
              expect({for (final row in keputusan) row['setoran_id']: row['pembanding_id']},
                  {setorB: setorA, 'salinan-d': setorA});
              final d = keputusan.singleWhere((row) => row['setoran_id'] == 'salinan-d');
              final koreksi = (await db.query('jurnal', where: 'id = ?',
                  whereArgs: [d['jurnal_koreksi_id']])).single;
              expect(koreksi['jurnal_asal_id'], jurnalD);
              expect(status.singleWhere((row) => row['id'] == 'salinan-c')['jurnal_id'], jurnalC);
              expect(status.singleWhere((row) => row['id'] == setorB)['jurnal_id'],
                  jurnalRepostId ?? asalB['id']);
              expect(await db.query('sync_applied_events', where: "status = 'gagal'"), isEmpty);
            }
            final antrean = await repoA.buktiSetoranUntukApj(aksesA);
            expect(antrean.singleWhere((row) => row['id'] == 'salinan-c')['status_setoran'],
                'ditahan');
            if (putaran < 3) await syncBothDirections();
          }
          return;
        }
        await repoA.putuskanSetoran(
          akses: aksesA, setoranId: setorB, ganda: !ambigu,
          bukti: 'MUTASI-REKENING', alasan: ambigu
              ? 'Dua debit bank terbukti.' : 'Satu debit bank tercatat dua kali.',
        );
        if (legacyDir != null) {
          expect((await devA.syncRepo.syncNow()).failedCount, 0);
          final path = '${legacyDir.path}/b-v15.db';
          final lawas = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              path, factory: databaseFactoryFfiNoIsolate, version: 15,
            ),
            clock: () => clockB,
          );
          try {
            expect((await lawas.syncRepo.syncNow()).failedCount, 0);
            final event = await lawas.appDb.db.query(
              'sync_applied_events',
              where: "event_type = 'konsinyasi_keputusan_setoran_recorded'",
            );
            expect(event.single['status'], 'applied');
          } finally {
            await lawas.close();
          }
          await devB.close();
          devB = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate),
            clock: () => clockB,
          );
          aksesB = await verifikasi(devB);
          repoB = devB.syncRepo.konsinyasi;
          expect(await devB.appDb.db.query('konsinyasi_keputusan_setoran'), isEmpty);
        }
        await syncBothDirections();
        for (var putaran = 0; putaran <= 3; putaran++) {
          await periksa(efektif: ambigu ? 16000 : 10000, ditahan: false);
          for (final dev in [devA, devB]) {
            final db = dev.appDb.db;
            final keputusan = (await db.query('konsinyasi_keputusan_setoran')).single;
            expect(keputusan['setoran_id'], setorB);
            expect(keputusan['bukti'], 'MUTASI-REKENING');
            expect(keputusan['tindakan'], ambigu ? 'sah' : 'ganda');
            final koreksi = await db.rawQuery('''
              SELECT k.id, k.no_bukti, asal.sumber_id, asal.id AS asal_id,
                     kb.debit, kb.kredit, a.kode
              FROM jurnal k JOIN jurnal asal ON asal.id = k.jurnal_asal_id
              JOIN jurnal_baris kb ON kb.jurnal_id = k.id
              JOIN akun a ON a.id = kb.akun_id
              WHERE k.kunci_idempoten LIKE 'koreksi:%:setoran-konsinyasi-ganda'
            ''');
            if (ambigu) {
              expect(koreksi, isEmpty);
            } else {
              expect(koreksi.map((r) => (r['kode'], r['debit'], r['kredit'])),
                  unorderedEquals([(AkunKode.bank, 10000, 0), (AkunKode.utangKonsinyasi, 0, 10000)]));
              expect(koreksi.map((r) => (r['id'], r['sumber_id'], r['no_bukti'])).toSet(),
                  {(keputusan['jurnal_koreksi_id'], setorB, 'MUTASI-REKENING')});
              expect(koreksi.map((r) => r['asal_id']).toSet(),
                  {jurnalRepostId ?? asalB['id']});
            }
          }
          if (putaran < 3) await syncBothDirections();
        }
      });
    }

    for (final (label, keputusanDulu, repost, versiAwal, jamApjMundur, satuPerangkat) in [
      ('bukti A lalu B, baru keputusan', false, false, null, false, false),
      ('keputusan lalu B dan A, jurnal terlambat masuk periode tertutup', true, true, null, false, false),
      ('keputusan lama v18 dan jam bukti C lebih awal', false, false, 18, false, false),
      ('basis v19 dan salinan C berjam lebih awal', false, false, 19, false, false),
      ('keputusan lama v18 dan jam APJ mundur saat pengesahan', false, false, 18, true, false),
      ('kedua salinan SQLite v19, C dan B dari HP pendamping', false, false, 19, false, true),
    ]) {
      test('Bukti C tetap ditahan setelah APJ mempertahankan B: $label', () async {
        const supplierId = 'penitip-bukti-terlambat';
        final migrasi = versiAwal != null;
        final dir = migrasi ? await createDatabaseDirectory('apotek-bukti-v18-') : null;
        final path = dir == null ? null : '${dir.path}/utama.db';
        final pathB = satuPerangkat ? '${dir!.path}/pendamping.db' : null;
        if (path != null) {
          await devA.close();
          devA = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              path, factory: databaseFactoryFfiNoIsolate, version: 18,
            ),
            clock: () => clockA,
          );
        }
        if (pathB != null) {
          await devB.close();
          devB = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(
              pathB, factory: databaseFactoryFfiNoIsolate, version: 18,
            ),
            clock: () => clockB,
          );
        }
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Bukti Terlambat', peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-BUKTI-UJI', sipaKadaluarsa: '2027-12-31',
          pin: '123456', pinIterationsOverride: PinHasher.minIterations,
        );
        Future<AksesLaporan> verifikasi(_DeviceEnv dev) =>
            dev.penggunaRepo.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
        var aksesA = await verifikasi(devA);
        var repoA = devA.syncRepo.konsinyasi;
        final repoB = devB.syncRepo.konsinyasi;
        await devA.supplierRepo.saveSupplier(Supplier(
          id: supplierId, kodeSupplier: 'BUKTI-UJI', namaSupplier: 'Penitip Uji',
          jenisPemasok: JenisPemasok.nonPbfLainnya,
          createdAt: clockA.toIso8601String(), updatedAt: clockA.toIso8601String(),
        ));
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        await repoA.terima(
          akses: aksesA, supplierId: supplierId, obatId: obat.id,
          satuanId: satuan.id, qty: 10, nomorBatch: 'LOT-BUKTI', ed: '12/2027',
          setoranSatuanDasar: 7000, bukti: 'TERIMA-UJI',
        );
        final shift = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
        await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 3)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai, nominalDiterima: 30000,
          shiftId: shift.id, petugasId: apj.id,
        );
        await syncBothDirections();
        var aksesB = await verifikasi(devB);
        final a = await repoA.setor(
          akses: aksesA, supplierId: supplierId, nominal: 10000,
          bukti: 'BANK-TERLAMBAT', lewatBank: true,
        );
        clockA = clockA.add(const Duration(seconds: 30));
        if (migrasi) clockB = DateTime(2026, 12, 6, 9, 58);
        final c = await repoB.setor(
          akses: aksesB, supplierId: supplierId, nominal: 10000,
          bukti: 'BANK-TERLAMBAT', lewatBank: true,
        );
        if (satuPerangkat) {
          await syncBothDirections();
          clockB = clockB.add(const Duration(seconds: 30));
        }
        final b = await (satuPerangkat ? repoB : repoA).setor(
          akses: satuPerangkat ? aksesB : aksesA, supplierId: supplierId, nominal: 10000,
          bukti: ' bank-terlambat ', lewatBank: true, simpanMenungguApj: true,
        );
        if (satuPerangkat) await syncBothDirections();

        if (jamApjMundur) clockA = DateTime(2026, 12, 6, 11, 1);
        await repoA.putuskanSetoran(
          akses: aksesA, setoranId: a, ganda: true,
          bukti: 'REKENING-UJI', alasan: 'Catatan A adalah salinan.',
        );
        if (jamApjMundur) clockA = DateTime(2026, 12, 6, 11);
        await repoA.putuskanSetoran(
          akses: aksesA, setoranId: b, ganda: false,
          bukti: 'REKENING-UJI', alasan: 'Catatan B cocok dengan satu transfer.',
        );
        expect((await repoA.ringkasan(supplierId, aksesA)).totalSetor,
            satuPerangkat ? 20000 : 10000);
        if (jamApjMundur) {
          final keputusan = await devA.appDb.db.query(
            'konsinyasi_keputusan_setoran', orderBy: 'created_at',
          );
          expect(keputusan.map((r) => r['setoran_id']), [b, a]);
        }
        if (keputusanDulu) {
          server.urutanPushBerikutnya = (event) {
            if (event['event_type'] == 'konsinyasi_keputusan_setoran_recorded') return 0;
            if (event['event_type'] == 'konsinyasi_setoran_recorded') {
              return event['aggregate_id'] == b ? 1 : 2;
            }
            return 3;
          };
        }
        expect((await devA.syncRepo.syncNow()).failedCount, 0);
        final urutan = server._events.where((e) =>
            e['event_type'] == 'konsinyasi_setoran_recorded' ||
            e['event_type'] == 'konsinyasi_keputusan_setoran_recorded');
        expect(urutan.map((e) => e['aggregate_id']),
            satuPerangkat ? [a, c, b, a, b] :
            keputusanDulu ? [a, b, b, a] : [a, b, a, b]);
        if (repost) {
          expect(await devA.appDb.db.update(
            'periode_akuntansi', {'status': 'ditutup'},
            where: 'kode = ?', whereArgs: ['2026-12'],
          ), 1);
          await devA.appDb.db.insert('periode_akuntansi', {
            'id': 'periode-lanjut-2027-01', 'kode': '2027-01',
            'tanggal_awal': '2027-01-01', 'tanggal_akhir': '2027-01-31',
            'status': 'terbuka', 'created_at': '2027-01-06T10:00:00',
          });
        }
        await devB.syncRepo.syncNow();
        await devA.syncRepo.syncNow();

        if (path != null) {
          expect((await repoA.ringkasan(supplierId, aksesA)).totalSetor, 20000);
          await devA.close();
          if (versiAwal == 19) {
            final v19 = await AppDatabase.openAtPath(
              path, factory: databaseFactoryFfiNoIsolate, version: 19,
            );
            final statusC = await v19.db.query('konsinyasi_status_setoran',
                where: 'id = ?', whereArgs: [c]);
            expect(statusC.single['status_setoran'], 'ditahan');
            await v19.close();
          }
          devA = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate),
            clock: () => clockA,
          );
          aksesA = await verifikasi(devA);
          repoA = devA.syncRepo.konsinyasi;
        }
        if (pathB != null) {
          expect((await repoB.ringkasan(supplierId, aksesB)).totalSetor, 20000);
          await devB.close();
          final v19 = await AppDatabase.openAtPath(
            pathB, factory: databaseFactoryFfiNoIsolate, version: 19,
          );
          final statusC = await v19.db.query('konsinyasi_status_setoran',
              where: 'id = ?', whereArgs: [c]);
          expect(statusC.single['status_setoran'], 'ditahan');
          await v19.close();
          devB = _DeviceEnv(
            appDb: await AppDatabase.openAtPath(pathB, factory: databaseFactoryFfiNoIsolate),
            clock: () => clockB,
          );
          aksesB = await verifikasi(devB);
        }
        final jurnalC = (await devB.appDb.db.query(
          'jurnal', where: "tipe_sumber = 'setoran_konsinyasi' AND sumber_id = ?",
          whereArgs: [c],
        )).single;
        if (repost) {
          final hasil = await repoA.ringkasan(supplierId, aksesA);
          expect(hasil.totalSetor, 10000);
          expect(hasil.riwayat.singleWhere((r) => r['id'] == c)['status_setoran'], 'menunggu_jurnal');
          final konflik = (await devA.syncRepo.listConflicts())
              .where((r) => r.tipeKonflik == TipeKonflikSync.periodeTertutup).single;
          clockA = DateTime(2027, 1, 6, 10);
          await devA.syncRepo.selesaikanKonflikPeriodeTertutup(
            konflikId: konflik.id, periodeTujuanId: 'periode-lanjut-2027-01',
            alasanRekonsiliasi: 'Jurnal tiba setelah periode tutup.', aktorId: apj.id,
          );
          await syncBothDirections();
        }
        final kunciRepost = "koreksi:${jurnalC['id']}:2027-01";
        for (var putaran = 0; putaran <= 3; putaran++) {
          final daftar = await repoA.buktiSetoranUntukApj(aksesA);
          expect({for (final row in daftar) row['id']: row['status_setoran']},
              {b: 'efektif', c: 'ditahan'});
          for (final (dev, akses) in [(devA, aksesA), (devB, aksesB)]) {
            final db = dev.appDb.db;
            final hasil = await dev.syncRepo.konsinyasi.ringkasan(supplierId, akses);
            expect((hasil.totalSetor, hasil.nilaiTerjual - hasil.totalSetor), (10000, 11000));
            expect(hasil.buktiDitahan, 1);
            expect(await dev.syncRepo.countKonflikSetoranKonsinyasi(), 1);
            final status = await db.query('konsinyasi_status_setoran');
            expect({for (final row in status) row['id']: row['status_setoran']},
                {a: 'dikoreksi', b: 'efektif', c: 'ditahan'});
            final statusA = status.singleWhere((r) => r['id'] == a);
            final statusB = status.singleWhere((r) => r['id'] == b);
            final statusC = status.singleWhere((r) => r['id'] == c);
            expect(statusB['pembanding_id'], isNull);
            expect(statusA['pembanding_id'], migrasi ? isNull : a);
            expect(await db.query('konsinyasi_keputusan_setoran',
                where: 'setoran_id = ?', whereArgs: [c]), isEmpty);
            if (migrasi) {
              expect(DateTime.parse(statusC['created_at'] as String)
                  .isBefore(DateTime.parse(statusA['created_at'] as String)), isTrue);
            }
            final koreksiA = (await db.query('jurnal', where: 'id = ?',
                whereArgs: [statusA['jurnal_koreksi_id']])).single;
            expect(koreksiA['jurnal_asal_id'], statusA['jurnal_id']);
            if (repost) {
              final repostC = (await db.query('jurnal', where: 'id = ?',
                  whereArgs: [statusC['jurnal_id']])).single;
              expect(repostC['sumber_id'], c);
              expect(repostC['kunci_idempoten'], kunciRepost);
              expect(repostC['no_bukti'], jurnalC['no_bukti']);
            } else {
              expect(statusC['jurnal_id'], jurnalC['id']);
            }
            final arus = await LaporanRepository(dev.appDb).arusKas(
              tanggalAwal: '2026-12-06', tanggalAkhir: '2027-01-31', aktorId: apj.id,
            );
            expect(arus.arusBersihBank, -10000);
            expect(arus.setoranBankDitahan, 10000);
            if (repost) {
              final arusDesember = await LaporanRepository(dev.appDb).arusKas(
                tanggalAwal: '2026-12-01', tanggalAkhir: '2026-12-31', aktorId: apj.id,
              );
              expect(arusDesember.setoranBankDitahan, 0);
            }
            expect(await BukuKasRepository(dev.appDb).saldoSampai('akunkas-bank'), -10000);
            expect(await db.query('sync_applied_events', where: "status = 'gagal'"), isEmpty);
          }
          if (putaran < 3) await syncBothDirections();
        }
        if (versiAwal == 19) {
          await repoA.putuskanSetoran(
            akses: aksesA, setoranId: c, ganda: true,
            bukti: 'REKENING-UJI', alasan: 'Catatan C adalah salinan transfer B.',
          );
          await syncBothDirections();
          for (final (dev, akses) in [(devA, aksesA), (devB, aksesB)]) {
            final hasil = await dev.syncRepo.konsinyasi.ringkasan(supplierId, akses);
            expect((hasil.totalSetor, hasil.nilaiTerjual - hasil.totalSetor), (10000, 11000));
            expect(hasil.buktiDitahan, 0);
            final statusC = (await dev.appDb.db.query(
              'konsinyasi_status_setoran', where: 'id = ?', whereArgs: [c],
            )).single;
            expect(statusC['status_setoran'], 'dikoreksi');
            final koreksiC = (await dev.appDb.db.query(
              'jurnal', where: 'id = ?', whereArgs: [statusC['jurnal_koreksi_id']],
            )).single;
            expect(koreksiC['jurnal_asal_id'], jurnalC['id']);
            expect(await BukuKasRepository(dev.appDb).saldoSampai('akunkas-bank'), -10000);
          }
        }
      }, timeout: Platform.isWindows && versiAwal != null
          ? const Timeout(Duration(minutes: 2))
          : null);
    }

    for (final (versiAsal, duaTransferSah, nominalA) in [
      (18, false, 6000), (18, true, 6000), (19, false, 6000), (19, true, 6000),
      (18, true, 10000), (19, true, 10000), (20, true, 10000),
    ]) {
      test('Migrasi v$versiAsal ke skema terkini, dua transfer sah $duaTransferSah, nominal awal $nominalA',
          () async {
        final pembandingTersimpan = versiAsal == 20;
        final nominalB = 16000 - nominalA;
        final efektifMigrasi = pembandingTersimpan ? 16000 : nominalB;
        final ditahanMigrasi = pembandingTersimpan ? 0 : nominalA;
        const supplierId = 'penitip-pulih-v20';
        final dir = await createDatabaseDirectory('apotek-pulih-v20-');
        final pathA = '${dir.path}/utama.db';
        final pathB = '${dir.path}/pendamping.db';
        Future<_DeviceEnv> buka(String path, DateTime Function() clock, int version) async {
          final db = await AppDatabase.openAtPath(
            path, factory: databaseFactoryFfiNoIsolate, version: version,
          );
          return _DeviceEnv(appDb: db, clock: clock);
        }
        await devA.close();
        await devB.close();
        devA = await buka(pathA, () => clockA, pembandingTersimpan ? 20 : 18);
        devB = await buka(pathB, () => clockB, pembandingTersimpan ? 20 : 18);
        await pairAandB();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Pulih v20', peran: PeranPengguna.apj,
          nomorSipa: 'SIPA-PULIH', sipaKadaluarsa: '2027-12-31',
          pin: '123456', pinIterationsOverride: PinHasher.minIterations,
        );
        Future<AksesLaporan> verifikasi(_DeviceEnv dev) =>
            dev.penggunaRepo.verifikasiAksesLaporan(penggunaId: apj.id, pin: '123456');
        final aksesA = await verifikasi(devA);
        final repoA = devA.syncRepo.konsinyasi;
        final repoB = devB.syncRepo.konsinyasi;
        await devA.supplierRepo.saveSupplier(Supplier(
          id: supplierId, kodeSupplier: 'PULIH-UJI', namaSupplier: 'Penitip Pulih',
          jenisPemasok: JenisPemasok.nonPbfLainnya,
          createdAt: clockA.toIso8601String(), updatedAt: clockA.toIso8601String(),
        ));
        final obat = obatTempo.copyWith(hargaJualDasar: 10000);
        final satuan = tabletTempo.copyWith(hargaJual: 10000);
        await devA.obatRepo.saveObat(obat: obat, satuanList: [satuan]);
        await repoA.terima(
          akses: aksesA, supplierId: supplierId, obatId: obat.id,
          satuanId: satuan.id, qty: 10, nomorBatch: 'LOT-PULIH', ed: '12/2027',
          setoranSatuanDasar: 7000, bukti: 'TERIMA-PULIH',
        );
        final shift = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
        await devA.trxRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat, satuan: satuan, qtyInput: 3)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai, nominalDiterima: 30000,
          shiftId: shift.id, petugasId: apj.id,
        );
        await syncBothDirections();
        final aksesB = await verifikasi(devB);
        final a = await repoA.setor(
          akses: aksesA, supplierId: supplierId, nominal: nominalA,
          bukti: 'BANK-PULIH', lewatBank: true,
        );
        clockA = clockA.add(const Duration(seconds: 30));
        final b = await repoA.setor(
          akses: aksesA, supplierId: supplierId, nominal: nominalB,
          bukti: ' bank-pulih ', lewatBank: true, simpanMenungguApj: true,
        );
        clockB = clockB.add(const Duration(minutes: 2));
        final d = await repoB.setor(
          akses: aksesB, supplierId: supplierId, nominal: nominalA,
          bukti: 'BANK-PULIH', lewatBank: true,
        );
        await syncBothDirections();
        await repoA.putuskanSetoran(
          akses: aksesA, setoranId: d, ganda: true,
          bukti: 'REKENING-PULIH', alasan: 'Catatan D adalah salinan.',
        );
        await repoA.putuskanSetoran(
          akses: aksesA, setoranId: b, ganda: false,
          bukti: 'REKENING-PULIH', alasan: 'Catatan B cocok dengan satu transfer.',
        );
        await syncBothDirections();
        for (final (dev, akses) in [(devA, aksesA), (devB, aksesB)]) {
          expect((await dev.syncRepo.konsinyasi.ringkasan(supplierId, akses)).totalSetor, 16000);
          await dev.close();
        }
        if (versiAsal == 19) {
          for (final (path, clock) in [(pathA, () => clockA), (pathB, () => clockB)]) {
            final v19 = await buka(path, clock, 19);
            final status = await v19.appDb.db.query('konsinyasi_status_setoran');
            expect({for (final row in status) row['id']: row['status_setoran']},
                {a: 'ditahan', b: 'efektif', d: 'dikoreksi'});
            await v19.close();
          }
        }
        devA = await buka(pathA, () => clockA, AppDatabase.schemaVersion);
        devB = await buka(pathB, () => clockB, AppDatabase.schemaVersion);
        final aksesA21 = await verifikasi(devA);
        final aksesB21 = await verifikasi(devB);
        await syncBothDirections();
        for (var putaran = 0; putaran <= 3; putaran++) {
          for (final (dev, akses) in [(devA, aksesA21), (devB, aksesB21)]) {
            final db = dev.appDb.db;
            final status = await db.query('konsinyasi_status_setoran');
            expect({for (final row in status) row['id']: row['status_setoran']},
                {a: pembandingTersimpan ? 'efektif' : 'ditahan',
                 b: 'efektif', d: 'dikoreksi'});
            final keputusan = await db.query('konsinyasi_keputusan_setoran');
            expect(keputusan.singleWhere((r) => r['setoran_id'] == b)['pembanding_id'],
                pembandingTersimpan ? a : isNull);
            expect({for (final row in keputusan) row['setoran_id']: row['tindakan']},
                {b: 'sah', d: 'ganda'});
            final koreksiD = keputusan.singleWhere((r) => r['setoran_id'] == d);
            final jurnalKoreksi = (await db.query('jurnal',
                where: 'id = ?', whereArgs: [koreksiD['jurnal_koreksi_id']])).single;
            final jurnalD = (await db.query('jurnal',
                where: 'kunci_idempoten = ?',
                whereArgs: ['setoran_konsinyasi:$d:setor'])).single;
            expect(jurnalKoreksi['jurnal_asal_id'], jurnalD['id']);
            final hasil = await dev.syncRepo.konsinyasi.ringkasan(supplierId, akses);
            expect((hasil.totalSetor, hasil.nilaiTerjual - hasil.totalSetor), (efektifMigrasi, 21000 - efektifMigrasi));
            expect(hasil.nominalDitahan, ditahanMigrasi);
            final arus = await LaporanRepository(dev.appDb).arusKas(
              tanggalAwal: '2026-12-06', tanggalAkhir: '2026-12-31', aktorId: apj.id,
            );
            expect(arus.arusBersihBank, -efektifMigrasi);
            expect(arus.setoranBankDitahan, ditahanMigrasi);
            expect(buildArusKasCsv(arus), pembandingTersimpan
                ? isNot(contains('Setoran konsinyasi menunggu rekonsiliasi'))
                : contains('Setoran konsinyasi menunggu rekonsiliasi'));
            expect(await BukuKasRepository(dev.appDb).saldoSampai('akunkas-bank'), -efektifMigrasi);
            expect(await db.query('sync_applied_events', where: "status = 'gagal'"), isEmpty);
          }
          if (putaran < 3) await syncBothDirections();
        }
        final antrean = await devA.syncRepo.konsinyasi.buktiSetoranUntukApj(aksesA21);
        expect(antrean.map((r) => r['id']),
            pembandingTersimpan ? isEmpty : unorderedEquals([a, b]));
        if (pembandingTersimpan) return;
        await devA.syncRepo.konsinyasi.putuskanSetoran(
          akses: aksesA21, setoranId: a, ganda: !duaTransferSah,
          bukti: 'MUTASI-BANK-UJI',
          alasan: duaTransferSah ? 'Transfer Rp$nominalA terpisah.' : 'Nominal salah.',
        );
        for (var putaran = 0; putaran < 3; putaran++) {
          await syncBothDirections();
          for (final (dev, akses) in [(devA, aksesA21), (devB, aksesB21)]) {
            final total = duaTransferSah ? 16000 : nominalB;
            final hasil = await dev.syncRepo.konsinyasi.ringkasan(supplierId, akses);
            expect((hasil.totalSetor, hasil.nilaiTerjual - hasil.totalSetor),
                (total, 21000 - total));
            expect(hasil.nominalDitahan, 0);
            final arus = await LaporanRepository(dev.appDb).arusKas(
              tanggalAwal: '2026-12-06', tanggalAkhir: '2026-12-31', aktorId: apj.id,
            );
            expect(arus.arusBersihBank, -total);
            expect(arus.setoranBankDitahan, 0);
            final db = dev.appDb.db;
            final keputusan = await db.query('konsinyasi_keputusan_setoran');
            expect({for (final row in keputusan) row['setoran_id']: row['tindakan']},
                {a: duaTransferSah ? 'sah' : 'ganda', b: 'sah', d: 'ganda'});
            if (!duaTransferSah) {
              final putusan = keputusan.singleWhere((r) => r['setoran_id'] == a);
              final koreksi = (await db.query('jurnal',
                  where: 'id = ?', whereArgs: [putusan['jurnal_koreksi_id']])).single;
              final asal = (await db.query('jurnal',
                  where: 'kunci_idempoten = ?',
                  whereArgs: ['setoran_konsinyasi:$a:setor'])).single;
              expect(koreksi['jurnal_asal_id'], asal['id']);
            }
          }
        }
      }, timeout: Platform.isWindows ? const Timeout(Duration(minutes: 2)) : null);
    }

    for (final (nominalB, aDulu, buktiSudahTiba) in [
      (27000, true, true),
      (32000, true, false),
      (32000, false, false),
      (32000, true, true),
    ]) {
      test('Retur Tempo gabungan Rp60.000, koreksi B Rp$nominalB, '
          'A dikirim dulu: $aDulu, bukti A sudah tiba: $buktiSudahTiba',
          () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        final lain = await buatNotaCicilan();
        await syncBothDirections();
        await catatCicilan(devA, piutangId, 60000);
        await catatCicilan(devB, piutangId, 60000);
        await catatCicilan(devA, lain.piutangId, 40000);

        Future<String> buatRetur(TransaksiDetail transaksi) async {
          final item = transaksi.items.single;
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: transaksi.transaksi.id,
            alasanRetur: 'Retur Rp40.000 yang memotong seluruh sisa tagihan.',
            items: [ReturItemRequest(
              transaksiItemId: item.item.id,
              batchId: item.batches.single.batchId,
              qtyDasar: 2,
            )],
          );
          final db = devA.appDb.db;
          final retur = (await db.query('retur_penjualan', where: 'transaksi_id = ?',
              whereArgs: [transaksi.transaksi.id])).single;
          expect(retur['nilai_potong_piutang'], 40000);
          final jurnal = (await db.query('jurnal', columns: ['id'],
              where: 'kunci_idempoten = ?',
              whereArgs: ["retur_penjualan:${retur['id']}:nilai"])).single;
          return jurnal['id'] as String;
        }

        final jurnalRetur = await buatRetur(nota);
        final jurnalNotaLain = await buatRetur(lain.nota);
        final koreksiLain = await catatBuktiRefund(devA, jurnalNotaLain, 4000);
        await syncBothDirections();
        final dbA = devA.appDb.db;
        const kolomPembayaran = [
          'id', 'piutang_id', 'tanggal', 'nominal', 'metode',
          'nomor_referensi', 'catatan', 'kasir_id',
        ];
        final pembayaran = await dbA.query(
          'piutang_pembayaran', columns: kolomPembayaran, orderBy: 'id',
        );
        final mutasi = await dbA.rawQuery(bukuMutasiPatch);
        final entitasId = '${SyncKonflik.kelebihanCicilanTempoPrefix}${nota.transaksi.id}';

        Future<List<SyncKonflik>> aktif(SyncRepository repo) async =>
            (await repo.listConflicts(statusFilter: StatusKonflikSync.terbuka))
                .where((tiket) => tiket.entitasId == entitasId ||
                    tiket.entitasId == 'retur-piutang:${nota.transaksi.id}')
                .toList();

        Map<String, Object?> detail(SyncKonflik tiket) =>
            jsonDecode(tiket.detailJson!) as Map<String, Object?>;

        final koreksiA = await catatBuktiRefund(devA, jurnalRetur, 33000);
        final sebelum = (await aktif(devA.syncRepo)).single;
        expect(detail(sebelum)['selisih_refund'], 27000);
        if (buktiSudahTiba) {
          await syncBothDirections();
          expect(detail((await aktif(devB.syncRepo)).single)['selisih_refund'], 27000);
        }

        final repoB = AkuntansiRepository(devB.appDb, clock: devB.clock);
        final akun = {for (final a in await repoB.listAkun()) a.kode: a.id};
        final draf = await repoB.buatJurnalManualDraf(
          template: TemplateJurnalManual.koreksi,
          akunDebitId: akun[AkunKode.piutang]!,
          akunKreditId: akun[AkunKode.kas]!,
          nominal: nominalB,
          tanggal: '2026-12-06',
          noBukti: 'REFUND-B-UJI',
          keterangan: 'Bukti koreksi pengembalian dari perangkat B.',
          jurnalAsalId: jurnalRetur,
          dibuatOleh: 'apj-pembuat',
          aktorPeran: PeranPengguna.apj,
        );
        final peringatan = await repoB.peringatanKoreksiReturTempo(draf);
        expect(peringatan, buktiSudahTiba && nominalB == 32000 ? (
          nomorNota: nota.transaksi.nomorNota,
          kelebihan: 5000,
          pembalikanTanpaBukti: 0,
        ) : null);
        if (peringatan != null) {
          await expectLater(repoB.setujuiJurnalManualDraf(
            drafId: draf.id,
            disetujuiOleh: 'apj-kedua',
            aktorPeran: PeranPengguna.apj,
          ), throwsA(isA<DomainValidationException>()));
        }
        final koreksiB = await repoB.setujuiJurnalManualDraf(
          drafId: draf.id,
          disetujuiOleh: 'apj-kedua',
          aktorPeran: PeranPengguna.apj,
          peringatanTerbaca: peringatan,
        );
        if (!buktiSudahTiba) {
          expect(detail((await aktif(devB.syncRepo)).single)['selisih_refund'], 28000);
        }
        final pertama = aDulu ? devA : devB;
        final kedua = aDulu ? devB : devA;
        for (final dev in [pertama, kedua, pertama]) {
          expect((await dev.syncRepo.syncNow()).failedCount, 0);
        }

        final jurnal = await dbA.query(
          'jurnal', columns: ['id', 'tipe_sumber', 'jurnal_asal_id', 'total_kredit'],
          orderBy: 'id',
        );
        final baris = await dbA.query('jurnal_baris', orderBy: 'id');
        expect(jurnal.where((j) => j['jurnal_asal_id'] == jurnalRetur),
            unorderedEquals([
          {'id': koreksiA, 'tipe_sumber': 'koreksi',
            'jurnal_asal_id': jurnalRetur, 'total_kredit': 33000},
          {'id': koreksiB, 'tipe_sumber': 'koreksi',
            'jurnal_asal_id': jurnalRetur, 'total_kredit': nominalB},
        ]));

        Future<String?> periksaHasil(SyncRepository repo) async {
          final tickets = await aktif(repo);
          if (nominalB == 27000) {
            expect(tickets, isEmpty);
            return null;
          }
          final tiket = tickets.single;
          expect(tiket.isKelebihanRefundRetur, isTrue);
          expect(detail(tiket)['kelebihan_refund'], 5000);
          expect(detail(tiket), isNot(contains('selisih_refund')));
          expect(detail(tiket)['refund_koreksi_retur'], 65000);
          expect((detail(tiket)['jurnal_koreksi_retur'] as List)
              .map((j) => (j['id'], j['nominal'])),
              unorderedEquals([(koreksiA, 33000), (koreksiB, 32000)]));
          expect(tiket.ringkasan, allOf(
            contains(nota.transaksi.nomorNota),
            contains('melebihi sisa sebesar Rp 5.000'),
            contains('REFUND-TAMBAHAN-UJI'),
            contains('REFUND-B-UJI'),
            isNot(contains('bayar kembali')),
          ));
          return tiket.id;
        }

        // v0.9.7 mengarsipkan temuan terdahulu ketika koreksi >= kebutuhan.
        final folder = await Directory.systemTemp.createTemp('apotek-v097-');
        final path = '${folder.path}/apotek.sqlite';
        await dbA.execute('VACUUM INTO ?', [path]);
        final upgraded = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(path, factory: databaseFactoryFfiNoIsolate),
          clock: () => clockA,
        );
        addTearDown(() async {
          await upgraded.close();
          await folder.delete(recursive: true);
        });
        final dbUpgrade = upgraded.appDb.db;
        await dbUpgrade.update('sync_konflik', {
          'detail_json': jsonEncode({...detail(sebelum), 'riwayat_saja': 1}),
        }, where: 'id = ?', whereArgs: [sebelum.id]);
        expect((await upgraded.syncRepo.getConflictById(sebelum.id))!.isRiwayatSaja, isTrue);
        final idHasil = await periksaHasil(upgraded.syncRepo);
        expect(await dbUpgrade.query('jurnal_baris', orderBy: 'id'), baris);

        for (var putaran = 0; putaran <= 3; putaran++) {
          for (final dev in [devA, devB]) {
            final db = dev.appDb.db;
            expect(await periksaHasil(dev.syncRepo), idHasil);
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            expect(await db.query(
              'piutang_pembayaran', columns: kolomPembayaran, orderBy: 'id',
            ), pembayaran);
            expect(await db.query(
              'jurnal', columns: ['id', 'tipe_sumber', 'jurnal_asal_id', 'total_kredit'],
              orderBy: 'id',
            ), jurnal);
            expect(await db.query('jurnal_baris', orderBy: 'id'), baris);
          }
          if (putaran < 3) await syncBothDirections();
        }
        final histori = (await devA.syncRepo.getConflictById(sebelum.id))!;
        expect(histori.isRiwayatSaja, isTrue);
        expect(detail(histori)['selisih_refund'], 27000);
        expect(jurnal.map((j) => j['id']), contains(koreksiLain));
      });
    }

    for (final penandaDulu in [false, true]) {
      test('jurnal koreksi mengurangi selisih retur Tempo biasa, '
          'penanda dulu: $penandaDulu', () async {
        await pairAandB();
        await siapkanStokTempo(hargaSatuan: 10000);
        final (:nota, :piutangId) = await buatNotaCicilan(hargaSatuan: 10000);
        final lain = (await buatNotaCicilan(hargaSatuan: 10000)).nota;
        final notaId = nota.transaksi.id;
        await syncBothDirections();

        final dbA = devA.appDb.db;
        final dbB = devB.appDb.db;
        final refundAwal = penandaDulu ? 0 : 10000;
        const tajuk = 'retur-piutang:';
        if (!penandaDulu) await catatCicilan(devA, piutangId, 60000);

        Future<({String returId, String jurnalId})> retur(
          TransaksiDetail penjualan, {
          required int refund,
        }) async {
          final id = penjualan.transaksi.id;
          final item = penjualan.items.single;
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: id,
            alasanRetur: 'Retur Rp50.000 sebelum cicilan antarperangkat tiba.',
            metodeRefund: refund > 0 ? MetodeBayar.tunai : null,
            items: [
              ReturItemRequest(
                transaksiItemId: item.item.id,
                batchId: item.batches.single.batchId,
                qtyDasar: 5,
              ),
            ],
          );
          final row = (await dbA.query(
            'retur_penjualan', where: 'transaksi_id = ?', whereArgs: [id],
          )).single;
          expect(row['total_nilai_retur'], 50000);
          expect(row['nilai_potong_piutang'], 50000 - refund);
          final returId = row['id'] as String;
          final jurnalId = (await dbA.query(
            'jurnal', columns: ['id'], where: 'kunci_idempoten = ?',
            whereArgs: ['retur_penjualan:$returId:nilai'],
          )).single['id'] as String;
          return (returId: returId, jurnalId: jurnalId);
        }

        final target = await retur(nota, refund: refundAwal);
        final returLain = await retur(lain, refund: 0);
        await catatCicilan(devB, piutangId, penandaDulu ? 60000 : 10000);

        Future<void> ubahAntrean(String id, {required bool tahan}) async {
          expect(await dbA.update(
            'sync_outbox', {'pushed_at': tahan ? '2026-12-06T12:00:00Z' : null},
            where: 'aggregate_id = ?', whereArgs: [id],
          ), 1);
        }

        Future<void> kirim() async {
          for (final dev in [devA, devB, devA]) {
            expect((await dev.syncRepo.syncNow()).failedCount, 0);
          }
        }

        Future<List<SyncKonflik>> aktif(_DeviceEnv dev) async =>
            (await dev.syncRepo.listConflicts(
              statusFilter: StatusKonflikSync.terbuka,
            )).where((tiket) => tiket.entitasId == '$tajuk$notaId').toList();

        Map<String, Object?> detail(SyncKonflik tiket) =>
            jsonDecode(tiket.detailJson!) as Map<String, Object?>;

        Future<SyncKonflik> periksa(
          _DeviceEnv dev, int sisa, int refund, {String? jurnalId}
        ) async {
          final tiket = (await aktif(dev)).single;
          final data = detail(tiket);
          expect(data['selisih_refund'], sisa);
          expect(data['refund_tercatat'], refund);
          expect(data['jurnal_koreksi_retur'], jurnalId == null ? null : [
            {'id': jurnalId, 'no_bukti': 'REFUND-TAMBAHAN-UJI', 'nominal': 4000},
          ]);
          return tiket;
        }

        if (penandaDulu) await ubahAntrean(target.returId, tahan: true);
        await kirim();

        final lamaA = await periksa(devA, 10000, refundAwal);
        final lamaB = penandaDulu ? null : await periksa(devB, 10000, refundAwal);
        const alasanLama = 'Pemeriksaan v0.9.5 sebelum jurnal koreksi.';
        if (penandaDulu) {
          expect(await aktif(devB), isEmpty);
          await devA.syncRepo.selesaikanKonflikNonStok(
            konflikId: lamaA.id, alasanRekonsiliasi: alasanLama,
          );
          expect(await aktif(devA), isEmpty);
        }

        final koreksiLain = await catatBuktiRefund(devA, returLain.jurnalId, 10000);
        await kirim();
        if (penandaDulu) {
          expect((await aktif(devB)).single.menungguBuktiRetur, isTrue);
          expect(await aktif(devA), isEmpty);
        } else {
          expect((await periksa(devA, 10000, refundAwal)).id, lamaA.id);
          expect((await periksa(devB, 10000, refundAwal)).id, lamaB!.id);
        }

        final koreksiAwal = await catatBuktiRefund(devA, target.jurnalId, 4000);
        if (penandaDulu) {
          await ubahAntrean(koreksiAwal, tahan: true);
        } else {
          await kirim();
          await periksa(devB, 6000, refundAwal + 4000, jurnalId: koreksiAwal);
        }
        final sebagian = await periksa(
          devA, 6000, refundAwal + 4000, jurnalId: koreksiAwal,
        );
        expect(sebagian.id, isNot(lamaA.id));
        expect(detail(sebagian)['bukti_retur'], isNot(detail(lamaA)['bukti_retur']));
        expect(sebagian.ringkasan, allOf(
          contains('Rp 6.000'), contains('Rp 4.000'), contains('REFUND-TAMBAHAN-UJI'),
        ));
        const alasanBaru = 'Cocokkan cicilan, retur, dan jurnal Rp4.000.';
        final SyncKonflik sebagianB;
        if (penandaDulu) {
          await devA.syncRepo.selesaikanKonflikNonStok(
            konflikId: sebagian.id, alasanRekonsiliasi: alasanBaru,
          );
          await kirim();
          expect((await aktif(devB)).single.menungguBuktiRetur, isTrue);
          expect(await dbB.query('jurnal', where: 'id = ?', whereArgs: [koreksiAwal]),
              isEmpty);
          await ubahAntrean(koreksiAwal, tahan: false);
          await kirim();
          expect((await aktif(devB)).single.menungguBuktiRetur, isTrue);
          expect(await dbB.query('jurnal', where: 'id = ?', whereArgs: [koreksiAwal]),
              hasLength(1));
          await ubahAntrean(target.returId, tahan: false);
          await kirim();
          for (final dev in [devA, devB]) {
            expect(await aktif(dev), isEmpty);
            final selesai = (await dev.syncRepo.getConflictById(sebagian.id))!;
            expect(selesai.status, StatusKonflikSync.selesai);
            expect(selesai.alasanRekonsiliasi, alasanBaru);
            expect(selesai.detailJson, sebagian.detailJson);
          }
          sebagianB = sebagian;
        } else {
          sebagianB = await periksa(
            devB, 6000, refundAwal + 4000, jurnalId: koreksiAwal,
          );
        }

        final koreksiSisa = await catatBuktiRefund(
          devA, target.jurnalId, 6000, peran: 'refund-susulan',
        );
        const jejak = [
          ...jejakCicilan,
          ('retur_penjualan', ['id', 'transaksi_id', 'nilai_potong_piutang']),
          ('retur_penjualan_item', null),
        ];
        final mutasi = await dbA.rawQuery(bukuMutasiPatch);
        final buku = {
          for (final (table, columns) in jejak)
            table: await dbA.query(table, columns: columns, orderBy: 'id'),
        };
        final daftarKoreksi = await dbA.query(
          'jurnal', columns: ['id', 'total_kredit', 'jurnal_asal_id'],
          where: "tipe_sumber = 'koreksi'",
        );
        expect(daftarKoreksi, unorderedEquals([
          {'id': koreksiLain, 'total_kredit': 10000, 'jurnal_asal_id': returLain.jurnalId},
          {'id': koreksiAwal, 'total_kredit': 4000, 'jurnal_asal_id': target.jurnalId},
          {'id': koreksiSisa, 'total_kredit': 6000, 'jurnal_asal_id': target.jurnalId},
        ]));
        await kirim();

        Map<String, List<Map<String, Object?>>>? histori;
        for (var putaran = 0; putaran <= 3; putaran++) {
          final tiketKeduaPerangkat = <String, List<Map<String, Object?>>>{};
          for (final (nama, dev, tiketLama, tiketSebagian) in [
            ('A', devA, lamaA, sebagian),
            ('B', devB, lamaB ?? lamaA, sebagianB),
          ]) {
            expect(await aktif(dev), isEmpty);
            final lama = (await dev.syncRepo.getConflictById(tiketLama.id))!;
            expect(lama.isTerbuka, isFalse);
            expect(detail(lama)['selisih_refund'], 10000);
            expect(detail(lama)['bukti_retur'], detail(tiketLama)['bukti_retur']);
            expect(lama.alasanRekonsiliasi, penandaDulu ? alasanLama : null);
            final riwayat = (await dev.syncRepo.getConflictById(tiketSebagian.id))!;
            expect(riwayat.isTerbuka, isFalse);
            expect(riwayat.isRiwayatSaja, !penandaDulu);
            expect(riwayat.alasanRekonsiliasi, penandaDulu ? alasanBaru : null);
            expect(detail(riwayat)['selisih_refund'], 6000);
            expect(detail(riwayat)['jurnal_koreksi_retur'],
                detail(tiketSebagian)['jurnal_koreksi_retur']);
            final db = dev.appDb.db;
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            for (final (table, columns) in jejak) {
              expect(await db.query(table, columns: columns, orderBy: 'id'), buku[table]);
            }
            tiketKeduaPerangkat[nama] = await db.query('sync_konflik', orderBy: 'id');
          }
          histori ??= tiketKeduaPerangkat;
          expect(tiketKeduaPerangkat, histori);
          if (putaran < 3) await kirim();
        }

        Future<String> setujuiDraf(
          _DeviceEnv dev, int nominal, {
          bool balik = false,
          String? jurnalAsalId,
          int kelebihan = 0,
          int pembalikan = 0,
        }) async {
          final repo = AkuntansiRepository(dev.appDb, clock: dev.clock);
          final akun = {for (final a in await repo.listAkun()) a.kode: a.id};
          final draf = await repo.buatJurnalManualDraf(
            template: TemplateJurnalManual.koreksi,
            akunDebitId: akun[balik ? AkunKode.kas : AkunKode.piutang]!,
            akunKreditId: akun[balik ? AkunKode.piutang : AkunKode.kas]!,
            nominal: nominal,
            tanggal: '2026-12-06',
            noBukti: 'UJIAN-$nominal',
            keterangan: 'Bukti koreksi pengembalian dari petugas.',
            jurnalAsalId: jurnalAsalId ?? target.jurnalId,
            dibuatOleh: 'apj-pembuat',
            aktorPeran: PeranPengguna.apj,
          );
          final peringatan = await repo.peringatanKoreksiReturTempo(draf);
          expect(peringatan, kelebihan == 0 && pembalikan == 0 ? null : (
            nomorNota: nota.transaksi.nomorNota,
            kelebihan: kelebihan,
            pembalikanTanpaBukti: pembalikan,
          ));
          Future<String> setujui(String petugas, {PeringatanKoreksiReturTempo? baca}) =>
              repo.setujuiJurnalManualDraf(
                drafId: draf.id,
                disetujuiOleh: petugas,
                aktorPeran: PeranPengguna.apj,
                peringatanTerbaca: baca,
              );
          await expectLater(setujui('apj-pembuat', baca: peringatan),
              throwsA(isA<AuthorizationException>()));
          if (peringatan != null) {
            await expectLater(setujui('apj-kedua'),
                throwsA(isA<DomainValidationException>()));
          }
          return setujui('apj-kedua', baca: peringatan);
        }

        final balikSisa = await setujuiDraf(
          devA, 6000, balik: true, jurnalAsalId: koreksiSisa,
        );
        await kirim();

        Future<void> periksaPembalikan(int sisa, List<String> bukti) async {
          for (final dev in [devA, devB]) {
            final data = detail((await aktif(dev)).single);
            expect(data['selisih_refund'], sisa);
            expect(data['kelebihan_refund'], isNull);
            final jurnal = data['jurnal_koreksi_retur'] as List;
            expect(jurnal.map((row) => (row as Map)['id']), unorderedEquals(bukti));
          }
        }

        final buktiBalik = [koreksiAwal, koreksiSisa, balikSisa];
        await periksaPembalikan(6000, buktiBalik);

        if (penandaDulu) {
          final induk = await catatBuktiRefund(
            devA, target.jurnalId, 6000, peran: 'induk-uji-tertunda',
          );
          await ubahAntrean(induk, tahan: true);
          final anak = await setujuiDraf(
            devA, 6000, balik: true, jurnalAsalId: induk,
          );
          expect((await devA.syncRepo.syncNow()).failedCount, 0);
          expect((await devB.syncRepo.syncNow()).failedCount, greaterThan(0));
          expect(await dbB.query('jurnal', where: 'id = ?', whereArgs: [anak]), isEmpty);
          expect(detail((await aktif(devB)).single)['selisih_refund'], 6000);
          await ubahAntrean(induk, tahan: false);
          await kirim();
          expect(await dbB.query('jurnal', where: 'id = ?', whereArgs: [anak]), hasLength(1));
          final draf = (await dbA.query(
            'jurnal_manual_draf', where: 'jurnal_id = ?', whereArgs: [anak],
          )).single;
          final dipulihkan = (await dbB.query(
            'jurnal_manual_draf', where: 'id = ?', whereArgs: [draf['id']],
          )).single;
          expect(dipulihkan['status'], StatusJurnalManualDraf.disetujui.value);
          expect(dipulihkan['jurnal_id'], anak);
          buktiBalik.addAll([induk, anak]);
          await periksaPembalikan(6000, buktiBalik);
        }

        final balikAwal = await setujuiDraf(
          devA, 4000, balik: true, jurnalAsalId: koreksiAwal,
        );
        buktiBalik.add(balikAwal);
        await kirim();
        await periksaPembalikan(10000, buktiBalik);

        final lebihA = await setujuiDraf(devA, 8000);
        final lebihB = await setujuiDraf(devB, 7000);
        expect(detail((await aktif(devA)).single)['selisih_refund'], 2000);
        expect(detail((await aktif(devB)).single)['selisih_refund'], 3000);
        final buktiLebih = [...buktiBalik, lebihA, lebihB];
        final jurnalBaru = buktiLebih.where((id) => ![koreksiAwal, koreksiSisa].contains(id)).toSet();

        final pertama = penandaDulu ? devA : devB;
        final kedua = penandaDulu ? devB : devA;
        for (final dev in [pertama, kedua, pertama]) {
          expect((await dev.syncRepo.syncNow()).failedCount, 0);
        }

        Map<String, List<String>>? tiketAktif;
        for (var putaran = 0; putaran <= 3; putaran++) {
          final idPerangkat = <String, List<String>>{};
          for (final (nama, dev) in [('A', devA), ('B', devB)]) {
            final tiket = (await aktif(dev)).single;
            final data = detail(tiket);
            expect(tiket.isKelebihanRefundRetur, isTrue);
            expect(data['kelebihan_refund'], 5000);
            expect(data['selisih_refund'], isNull);
            expect(data['refund_tercatat'], refundAwal + 15000);
            expect(tiket.ringkasan, allOf(
              contains(nota.transaksi.nomorNota),
              contains('Rp 5.000'),
              contains('UJIAN-8000'),
              contains('UJIAN-7000'),
            ));
            final daftarBukti = data['jurnal_koreksi_retur'] as List;
            expect(daftarBukti.map((jurnal) => (jurnal as Map)['id']),
                unorderedEquals(buktiLebih));
            final db = dev.appDb.db;
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            for (final (table, columns) in jejak) {
              final rows = await db.query(table, columns: columns, orderBy: 'id');
              expect(rows.where((row) => !jurnalBaru.contains(row[
                table == 'jurnal_baris' ? 'jurnal_id' : 'id'
              ])), buku[table]);
              if (table == 'jurnal_baris') {
                final tambahan = rows.where((row) => jurnalBaru.contains(row['jurnal_id']));
                expect(tambahan, hasLength(jurnalBaru.length * 2));
              }
            }
            expect((await db.query(
              'jurnal', columns: ['id'], where: "tipe_sumber = 'koreksi'",
            )).map((row) => row['id']), unorderedEquals([koreksiLain, ...buktiLebih]));
            idPerangkat[nama] = (await db.query('sync_konflik', orderBy: 'id'))
                .map((row) => row['id'] as String).toList();
          }
          tiketAktif ??= idPerangkat;
          expect(idPerangkat, tiketAktif);
          if (putaran < 3) await kirim();
        }

        if (penandaDulu) {
          final selesai = (await aktif(devA)).single;
          await devA.syncRepo.selesaikanKonflikNonStok(
            konflikId: selesai.id, alasanRekonsiliasi: 'Bukti kelebihan Rp5.000 diperiksa.',
          );
          await kirim();
          expect(await aktif(devA), isEmpty);
          expect(await aktif(devB), isEmpty);
        }

        final tambahan = await setujuiDraf(devA, 1000, kelebihan: 6000);
        await kirim();
        for (final dev in [devA, devB]) {
          final data = detail((await aktif(dev)).single);
          expect(data['kelebihan_refund'], 6000);
          final bukti = data['jurnal_koreksi_retur'] as List;
          expect(bukti.whereType<Map>().singleWhere((jurnal) => jurnal['id'] == tambahan),
              {'id': tambahan, 'no_bukti': 'UJIAN-1000', 'nominal': 1000});
        }

        final pembalikan = await setujuiDraf(
          devA, refundAwal + 19000, balik: true, pembalikan: 3000,
        );
        await kirim();
        for (final dev in [devA, devB]) {
          final tiket = (await aktif(dev)).single;
          final data = detail(tiket);
          expect(tiket.isBuktiRefundReturTidakKonsisten, isTrue);
          expect(tiket.ringkasan, contains('Rp 3.000'));
          expect(data['pembalikan_tanpa_bukti'], 3000);
          expect(data.keys.toSet().intersection({
            'selisih_refund', 'kelebihan_refund', 'refund_tercatat',
            'refund_koreksi_retur',
          }), isEmpty);
          final bukti = data['jurnal_koreksi_retur'] as List;
          expect(bukti.whereType<Map>().singleWhere((jurnal) => jurnal['id'] == pembalikan), {
            'id': pembalikan,
            'no_bukti': 'UJIAN-${refundAwal + 19000}',
            'nominal': -(refundAwal + 19000),
          });
          final db = dev.appDb.db;
          expect(await db.rawQuery(bukuMutasiPatch), mutasi);
          expect((await db.query('jurnal', where: 'id = ?', whereArgs: [pembalikan]))
              .single['total_debit'], refundAwal + 19000);
        }
      });
    }

    for (final penandaDulu in [false, true]) {
      test('pembaruan penyelesaian koreksi retur v0.9.3, penanda dulu: $penandaDulu',
          () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        final notaId = nota.transaksi.id;
        await syncBothDirections();
        await catatCicilan(devA, piutangId, 60000);
        final item = nota.items.single;
        await devA.trxRepo.catatReturPenjualan(
          transaksiId: notaId,
          alasanRetur: 'Retur Rp40.000 pada nota Tempo.',
          items: [ReturItemRequest(
            transaksiItemId: item.item.id,
            batchId: item.batches.single.batchId,
            qtyDasar: 2,
          )],
        );
        await catatCicilan(devB, piutangId, 60000);
        await syncBothDirections();

        final dbA = devA.appDb.db;
        final retur = await dbA.query(
          'retur_penjualan',
          columns: ['id', 'nilai_potong_piutang', 'total_nilai_retur'],
          where: 'transaksi_id = ?',
          whereArgs: [notaId],
          orderBy: 'id',
        );
        final jurnalRetur = (await dbA.query(
          'jurnal',
          columns: ['id'],
          where: 'kunci_idempoten = ?',
          whereArgs: ["retur_penjualan:${retur.single['id']}:nilai"],
        )).single['id'] as String;
        final koreksi = await catatBuktiRefund(devA, jurnalRetur, 10000);
        if (penandaDulu) {
          expect(await dbA.update(
            'sync_outbox', {'pushed_at': '2026-12-06T12:00:00Z'},
            where: 'aggregate_id = ?', whereArgs: [koreksi],
          ), 1);
        }

        final pembayaran = await dbA.query(
          'piutang_pembayaran',
          columns: ['id', 'nominal', 'tanggal', 'metode', 'nomor_referensi'],
          where: 'piutang_id = ?',
          whereArgs: [piutangId],
          orderBy: 'id',
        );
        String hashBukti(List<Object?> bukti) =>
            sha256.convert(utf8.encode(jsonEncode(bukti))).toString();
        final buktiRetur = hashBukti([
          notaId,
          [
            for (final bukti in pembayaran)
              {'id': bukti['id'], 'nominal': bukti['nominal']},
          ],
          retur,
        ]);
        final entitasId = '${SyncKonflik.kelebihanCicilanTempoPrefix}$notaId';
        final idV093 = hashBukti([
          entitasId,
          50000,
          for (final bukti in pembayaran) [bukti['id'], bukti['nominal']],
          buktiRetur,
        ]);
        await dbA.insert('sync_konflik', SyncKonflik(
          id: 'tiket-gabungan-v092',
          tipeKonflik: TipeKonflikSync.jurnalBeracun,
          tingkat: TingkatKonflikSync.sedang,
          status: StatusKonflikSync.selesai,
          entitasId: 'retur-piutang:$notaId',
          ringkasan: 'Tiket gabungan Rp60.000.',
          detailJson: jsonEncode({
            'transaksi_id': notaId,
            'selisih_refund': 60000,
            'refund_tercatat': 0,
          }),
          createdAt: '2026-12-06T09:00:00Z',
        ).toDbMap());
        // Bentuk tiket yang disimpan v0.9.3 sesudah membaca tiket gabungan lama.
        await dbA.insert('sync_konflik', SyncKonflik(
          id: idV093,
          tipeKonflik: TipeKonflikSync.jurnalBeracun,
          tingkat: TingkatKonflikSync.sedang,
          status: StatusKonflikSync.terbuka,
          entitasId: entitasId,
          ringkasan: 'Perlu verifikasi selisih cicilan dan retur Rp50.000.',
          detailJson: jsonEncode({
            'transaksi_id': notaId,
            'nomor_nota': nota.transaksi.nomorNota,
            'tagihan_awal': 100000,
            'total_dibayar': 120000,
            'selisih_refund': 50000,
            'pembayaran': pembayaran,
            'bukti_retur_lama': buktiRetur,
          }),
          createdAt: '2026-12-06T10:00:00Z',
        ).toDbMap());
        await devA.syncRepo.selesaikanKonflikNonStok(
          konflikId: idV093,
          alasanRekonsiliasi: 'Bukti koreksi Rp10.000 sudah diperiksa.',
        );
        if (!penandaDulu) {
          expect(await dbA.update(
            'sync_outbox', {'pushed_at': '2026-12-06T12:00:00Z'},
            where: 'aggregate_id = ?', whereArgs: [idV093],
          ), 1);
        }
        final directory = await Directory.systemTemp.createTemp('apotek-v093-');
        final path = '${directory.path}/apotek.sqlite';
        await dbA.execute('VACUUM INTO ?', [path]);
        final utama = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(
            path, factory: databaseFactoryFfiNoIsolate,
          ),
          clock: () => clockA,
        );
        addTearDown(() async {
          await utama.close();
          await directory.delete(recursive: true);
        });

        Future<List<int>> sisaAktif(_DeviceEnv dev) async =>
            (await dev.syncRepo.listConflicts(
              statusFilter: StatusKonflikSync.terbuka,
            )).map((tiket) => (jsonDecode(tiket.detailJson!) as Map)
                ['selisih_refund'] as int).toList();

        Future<void> kirimDariUtama() async {
          expect((await utama.syncRepo.syncNow()).failedCount, 0);
          expect((await devB.syncRepo.syncNow()).failedCount, 0);
        }

        expect(await sisaAktif(utama), isEmpty);
        await kirimDariUtama();
        expect(await sisaAktif(devB),
            unorderedEquals(penandaDulu ? [20000, 40000] : [50000]));
        final tiketB = await devB.syncRepo.getConflictById(idV093);
        expect(tiketB?.status, penandaDulu ? StatusKonflikSync.selesai : null);
        final dbUtama = utama.appDb.db;
        expect(await dbUtama.update(
          'sync_outbox', {'pushed_at': null},
          where: 'aggregate_id = ?', whereArgs: [penandaDulu ? koreksi : idV093],
        ), 1);
        await kirimDariUtama();
        final mutasi = await dbUtama.rawQuery(bukuMutasiPatch);

        for (var putaran = 0; putaran < 3; putaran++) {
          for (final dev in [utama, devB]) {
            expect(await sisaAktif(dev), isEmpty);
            final historis = await dev.syncRepo.getConflictById(idV093);
            expect(historis!.status, StatusKonflikSync.selesai);
            expect(historis.alasanRekonsiliasi, 'Bukti koreksi Rp10.000 sudah diperiksa.');
            expect(jsonDecode(historis.detailJson!)['bukti_retur_lama'], buktiRetur);
            final db = dev.appDb.db;
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            expect(await db.query('jurnal', columns: ['id'],
                where: "tipe_sumber = 'koreksi'"), [{'id': koreksi}]);
          }
          if (putaran < 2) await kirimDariUtama();
        }

        await catatBuktiRefund(utama, jurnalRetur, 10000, peran: 'refund-susulan');
        await kirimDariUtama();
        for (final dev in [utama, devB]) {
          expect(await sisaAktif(dev), [40000]);
          expect((await dev.syncRepo.getConflictById(idV093))!.status,
              StatusKonflikSync.selesai);
          expect(await dev.appDb.db.rawQuery(bukuMutasiPatch), mutasi);
        }
      });
    }

    for (final (label, koreksiDulu, nominalKoreksi, notaLain) in [
      ('koreksi dulu', true, 60000, false),
      ('cicilan dulu, dua tiket tersimpan', false, 60000, false),
      ('koreksi penuh', false, 70000, false),
      ('koreksi milik nota lain', false, 60000, true),
    ]) {
      test('jurnal koreksi retur mengurangi selisih cicilan susulan: $label',
          () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        final notaId = nota.transaksi.id;
        final notaKoreksi = notaLain
            ? (await buatNotaCicilan()).nota
            : nota;
        await syncBothDirections();
        final cicilanA = await catatCicilan(devA, piutangId, 60000);
        for (final detail in [nota, if (notaLain) notaKoreksi]) {
          final item = detail.items.single;
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: detail.transaksi.id,
            alasanRetur: 'Retur Rp40.000 seluruhnya memotong Piutang.',
            items: [ReturItemRequest(
              transaksiItemId: item.item.id,
              batchId: item.batches.single.batchId,
              qtyDasar: 2,
            )],
          );
        }
        final cicilanB = await catatCicilan(devB, piutangId, 60000);
        final pembayaranB = await devB.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutangId,
          tanggalInput: '2026-12-06',
          nominal: 10000,
          metode: MetodeBayar.tunai,
          nomorReferensi: 'BUKTI-SUSULAN',
        );
        final cicilanSusulan = pembayaranB.riwayat
            .singleWhere((bukti) => bukti.nomorReferensi == 'BUKTI-SUSULAN').id;
        final dbB = devB.appDb.db;
        final jurnalSusulan = (await dbB.query(
          'jurnal',
          columns: ['id'],
          where: 'kunci_idempoten = ?',
          whereArgs: ['pelunasan_piutang:$cicilanSusulan:piutang'],
        )).single['id'];
        const kiriman = 'aggregate_id IN (?, ?)';
        final argumen = [cicilanSusulan, jurnalSusulan];
        expect(await dbB.update(
          'sync_outbox', {'pushed_at': '2026-12-06T12:00:00Z'},
          where: kiriman, whereArgs: argumen,
        ), 2);

        final dbA = devA.appDb.db;
        const idLama = 'tiket-gabungan-v092-selesai';
        final tiketLama = <String, Object?>{
          'id': idLama,
          'tipe_konflik': 'jurnal_beracun',
          'tingkat': 'sedang',
          'status': 'selesai',
          'entitas_id': 'retur-piutang:$notaId',
          'ringkasan': 'Kelebihan pembayaran Rp60.000 setelah retur.',
          'detail_json': jsonEncode({
            'transaksi_id': notaId,
            'nomor_nota': nota.transaksi.nomorNota,
            'piutang_lokal_id': piutangId,
            'selisih_refund': 60000,
            'refund_tercatat': 0,
          }),
          'created_at': '2026-12-06T10:00:00Z',
          'nomor_rekonsiliasi': 'REC-20261206-A-0001',
          'diselesaikan_pada': '2026-12-06T10:30:00Z',
          'alasan_rekonsiliasi': 'Pemeriksaan lama.',
          'diselesaikan_oleh': 'Owner',
        };
        await dbA.insert('sync_konflik', tiketLama);
        await syncBothDirections();
        final riwayatLama = (await dbA.query(
          'sync_konflik', where: 'id = ?', whereArgs: [idLama],
        )).single;
        await dbA.delete('sync_konflik', where: 'id != ?', whereArgs: [idLama]);
        expect(await dbA.getVersion(), AppDatabase.schemaVersion);
        await dbA.execute('DROP TABLE piutang_void_refund_snapshot');
        final directory = await Directory.systemTemp.createTemp('apotek-refund-');
        final path = '${directory.path}/apotek.sqlite';
        await dbA.execute('VACUUM INTO ?', [path]);
        final utama = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(
            path, factory: databaseFactoryFfiNoIsolate,
          ),
          clock: () => clockA,
        );
        addTearDown(() async {
          await utama.close();
          await directory.delete(recursive: true);
        });

        Future<List<SyncKonflik>> tiketAktif(_DeviceEnv dev) =>
            dev.syncRepo.listConflicts(statusFilter: StatusKonflikSync.terbuka);

        int selisih(SyncKonflik tiket) =>
            (jsonDecode(tiket.detailJson!) as Map)['selisih_refund'] as int;

        final sebelum = (await tiketAktif(utama)).single;
        expect(selisih(sebelum), 60000);
        expect(sebelum.ringkasan, contains('Perlu verifikasi'));
        final tiketLamaB = await tiketAktif(devB);
        expect(tiketLamaB.map(selisih), unorderedEquals([30000, 40000]));

        final retur = (await dbB.query(
          'retur_penjualan', where: 'transaksi_id = ?',
          whereArgs: [notaKoreksi.transaksi.id],
        )).single;
        final jurnalRetur = (await dbB.query(
          'jurnal', columns: ['id'], where: 'kunci_idempoten = ?',
          whereArgs: ["retur_penjualan:${retur['id']}:nilai"],
        )).single['id'] as String;

        Future<void> kirimDariPendamping() async {
          expect((await devB.syncRepo.syncNow()).failedCount, 0);
          expect((await utama.syncRepo.syncNow()).failedCount, 0);
        }

        Future<void> kirimCicilanSusulan() async {
          expect(await dbB.update(
            'sync_outbox', {'pushed_at': null},
            where: kiriman, whereArgs: argumen,
          ), 2);
          await kirimDariPendamping();
        }

        final tiketSebelumKoreksi = <SyncKonflik>[];
        if (!koreksiDulu) {
          await kirimCicilanSusulan();
          tiketSebelumKoreksi.addAll(await tiketAktif(utama));
          expect(tiketSebelumKoreksi.map(selisih), unorderedEquals([30000, 40000]));
        }
        final jurnalKoreksi = await catatBuktiRefund(devB, jurnalRetur, nominalKoreksi);
        final sisaDiharapkan = <int>[
          if (notaLain) ...[30000, 40000] else if (nominalKoreksi < 70000) 10000,
        ];
        expect((await tiketAktif(devB)).map(selisih), unorderedEquals(sisaDiharapkan));
        await kirimDariPendamping();
        if (koreksiDulu) {
          expect(await tiketAktif(utama), isEmpty);
          await kirimCicilanSusulan();
        }

        const jejakRetur = [
          ...jejakCicilan,
          ('retur_penjualan', [
            'id', 'transaksi_id', 'total_nilai_retur', 'nilai_potong_piutang',
          ]),
          ('retur_penjualan_item', null),
        ];
        final buku = {
          for (final (table, columns) in jejakRetur)
            table: await dbB.query(table, columns: columns, orderBy: 'id'),
        };
        final mutasi = await dbB.rawQuery(bukuMutasiPatch);
        final koreksi = (await dbB.query(
          'jurnal',
          where: "tipe_sumber = 'koreksi'",
        )).single;
        expect(koreksi['id'], jurnalKoreksi);
        expect(koreksi['jurnal_asal_id'], jurnalRetur);
        expect(koreksi['total_kredit'], nominalKoreksi);

        String? idTemuan;
        for (var putaran = 0; putaran < 3; putaran++) {
          for (final dev in [utama, devB]) {
            final db = dev.appDb.db;
            final aktif = await tiketAktif(dev);
            expect(aktif.map(selisih), unorderedEquals(sisaDiharapkan));
            if (!notaLain && nominalKoreksi < 70000) {
              final tiket = aktif.single;
              idTemuan ??= tiket.id;
              expect(tiket.id, idTemuan);
              expect(tiket.entitasId, '${SyncKonflik.kelebihanCicilanTempoPrefix}$notaId');
              expect(selisih(tiket), 10000);
              expect(tiket.ringkasan, contains('REFUND-TAMBAHAN-UJI'));
              final detail = jsonDecode(tiket.detailJson!) as Map;
              expect(detail['refund_koreksi_retur'], 60000);
              expect(detail['jurnal_koreksi_retur'], [
                {'id': jurnalKoreksi, 'no_bukti': 'REFUND-TAMBAHAN-UJI', 'nominal': 60000},
              ]);
            }
            final piutang = (await dev.keuanganRepo.listPiutang())
                .singleWhere((detail) => detail.piutang.transaksiId == notaId);
            expect(piutang.riwayat.map((bayar) => bayar.id),
                unorderedEquals([cicilanA, cicilanB, cicilanSusulan]));
            expect(piutang.piutang.sisaPiutang, 0);
            expect(await db.rawQuery(bukuMutasiPatch), mutasi);
            final refund = (await db.rawQuery('''
              SELECT COALESCE(SUM(b.kredit - b.debit), 0) AS nominal
              FROM jurnal k JOIN jurnal asal ON asal.id = k.jurnal_asal_id
              JOIN retur_penjualan r ON asal.kunci_idempoten = 'retur_penjualan:' || r.id || ':nilai'
              JOIN jurnal_baris b ON b.jurnal_id = k.id JOIN akun a ON a.id = b.akun_id
              WHERE k.tipe_sumber = 'koreksi' AND r.transaksi_id = ? AND a.kode = ?
            ''', [notaId, AkunKode.kas])).single['nominal'] as int;
            expect(refund, notaLain ? 0 : nominalKoreksi);
            final masuk = await db.rawQuery('''
              SELECT m.batch_id, m.efek_stok_aktif, m.efek_stok_karantina,
                     i.qty_dasar, i.nilai_retur_item
              FROM retur_penjualan r JOIN mutasi_stok m
                ON m.jenis_ref = 'retur_penjualan' AND m.no_dokumen_ref = r.nomor_retur
              LEFT JOIN retur_penjualan_item i ON i.retur_penjualan_id = r.id
                AND i.mutasi_stok_id = m.id AND i.batch_id = m.batch_id
              WHERE r.transaksi_id = ?
            ''', [notaId]);
            expect(masuk.single, {
              'batch_id': nota.items.single.batches.single.batchId,
              'efek_stok_aktif': 0, 'efek_stok_karantina': 2,
              'qty_dasar': 2, 'nilai_retur_item': 40000,
            });
            const kewajiban = 60000 + 60000 + 10000 - (100000 - 40000);
            expect(aktif.fold<int>(0, (n, t) => n + selisih(t)), kewajiban - refund);
            final alokasi = await db.rawQuery('''
              SELECT p.id, p.nominal,
                SUM(CASE WHEN a.kode = ? THEN b.debit - b.kredit ELSE 0 END) AS piutang,
                SUM(CASE WHEN a.kode = ? THEN b.kredit - b.debit ELSE 0 END) AS kas
              FROM piutang_pembayaran p
              LEFT JOIN jurnal j ON j.sumber_id = p.id AND j.tipe_sumber = 'pembalikan_bayar'
              LEFT JOIN jurnal_baris b ON b.jurnal_id = j.id
              LEFT JOIN akun a ON a.id = b.akun_id
              WHERE p.piutang_id = ? GROUP BY p.id
            ''', [AkunKode.piutang, AkunKode.kas, piutangId]);
            final awalTerpilih = cicilanA.compareTo(cicilanB) > 0 ? cicilanA : cicilanB;
            expect(alokasi, hasLength(3));
            for (final row in alokasi) {
              final susulan = row['id'] == cicilanSusulan;
              final porsi = susulan ? (refund == 70000 ? 0 : 10000)
                  : (row['id'] == awalTerpilih && refund == 0 ? 20000 : 0);
              expect(row['nominal'], susulan ? 10000 : 60000);
              expect(row['piutang'], porsi, reason: row['id'].toString());
              expect(row['kas'], porsi, reason: row['id'].toString());
            }
            expect(await db.rawQuery('''
              SELECT j.id FROM jurnal j LEFT JOIN jurnal_baris b ON b.jurnal_id = j.id
              WHERE j.tipe_sumber IN ('pembalikan_bayar', 'pelunasan_piutang', 'koreksi')
              GROUP BY j.id HAVING COUNT(b.id) != 2 OR SUM(b.debit) != SUM(b.kredit)
                OR SUM(b.debit) != j.total_debit OR SUM(b.kredit) != j.total_kredit
            '''), isEmpty);
            await periksaKasCicilan(db, piutangId, potongan: 40000, refund: refund);
            for (final (table, columns) in jejakRetur) {
              expect(await db.query(table, columns: columns, orderBy: 'id'), buku[table]);
            }
            if (!notaLain) {
              final riwayat = await dev.syncRepo.listConflicts();
              final tiketTerdahulu = identical(dev, utama)
                  ? tiketSebelumKoreksi
                  : tiketLamaB;
              for (final tiket in tiketTerdahulu) {
                final lama = riwayat.singleWhere((temuan) => temuan.id == tiket.id);
                expect(lama.isRiwayatSaja, isTrue);
                expect(lama.ringkasan, tiket.ringkasan);
              }
            }
          }
          final dbUtama = utama.appDb.db;
          expect((await dbUtama.query(
            'sync_konflik', where: 'id = ?', whereArgs: [idLama],
          )).single, riwayatLama);
          if (putaran < 2) {
            expect((await devB.syncRepo.syncNow()).appliedCount, 0);
            expect((await utama.syncRepo.syncNow()).appliedCount, 0);
          }
        }
      });
    }

    for (final (statusTiketLama, penerimaPunyaTiketLama, refundTambahan) in [
      (null, false, 0),
      ('terbuka', true, 0),
      ('selesai', true, 0),
      ('selesai', true, 10000),
      ('selesai', true, 60000),
      ('terbuka', false, 0),
    ]) {
      test('pemeriksaan SQLite v0.9.2 dengan tiket retur '
          '${statusTiketLama ?? 'tidak ada'}, tiket lama di penerima: '
          '$penerimaPunyaTiketLama, refund: $refundTambahan',
          () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        await syncBothDirections();
        final cicilanA = await catatCicilan(devA, piutangId, 60000);
        final cicilanB = await catatCicilan(devB, piutangId, 60000);
        final notaId = nota.transaksi.id;
        if (statusTiketLama != null) {
          final item = nota.items.single;
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: notaId,
            alasanRetur: 'Retur Rp40.000 pada v0.9.2',
            items: [ReturItemRequest(
              transaksiItemId: item.item.id,
              batchId: item.batches.single.batchId,
              qtyDasar: 2,
            )],
          );
        }
        final dbA = devA.appDb.db;
        final dbB = devB.appDb.db;
        const idTiketLama = 'tiket-retur-v092-a';
        final tiketLama = <String, Object?>{
          'id': idTiketLama,
          'tipe_konflik': 'jurnal_beracun',
          'tingkat': 'sedang',
          'status': statusTiketLama,
          'entitas_id': 'retur-piutang:$notaId',
          'ringkasan': 'Kelebihan pembayaran Rp 60.000 setelah retur.',
          'detail_json': jsonEncode({
            'transaksi_id': notaId,
            'nomor_nota': nota.transaksi.nomorNota,
            'piutang_lokal_id': piutangId,
            'selisih_refund': 60000,
            'refund_tercatat': 0,
          }),
          'created_at': '2026-12-06T10:00:00Z',
          if (statusTiketLama == 'selesai') ...{
            'nomor_rekonsiliasi': 'REC-20261206-A-0001',
            'diselesaikan_pada': '2026-12-06T10:30:00Z',
            'alasan_rekonsiliasi': 'Bukti lama sudah diperiksa.',
            'diselesaikan_oleh': 'Owner',
          },
        };
        expect(await dbA.getVersion(), AppDatabase.schemaVersion);
        final remotePayment = (await dbB.query(
          'piutang_pembayaran', where: 'id = ?', whereArgs: [cicilanB],
        )).single;
        final remoteJournal = (await dbB.query(
          'jurnal',
          where: 'kunci_idempoten = ?',
          whereArgs: ['pelunasan_piutang:$cicilanB:piutang'],
        )).single;
        await dbA.transaction((txn) async {
          await txn.insert('piutang_pembayaran', remotePayment);
          await txn.insert('jurnal', remoteJournal);
          for (final row in await dbB.query('jurnal_baris',
              where: 'jurnal_id = ?', whereArgs: [remoteJournal['id']])) {
            await txn.insert('jurnal_baris', row);
          }
          await txn.update('piutang', {'sisa_piutang': 0, 'status': 'lunas'},
              where: 'id = ?', whereArgs: [piutangId]);
          await txn.update('transaksi',
              {'sisa_piutang': 0, 'status_bayar': StatusBayar.lunas.dbValue},
              where: 'id = ?', whereArgs: [notaId]);
          if (statusTiketLama != null) await txn.insert('sync_konflik', tiketLama);
        });
        if (refundTambahan > 0) {
          final retur = (await dbA.query('retur_penjualan')).single;
          final jurnalRetur = (await dbA.query('jurnal',
              where: 'kunci_idempoten = ?',
              whereArgs: ["retur_penjualan:${retur['id']}:nilai"])).single;
          await catatBuktiRefund(devA, jurnalRetur['id'] as String, refundTambahan);
        }
        final konflikAsli = await dbA.query('sync_konflik');
        await dbA.execute('DROP TABLE piutang_void_refund_snapshot');
        final directory = await Directory.systemTemp.createTemp('apotek-v092-');
        final path = '${directory.path}/apotek.sqlite';
        await dbA.execute('VACUUM INTO ?', [path]);
        final upgraded = _DeviceEnv(
          appDb: await AppDatabase.openAtPath(
            path, factory: databaseFactoryFfiNoIsolate,
          ),
          clock: () => clockA,
        );
        addTearDown(() async {
          await upgraded.close();
          await directory.delete(recursive: true);
        });
        expect(await upgraded.appDb.db.query('piutang_void_refund_snapshot'),
            isEmpty);
        final snapshot = {
          for (final table in [
            'piutang', 'transaksi', 'piutang_pembayaran',
            'jurnal', 'jurnal_baris', 'mutasi_stok', 'retur_penjualan',
          ])
            table: await dbA.query(table, orderBy: 'id'),
        };
        final aktif = await upgraded.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        );
        if (refundTambahan == 60000) {
          expect(aktif, isEmpty);
        } else {
          final tiket = aktif.single;
          final detail = jsonDecode(tiket.detailJson!) as Map;
          expect(detail['selisih_refund'],
              statusTiketLama == null ? 20000 : 60000 - refundTambahan);
          if (statusTiketLama == 'terbuka') {
            expect(tiket.id, idTiketLama);
          } else {
            expect((detail['pembayaran'] as List).map((p) => (p as Map)['id']),
                unorderedEquals([cicilanA, cicilanB]));
            if (statusTiketLama == 'selesai') {
              expect(tiket.ringkasan, contains('Perlu verifikasi'));
            }
          }
        }
        if (statusTiketLama != null) {
          final sejarah = (await upgraded.appDb.db.query(
            'sync_konflik', where: 'id = ?', whereArgs: [idTiketLama],
          )).single;
          expect(sejarah, konflikAsli.single);
        }
        expect(await upgraded.syncRepo.countOpenConflicts(), aktif.length);
        expect((await upgraded.keuanganRepo.listPiutang()).single.riwayat
            .map((p) => p.id), unorderedEquals([cicilanA, cicilanB]));
        for (final entry in snapshot.entries) {
          expect(await upgraded.appDb.db.query(entry.key, orderBy: 'id'),
              entry.value);
        }

        if (statusTiketLama == 'terbuka') {
          const idTiketB = 'tiket-retur-v092-b';
          if (penerimaPunyaTiketLama) {
            await dbB.insert('sync_konflik', {
              ...tiketLama,
              'id': idTiketB,
              'ringkasan': 'Temuan lokal B untuk retur Rp 60.000.',
            });
          }
          expect((await upgraded.syncRepo.syncNow()).failedCount, 0);
          expect((await devB.syncRepo.syncNow()).failedCount, 0);
          expect((await upgraded.syncRepo.syncNow()).failedCount, 0);
          expect(await upgraded.appDb.db.query('sync_konflik'), konflikAsli);
          final tiketPenerima = await devB.syncRepo.listConflicts();
          if (penerimaPunyaTiketLama) {
            expect(tiketPenerima.single.id, idTiketB);
          } else {
            expect(
              tiketPenerima.map((tiket) {
                final detail = jsonDecode(tiket.detailJson!) as Map;
                return detail['selisih_refund'];
              }),
              unorderedEquals([20000, 40000]),
            );
          }
          await upgraded.syncRepo.selesaikanKonflikNonStok(
            konflikId: idTiketLama,
            alasanRekonsiliasi: 'Penyelesaian berdasarkan bukti yang sama.',
          );
          await upgraded.syncRepo.syncNow();
          for (var i = 0; i < 3; i++) {
            expect((await devB.syncRepo.syncNow()).failedCount, 0);
            final semuaTiket = await devB.syncRepo.listConflicts();
            if (penerimaPunyaTiketLama) {
              final selesai = semuaTiket.single;
              expect(selesai.id, idTiketB);
              expect(selesai.status, StatusKonflikSync.selesai);
              expect(selesai.ringkasan, 'Temuan lokal B untuk retur Rp 60.000.');
              expect(selesai.alasanRekonsiliasi,
                  'Penyelesaian berdasarkan bukti yang sama.');
            } else {
              final tiketTerbuka = semuaTiket
                  .where((tiket) => tiket.isTerbuka)
                  .map((tiket) => tiket.ringkasan)
                  .toList();
              expect(tiketTerbuka, isEmpty,
                  reason: 'Tiket untuk bukti yang sama masih terbuka: '
                      '${tiketTerbuka.join(' | ')}');
            }
          }
        }
      });
    }

    test('penyelesaian kelebihan cicilan hanya menutup bukti dan nota yang sama',
        () async {
      await pairAandB();
      await siapkanStokTempo();
      final pertama = await buatNotaCicilan();
      final kedua = await buatNotaCicilan();
      final ketiga = await buatNotaCicilan();
      await syncBothDirections();
      for (final (id, nominalB) in [
        (pertama.piutangId, 60000),
        (kedua.piutangId, 60000),
        (ketiga.piutangId, 70000),
      ]) {
        await catatCicilan(devA, id, 60000);
        await catatCicilan(devB, id, nominalB);
      }
      await syncBothDirections();
      final tiketAwal = await temuanCicilan(devA);
      expect(tiketAwal, hasLength(3));
      final idTiket = tiketAwal.singleWhere(
        (t) => t.entitasId!.endsWith(pertama.nota.transaksi.id),
      ).id;
      final bukuAsli = {
        for (final (table, columns) in jejakCicilan)
          table: await devA.appDb.db.query(table, columns: columns),
      };
      final mutasiAsli = await devA.appDb.db.rawQuery(bukuMutasiPatch);
      await devA.syncRepo.selesaikanKonflikNonStok(
        konflikId: idTiket,
        alasanRekonsiliasi: 'Bukti kedua pembayaran sudah diperiksa.',
      );
      for (var i = 0; i < 3; i++) {
        await syncBothDirections();
        for (final dev in [devA, devB]) {
          final tickets = await temuanCicilan(dev);
          expect(tickets.map((t) => t.id),
              unorderedEquals(tiketAwal.map((t) => t.id)));
          expect(tickets.where((t) => t.status == StatusKonflikSync.selesai)
              .single.id, idTiket);
          expect(tickets.where((t) => t.status == StatusKonflikSync.terbuka),
              hasLength(2));
          expect(await dev.appDb.db.rawQuery(bukuMutasiPatch), mutasiAsli);
          for (final (table, columns) in jejakCicilan) {
            expect(await dev.appDb.db.query(table, columns: columns),
                unorderedEquals(bukuAsli[table]!));
          }
        }
      }

      final (server: serverBaru, :penerima) = await inisialisasiTempo();
      final indexSelesai = serverBaru._events.indexWhere(
        (event) => event['event_type'] == 'rekonsiliasi_sync_selesai',
      );
      final indexPembayaran = serverBaru._events.indexWhere(
        (event) => event['event_type'] == 'piutang_payment_recorded',
      );
      expect(indexSelesai, inInclusiveRange(0, indexPembayaran - 1));
      for (var i = 0; i < 3; i++) {
        expect((await penerima.syncRepo.syncNow()).failedCount, 0);
        final tickets = await temuanCicilan(penerima);
        expect(tickets, hasLength(3));
        expect(tickets.where((t) => t.status == StatusKonflikSync.selesai)
            .single.id, idTiket);
        expect(tickets.where((t) => t.status == StatusKonflikSync.terbuka),
            hasLength(2));
        final (tabelBayar, kolomBayar) = jejakCicilan.first;
        expect(await penerima.appDb.db.query(tabelBayar, columns: kolomBayar),
            unorderedEquals(bukuAsli[tabelBayar]!));
        expect(await penerima.appDb.db.rawQuery(bukuMutasiPatch), mutasiAsli);
      }
    });

    for (final voided in [false, true]) {
      test('kelebihan cicilan tidak berulang setelah ${voided ? 'void' : 'retur'}',
          () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        await syncBothDirections();
        await catatCicilan(devA, piutangId, 60000);
        await catatCicilan(devB, piutangId, 60000);
        await syncBothDirections();
        final tiketAsli = (await temuanCicilan(devA)).single;
        if (voided) {
          await devA.trxRepo.batalkanTransaksi(
            transaksiId: nota.transaksi.id,
            alasanBatal: 'Void setelah kelebihan cicilan',
            konfirmasiFisikBelumKeluar: true,
            tujuanRefund: TujuanRefundVoid.kas,
          );
        } else {
          final item = nota.items.single;
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: nota.transaksi.id,
            alasanRetur: 'Retur setelah kelebihan cicilan',
            metodeRefund: MetodeBayar.tunai,
            items: [ReturItemRequest(
              transaksiItemId: item.item.id,
              batchId: item.batches.single.batchId,
              qtyDasar: 2,
            )],
          );
        }
        for (var i = 0; i < 3; i++) {
          await syncBothDirections();
          for (final dev in [devA, devB]) {
            final tickets = (await dev.syncRepo.listConflicts())
                .where((t) =>
                    t.entitasId == tiketAsli.entitasId && !t.isRiwayatSaja)
                .toList();
            expect(tickets.single.id, tiketAsli.id);
            expect(tickets.single.ringkasan, contains('Rp 20.000'));
            final piutang = (await dev.keuanganRepo.listPiutang()).single;
            expect(piutang.totalDibayar, 120000);
            final ringkasan =
                (await dev.trxRepo.listTransaksiSummaries()).single.transaksi;
            expect(ringkasan.statusTransaksi,
                voided ? StatusTransaksi.dibatalkan : StatusTransaksi.returSebagian);
            expect(await dev.appDb.db.rawQuery(saldoBatchPatch),
                [{'aktif': voided ? 30 : 25, 'karantina': voided ? 0 : 2}]);
          }
        }
      });
    }

    for (final (refund, selesaiDulu) in [
      (100000, false),
      (100000, true),
      (120000, false),
    ]) {
      test('Inisialisasi nota batal, refund $refund, selesai: $selesaiDulu',
          () async {
        await pairAandB();
        await siapkanStokTempo();
        final (:nota, :piutangId) = await buatNotaCicilan();
        await syncBothDirections();
        final cicilanA = await catatCicilan(devA, piutangId, 60000);
        final cicilanB = await catatCicilan(devB, piutangId, 60000);
        await syncBothDirections();
        final notaId = nota.transaksi.id;
        await devA.trxRepo.batalkanTransaksi(
          transaksiId: notaId,
          alasanBatal: 'Void sintetis setelah kelebihan cicilan',
          konfirmasiFisikBelumKeluar: true,
          tujuanRefund: TujuanRefundVoid.kas,
        );
        await syncBothDirections();
        final dbA = devA.appDb.db;
        final buktiJurnal = await dbA.rawQuery('''
          SELECT j.id, b.kredit FROM jurnal j
          JOIN jurnal_baris b ON b.jurnal_id = j.id
          JOIN akun a ON a.id = b.akun_id
          WHERE j.kunci_idempoten = ? AND a.kode = ?
        ''', ['void_penjualan:$notaId:pendapatan', AkunKode.kas]);
        expect(buktiJurnal.single['kredit'], 100000);

        final jurnalId = buktiJurnal.single['id'] as String;
        if (refund > 100000) {
          await catatBuktiRefund(devA, jurnalId, refund - 100000);
          await syncBothDirections();
        }
        final sumber = (await devA.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        )).firstOrNull;
        if (refund == 120000) {
          expect(sumber, isNull);
        } else {
          expect(jsonDecode(sumber!.detailJson!)['selisih_refund'], 20000);
        }
        if (selesaiDulu) {
          await devA.syncRepo.selesaikanKonflikNonStok(
            konflikId: sumber!.id,
            alasanRekonsiliasi: 'Periksa bukti nyata pengembalian.',
          );
          await syncBothDirections();
        }

        final mutasi = await dbA.rawQuery(bukuMutasiPatch);
        final jurnal = await dbA.query('jurnal', orderBy: 'id');
        final barisJurnal = await dbA.query('jurnal_baris', orderBy: 'id');

        final (server: serverBaru, :penerima) = await inisialisasiTempo();
        final db = penerima.appDb.db;
        if (selesaiDulu) {
          final marker = serverBaru._events.indexWhere(
            (event) => event['event_type'] == 'rekonsiliasi_sync_selesai',
          );
          final payment = serverBaru._events.indexWhere(
            (event) => event['event_type'] == 'piutang_payment_recorded',
          );
          expect(marker, inInclusiveRange(0, payment - 1));
        }
        final originalEvent = serverBaru._events.singleWhere(
          (event) => event['event_type'] == 'piutang_void_refund_snapshot',
        );
        final delayedEvent = Map<String, Object?>.from(originalEvent);
        originalEvent['event_type'] = 'qa_bukti_refund_ditahan';
        expect((await penerima.syncRepo.syncNow()).failedCount, 0);
        final pending = (await penerima.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        )).single;
        final detailPending = jsonDecode(pending.detailJson!) as Map;
        expect(pending.menungguBuktiRefund, isTrue);
        expect(pending.ringkasan, contains('belum dapat diverifikasi'));
        expect(detailPending['selisih_refund'], isNull);
        expect(detailPending['transaksi_id'], notaId);

        serverBaru.injectRawEvent(
          eventId: '${delayedEvent['event_id']}-tiba',
          sourceDeviceId: delayedEvent['source_device_id'] as String,
          aggregateType: delayedEvent['aggregate_type'] as String,
          aggregateId: delayedEvent['aggregate_id'] as String,
          eventType: delayedEvent['event_type'] as String,
          hlcTimestamp: delayedEvent['hlc_timestamp'] as String,
          payload: (delayedEvent['payload'] as Map).cast<String, Object?>(),
        );
        for (var i = 0; i < 3; i++) {
          expect((await penerima.syncRepo.syncNow()).failedCount, 0);
          final tickets = await penerima.syncRepo.listConflicts();
          final open = tickets.where((ticket) => ticket.isTerbuka);
          final expectedStatus = selesaiDulu
              ? StatusKonflikSync.selesai : StatusKonflikSync.terbuka;
          expect(tickets.singleWhere((t) => t.id == pending.id).isRiwayatSaja, isTrue);
          expect(open, hasLength(refund == 120000 || selesaiDulu ? 0 : 1));
          if (refund < 120000) {
            final temuan = tickets.singleWhere((ticket) => ticket.id == sumber!.id);
            expect(temuan.status, expectedStatus);
            final detail = jsonDecode(temuan.detailJson!) as Map;
            expect(detail['selisih_refund'], 20000);
            expect(detail['refund_tercatat'], 100000);
            expect(detail['jurnal_refund_id'], jurnalId);
          }

          final piutang = (await penerima.keuanganRepo.listPiutang()).single;
          expect(piutang.piutang.status, StatusPiutang.dibatalkan);
          expect(piutang.piutang.sisaPiutang, 0);
          expect(piutang.riwayat.map((p) => p.id),
              unorderedEquals([cicilanA, cicilanB]));
          final bukti = (await db.query('piutang_void_refund_snapshot')).single;
          expect(bukti['transaksi_id'], notaId);
          expect(bukti['jurnal_id'], jurnalId);
          expect(bukti['nominal'], refund);
          expect(await db.query('jurnal'), isEmpty);
          expect(await db.rawQuery(bukuMutasiPatch), mutasi);
          expect(await dbA.query('jurnal', orderBy: 'id'), jurnal);
          expect(await dbA.query('jurnal_baris', orderBy: 'id'), barisJurnal);
          expect(await devA.syncRepo.enqueueInitialSnapshot(), 0);
          expect((await devA.syncRepo.syncNow()).pushedCount, 0);
        }
      });
    }

    test('Piutang gagal tetap terbuka jika induk atau kiriman tidak tersedia',
        () async {
      await pairAandB();
      const eventIds = ['pembayaran-tanpa-induk', 'pembayaran-tidak-tersedia'];
      await kirimEventLama([
        for (final id in eventIds)
          eventUji(id, 'piutang_payment_recorded', 'piutang_pembayaran', {
            'pembayaran': {
              'id': id,
              'piutang_id': 'tagihan-belum-tiba',
              'nominal': 100000,
              'tanggal': '2026-12-06',
              'metode': 'tunai',
              'created_at': '2026-12-06T10:00:00Z',
            },
          }),
      ]);
      final db = devB.appDb.db;
      await db.insert('sync_konflik', {
        'id': 'konflik-jurnal-lain',
        'tipe_konflik': 'periode_tertutup',
        'tingkat': 'sedang',
        'status': 'terbuka',
        'entitas_id': 'jurnal-di-periode-tertutup',
        'ringkasan': 'Konflik periode uji',
        'created_at': '2026-12-06T10:00:00Z',
      });

      final awal = await devB.syncRepo.syncNow();
      expect(awal.failedCount, 2);
      final cursor = (await devB.syncRepo.getSyncState()).lastPulledSeq;
      expect(cursor, 2);
      final tiketAwal = await db.query('sync_konflik', orderBy: 'id');
      expect(tiketAwal, hasLength(3));
      expect(tiketAwal.map((r) => r['status']), everyElement('terbuka'));
      server.unavailableForReplay.add(eventIds.last);

      for (var i = 0; i < 2; i++) {
        final hasil = await devB.syncRepo.syncNow();
        expect(hasil.appliedCount, 0);
        expect((await devB.syncRepo.getSyncState()).lastPulledSeq, cursor);
        expect(await db.query('sync_konflik', orderBy: 'id'), tiketAwal);
        final events = await db.query('sync_applied_events');
        expect(events.map((r) => r['event_id']), unorderedEquals(eventIds));
        expect(events.map((r) => r['status']), everyElement('gagal'));
        expect(await db.query('piutang_pembayaran'), isEmpty);
      }
    });

    test('Konflik Piutang menahan nota terkait dan membolehkan nota lain offline',
        () async {
      await pairAandB();
      await buatStokPatch();
      final nota = await jualLimaUnit(devA, MetodeBayar.tempo);
      await syncBothDirections();
      final dibuat = await devA.keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: nota.transaksi.id,
        namaDebitur: 'Contoh Uji',
        noHpDebitur: '080000000000',
        alamatDebitur: 'Alamat Dummy',
        jatuhTempoInput: '2026-12-31',
      );
      await kirimEventLama([
        eventUji('tagihan-tertahan', 'piutang_created', 'piutang', {
          'piutang': {
            ...dibuat.piutang.toDbMap(),
            'apoteker_id': 'apoteker-belum-tiba',
          },
        }),
      ]);
      expect((await devB.syncRepo.syncNow()).failedCount, 1);
      final tiket = (await devB.appDb.db.query('sync_konflik')).single;
      expect(tiket['status'], 'terbuka');
      expect((jsonDecode(tiket['detail_json'] as String) as Map)['transaksi_id'],
          nota.transaksi.id);
      expect(await devB.keuanganRepo.listPiutang(), isEmpty);

      Future<void> buatOffline(String transaksiId) async {
        await devB.keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: transaksiId,
          namaDebitur: 'Contoh Uji',
          noHpDebitur: '080000000000',
          alamatDebitur: 'Alamat Dummy',
          jatuhTempoInput: '2026-12-31',
        );
      }

      await expectLater(
        buatOffline(nota.transaksi.id),
        throwsA(isA<DomainValidationException>().having(
          (e) => e.message, 'message', contains('Periksa Rekonsiliasi'),
        )),
      );
      final notaLain = await jualLimaUnit(devB, MetodeBayar.tempo);
      await buatOffline(notaLain.transaksi.id);
      expect((await devB.keuanganRepo.listPiutang()).single.piutang.transaksiId,
          notaLain.transaksi.id);
    });

    test('snapshot awal menaruh rak sebelum obat dan saldo batch tetap sama',
        () async {
      await pairAandB();
      await devA.appDb.db.insert('rak', rakPatch());
      await devA.obatRepo.saveObat(
        obat: obatPatch.copyWith(rakId: 'rak-patch', leadTimeHari: 14, safetyStock: 8),
        satuanList: satuanObatPatch,
      );
      await devA.stokRepo.catatStokMasuk(
        obatId: obatPatch.id, jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'PATCH-A', tanggalEdInput: '12/2027',
        satuan: satuanObatPatch.last, qtyInput: 2, hargaBeliSatuanInput: 4000,
      );
      await devA.appDb.db.delete('sync_outbox');
      await devA.syncRepo.enqueueInitialSnapshot();
      await devA.syncRepo.syncNow();
      int eventIndex(String nama) =>
          server._events.indexWhere((e) => e['event_type'] == nama);
      expect(eventIndex('rak_upserted'), isNonNegative);
      expect(eventIndex('rak_upserted'), lessThan(eventIndex('obat_upserted')));
      expect(await devB.appDb.db.rawQuery('PRAGMA foreign_keys'), [
        {'foreign_keys': 1},
      ]);

      for (var i = 0; i < 2; i++) {
        final run = await devB.syncRepo.syncNow();
        expect(run.failedCount, 0);
        final data = (await devB.obatRepo.getObatWithSatuan(obatPatch.id))!;
        expect(data.obat.rakId, 'rak-patch');
        expect(data.obat.leadTimeHari, 14);
        expect(data.obat.safetyStock, 8);
        expect(data.satuanList.map((s) => s.faktorKeDasar), containsAll([1, 10]));
        expect(await devB.appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        final baris = await devB.appDb.db.rawQuery(
          'SELECT COUNT(*) AS n, SUM(efek_stok_aktif) AS saldo FROM mutasi_stok',
        );
        expect(baris.single, {'n': 1, 'saldo': 20});
      }
    });

    test('payload v0.8.0 dan v0.9.0 serta rak yang terlambat bisa diterima',
        () async {
      await pairAandB();
      final v090 = obatPatch.toDbMap();
      final v080 = Map<String, Object?>.of(v090)
        ..remove('lead_time_hari')
        ..remove('safety_stock');
      await kirimEventLama([
        eventUji('uji-v080', 'obat_upserted', 'obat', payloadObat(v080)),
        eventUji('uji-v090-null', 'obat_upserted', 'obat', payloadObat(v090)),
        eventUji('uji-v090-isi', 'obat_upserted', 'obat', payloadObat({
          ...v090, 'lead_time_hari': 30, 'safety_stock': 99, 'rak_id': 'rak-patch',
          'updated_at': '2026-12-02T10:00:00Z',
        })),
        eventUji('uji-rak', 'rak_upserted', 'rak', {'rak': rakPatch()}),
        eventUji('uji-v080-sunting', 'obat_upserted', 'obat', payloadObat({
          ...v080, 'nama_obat': 'Obat hasil edit perangkat lama',
          'rak_id': 'rak-patch', 'updated_at': '2026-12-01T12:00:00Z',
        })),
      ]);
      for (var i = 0; i < 2; i++) {
        if (i == 1) {
          await kirimEventLama([
            eventUji('uji-v080-terbaru', 'obat_upserted', 'obat', payloadObat({
              ...v080, 'nama_obat': 'Nama baru dari v0.8.0',
              'rak_id': 'rak-patch', 'updated_at': '2026-12-03T10:00:00Z',
            })),
          ]);
        }
        final hasil = await devB.syncRepo.syncNow();
        expect(hasil.failedCount, 0);
        final obat = (await devB.obatRepo.getObatWithSatuan(obatPatch.id))!;
        expect(obat.obat.leadTimeHari, 30);
        expect(obat.obat.safetyStock, 99);
        expect(obat.obat.rakId, 'rak-patch');
        expect(obat.satuanList, hasLength(2));
        if (i == 1) expect(obat.obat.namaObat, 'Nama baru dari v0.8.0');
        expect(await devB.appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      }
    });

    test('master patch masih bisa disisipkan penerima v0.8.0', () async {
      await pairAandB();
      final db = devB.appDb.db;
      await db.execute('ALTER TABLE obat DROP COLUMN lead_time_hari');
      await db.execute('ALTER TABLE obat DROP COLUMN safety_stock');
      await devA.obatRepo.saveObat(
        obat: obatPatch.copyWith(leadTimeHari: 7, safetyStock: 12),
        satuanList: satuanObatPatch,
      );
      await devA.syncRepo.syncNow();
      final balasan = await HttpSyncClient().pullEvents(
        serverUrl: server.baseUrl,
        authToken: (await devB.syncRepo.getSyncState()).authToken!,
        sinceSeq: 0,
      );
      final payload = balasan.events
          .singleWhere((e) => e.eventType == 'obat_upserted')
          .payload;
      final obat = (payload['obat'] as Map).cast<String, Object?>();
      await db.insert('obat', obat);
      for (final satuan in payload['satuan_list'] as List) {
        await db.insert('satuan_obat', (satuan as Map).cast<String, Object?>());
      }
      expect(await db.query('obat'), hasLength(1));
      expect(await db.query('satuan_obat'), hasLength(2));
      expect(payload['analitik_obat'], {'lead_time_hari': 7, 'safety_stock': 12});
    });

    for (final (statusTarget, eventLanjutan, aktif, karantina) in [
      (StatusTransaksi.selesai, null, 15, 0),
      (StatusTransaksi.returPenuh, 'retur_penjualan_created', 15, 5),
      (StatusTransaksi.dibatalkan, 'transaksi_voided', 20, 0),
    ]) {
      test('event gagal di v0.8.0 pulih hingga nota ${statusTarget.dbValue}', () async {
        await pairAandB();
        await buatStokPatch();
        final penjualan = await jualLimaUnit();
        final notaId = penjualan.transaksi.id;
        if (statusTarget == StatusTransaksi.returPenuh) {
          await devA.trxRepo.catatReturPenjualan(
            transaksiId: notaId,
            alasanRetur: 'Retur penuh uji',
            items: [
              ReturItemRequest(
                transaksiItemId: penjualan.items.single.item.id,
                batchId: penjualan.items.single.batches.single.batchId,
                qtyDasar: 5,
              ),
            ],
          );
        } else if (statusTarget == StatusTransaksi.dibatalkan) {
          await devA.trxRepo.batalkanTransaksi(
            transaksiId: notaId,
            alasanBatal: 'Void uji',
            konfirmasiFisikBelumKeluar: true,
          );
        }
        final tipeEvent = [
          'stok_masuk_recorded',
          'transaksi_created',
          ?eventLanjutan,
        ];
        final outbox = await devA.appDb.db.query(
          'sync_outbox',
          where: "event_type IN (?, ?, ?, ?)",
          whereArgs: [
            'stok_masuk_recorded', 'transaksi_created',
            'retur_penjualan_created', 'transaksi_voided',
          ],
          orderBy: 'id',
        );
        expect(outbox.map((row) => row['event_type']), tipeEvent);
        await kirimEventLama([
          eventUji('gagal-v080', 'obat_upserted', 'obat', payloadObat({
            ...obatPatch.toDbMap(), 'lead_time_hari': 7, 'safety_stock': 12,
          })),
          ...outbox.map(eventDariOutbox),
        ]);

        final db = devB.appDb.db;
        await db.execute('ALTER TABLE obat DROP COLUMN lead_time_hari');
        await db.execute('ALTER TABLE obat DROP COLUMN safety_stock');
        final balasan = await HttpSyncClient().pullEvents(
          serverUrl: server.baseUrl,
          authToken: (await devB.syncRepo.getSyncState()).authToken!,
          sinceSeq: 0,
        );
        expect(balasan.events.map((e) => e.eventType), ['obat_upserted', ...tipeEvent]);

        // Rekam hasil kegagalan SQLite pada skema lama sebagaimana disimpan v0.8.0.
        for (final event in balasan.events) {
          final payload = event.payload;
          final (tabel, baris, pesan) = switch (event.eventType) {
            'obat_upserted' => (
              'obat', payload['obat'], 'no column named lead_time_hari',
            ),
            'stok_masuk_recorded' => (
              'batch_obat', payload['batch'], 'FOREIGN KEY constraint failed',
            ),
            'transaksi_created' => (
              'batch_obat', (payload['batches'] as List).single,
              'FOREIGN KEY constraint failed',
            ),
            _ => (
              'mutasi_stok', (payload['mutasi_list'] as List).single,
              'FOREIGN KEY constraint failed',
            ),
          };
          try {
            await db.insert(tabel, (baris as Map).cast<String, Object?>());
            fail('Event ${event.eventType} seharusnya gagal di skema lama.');
          } on DatabaseException catch (error) {
            expect(error.toString(), contains(pesan));
            await db.insert('sync_applied_events', {
              'event_id': event.eventId, 'server_seq': event.serverSeq,
              'source_device_id': event.sourceDeviceId, 'event_type': event.eventType,
              'applied_at': '2026-12-06T10:00:00Z', 'status': 'gagal',
            });
            await db.insert('sync_konflik', {
              'id': 'konflik-${event.eventId}', 'tipe_konflik': 'jurnal_beracun',
              'tingkat': 'sedang', 'status': 'terbuka', 'entitas_id': event.eventId,
              'ringkasan': error.toString(),
              'created_at': '2026-12-06T10:00:00Z',
            });
          }
        }
        await db.update('sync_state', {'last_pulled_seq': balasan.nextSeq});
        await expectLater(
          devB.syncRepo.syncNow(),
          throwsA(isA<SyncClientException>().having(
            (e) => e.code, 'code', 'upgrade_obat_schema_required',
          )),
        );
        expect((await devB.syncRepo.getSyncState()).lastPulledSeq, balasan.nextSeq);
        expect((await db.query('sync_applied_events')).map((r) => r['status']),
            everyElement('gagal'));
        expect(await db.query('transaksi'), isEmpty);
        expect(await db.query('mutasi_stok'), isEmpty);
        await AppDatabase.applyV13Schema(db);

        final notaA = (await devA.trxRepo.getTransaksiDetail(notaId))!;
        expect(notaA.transaksi.statusTransaksi, statusTarget);
        final mutasiA = await devA.appDb.db.rawQuery(bukuMutasiPatch);
        final saldo = [{'aktif': aktif, 'karantina': karantina}];
        final eventIds = balasan.events.map((e) => e.eventId).toList();
        final buktiLuarShift = statusTarget == StatusTransaksi.returPenuh
            ? 'retur-luar-shift:${notaA.returList.single.retur.id}'
            : null;
        expect(mutasiA, hasLength(eventLanjutan == null ? 2 : 3));
        expect(await devA.appDb.db.rawQuery(saldoBatchPatch), saldo);

        for (var i = 0; i < 2; i++) {
          final hasil = await devB.syncRepo.syncNow();
          expect(hasil.appliedCount, i == 0 ? eventIds.length : 0);
          expect(hasil.failedCount, 0);
          expect((await devB.syncRepo.getSyncState()).lastPulledSeq,
              balasan.nextSeq + (i == 1 && buktiLuarShift != null ? 1 : 0));
          expect((await db.query('obat')).single['lead_time_hari'], 7);
          expect(await db.query('satuan_obat'), hasLength(2));
          expect((await db.query('transaksi')).single['id'], notaId);
          final notaB = (await devB.trxRepo.getTransaksiDetail(notaId))!;
          expect(notaB.transaksi.statusTransaksi, statusTarget);
          expect(notaB.transaksi.statusBayar, notaA.transaksi.statusBayar);
          final itemB = notaB.items.single;
          expect(itemB.item.id, notaA.items.single.item.id);
          expect(itemB.batches.single.qtyDasar, 5);
          expect(itemB.batches.single.batchId, notaA.items.single.batches.single.batchId);
          expect(notaB.returList.map((r) => r.retur.id),
              notaA.returList.map((r) => r.retur.id));
          if (statusTarget == StatusTransaksi.returPenuh) {
            expect(notaB.returList.single.items.single.id,
                notaA.returList.single.items.single.id);
            expect(notaB.returList.single.items.single.qtyDasar, 5);
          }
          expect(await db.rawQuery(bukuMutasiPatch), mutasiA);
          expect(await db.rawQuery(saldoBatchPatch), saldo);
          expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        }
        final applied = await db.query('sync_applied_events');
        expect(
          applied.map((r) => (r['event_id'], r['status'])),
          unorderedEquals([
            for (final id in eventIds) (id, 'applied'),
            if (buktiLuarShift != null) (buktiLuarShift, 'skipped_self'),
          ]),
        );
        final tickets = await db.query('sync_konflik');
        expect(tickets.map((r) => r['entitas_id']), unorderedEquals(eventIds));
        expect(tickets.map((r) => r['status']), everyElement('selesai'));
      });
    }

    for (final (voidSudahTercatat, nomorBentrok, skenario) in [
      (false, false, 'void menunggu nota meski batch sudah ada'),
      (true, false, 'nota terlambat melengkapi void yang tercatat di versi lama'),
      (true, true, 'void lama pulih saat nomor nota diberi akhiran sinkronisasi'),
    ]) {
      test(
        skenario,
        () async {
          await pairAandB();
          await buatStokPatch();
          await syncBothDirections();
          final nota = await jualLimaUnit();
          final notaId = nota.transaksi.id;
          final voidA = await devA.trxRepo.batalkanTransaksi(
            transaksiId: notaId,
            alasanBatal: 'Void sebelum nota tiba',
            konfirmasiFisikBelumKeluar: true,
          );
          final outbox = await devA.appDb.db.query(
            'sync_outbox',
            where: "event_type IN ('transaksi_created', 'transaksi_voided')",
            orderBy: 'id',
          );
          expect(outbox, hasLength(2));
          final eventNota = eventDariOutbox(outbox.first);
          final eventVoid = eventDariOutbox(outbox.last);
          expect(eventNota['event_type'], 'transaksi_created');
          expect(eventVoid['event_type'], 'transaksi_voided');
          await kirimEventLama([eventVoid]);

          final db = devB.appDb.db;
          final notaBentrok = <String, Object?>{
            ...voidA.transaksi.toDbMap(),
            'id': 'nota-b-lain',
            'alasan_batal': 'Pembatalan nota lain di B',
          };
          if (nomorBentrok) await db.insert('transaksi', notaBentrok);
          final cursorAwal = (await devB.syncRepo.getSyncState()).lastPulledSeq;
          final voidSeq = cursorAwal + 1;
          final eventVoidId = eventVoid['event_id'] as String;

          if (voidSudahTercatat) {
            final payload = eventVoid['payload'] as Map<String, Object?>;
            final mutasi = (payload['mutasi_list'] as List).single
                as Map<String, Object?>;
            final appliedAt = clockB.toIso8601String();
            final deviceA = (await devA.syncRepo.getSyncState()).deviceId;
            await db.transaction((txn) async {
              await txn.insert('mutasi_stok', {
                ...mutasi,
                'synced_at': appliedAt,
              });
              await txn.insert('sync_applied_events', {
                'event_id': eventVoidId,
                'server_seq': voidSeq,
                'source_device_id': deviceA,
                'event_type': 'transaksi_voided',
                'applied_at': appliedAt,
                'status': 'applied',
              });
              await txn.update('sync_state', {'last_pulled_seq': voidSeq});
            });
            expect(await db.rawQuery(saldoBatchPatch), [
              {'aktif': 25, 'karantina': 0},
            ]);
          } else {
            final awal = await devB.syncRepo.syncNow();
            expect(awal.failedCount, 1);
            expect(awal.appliedCount, 0);
            expect((await devB.syncRepo.syncNow()).appliedCount, 0);
            expect(await db.rawQuery(saldoBatchPatch), [
              {'aktif': 20, 'karantina': 0},
            ]);
          }
          expect(
            await db.query('transaksi', where: 'id = ?', whereArgs: [notaId]),
            isEmpty,
          );
          expect((await devB.syncRepo.getSyncState()).lastPulledSeq, voidSeq);

          final voidSebelum = (await db.query(
            'sync_applied_events',
            where: 'event_id = ?',
            whereArgs: [eventVoidId],
          )).single;
          expect(voidSebelum['status'], voidSudahTercatat ? 'applied' : 'gagal');

          await kirimEventLama([eventNota]);
          final ledgerA = await devA.appDb.db.rawQuery(bukuMutasiPatch);
          expect(ledgerA, hasLength(3));
          expect(await devA.appDb.db.rawQuery(saldoBatchPatch), [
            {'aktif': 20, 'karantina': 0},
          ]);
          for (var i = 0; i < 2; i++) {
            final run = await devB.syncRepo.syncNow();
            expect(run.appliedCount, i == 0 ? 2 : 0);
            expect(run.failedCount, 0);
            expect((await devB.syncRepo.getSyncState()).lastPulledSeq, voidSeq + 1);
            final notaB = (await devB.trxRepo.getTransaksiDetail(notaId))!;
            expect(notaB.transaksi.statusTransaksi, StatusTransaksi.dibatalkan);
            expect(notaB.transaksi.statusBayar, StatusBayar.voided);
            expect(notaB.transaksi.alasanBatal, voidA.transaksi.alasanBatal);
            if (nomorBentrok) {
              expect(
                notaB.transaksi.nomorNota,
                startsWith('${nota.transaksi.nomorNota}-SYNC-'),
              );
              final notaLain = (await db.query(
                'transaksi',
                where: 'id = ?',
                whereArgs: [notaBentrok['id']],
              )).single;
              for (final kolom in [
                'nomor_nota', 'status_transaksi', 'alasan_batal',
              ]) {
                expect(notaLain[kolom], notaBentrok[kolom]);
              }
            } else {
              expect(notaB.transaksi.nomorNota, nota.transaksi.nomorNota);
            }
            expect(await db.query('transaksi'), hasLength(nomorBentrok ? 2 : 1));
            expect(await db.rawQuery(bukuMutasiPatch), ledgerA);
            final mutasiVoid = (await db.query(
              'mutasi_stok',
              where: "jenis_ref = 'void_transaksi'",
            )).single;
            expect(mutasiVoid['no_dokumen_ref'], nota.transaksi.nomorNota);
            expect(await db.rawQuery(saldoBatchPatch), [
              {'aktif': 20, 'karantina': 0},
            ]);
          }
          final voidSesudah = (await db.query(
            'sync_applied_events',
            where: 'event_id = ?',
            whereArgs: [eventVoidId],
          )).single;
          expect(voidSesudah['status'], 'applied');
          expect(voidSesudah['server_seq'], voidSeq);
          if (voidSudahTercatat) expect(voidSesudah, voidSebelum);
          final konflik = await db.query('sync_konflik', where: "status = 'terbuka'");
          if (nomorBentrok) {
            expect(konflik.single['entitas_id'], notaId);
            expect(
              konflik.single['tipe_konflik'],
              TipeKonflikSync.konflikKodeUnik.dbValue,
            );
          } else {
            expect(konflik, isEmpty);
          }
          expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        },
      );
    }

    for (final ambigu in [false, true]) {
      test(
        ambigu
            ? 'Inisialisasi menolak pasangan pembatalan lama yang ambigu'
            : 'Inisialisasi dari server baru membawa pembatalan nota bentrok',
        () async {
          await pairAandB();
          await buatStokPatch();
          await syncBothDirections();
          final notaB = await jualLimaUnit();
          final notaA = await jualLimaUnit(devB);
          final nomorAsal = notaB.transaksi.nomorNota;
          const alasan = 'Pembatalan uji snapshot';
          if (ambigu) {
            clockA = clockB;
            await devA.trxRepo.batalkanTransaksi(
              transaksiId: notaB.transaksi.id,
              alasanBatal: alasan,
              konfirmasiFisikBelumKeluar: true,
            );
          }
          await devB.trxRepo.batalkanTransaksi(
            transaksiId: notaA.transaksi.id,
            alasanBatal: alasan,
            konfirmasiFisikBelumKeluar: true,
          );
          final outboxB = await devB.appDb.db.query(
            'sync_outbox',
            where: 'pushed_at IS NULL',
            orderBy: 'id',
          );
          final kiriman = outboxB.map(eventDariOutbox).toList();
          final jual = kiriman.singleWhere(
            (row) => row['event_type'] == 'transaksi_created',
          )['payload'] as Map<String, dynamic>;
          (jual['transaksi'] as Map)['nomor_nota'] = nomorAsal;
          for (final m in jual['mutasi_list'] as List) {
            (m as Map)['no_dokumen_ref'] = nomorAsal;
          }
          final voidPayload = kiriman.singleWhere(
            (row) => row['event_type'] == 'transaksi_voided',
          )['payload'] as Map<String, dynamic>;
          final mutasiVoid = (voidPayload['mutasi_list'] as List).single as Map;
          mutasiVoid['no_dokumen_ref'] = nomorAsal;
          mutasiVoid['catatan'] = 'Void $nomorAsal: $alasan';
          final mutasiVoidId = mutasiVoid['id'];
          await HttpSyncClient().pushEvents(
            serverUrl: server.baseUrl,
            authToken: (await devB.syncRepo.getSyncState()).authToken!,
            events: kiriman,
          );
          expect((await devA.syncRepo.syncNow()).failedCount, 0);

          final dbAsal = devA.appDb.db;
          final sumberA = (await devA.trxRepo.getTransaksiDetail(
            notaA.transaksi.id,
          ))!.transaksi;
          expect(sumberA.nomorNota, startsWith('$nomorAsal-SYNC-'));
          expect(sumberA.statusTransaksi, StatusTransaksi.dibatalkan);
          final mutasiLama = await dbAsal.query(
            'mutasi_stok',
            where: 'id = ?',
            whereArgs: [mutasiVoidId],
          );
          expect(mutasiLama.single['no_dokumen_ref'], nomorAsal);
          final saldo = [{'aktif': ambigu ? 20 : 15, 'karantina': 0}];
          expect(await dbAsal.rawQuery(saldoBatchPatch), saldo);
          final bukuAsal = await dbAsal.query('mutasi_stok', orderBy: 'id');
          final jurnalAsal = await dbAsal.query('jurnal', orderBy: 'id');
          final barisJurnalAsal = await dbAsal.query('jurnal_baris', orderBy: 'id');
          expect(jurnalAsal, isNotEmpty);

          final serverBaru = _LocalSyncTestServer();
          await serverBaru.start();
          addTearDown(serverBaru.stop);
          final penerima = _DeviceEnv(
            appDb: await AppDatabase.openForTesting(
              factory: databaseFactoryFfiNoIsolate,
            ),
            clock: () => clockB,
          );
          addTearDown(penerima.close);
          final state = await devA.syncRepo.bootstrapAsPrimary(
            serverUrl: serverBaru.baseUrl,
            bootstrapSecret: serverBaru.bootstrapSecret,
            deviceName: 'Utama dengan riwayat v0.9.1',
          );
          final pairing = await devA.syncRepo.createPairingCode();
          await penerima.syncRepo.claimAsCompanion(
            serverUrl: serverBaru.baseUrl,
            pairingCode: pairing.pairingCode,
            deviceName: 'Penerima kosong',
          );
          if (ambigu) {
            final antrean = await dbAsal.query('sync_outbox', orderBy: 'id');
            await expectLater(
              devA.syncRepo.enqueueInitialSnapshot(),
              throwsA(isA<DomainValidationException>().having(
                (e) => e.message, 'message', contains('tidak dapat dipasangkan'),
              )),
            );
            expect(await dbAsal.query('sync_outbox', orderBy: 'id'), antrean);
            expect(await dbAsal.query('mutasi_stok', orderBy: 'id'), bukuAsal);
            expect((await penerima.syncRepo.syncNow()).pulledCount, 0);
            return;
          }

          expect(await devA.syncRepo.enqueueInitialSnapshot(), greaterThan(0));
          expect((await devA.syncRepo.syncNow()).pushedCount, greaterThan(0));
          final hasil = await penerima.syncRepo.syncNow();
          expect(hasil.appliedCount, greaterThan(0));
          expect(hasil.failedCount, 0);
          final dbTujuan = penerima.appDb.db;
          final jurnalTujuan = await dbTujuan.query('jurnal', orderBy: 'id');
          final barisJurnalTujuan = await dbTujuan.query('jurnal_baris', orderBy: 'id');
          final cursor = (await penerima.syncRepo.getSyncState()).lastPulledSeq;
          expect(await devA.syncRepo.enqueueInitialSnapshot(), 0);
          expect((await devA.syncRepo.syncNow()).pushedCount, 0);
          expect((await penerima.syncRepo.syncNow()).appliedCount, 0);
          expect((await penerima.syncRepo.getSyncState()).lastPulledSeq, cursor);
          expect((await devA.syncRepo.getSyncState()).deviceId, state.deviceId);

          for (final env in [devA, penerima]) {
            final db = env.appDb.db;
            final riwayat = await env.trxRepo.listTransaksiSummaries();
            expect(riwayat, hasLength(2));
            final status = {
              for (final row in riwayat)
                row.transaksi.id: row.transaksi.statusTransaksi,
            };
            expect(status, {
              notaA.transaksi.id: StatusTransaksi.dibatalkan,
              notaB.transaksi.id: StatusTransaksi.selesai,
            });
            expect(await db.rawQuery(saldoBatchPatch), saldo);
            final batal = await db.query(
              'mutasi_stok',
              columns: ['id'],
              where: "jenis_ref = 'void_transaksi'",
            );
            expect(batal.single['id'], mutasiVoidId);
            expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          }
          expect(await dbTujuan.rawQuery(bukuMutasiPatch),
              await dbAsal.rawQuery(bukuMutasiPatch));
          expect(await dbAsal.query('mutasi_stok', orderBy: 'id'), bukuAsal);
          expect(await dbAsal.query('jurnal', orderBy: 'id'), jurnalAsal);
          expect(await dbAsal.query('jurnal_baris', orderBy: 'id'), barisJurnalAsal);
          expect(await dbTujuan.query('jurnal', orderBy: 'id'), jurnalTujuan);
          expect(await dbTujuan.query('jurnal_baris', orderBy: 'id'),
              barisJurnalTujuan);
        },
      );
    }

    test('Validasi HTTPS wajib selain loopback pada HttpSyncClient', () {
      expect(
        HttpSyncClient.normalizeServerUrl('https://apotek.tailnet.ts.net/'),
        'https://apotek.tailnet.ts.net',
      );
      expect(
        HttpSyncClient.normalizeServerUrl('http://127.0.0.1:8787/'),
        'http://127.0.0.1:8787',
      );
      expect(
        HttpSyncClient.normalizeServerUrl('http://100.72.10.19:8443'),
        'http://100.72.10.19:8443',
      );
      expect(
        HttpSyncClient.normalizeServerUrl('http://100.64.0.1:8443/'),
        'http://100.64.0.1:8443',
      );
      expect(
        HttpSyncClient.normalizeServerUrl('http://[fd7a:115c:a1e0:1::2]:8443'),
        'http://[fd7a:115c:a1e0:1::2]:8443',
      );
      expect(
        () => HttpSyncClient.validateServerUrl('http://apotek.tailnet.ts.net'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => HttpSyncClient.validateServerUrl('http://203.0.113.5:8443'),
        throwsA(isA<DomainValidationException>()),
      );
      expect(
        () => HttpSyncClient.validateServerUrl('http://99.10.20.30:8443'),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test(
      'Penomoran lintas 2 perangkat, snapshot awal, sinkronisasi idempoten A <-> B, serta isolasi draft & printer lokal',
      () async {
        await pairAandB();

        // Printer lokal per perangkat harus tetap terisolasi.
        await devA.pengaturanRepo.savePrinter(
          macAddress: 'AA:BB:CC:DD:EE:01',
          printerName: 'Printer-Utama',
        );
        await devB.pengaturanRepo.savePrinter(
          macAddress: 'AA:BB:CC:DD:EE:02',
          printerName: 'Printer-Pendamping',
        );

        // Simpan profil identitas apotek di A.
        final cfgA = await devA.pengaturanRepo.getPengaturan();
        await devA.pengaturanRepo.savePengaturan(
          cfgA.copyWith(namaApotek: 'Apotek Sehat Bersama'),
        );

        // Buat obat & supplier dengan nomor otomatis perangkat A.
        final skuA = await devA.obatRepo.generateNextSku();
        final supCodeA = await devA.supplierRepo.generateNextKodeSupplier();
        expect(skuA, 'OBT-A-0001');
        expect(supCodeA, 'SUP-A-0001');

        const obatA = Obat(
          id: 'o-e2e-1',
          kodeSku: 'OBT-A-0001',
          namaObat: 'Paracetamol Sync',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 600,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const satA = SatuanObat(
          id: 's-e2e-1',
          obatId: 'o-e2e-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obatA, satuanList: const <SatuanObat>[satA]);

        const supplierA = Supplier(
          id: 'sup-e2e-1',
          kodeSupplier: 'SUP-A-0001',
          namaSupplier: 'PBF Utama Sync',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        await devA.supplierRepo.saveSupplier(supplierA);

        // Posting pembelian di A + buat draft pembelian lokal di A (draft TIDAK boleh tersync).
        final pbNomorA = await devA.pembelianRepo.generateNextNomorPenerimaan();
        expect(pbNomorA, 'PB-A-20261206-0001');
        final pbDraft = await devA.pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: pbNomorA,
          nomorFaktur: 'FKT-A-001',
          supplierId: supplierA.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          verifikasiFisikSesuai: true,
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obatA,
              satuan: satA,
              nomorBatch: 'B-SYNC-01',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 20,
              hargaBeliSatuan: 600,
            ),
          ],
        );
        await devA.pembelianRepo.postingPembelian(pbDraft.pembelian.id);

        // Draft lokal tidak dikirim.
        await devA.pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: await devA.pembelianRepo.generateNextNomorPenerimaan(),
          nomorFaktur: 'FKT-DRAFT-LOKAL',
          supplierId: supplierA.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obatA,
              satuan: satA,
              nomorBatch: 'B-DRAFT-ONLY',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 5,
              hargaBeliSatuan: 600,
            ),
          ],
        );

        // SP terkirim vs draft di A. Posting faktur telah membuat arsip SP Reguler otomatis.
        final spNoA = await devA.pembelianRepo.generateNextNomorSp(JenisSp.reguler);
        expect(spNoA, 'SP-REG-A-20261206-0002');
        final spDraftA = await devA.pembelianRepo.saveDraftSuratPesanan(
          nomorSp: spNoA,
          jenisSp: JenisSp.reguler,
          supplierId: supplierA.id,
          tanggalSpInput: '2026-12-06',
          items: const <SuratPesananItemInput>[
            SuratPesananItemInput(obat: obatA, satuan: satA, qtyPesanInput: 10),
          ],
        );
        await devA.pembelianRepo.kirimSuratPesanan(
          spDraftA.suratPesanan.id,
          namaApoteker: 'apt. Uji',
          nomorSipa: 'SIPA-UJI-01',
        );

        // Transaksi & Retur di A.
        final trxA = await devA.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obatA, satuan: satA, qtyInput: 3),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 5000,
        );
        expect(trxA.transaksi.nomorNota, 'TRX-A-20261206-0001');

        final returA = await devA.trxRepo.catatReturPenjualan(
          transaksiId: trxA.transaksi.id,
          alasanRetur: 'Salah beli',
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: trxA.items.single.item.id,
              batchId: trxA.items.single.batches.single.batchId,
              qtyDasar: 1,
            ),
          ],
        );
        expect(returA.returList.single.retur.nomorRetur, 'RTR-A-20261206-0001');

        // Enqueue snapshot idempoten & sync ke B.
        await devA.syncRepo.enqueueInitialSnapshot();
        await syncBothDirections();

        // Verifikasi B menerima data committed, TANPA draft, dan printer lokal B utuh.
        final cfgB = await devB.pengaturanRepo.getPengaturan();
        expect(cfgB.namaApotek, 'Apotek Sehat Bersama');
        expect(cfgB.printerMacAddress, 'AA:BB:CC:DD:EE:02');
        expect(cfgB.printerNama, 'Printer-Pendamping');

        final sumA = await devA.obatRepo.getObatSummary(obatA.id);
        final sumB = await devB.obatRepo.getObatSummary(obatA.id);
        expect(sumA!.totalStokLayakJual, 17);
        expect(sumB!.totalStokLayakJual, 17);
        expect(sumB.totalStokKarantina, 1);

        final pbListB = await devB.pembelianRepo.listPembelian();
        expect(pbListB.length, 1);
        expect(pbListB.single.pembelian.nomorFaktur, 'FKT-A-001');

        // Buat dokumen baru di perangkat B -> kode perangkat B tidak pernah bentrok A.
        expect(await devB.obatRepo.generateNextSku(), 'OBT-B-0001');
        expect(await devB.supplierRepo.generateNextKodeSupplier(), 'SUP-B-0001');
        expect(
          await devB.pembelianRepo.generateNextNomorSp(JenisSp.reguler),
          'SP-REG-B-20261206-0001',
        );
        expect(
          await devB.pembelianRepo.generateNextNomorPenerimaan(),
          'PB-B-20261206-0001',
        );
        expect(
          await devB.soRepo.generateNextNomorBa(),
          'SO-B-20261206-0001',
        );

        final trxB = await devB.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obatA, satuan: satA, qtyInput: 2),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 5000,
        );
        expect(trxB.transaksi.nomorNota, 'TRX-B-20261206-0001');

        await syncBothDirections();

        // Sync berulang harus 100% idempoten (mutasi tidak ganda & saldo tetap 15).
        final mutBefore = await devA.stokRepo.listMutasiStok(obatA.id);
        await syncBothDirections();
        await syncBothDirections();
        final mutAfter = await devA.stokRepo.listMutasiStok(obatA.id);
        expect(mutAfter.length, mutBefore.length);
        expect((await devA.obatRepo.getObatSummary(obatA.id))!.totalStokLayakJual, 15);
        expect((await devB.obatRepo.getObatSummary(obatA.id))!.totalStokLayakJual, 15);
      },
    );

    test(
      'Oversell offline serentak (reguler & terkendali) -> tahan batch FEFO, wajib APJ/SIPA/investigasi, Berita Acara Rekonsiliasi & konsisten lintas 2 perangkat',
      () async {
        await pairAandB();

        const obatReg = Obat(
          id: 'o-over-reg',
          kodeSku: 'OBT-A-0010',
          namaObat: 'Vitamin C Oversell',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const satReg = SatuanObat(
          id: 's-over-reg',
          obatId: 'o-over-reg',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          isSatuanJualDefault: true,
        );
        const obatOot = Obat(
          id: 'o-over-oot',
          kodeSku: 'OBT-A-0011',
          namaObat: 'Dextromethorphan OOT',
          golonganObat: GolonganObat.bebasTerbatas,
          jenisSp: JenisSp.oot,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 2000,
          hargaBeliReferensi: 1200,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const satOot = SatuanObat(
          id: 's-over-oot',
          obatId: 'o-over-oot',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 2000,
          isSatuanJualDefault: true,
        );

        await devA.obatRepo.saveObat(obat: obatReg, satuanList: const <SatuanObat>[satReg]);
        await devA.obatRepo.saveObat(obat: obatOot, satuanList: const <SatuanObat>[satOot]);
        await devA.stokRepo.catatStokMasuk(
          obatId: obatReg.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-OVR-REG',
          tanggalEdInput: '12/2028',
          satuan: satReg,
          qtyInput: 5,
          hargaBeliSatuanInput: 500,
        );
        await devA.stokRepo.catatStokMasuk(
          obatId: obatOot.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-OVR-OOT',
          tanggalEdInput: '12/2028',
          satuan: satOot,
          qtyInput: 5,
          hargaBeliSatuanInput: 1200,
        );

        await syncBothDirections();

        // Buka kunci APJ sementara pada B agar kita juga bisa menguji oversell obat terkendali.
        await devB.syncRepo.setBatasiTerkendaliUtama(
          batasi: false,
          namaApoteker: 'apt. Dian, S.Farm',
          nomorSipa: 'SIPA-001/2026',
          alasan: 'Uji oversell terkendali',
        );

        // Offline serentak: A jual 4 dan B jual 3 dari stok awal 5 -> saldo gabungan -2.
        await devA.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obatReg, satuan: satReg, qtyInput: 4),
            CartItemRequest(obat: obatOot, satuan: satOot, qtyInput: 4),
          ],
          infoFarmasi: const InfoFarmasiInput(
            namaPasien: 'Pembeli Uji',
            verifikasiIdentitas18: 'KTP-DUMMY-001',
            konfirmasiUsia18Wajar: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        );
        await devB.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obatReg, satuan: satReg, qtyInput: 3),
            CartItemRequest(obat: obatOot, satuan: satOot, qtyInput: 3),
          ],
          infoFarmasi: const InfoFarmasiInput(
            namaPasien: 'Pembeli Uji',
            verifikasiIdentitas18: 'KTP-DUMMY-002',
            konfirmasiUsia18Wajar: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        );

        await syncBothDirections();

        final conflictsA = await devA.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        );
        final regKonflik = conflictsA.firstWhere((c) => c.obatId == obatReg.id);
        final ootKonflik = conflictsA.firstWhere((c) => c.obatId == obatOot.id);

        expect(regKonflik.tipeKonflik, TipeKonflikSync.stokNegatifGabungan);
        expect(regKonflik.tingkat, TingkatKonflikSync.sedang);
        expect(regKonflik.saldoGabungan, -2);

        expect(ootKonflik.tipeKonflik, TipeKonflikSync.stokNegatifGabungan);
        expect(ootKonflik.tingkat, TingkatKonflikSync.kritisTerkendali);
        expect(ootKonflik.isObatTerkendali, isTrue);
        expect(ootKonflik.saldoGabungan, -2);

        // Batch yang tertahan konflik WAJIB diblokir dari FEFO / penjualan baru.
        await expectLater(
          devA.trxRepo.simpanPenjualan(
            items: const <CartItemRequest>[
              CartItemRequest(obat: obatReg, satuan: satReg, qtyInput: 1),
            ],
            infoFarmasi: const InfoFarmasiInput(),
            metodeBayar: MetodeBayar.tunai,
            nominalDiterima: 5000,
          ),
          throwsA(isA<InsufficientStockException>()),
        );

        // Obat terkendali WAJIB investigasi + APJ + SIPA saat rekonsiliasi.
        await expectLater(
          devA.syncRepo.selesaikanRekonsiliasiStok(
            konflikId: ootKonflik.id,
            qtyFisikAktual: 0,
            kategoriTemuan: KategoriTemuanSync.kehilanganFisikTerkonfirmasi,
            alasanRekonsiliasi: 'Selisih fisik setelah cek rak',
          ),
          throwsA(isA<DomainValidationException>()),
        );

        // Selesaikan rekonsiliasi reguler (selisih administratif, fisik 1).
        final doneReg = await devA.syncRepo.selesaikanRekonsiliasiStok(
          konflikId: regKonflik.id,
          qtyFisikAktual: 1,
          kategoriTemuan: KategoriTemuanSync.selisihAdministratifSync,
          alasanRekonsiliasi: 'Fisik masih tersisa 1 tablet di rak',
        );
        expect(doneReg.status, StatusKonflikSync.selesai);
        expect(doneReg.nomorRekonsiliasi, startsWith('REC-A-20261206-'));
        expect(doneReg.mutasiKoreksiId, isNotNull);

        // Selesaikan rekonsiliasi terkendali dengan lengkap.
        final doneOot = await devA.syncRepo.selesaikanRekonsiliasiStok(
          konflikId: ootKonflik.id,
          qtyFisikAktual: 0,
          kategoriTemuan: KategoriTemuanSync.kehilanganFisikTerkonfirmasi,
          alasanRekonsiliasi: 'Fisik 0 di rak OOT setelah verifikasi ulang',
          hasilInvestigasi: 'Tercatat 2 transaksi offline berdekatan & 2 tablet belum ditemukan; CAPA diterapkan.',
          namaApoteker: 'apt. Dian, S.Farm',
          nomorSipa: 'SIPA-001/2026',
        );
        expect(doneOot.status, StatusKonflikSync.selesai);

        // Sync hasil rekonsiliasi ke B -> konflik tertutup & saldo identik di A dan B.
        await syncBothDirections();
        expect(await devA.syncRepo.countOpenConflicts(), 0);
        expect(await devB.syncRepo.countOpenConflicts(), 0);

        final batchRegA = (await devA.stokRepo.listBatchSummaries(obatReg.id)).single;
        final batchRegB = (await devB.stokRepo.listBatchSummaries(obatReg.id)).single;
        expect(batchRegA.saldoAktif, 1);
        expect(batchRegB.saldoAktif, 1);

        final batchOotA = (await devA.stokRepo.listBatchSummaries(obatOot.id)).single;
        final batchOotB = (await devB.stokRepo.listBatchSummaries(obatOot.id)).single;
        expect(batchOotA.saldoAktif, 0);
        expect(batchOotB.saldoAktif, 0);
      },
    );

    const gangguan = ['paket hilang', 'ID berubah', 'urutan berubah', 'isi berubah',
        'akun berubah', 'tanpa bukti awal', 'putus nominal', 'putus akun',
        'putus tiket lama selesai'];
    const paketLama = ['jurnal dahulu', 'batal dahulu', 'sah terlambat',
        'tanggal sah', 'normal sah', 'normal kembar'];
    for (final (urutan, balik) in [
      for (final jalur in gangguan)
        for (final arah in [false, true]) (jalur, arah),
      for (final jalur in paketLama)
        for (final arah in [false, true]) (jalur, arah),
      for (final jalur in ['v29 sah', 'v29 duplikat', 'v29 applied sah', 'v29 applied duplikat'])
        (jalur, false),
    ]) {
      final arah = balik ? 'utama ke pendamping' : 'pendamping ke utama';
      test('Faktur lama tanpa referensi: $urutan ($arah)', () async {
        final dir = await createDatabaseDirectory('jurnal-pbf-');
        final migrasi = urutan.startsWith('v29');
        Future<void> buka([int versi = AppDatabase.schemaVersion]) async {
          await devA.close();
          devA = _DeviceEnv(appDb: await AppDatabase.openAtPath(
              '${dir.path}/a.db', factory: databaseFactoryFfiNoIsolate, version: versi),
              clock: () => clockA);
        }
        await buka(migrasi ? 29 : AppDatabase.schemaVersion);
        // devA selalu penerima berkas SQLite yang dibuka ulang, apa pun perannya.
        if (balik) {
          (devA, devB) = (devB, devA);
        }
        await pairAandB();
        await buatStokPatch();
        const sup = Supplier(id: 'sup-pbf', kodeSupplier: 'SUP-A-0020',
            namaSupplier: 'PBF Sintetis', jenisPemasok: JenisPemasok.pbfResmi,
            createdAt: '2026-12-06T10:00:00Z', updatedAt: '2026-12-06T10:00:00Z');
        await devA.supplierRepo.saveSupplier(sup);
        await syncBothDirections();
        if (balik) {
          (devA, devB) = (devB, devA);
        }
        final asal = await devB.syncRepo.getSyncState();
        expect(asal.deviceRole, balik ? DeviceRole.utama : DeviceRole.pendamping);
        Future<String> posting(_DeviceEnv dev, String nomor) async {
          final draft = await dev.pembelianRepo.saveDraftPembelian(
            supplierId: sup.id, nomorFaktur: nomor,
            tanggalFakturInput: dev == devB && urutan.endsWith(' sah') ? '2026-12-05' : '2026-12-06', tanggalTerimaInput: '2026-12-06',
            metodePembayaran: MetodePembayaranPembelian.tempo,
            tanggalJatuhTempoInput: '2026-12-30', verifikasiFisikSesuai: true,
            items: [PembelianItemInput(obat: obatPatch, satuan: satuanObatPatch.first,
              nomorBatch: 'PATCH-A', tanggalEdInput: '12/2027',
              qtyBeliInput: 5, hargaBeliSatuan: 400)],
          );
          await dev.pembelianRepo.postingPembelian(draft.pembelian.id);
          return draft.pembelian.id;
        }
        final normal = urutan.startsWith('normal');
        final bedaNomor = urutan == 'sah terlambat' || gangguan.contains(urutan);
        final sah = bedaNomor || (!migrasi && urutan.endsWith(' sah'));
        final a = await posting(devA, 'PBF-1');
        final b = await posting(devB, bedaNomor ? 'PBF-2' : 'PBF-1');
        expect(a, isNot(b));
        await devA.syncRepo.syncNow();
        if (!sah && !migrasi) {
          await devB.pembelianRepo.batalkanPembelian(
              pembelianId: b, alasanBatal: 'Uji pembatalan');
        }
        final paket = <String, Map<String, Object?>>{};
        for (final row in await devB.appDb.db.query('sync_outbox')) {
          final event = eventDariOutbox(row);
          final data = event['payload'] as Map<String, dynamic>;
          final jurnal = data['jurnal'] as Map?;
          if (jurnal != null && jurnal['sumber_id'] == b) {
            data.remove('faktur');
            jurnal['nomor_jurnal'] = 'UJI-B-${jurnal['tipe_sumber']}';
            if (urutan == 'batal dahulu') jurnal['jurnal_asal_id'] = null;
            paket[jurnal['tipe_sumber'] as String] = event;
          } else if (row['aggregate_id'] == b) {
            paket[row['event_type'] as String] = event;
          }
        }
        Future<List<Object?>> saldo() async => [
          for (final tabel in ['pembelian', 'pembelian_item', 'mutasi_stok',
              'jurnal', 'jurnal_baris'])
            await devA.appDb.db.query(tabel, orderBy: 'id'),
        ];
        Future<void> cekJurnal(int jumlah) async {
          final rows = await devA.appDb.db.rawQuery('''
            SELECT j.id, j.sumber_id, SUM(b.debit) AS d, SUM(b.kredit) AS k
            FROM jurnal j LEFT JOIN jurnal_baris b ON b.jurnal_id = j.id
            WHERE j.tipe_sumber = 'pembelian' GROUP BY j.id
          ''');
          expect(rows.map((r) => r['sumber_id']), unorderedEquals([a, if (jumlah == 2) b]));
          for (final row in rows) {
            expect(row['d'], 2000, reason: row['id'].toString());
            expect(row['k'], row['d'], reason: row['id'].toString());
          }
        }
        void kirim(String nama, String id) {
          final event = paket[nama]!;
          server.injectRawEvent(eventId: id, sourceDeviceId: asal.deviceId,
              aggregateType: event['aggregate_type'] as String,
              aggregateId: event['aggregate_id'] as String,
              eventType: event['event_type'] as String,
              hlcTimestamp: event['hlc_timestamp'] as String,
              payload: event['payload'] as Map<String, Object?>);
        }
        if (migrasi) {
          const nomor = 'PBF-1-KONFLIK-B';
          final isi = paket['pembelian_posted']!['payload'] as Map;
          (isi['pembelian'] as Map)['nomor_faktur'] = nomor;
          kirim('pembelian_posted', 'lama-b');
          await devA.syncRepo.syncNow();
          final db = devA.appDb.db;
          expect(await db.getVersion(), 29);
          expect(await db.query('pembelian'), hasLength(2));
          await db.insert('sync_konflik', {
            'id': 'lama', 'tipe_konflik': 'duplikat_faktur_pbf', 'tingkat': 'sedang',
            'status': 'terbuka', 'entitas_id': b, 'ringkasan': 'Nomor lama',
            'created_at': clockA.toIso8601String(), 'detail_json': jsonEncode({
              'pembelian_id': b, 'original_nomor_faktur': 'PBF-1', 'resolved_nomor_faktur': nomor,
            }),
          });
          await devA.syncRepo.selesaikanKonflikNonStok(
              konflikId: 'lama', alasanRekonsiliasi: 'Pemeriksaan fisik sintetis');
          final sudah = urutan.contains('applied');
          final beda = urutan.endsWith(' sah');
          if (sudah) {
            kirim('pembelian', 'lama-j');
            await db.insert('sync_applied_events', {
              'event_id': 'lama-j', 'source_device_id': 'hp-b', 'event_type': 'jurnal_posted',
              'server_seq': server._events.last['server_seq'], 'status': 'applied',
              'applied_at': clockA.toIso8601String(),
            });
          }
          Future<void> cekJejakB() async {
            final row = (await devA.appDb.db.rawQuery('''
              SELECT p.nomor_faktur, p.tanggal_faktur, p.status_faktur, p.status_pembayaran,
                     p.total_faktur, m.qty_masuk
              FROM pembelian p JOIN pembelian_item i ON i.pembelian_id = p.id
              JOIN mutasi_stok m ON m.id = i.mutasi_stok_id WHERE p.id = ?
            ''', [b])).single;
            expect(row, {
              'nomor_faktur': nomor, 'tanggal_faktur': beda ? '2026-12-05' : '2026-12-06',
              'status_faktur': 'diposting', 'status_pembayaran': 'belum_lunas',
              'total_faktur': 2000, 'qty_masuk': 5,
            });
          }
          await cekJejakB();
          await cekJurnal(1);
          final sebelum = await saldo();
          final tiket = await db.query('sync_konflik', where: "id = 'lama'");
          expect(jsonDecode(tiket.single['detail_json'] as String)['original_nomor_faktur'], 'PBF-1');
          expect(tiket.single['status'], 'selesai');
          await buka();
          if (!sudah) kirim('pembelian', 'lama-j');
          for (var n = 0; n < 2; n++) {
            await devA.syncRepo.syncNow();
            await buka();
            final baru = devA.appDb.db;
            expect(await baru.getVersion(), 30);
            expect(await baru.query('sync_konflik', where: "id = 'lama'"), tiket);
            expect((await baru.query('sync_applied_events', where: "event_id = 'lama-j'"))
                .single['status'], sudah || beda ? 'applied' : 'skipped_duplicate');
            await cekJejakB();
            await cekJurnal(!sudah && beda ? 2 : 1);
            final akhir = await saldo();
            expect(akhir.take(3), sebelum.take(3));
            if (sudah || !beda) expect(akhir, sebelum);
          }
          return;
        }
        final awal = await saldo();
        final jurnalLokal = (await devA.appDb.db.query('jurnal',
            where: 'sumber_id = ?', whereArgs: [a])).single;
        final jurnalMasuk = (paket['pembelian']!['payload'] as Map)['jurnal'] as Map;
        expect(jurnalMasuk['id'], isNot(jurnalLokal['id']));
        expect(jurnalMasuk['nomor_jurnal'], isNot(jurnalLokal['nomor_jurnal']));
        if (gangguan.contains(urutan)) {
          Future<int> saldoAkun(String kode) async =>
              (await devA.appDb.db.rawQuery('''
                SELECT COALESCE(SUM(b.kredit - b.debit), 0) AS saldo
                FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
                WHERE a.kode = ?
              ''', [kode])).single['saldo'] as int;
          final kasAwal = await saldoAkun(AkunKode.kas);
          final persediaanAwal = await saldoAkun(AkunKode.persediaan);
          final putus = urutan.startsWith('putus');
          final lamaSelesai = urutan == 'putus tiket lama selesai';
          final tanpaBukti = urutan == 'tanpa bukti awal' || lamaSelesai;
          if (putus) {
            kirim('pembelian_posted', 'sumber-sah');
            server.sembunyikan.add('sumber-sah');
          }
          const id = 'jurnal-tertunda';
          kirim('pembelian', id);
          final seq = server._events.last['server_seq'] as int;
          if (putus) {
            await devA.appDb.db.execute('''
              CREATE TEMP TRIGGER putus_jurnal BEFORE INSERT ON sync_applied_events
              WHEN NEW.event_id = 'jurnal-tertunda' AND NEW.status = 'gagal'
              BEGIN SELECT RAISE(ABORT, 'putus sesudah tiket'); END
            ''');
            await expectLater(devA.syncRepo.syncNow(), throwsA(isA<DatabaseException>()
                .having((e) => e.toString(), 'titik putus', contains('putus sesudah tiket'))));
            await buka();
            server.sembunyikan.clear();
            server.ubahTarikBiasa = true;
          } else {
            await devA.syncRepo.syncNow();
          }
          expect(await saldo(), awal);
          Future<List<Map<String, Object?>>> tiket() => devA.appDb.db.query(
              'sync_konflik', where: "tipe_konflik = 'jurnal_beracun' AND entitas_id = ?",
              whereArgs: [id]);
          if (tanpaBukti) {
            // Simulasikan tiket versi lama tanpa sidik jari, dengan paket asli tersedia.
            final detail = jsonDecode((await tiket()).single['detail_json'] as String) as Map;
            expect(detail.remove('jurnal_sha256'), isNotNull);
            await devA.appDb.db.update('sync_konflik', {
              'detail_json': jsonEncode(detail), if (lamaSelesai) 'status': 'selesai',
            },
                where: 'entitas_id = ?', whereArgs: [id]);
          }
          final terbuka = await tiket();
          expect(terbuka.single['status'], lamaSelesai ? 'selesai' : 'terbuka');
          final awalGagal = await devA.appDb.db.query('sync_applied_events',
              where: 'event_id = ?', whereArgs: [id]);
          if (putus) {
            expect(awalGagal, isEmpty);
          } else {
            expect(awalGagal.single['status'], 'gagal');
            expect(awalGagal.single['server_seq'], seq);
          }
          if (urutan == 'isi berubah' || urutan == 'akun berubah' || (putus && !lamaSelesai)) {
            // Hanya jawaban pengambilan ulang yang berubah. Arsip asli tetap Rp2.000.
            final asli = server._events[seq - 1]['payload'] as Map;
            final salinan = jsonDecode(jsonEncode(asli)) as Map<String, dynamic>;
            final kepala = salinan['jurnal'] as Map;
            expect(kepala['sumber_id'], b);
            expect(kepala['total_debit'], 2000);
            expect(kepala['total_kredit'], 2000);
            if (urutan == 'akun berubah' || urutan == 'putus akun') {
              final debit = (salinan['baris'] as List).cast<Map>().singleWhere((r) => r['debit'] == 2000);
              final kas = (await devA.appDb.db.query('akun',
                  where: 'kode = ?', whereArgs: [AkunKode.kas])).single['id'];
              expect(debit['akun_id'], isNot(kas));
              debit['akun_id'] = kas;
            } else {
              kepala['total_debit'] = 3000;
              kepala['total_kredit'] = 3000;
              for (final baris in (salinan['baris'] as List).cast<Map>()) {
                for (final sisi in ['debit', 'kredit']) {
                  if (baris[sisi] == 2000) baris[sisi] = 3000;
                }
              }
            }
            server.replayOverrides[id] = {'payload': salinan};
          } else if (urutan == 'paket hilang') {
            server.unavailableForReplay.add(id);
          } else if (!tanpaBukti) {
            server.replayOverrides[id] = urutan == 'ID berubah'
                ? {'event_id': 'jurnal-pengganti'}
                : {'server_seq': seq + 1};
          }
          var percobaan = 0;
          server.saatPull = (sejak, batas) {
            if (sejak == seq - 1 && batas == 1) percobaan++;
          };
          if (!putus) kirim('pembelian_posted', 'sumber-sah');
          Future<void> periksa() async {
            final db = devA.appDb.db;
            final event = (await db.query('sync_applied_events',
                where: 'event_id = ?', whereArgs: [id])).single;
            expect(event['status'], 'gagal');
            expect(event['server_seq'], seq);
            final semua = await tiket();
            if (lamaSelesai) {
              expect(semua, hasLength(2));
              expect(semua.singleWhere((t) => t['status'] == 'selesai'), terbuka.single);
            }
            final sekarang = semua.where((t) => t['status'] == 'terbuka');
            if (!lamaSelesai) expect(sekarang.single['id'], terbuka.single['id']);
            expect(sekarang.single['status'], 'terbuka');
            expect(await devA.syncRepo.countOpenConflicts(), 1);
            const status = SyncStatus.peringatanKonflik;
            expect((await db.query('sync_state')).single['last_sync_status'], status.dbValue);
            expect(await db.query('sync_applied_events',
                where: "event_id = 'jurnal-pengganti'"), isEmpty);
            expect((await db.query('sync_applied_events',
                where: "event_id = 'sumber-sah'")).single['status'], 'applied');
            expect((await db.query('pembelian', columns: ['total_faktur', 'status_pembayaran'],
                where: 'id = ?', whereArgs: [b])).single,
                {'total_faktur': 2000, 'status_pembayaran': 'belum_lunas'});
            expect((await devA.stokRepo.listBatchSummaries(obatPatch.id))
                .single.saldoAktif, 30);
            expect(sekarang.single['ringkasan'], contains('Periksa paket jurnal asli'));
            expect(sekarang.single['detail_json'], terbuka.single['detail_json']);
            await cekJurnal(1);
            expect((await saldo()).skip(3), awal.skip(3));
            expect(await saldoAkun(AkunKode.kas), kasAwal);
            expect(await saldoAkun(AkunKode.persediaan), persediaanAwal);
            final utang = await saldoAkun(AkunKode.utangPbf);
            expect(utang, 2000);
            final laporan = await LaporanRepository(devA.appDb).diagnostikSubledger(
                tanggal: '2026-12-06', ambangPersen: 2);
            final pbf = laporan.baris.singleWhere((r) => r.nama == 'Utang PBF');
            expect(pbf.nilaiSubledger, 4000);
            expect(pbf.nilaiJurnal, utang);
            expect(pbf.selisih, -2000);
            expect(pbf.dalamAmbang, isFalse);
          }
          await devA.syncRepo.syncNow();
          await periksa();
          final setelahSumber = await saldo();
          await devA.syncRepo.syncNow();
          if (putus && !lamaSelesai) expect(server.tarikanDiubah, 1);
          expect(percobaan, putus ? 1 : 2);
          await periksa();
          await buka();
          await periksa();
          expect(await saldo(), setelahSumber);
          if (!tanpaBukti) {
            server.unavailableForReplay.remove(id);
            server.replayOverrides.remove(id);
            Future<void> lengkap() async {
              final db = devA.appDb.db;
              expect((await tiket()).single['status'], 'selesai');
              expect(await devA.syncRepo.countOpenConflicts(), 0);
              expect((await db.query('sync_applied_events', where: 'event_id = ?',
                  whereArgs: [id])).single['status'], 'applied');
              expect((await db.query('sync_state')).single['last_sync_status'],
                  SyncStatus.sukses.dbValue);
              await cekJurnal(2);
              expect((await saldo()).take(3), setelahSumber.take(3));
              expect(await saldoAkun(AkunKode.kas), kasAwal);
              expect(await saldoAkun(AkunKode.persediaan), persediaanAwal - 2000);
              expect(await saldoAkun(AkunKode.utangPbf), 4000);
              expect((await db.query('jurnal', where: 'sumber_id = ?',
                  whereArgs: [a])).single, jurnalLokal);
            }
            await devA.syncRepo.syncNow();
            await lengkap();
            final pulih = await saldo();
            await devA.syncRepo.syncNow();
            await lengkap();
            await buka();
            await lengkap();
            expect(await saldo(), pulih);
            expect(percobaan, putus ? 2 : 3);
          }
          return;
        }
        final tahap = [
          if (urutan == 'batal dahulu') ...['pembelian_reversed', 'batal_faktur_pbf'],
          if (normal) ...['pembelian_posted', 'pembelian'] else ...['pembelian', 'pembelian_posted'],
          if (urutan == 'jurnal dahulu' || urutan == 'normal kembar') ...['pembelian_reversed', 'batal_faktur_pbf'],
        ];
        var diterima = false;
        final dikirim = <String>[];
        for (var putaran = 0; putaran < 2; putaran++) {
          for (final nama in tahap) {
            dikirim.add('uji-$nama-$putaran');
            kirim(nama, dikirim.last);
            if (normal && nama == 'pembelian_posted') {
              diterima = true;
              continue;
            }
            await devA.syncRepo.syncNow();
            if (nama == 'pembelian_posted') diterima = true;
            final cekDuplikat = !sah && nama == (normal ? 'pembelian' : 'pembelian_posted');
            if (putaran == 0 && ((sah && !diterima) || cekDuplikat)) {
              final tiket = (await devA.appDb.db.query('sync_konflik',
                  where: 'entitas_id = ? AND tipe_konflik = ?',
                  whereArgs: sah ? [dikirim.first, 'jurnal_beracun'] : [b, 'duplikat_faktur_pbf'])).single;
              expect(tiket['status'], 'terbuka');
              final tutup = devA.syncRepo.selesaikanKonflikNonStok(
                  konflikId: tiket['id'] as String, alasanRekonsiliasi: 'Pemeriksaan sintetis');
              if (balik) {
                await expectLater(tutup, throwsA(isA<DomainValidationException>().having(
                    (e) => e.message, 'peran', contains('Perangkat Utama'))));
              } else {
                await tutup;
              }
            }
            await devA.syncRepo.syncNow();
            for (final ulang in [false, true]) {
              if (ulang) await buka();
              final db = devA.appDb.db;
              for (final id in dikirim) {
                final status = (await db.query('sync_applied_events',
                    where: 'event_id = ?', whereArgs: [id])).single['status'];
                expect(status, !diterima ? 'gagal' : sah ? 'applied' : 'skipped_duplicate',
                    reason: id);
              }
              final tunggu = await db.query('sync_konflik',
                  where: "tipe_konflik = 'jurnal_beracun' AND entitas_id = ?",
                  whereArgs: [dikirim.first]);
              if (normal) {
                expect(tunggu, isEmpty);
              } else {
                expect(tunggu.single['status'], (sah && !balik) || diterima ? 'selesai' : 'terbuka');
              }
              expect(await db.rawQuery('''
                SELECT b.jurnal_id FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
                JOIN jurnal j ON j.id = b.jurnal_id
                WHERE a.kode = ? AND j.sumber_id IN (?, ?)
              ''', [AkunKode.kas, a, b]), isEmpty);
              if (!sah || !diterima) expect(await saldo(), awal, reason: nama);
              final jumlah = sah && diterima ? 2 : 1;
              await cekJurnal(jumlah);
              expect(await db.query('pembelian'), hasLength(jumlah));
              expect(await db.query('mutasi_stok', where: "jenis_ref = 'faktur_pbf'"),
                  hasLength(jumlah));
              expect(await db.query('jurnal', where: 'sumber_id = ?', whereArgs: [b]),
                  hasLength(jumlah - 1));
              expect(await db.rawQuery('''
                SELECT SUM(debit) AS d, SUM(kredit) AS k FROM jurnal_baris
                WHERE jurnal_id IN (SELECT id FROM jurnal WHERE tipe_sumber = 'pembelian')
              '''), [{'d': jumlah * 2000, 'k': jumlah * 2000}]);
              expect(await db.rawQuery('''
                SELECT SUM(b.kredit - b.debit) AS utang FROM jurnal_baris b
                JOIN akun a ON a.id = b.akun_id WHERE a.kode = ?
              ''', [AkunKode.utangPbf]), [{'utang': jumlah * 2000}]);
              expect((await devA.stokRepo.listBatchSummaries(obatPatch.id))
                  .single.saldoAktif, 20 + jumlah * 5);
              if (diterima && !sah) {
                expect(await db.query('sync_konflik',
                    where: "tipe_konflik = 'duplikat_faktur_pbf' AND entitas_id = ?",
                    whereArgs: [b]).then((rows) => rows.single['status']), balik ? 'terbuka' : 'selesai');
              }
            }
          }
        }
      });
    }

    test('Faktur v29: migrasi, konfirmasi tanggal dan penerimaan sekali di B', () async {
        final dir = await createDatabaseDirectory('faktur-');
        Future<void> buka(int versi) async {
          await devA.close();
          devA = _DeviceEnv(appDb: await AppDatabase.openAtPath(
              '${dir.path}/f.db', factory: databaseFactoryFfiNoIsolate, version: versi),
              clock: () => clockA);
        }
        await buka(29);
        await pairAandB();
        const obat = Obat(
          id: 'o-nk-1',
          kodeSku: 'OBT-A-0020',
          namaObat: 'Cetirizine NK',
          golonganObat: GolonganObat.bebasTerbatas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-nk-1',
          obatId: 'o-nk-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          barcode: '8991111222201',
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        );
        const sup = Supplier(
          id: 'sup-nk-1',
          kodeSupplier: 'SUP-A-0020',
          namaSupplier: 'PBF NK Utama',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );

        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        await devA.supplierRepo.saveSupplier(sup);
        Future<PembelianDetail> buat(String tanggal, {String? pembanding}) =>
            devA.pembelianRepo.saveDraftPembelian(
              supplierId: sup.id, nomorFaktur: ' FV-77 ', tanggalFakturInput: tanggal,
              tanggalPembanding: pembanding, tanggalTerimaInput: '2026-12-06',
              verifikasiFisikSesuai: true, items: [
                PembelianItemInput(obat: obat, satuan: sat, nomorBatch: 'B-$tanggal',
                  tanggalEdInput: '12/2028', qtyBeliInput: 5, hargaBeliSatuan: 500),
              ],
            );
        const satu = '2026-12-05', dua = '2026-12-06';
        final lama = await buat(satu);
        await devA.pembelianRepo.postingPembelian(lama.pembelian.id);
        await buka(AppDatabase.schemaVersion);
        expect((await devA.appDb.db.rawQuery('PRAGMA index_info(idx_pembelian_supplier_faktur_aktif)'))
            .map((r) => r['name']), ['supplier_id', 'nomor_faktur', 'tanggal_faktur']);
        await expectLater(buat(dua), throwsA(isA<DomainValidationException>()
            .having((e) => e.message, 'tanggal', contains('Konfirmasi ulang'))));
        final baru = await buat(dua, pembanding: satu);
        await devA.pembelianRepo.postingPembelian(baru.pembelian.id);
        await buka(AppDatabase.schemaVersion);
        await expectLater(buat(satu, pembanding: dua), throwsA(isA<DomainValidationException>()
            .having((e) => e.message, 'duplikat', contains('sudah terdaftar aktif'))));
        await syncBothDirections();
        await syncBothDirections();
        for (final dev in [devA, devB]) {
          final db = dev.appDb.db;
          expect((await db.query('pembelian', orderBy: 'tanggal_faktur'))
              .map((r) => r['tanggal_faktur']), [satu, dua]);
          expect(await db.query('mutasi_stok', where: "jenis_ref = 'faktur_pbf'"), hasLength(2));
          expect(await db.query('jurnal', where: "tipe_sumber = 'pembelian'"), hasLength(2));
          expect(await db.query('sync_konflik', where: "tipe_konflik = 'duplikat_faktur_pbf'"), isEmpty);
        }
    });

    test(
      'Resolusi natural key (batch identik konsisten vs beda harga, barcode bentrok, SKU/kode supplier ganda, duplikat faktur PBF)',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-nk-1',
          kodeSku: 'OBT-A-0020',
          namaObat: 'Cetirizine NK',
          golonganObat: GolonganObat.bebasTerbatas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-nk-1',
          obatId: 'o-nk-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          barcode: '8991111222201',
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        );
        const sup = Supplier(
          id: 'sup-nk-1',
          kodeSupplier: 'SUP-A-0020',
          namaSupplier: 'PBF NK Utama',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );

        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        await devA.supplierRepo.saveSupplier(sup);
        await syncBothDirections();

        // 1) Batch natural key konsisten (harga beli sama 500) -> gabung via alias tanpa konflik.
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-SAMA-OK',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 10,
          hargaBeliSatuanInput: 500,
        );
        await devB.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-SAMA-OK',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 5,
          hargaBeliSatuanInput: 500,
        );

        // 2) Batch natural key beda harga beli (500 vs 800) -> alias + konflik_batch_identik.
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-BEDA-HPP',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 4,
          hargaBeliSatuanInput: 500,
        );
        await devB.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-BEDA-HPP',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 6,
          hargaBeliSatuanInput: 800,
        );

        // 3) Bentrok barcode & SKU manual kembar pada 2 obat berbeda ID.
        const obatDupA = Obat(
          id: 'o-dup-a',
          kodeSku: 'SKU-MANUAL-99',
          namaObat: 'Obat Manual A',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:02:00Z',
          updatedAt: '2026-12-06T10:02:00Z',
        );
        const satDupA = SatuanObat(
          id: 's-dup-a',
          obatId: 'o-dup-a',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          barcode: '8999999000011',
          isSatuanJualDefault: true,
        );
        const obatDupB = Obat(
          id: 'o-dup-b',
          kodeSku: 'SKU-MANUAL-99',
          namaObat: 'Obat Manual B',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1200,
          hargaBeliReferensi: 700,
          createdAt: '2026-12-06T10:03:00Z',
          updatedAt: '2026-12-06T10:03:00Z',
        );
        const satDupB = SatuanObat(
          id: 's-dup-b',
          obatId: 'o-dup-b',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1200,
          barcode: '8999999000011',
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obatDupA, satuanList: const <SatuanObat>[satDupA]);
        await devB.obatRepo.saveObat(obat: obatDupB, satuanList: const <SatuanObat>[satDupB]);

        // 4) Duplikat nomor faktur PBF dari supplier sama di 2 perangkat offline.
        final pbA = await devA.pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: await devA.pembelianRepo.generateNextNomorPenerimaan(),
          nomorFaktur: 'FKT-KEMBAR-77',
          supplierId: sup.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          verifikasiFisikSesuai: true,
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obat,
              satuan: sat,
              nomorBatch: 'B-FKT-A',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 5,
              hargaBeliSatuan: 500,
            ),
          ],
        );
        await devA.pembelianRepo.postingPembelian(pbA.pembelian.id);

        final pbB = await devB.pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: await devB.pembelianRepo.generateNextNomorPenerimaan(),
          nomorFaktur: 'FKT-KEMBAR-77',
          supplierId: sup.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          verifikasiFisikSesuai: true,
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obat,
              satuan: sat,
              nomorBatch: 'B-FKT-B',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 5,
              hargaBeliSatuan: 500,
            ),
          ],
        );
        await devB.pembelianRepo.postingPembelian(pbB.pembelian.id);

        // Sync harus sukses tanpa UNIQUE crash!
        await syncBothDirections();

        final batchesA = await devA.stokRepo.listBatchSummaries(obat.id);
        final okBatch = batchesA.firstWhere((b) => b.batch.nomorBatch == 'B-SAMA-OK');
        expect(okBatch.saldoAktif, 15);
        final bedaBatch = batchesA.firstWhere((b) => b.batch.nomorBatch == 'B-BEDA-HPP');
        expect(bedaBatch.saldoAktif, 10);

        final conflictsA = await devA.syncRepo.listConflicts();
        final typesA = conflictsA.map((c) => c.tipeKonflik).toSet();
        expect(typesA, contains(TipeKonflikSync.konflikBatchIdentik));
        expect(typesA, contains(TipeKonflikSync.konflikKodeUnik));
        expect(typesA, contains(TipeKonflikSync.konflikBarcode));
        expect(typesA, contains(TipeKonflikSync.duplikatFakturPbf));

        // Obat kedua tetap tersimpan dengan suffix -SYNC-B.
        final savedDupBOnA = await devA.obatRepo.getObatWithSatuan('o-dup-b');
        expect(savedDupBOnA, isNotNull);
        expect(savedDupBOnA!.obat.kodeSku, contains('-SYNC-'));

        for (final dev in [devA, devB]) {
          final db = dev.appDb.db;
          final id = dev == devA ? pbA.pembelian.id : pbB.pembelian.id;
          for (var i = 0; i < 2; i++) {
            if (i == 1) {
              await db.update('sync_state', {'last_pulled_seq': 0});
              await dev.syncRepo.syncNow();
            }
            expect((await db.query('pembelian')).single['id'], id);
            expect((await db.query('mutasi_stok', where: "jenis_ref = 'faktur_pbf'")).single['qty_masuk'], 5);
            expect((await db.query('jurnal', where: "tipe_sumber = 'pembelian'")).single['sumber_id'], id);
            expect(await db.query('sync_konflik', where: "tipe_konflik = 'duplikat_faktur_pbf'"), hasLength(1));
          }
        }
      },
    );

    test(
      'Merge monotonik konservatif master obat, karantina menang atas aktif, & tolak status dimusnahkan tanpa mutasi pemusnahan resmi',
      () async {
        await pairAandB();

        const baseObat = Obat(
          id: 'o-cons-1',
          kodeSku: 'OBT-A-0030',
          namaObat: 'Salbutamol Konservatif',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          isOwa: true,
          batasMaksOwa: 20,
          isLasa: false,
          lemariKhususNpp: false,
          kondisiSuhu: KondisiSuhu.suhuRuang,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          statusDijual: true,
          isAktif: true,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const baseSat = SatuanObat(
          id: 's-cons-1',
          obatId: 'o-cons-1',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: baseObat, satuanList: const <SatuanObat>[baseSat]);
        final masuk = await devA.stokRepo.catatStokMasuk(
          obatId: baseObat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-CONS-01',
          tanggalEdInput: '12/2028',
          satuan: baseSat,
          qtyInput: 10,
          hargaBeliSatuanInput: 500,
        );
        await syncBothDirections();

        // Edit konkuren offline pada A & B:
        // A mengaktifkan isLasa & kondisiSuhu dinginKulkas & batasMaksOwa = 10.
        // B mengaktifkan wajibResep & statusDijual = false & kondisiSuhu beku.
        clockA = DateTime(2026, 12, 6, 10, 5);
        await devA.obatRepo.saveObat(
          obat: baseObat.copyWith(
            isLasa: true,
            kondisiSuhu: KondisiSuhu.dinginKulkas,
            batasMaksOwa: 10,
            updatedAt: clockA.toIso8601String(),
          ),
          satuanList: const <SatuanObat>[baseSat],
        );

        clockB = DateTime(2026, 12, 6, 10, 6);
        await devB.obatRepo.saveObat(
          obat: baseObat.copyWith(
            wajibResep: true,
            isOwa: false,
            clearBatasMaksOwa: true,
            statusDijual: false,
            kondisiSuhu: KondisiSuhu.beku,
            updatedAt: clockB.toIso8601String(),
          ),
          satuanList: const <SatuanObat>[baseSat],
        );

        await syncBothDirections();

        final mergedOnA = (await devA.obatRepo.getObatWithSatuan(baseObat.id))!.obat;
        expect(mergedOnA.wajibResep, isTrue);
        expect(mergedOnA.isOwa, isFalse);
        expect(mergedOnA.batasMaksOwa, isNull);
        expect(mergedOnA.isLasa, isTrue);
        expect(mergedOnA.statusDijual, isFalse);
        expect(mergedOnA.kondisiSuhu, KondisiSuhu.beku);
        expect(
          () => validateObatDanSatuan(
            obat: mergedOnA,
            satuanList: const <SatuanObat>[baseSat],
          ),
          returnsNormally,
        );
        final mergedOnB = (await devB.obatRepo.getObatWithSatuan(baseObat.id))!.obat;
        expect(mergedOnB.wajibResep, isTrue);
        expect(mergedOnB.isOwa, isFalse);
        expect(mergedOnB.batasMaksOwa, isNull);

        final conflicts = await devA.syncRepo.listConflicts();
        expect(
          conflicts.any((c) => c.tipeKonflik == TipeKonflikSync.konflikAtributObat),
          isTrue,
        );

        // Suntik event remote ilegal yang mengklaim status_batch = 'dimusnahkan' tanpa mutasi pemusnahan + No. BAP.
        final stateB = await devB.syncRepo.getSyncState();
        server.injectRawEvent(
          eventId: 'ev-illegal-destroy-1',
          sourceDeviceId: stateB.deviceId,
          aggregateType: 'mutasi_stok',
          aggregateId: 'fake-mut-1',
          eventType: 'stok_masuk_recorded',
          hlcTimestamp: '1900000000000-0001-B',
          payload: <String, Object?>{
            'obat_id': baseObat.id,
            'batch': <String, Object?>{
              'id': masuk.batch.id,
              'obat_id': baseObat.id,
              'nomor_batch': 'B-CONS-01',
              'tanggal_ed': '2028-12-31',
              'tanggal_masuk': '2026-12-06',
              'harga_beli_satuan_dasar': 500,
              'status_batch': 'dimusnahkan',
              'created_at': '2026-12-06T10:00:00Z',
            },
          },
        );

        await devA.syncRepo.syncNow();

        final batchAfterIllegal =
            (await devA.stokRepo.listBatchSummaries(baseObat.id)).single;
        expect(batchAfterIllegal.batch.statusBatch, StatusBatch.karantinaLot);

        final statusConflicts = await devA.syncRepo.listConflicts();
        expect(
          statusConflicts.any((c) => c.tipeKonflik == TipeKonflikSync.konflikStatusBatch),
          isTrue,
        );
      },
    );

    test(
      'Kontrol Perangkat Pendamping (blokir NPP/OOT/Prekursor, SP Terkendali, & finalisasi SO), buka-kunci APJ tercatat di sync_audit_log, & revoke perangkat',
      () async {
        await pairAandB();

        const obatNpp = Obat(
          id: 'o-npp-lock',
          kodeSku: 'OBT-A-0040',
          namaObat: 'Codein 10 mg Uji',
          bentukSediaan: 'Tablet',
          kekuatan: '10 mg',
          golonganObat: GolonganObat.narkotika,
          jenisSp: JenisSp.narkotika,
          wajibResep: true,
          lemariKhususNpp: true,
          satuanDasar: 'Tablet',
          hargaJualDasar: 3000,
          hargaBeliReferensi: 1800,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const satNpp = SatuanObat(
          id: 's-npp-lock',
          obatId: 'o-npp-lock',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 3000,
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        );
        const sup = Supplier(
          id: 'sup-npp-1',
          kodeSupplier: 'SUP-A-0040',
          namaSupplier: 'PBF Kimia Farma Uji',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        await devA.obatRepo.saveObat(obat: obatNpp, satuanList: const <SatuanObat>[satNpp]);
        await devA.supplierRepo.saveSupplier(sup);
        await devA.stokRepo.catatStokMasuk(
          obatId: obatNpp.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-NPP-01',
          tanggalEdInput: '12/2028',
          satuan: satNpp,
          qtyInput: 10,
          hargaBeliSatuanInput: 1800,
        );
        await syncBothDirections();

        // 1) Pendamping default terkunci: jual obat NPP ditolak.
        await expectLater(
          devB.trxRepo.simpanPenjualan(
            items: const <CartItemRequest>[
              CartItemRequest(obat: obatNpp, satuan: satNpp, qtyInput: 1),
            ],
            infoFarmasi: const InfoFarmasiInput(
              noResep: 'RSP-001',
              tanggalResep: '2026-12-06',
              namaPasien: 'Pasien Dummy',
              alamatPasien: 'Jl. Uji No. 1',
              namaDokter: 'dr. Dummy',
              sipDokter: 'SIP-DUMMY-001',
              itemJumlahSesuaiResep: true,
              verifikasiResepAsli: true,
            ),
            metodeBayar: MetodeBayar.tunai,
            nominalDiterima: 5000,
          ),
          throwsA(isA<DomainValidationException>()),
        );

        // 2) Pendamping default terkunci: buat SP Terkendali ditolak.
        await expectLater(
          devB.pembelianRepo.saveDraftSuratPesanan(
            nomorSp: await devB.pembelianRepo.generateNextNomorSp(JenisSp.narkotika),
            jenisSp: JenisSp.narkotika,
            supplierId: sup.id,
            tanggalSpInput: '2026-12-06',
            namaApoteker: 'apt. Dian',
            nomorSipa: 'SIPA-001',
            items: const <SuratPesananItemInput>[
              SuratPesananItemInput(obat: obatNpp, satuan: satNpp, qtyPesanInput: 5),
            ],
          ),
          throwsA(isA<DomainValidationException>()),
        );

        // 3) Pendamping default terkunci: finalisasi Stok Opname ditolak.
        final soB = await devB.soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
        await expectLater(
          devB.soRepo.finalisasiStokOpname(
            stokOpnameId: soB.opname.id,
            namaApoteker: 'apt. Dian',
            nomorSipa: 'SIPA-001',
          ),
          throwsA(isA<DomainValidationException>()),
        );

        // 4) Buka-kunci APJ tanpa SIPA/alasan ditolak.
        await expectLater(
          devB.syncRepo.setBatasiTerkendaliUtama(batasi: false),
          throwsA(isA<DomainValidationException>()),
        );

        // 5) Buka-kunci APJ lengkap dicatat di sync_audit_log & membuka akses.
        final unlocked = await devB.syncRepo.setBatasiTerkendaliUtama(
          batasi: false,
          namaApoteker: 'apt. Dian, S.Farm',
          nomorSipa: 'SIPA-001/2026',
          alasan: 'Perangkat utama sedang dicas saat jam ramai',
        );
        expect(unlocked.batasiTerkendaliUtama, isFalse);

        final auditLogs = await devB.syncRepo.listAuditLogs();
        expect(
          auditLogs.any((a) => a.aksi == 'buka_kunci_terkendali_pendamping'),
          isTrue,
        );

        // Kini transaksi NPP di B berhasil.
        final trxNppB = await devB.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obatNpp, satuan: satNpp, qtyInput: 1),
          ],
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'RSP-002',
            tanggalResep: '2026-12-06',
            namaPasien: 'Pasien Dummy',
            alamatPasien: 'Jl. Uji No. 1',
            namaDokter: 'dr. Dummy',
            sipDokter: 'SIP-DUMMY-001',
            itemJumlahSesuaiResep: true,
            verifikasiResepAsli: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 5000,
        );
        expect(trxNppB.transaksi.nomorNota, startsWith('TRX-B-'));

        // 6) Revoke perangkat B dari perangkat utama A -> B tidak bisa sync lagi.
        final stateB = await devB.syncRepo.getSyncState();
        final devices = await devA.syncRepo.listRegisteredDevices();
        expect(devices.length, 2);

        await devA.syncRepo.revokeDevice(stateB.deviceId);
        await expectLater(
          devB.syncRepo.syncNow(),
          throwsA(isA<SyncClientException>()),
        );
      },
    );

    test(
      'QA #1: Sinkronisasi StatusBatch.recall, konflik recall vs karantina_lot, & tolak dimusnahkan ilegal pada batch recall',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-recall',
          kodeSku: 'OBT-A-0050',
          namaObat: 'Valsartan Recall Uji',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: true,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 2000,
          hargaBeliReferensi: 1200,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-recall',
          obatId: 'o-qa-recall',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 2000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        final b1 = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-REC-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 10,
          hargaBeliSatuanInput: 1200,
        );
        final b2 = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-REC-02',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 10,
          hargaBeliSatuanInput: 1200,
        );
        await syncBothDirections();

        // 1) Recall di Perangkat Utama harus tersinkron ke Perangkat Pendamping.
        await devA.stokRepo.ubahStatusLotBatch(
          obatId: obat.id,
          batchId: b1.batch.id,
          statusBaru: StatusBatch.recall,
        );
        await syncBothDirections();

        final b1OnB = (await devB.stokRepo.listBatchSummaries(obat.id))
            .firstWhere((b) => b.batch.id == b1.batch.id);
        expect(b1OnB.batch.statusBatch, StatusBatch.recall);

        // 2) Konflik offline: A menandai recall, B menandai karantina_lot -> recall menang di kedua sisi.
        await devA.stokRepo.ubahStatusLotBatch(
          obatId: obat.id,
          batchId: b2.batch.id,
          statusBaru: StatusBatch.recall,
        );
        await devB.stokRepo.ubahStatusLotBatch(
          obatId: obat.id,
          batchId: b2.batch.id,
          statusBaru: StatusBatch.karantinaLot,
        );
        await syncBothDirections();

        final b2OnA = (await devA.stokRepo.listBatchSummaries(obat.id))
            .firstWhere((b) => b.batch.id == b2.batch.id);
        final b2OnB = (await devB.stokRepo.listBatchSummaries(obat.id))
            .firstWhere((b) => b.batch.id == b2.batch.id);
        expect(b2OnA.batch.statusBatch, StatusBatch.recall);
        expect(b2OnB.batch.statusBatch, StatusBatch.recall);

        // 3) Permintaan dimusnahkan_lot ilegal tanpa BAP pada batch recall tetap menahan status di recall + buka tiket.
        final stateB = await devB.syncRepo.getSyncState();
        server.injectRawEvent(
          eventId: 'ev-illegal-destroy-recall',
          sourceDeviceId: stateB.deviceId,
          aggregateType: 'batch_obat',
          aggregateId: b1.batch.id,
          eventType: 'batch_status_changed',
          hlcTimestamp: '1900000000000-0009-B',
          payload: <String, Object?>{
            'obat_id': obat.id,
            'requested_status_batch': StatusBatch.dimusnahkanLot.dbValue,
            'batch': <String, Object?>{
              'id': b1.batch.id,
              'obat_id': obat.id,
              'nomor_batch': 'B-REC-01',
              'tanggal_ed': '2028-12-31',
              'tanggal_masuk': '2026-12-06',
              'harga_beli_satuan_dasar': 1200,
              'status_batch': StatusBatch.dimusnahkanLot.dbValue,
              'created_at': '2026-12-06T10:00:00Z',
            },
          },
        );
        await devA.syncRepo.syncNow();

        final b1OnA = (await devA.stokRepo.listBatchSummaries(obat.id))
            .firstWhere((b) => b.batch.id == b1.batch.id);
        expect(b1OnA.batch.statusBatch, StatusBatch.recall);
        final conflicts = await devA.syncRepo.listConflicts();
        expect(
          conflicts.any(
            (c) =>
                c.tipeKonflik == TipeKonflikSync.konflikStatusBatch &&
                c.batchId == b1.batch.id,
          ),
          isTrue,
        );
      },
    );

    test(
      'QA #2: Edit sekuensial arsipkanObat -> aktifkanKembaliObat tersinkron & konflik OWA vs Prekursor menonaktifkan OWA',
      () async {
        await pairAandB();

        const obatSeq = Obat(
          id: 'o-qa-seq',
          kodeSku: 'OBT-A-0051',
          namaObat: 'Cetirizine Sekuensial',
          bentukSediaan: 'Tablet',
          kekuatan: '10 mg',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          isOwa: true,
          batasMaksOwa: 10,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const satSeq = SatuanObat(
          id: 's-qa-seq',
          obatId: 'o-qa-seq',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obatSeq, satuanList: const <SatuanObat>[satSeq]);
        await syncBothDirections();

        // Edit sekuensial 1: Arsipkan di A -> sync -> B ikut non-aktif.
        clockA = DateTime.utc(2026, 12, 6, 10, 5);
        await devA.obatRepo.arsipkanObat(obatSeq.id);
        await syncBothDirections();
        expect((await devB.obatRepo.getObatWithSatuan(obatSeq.id))!.obat.isAktif, isFalse);

        // Edit sekuensial 2: Aktifkan kembali di A -> sync -> B harus ikut aktif kembali tanpa konflik.
        clockA = DateTime.utc(2026, 12, 6, 10, 10);
        await devA.obatRepo.aktifkanKembaliObat(obatSeq.id);
        await syncBothDirections();
        final reactivatedOnB = (await devB.obatRepo.getObatWithSatuan(obatSeq.id))!.obat;
        expect(reactivatedOnB.isAktif, isTrue);
        expect(
          (await devB.syncRepo.listConflicts())
              .where((c) => c.tipeKonflik == TipeKonflikSync.konflikAtributObat),
          isEmpty,
        );

        // Konflik konkuren OWA (A) vs SP Prekursor (B) -> OWA wajib nonaktif & lulus validateObatDanSatuan.
        clockA = DateTime.utc(2026, 12, 6, 10, 15);
        await devA.obatRepo.saveObat(
          obat: reactivatedOnB.copyWith(
            isOwa: true,
            batasMaksOwa: 6,
            wajibResep: false,
            jenisSp: JenisSp.reguler,
            updatedAt: clockA.toIso8601String(),
          ),
          satuanList: const <SatuanObat>[satSeq],
        );
        clockB = DateTime.utc(2026, 12, 6, 10, 16);
        await devB.obatRepo.saveObat(
          obat: reactivatedOnB.copyWith(
            jenisSp: JenisSp.prekursor,
            isOwa: false,
            clearBatasMaksOwa: true,
            wajibResep: true,
            updatedAt: clockB.toIso8601String(),
          ),
          satuanList: const <SatuanObat>[satSeq],
        );
        await syncBothDirections();

        final mergedA = (await devA.obatRepo.getObatWithSatuan(obatSeq.id))!.obat;
        final mergedB = (await devB.obatRepo.getObatWithSatuan(obatSeq.id))!.obat;
        for (final m in <Obat>[mergedA, mergedB]) {
          expect(m.jenisSp, JenisSp.prekursor);
          expect(m.wajibResep, isTrue);
          expect(m.isOwa, isFalse);
          expect(m.batasMaksOwa, isNull);
          expect(
            () => validateObatDanSatuan(
              obat: m,
              satuanList: const <SatuanObat>[satSeq],
            ),
            returnsNormally,
          );
        }
      },
    );

    test(
      'QA #3: Saldo karantina gabungan negatif terdeteksi & dapat direkonsiliasi append-only lintas 2 perangkat',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-kar-neg',
          kodeSku: 'OBT-A-0052',
          namaObat: 'Amoxicillin Karantina Uji',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: true,
          lemariKhususNpp: false,
          satuanDasar: 'Kapsul',
          hargaJualDasar: 1500,
          hargaBeliReferensi: 800,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-kar-neg',
          obatId: 'o-qa-kar-neg',
          namaSatuan: 'Kapsul',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1500,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        final masuk = await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-KAR-NEG-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 10,
          hargaBeliSatuanInput: 800,
        );
        await devA.stokRepo.catatMutasiBatchSpesifik(
          obatId: obat.id,
          batchId: masuk.batch.id,
          jenisMutasi: JenisMutasi.karantinaMasuk,
          satuan: sat,
          qtyInput: 4,
          catatan: 'Kemasan penyok dipindah ke karantina',
        );
        await syncBothDirections();

        // Offline serentak: A memusnahkan 3 unit karantina, B meretur 3 unit karantina ke PBF.
        await devA.stokRepo.catatMutasiBatchSpesifik(
          obatId: obat.id,
          batchId: masuk.batch.id,
          jenisMutasi: JenisMutasi.pemusnahan,
          satuan: sat,
          qtyInput: 3,
          noDokumenRef: 'BAP-MUSNAH-01',
          catatan: 'Pemusnahan offline perangkat A',
        );
        await devB.stokRepo.catatMutasiBatchSpesifik(
          obatId: obat.id,
          batchId: masuk.batch.id,
          jenisMutasi: JenisMutasi.returPbf,
          satuan: sat,
          qtyInput: 3,
          dariKarantina: true,
          noDokumenRef: 'RET-PBF-01',
          catatan: 'Retur karantina offline perangkat B',
        );

        await syncBothDirections();

        final sumA = (await devA.stokRepo.listBatchSummaries(obat.id)).single;
        final sumB = (await devB.stokRepo.listBatchSummaries(obat.id)).single;
        expect(sumA.saldoAktif, 6);
        expect(sumA.saldoKarantina, -2);
        expect(sumB.saldoKarantina, -2);
        expect(sumA.ditahanRekonsiliasi, isTrue);
        expect(sumB.ditahanRekonsiliasi, isTrue);

        final openKonflikA = (await devA.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        ))
            .firstWhere(
          (c) =>
              c.tipeKonflik == TipeKonflikSync.stokNegatifGabungan &&
              c.batchId == masuk.batch.id,
        );
        expect(openKonflikA.saldoGabungan, -2);

        final mutBeforeCount = (await devA.stokRepo.listMutasiStok(obat.id)).length;

        // Selesaikan lewat Berita Acara Rekonsiliasi (qty fisik karantina aktual = 0) secara append-only.
        final closed = await devA.syncRepo.selesaikanRekonsiliasiStok(
          konflikId: openKonflikA.id,
          qtyFisikAktual: 0,
          kategoriTemuan: KategoriTemuanSync.selisihAdministratifSync,
          alasanRekonsiliasi: 'Pemusnahan & retur PBF karantina tercatat ganda offline',
          namaApoteker: 'apt. Dian, S.Farm',
          nomorSipa: 'SIPA-QA-003',
        );
        expect(closed.status, StatusKonflikSync.selesai);
        expect(closed.mutasiKoreksiId, isNotNull);

        await syncBothDirections();

        final mutAfterA = await devA.stokRepo.listMutasiStok(obat.id);
        expect(mutAfterA.length, mutBeforeCount + 1);
        final afterA = (await devA.stokRepo.listBatchSummaries(obat.id)).single;
        final afterB = (await devB.stokRepo.listBatchSummaries(obat.id)).single;
        expect(afterA.saldoAktif, 6);
        expect(afterA.saldoKarantina, 0);
        expect(afterB.saldoAktif, 6);
        expect(afterB.saldoKarantina, 0);
        expect(afterA.ditahanRekonsiliasi, isFalse);
        expect(afterB.ditahanRekonsiliasi, isFalse);
      },
    );

    test(
      'QA #4: Pelunasan faktur tempo (lunasiPembelian) tersinkron idempoten lintas 2 perangkat',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-lunas',
          kodeSku: 'OBT-A-0053',
          namaObat: 'Omeprazole Tempo Uji',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: true,
          lemariKhususNpp: false,
          satuanDasar: 'Kapsul',
          hargaJualDasar: 1800,
          hargaBeliReferensi: 900,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-lunas',
          obatId: 'o-qa-lunas',
          namaSatuan: 'Kapsul',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1800,
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        );
        const sup = Supplier(
          id: 'sup-qa-lunas',
          kodeSupplier: 'SUP-A-0053',
          namaSupplier: 'PBF Tempo Uji',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        await devA.supplierRepo.saveSupplier(sup);

        final draftPb = await devA.pembelianRepo.saveDraftPembelian(
          nomorPenerimaan: await devA.pembelianRepo.generateNextNomorPenerimaan(),
          nomorFaktur: 'FKT-TEMPO-01',
          supplierId: sup.id,
          tanggalFakturInput: '2026-12-06',
          tanggalTerimaInput: '2026-12-06',
          metodePembayaran: MetodePembayaranPembelian.tempo,
          tanggalJatuhTempoInput: '2026-12-30',
          verifikasiFisikSesuai: true,
          items: const <PembelianItemInput>[
            PembelianItemInput(
              obat: obat,
              satuan: sat,
              nomorBatch: 'B-TEMPO-01',
              tanggalEdInput: '12/2028',
              qtyBeliInput: 10,
              hargaBeliSatuan: 900,
            ),
          ],
        );
        await devA.pembelianRepo.postingPembelian(draftPb.pembelian.id);
        await syncBothDirections();

        final pbBeforeOnB =
            (await devB.pembelianRepo.getPembelianDetail(draftPb.pembelian.id))!;
        expect(
          pbBeforeOnB.pembelian.statusPembayaran,
          StatusPembayaranPembelian.belumLunas,
        );
        expect(pbBeforeOnB.pembelian.tanggalLunas, isNull);

        await devA.pembelianRepo.lunasiPembelian(
          pembelianId: draftPb.pembelian.id,
          tanggalLunasInput: '2026-12-06',
          catatanPelunasan: 'Transfer BCA #REF-001',
        );
        await syncBothDirections();
        // Sync ulang untuk memastikan idempoten terhadap trigger immutable.
        await syncBothDirections();

        final pbAfterOnB =
            (await devB.pembelianRepo.getPembelianDetail(draftPb.pembelian.id))!;
        expect(
          pbAfterOnB.pembelian.statusPembayaran,
          StatusPembayaranPembelian.lunas,
        );
        expect(pbAfterOnB.pembelian.tanggalLunas, '2026-12-06');
        expect(pbAfterOnB.pembelian.catatanPelunasan, 'Transfer BCA #REF-001');
      },
    );

    test(
      'QA #6: Void vs Retur offline serentak tidak memacetkan syncNow() & mencatat audit + tiket konflik',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-void-ret',
          kodeSku: 'OBT-A-0054',
          namaObat: 'Ibuprofen Void Retur Uji',
          golonganObat: GolonganObat.bebasTerbatas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-void-ret',
          obatId: 'o-qa-void-ret',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-VR-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 10,
          hargaBeliSatuanInput: 500,
        );
        final trx = await devA.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obat, satuan: sat, qtyInput: 3),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 5000,
        );
        await syncBothDirections();

        // Offline serentak: A membatalkan (void) nota, B mencatat retur sebagian nota yang sama.
        await devA.trxRepo.batalkanTransaksi(
          transaksiId: trx.transaksi.id,
          alasanBatal: 'Salah input transaksi',
          konfirmasiFisikBelumKeluar: true,
        );
        await devB.trxRepo.catatReturPenjualan(
          transaksiId: trx.transaksi.id,
          alasanRetur: 'Pembeli tukar barang',
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: trx.items.single.item.id,
              batchId: trx.items.single.batches.single.batchId,
              qtyDasar: 1,
            ),
          ],
        );

        // Sync dua arah WAJIB berhasil tanpa ABORT / macet di cursorSeq.
        await syncBothDirections();

        // Buktikan cursorSeq tidak macet: event baru setelah konflik tetap tersinkron penuh.
        clockA = DateTime.utc(2026, 12, 6, 10, 20);
        await devA.obatRepo.saveObat(
          obat: obat.copyWith(
            catatan: 'Sinkron lanjut pasca konflik void vs retur',
            updatedAt: clockA.toIso8601String(),
          ),
          satuanList: const <SatuanObat>[sat],
        );
        await syncBothDirections();
        final obatOnB = (await devB.obatRepo.getObatWithSatuan(obat.id))!.obat;
        expect(obatOnB.catatan, 'Sinkron lanjut pasca konflik void vs retur');

        // Kedua perangkat mencatat audit konflik_void_vs_retur & tiket konflik terbuka.
        final logsB = await devB.syncRepo.listAuditLogs();
        expect(logsB.any((l) => l.aksi == 'konflik_void_vs_retur'), isTrue);
        final conflictsB = await devB.syncRepo.listConflicts(
          statusFilter: StatusKonflikSync.terbuka,
        );
        expect(
          conflictsB.any((c) => c.entitasId == trx.transaksi.id),
          isTrue,
        );
        final logsA = await devA.syncRepo.listAuditLogs();
        expect(logsA.any((l) => l.aksi == 'konflik_void_vs_retur'), isTrue);
      },
    );

    test(
      'QA #19: Transaksi Tempo + piutang + pelunasan konsisten lintas 2 perangkat; tempo tidak masuk kas shift',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-tempo',
          kodeSku: 'OBT-A-0055',
          namaObat: 'Paracetamol Tempo Uji',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 2000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-tempo',
          obatId: 'o-qa-tempo',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 2000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const <SatuanObat>[sat]);
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-TP-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 20,
          hargaBeliSatuanInput: 500,
        );

        // APJ dibuat di A; pengguna ikut tersinkron ke B (RBAC aktif lintas perangkat).
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'Apt. Nadia Tempo Sync',
          peran: PeranPengguna.apj,
          pin: '123456',
          nomorSipa: 'SIPA-TEMPO-SYNC',
          sipaKadaluarsa: '2028-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final shift = await devA.shiftRepo.bukaShift(
          penggunaId: apj.id,
          modalAwal: 0,
        );
        await syncBothDirections();

        // Penjualan Tempo di A: total langsung jadi piutang, kas shift tidak bertambah.
        final trx = await devA.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obat, satuan: sat, qtyInput: 3),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
          shiftId: shift.id,
          petugasId: apj.id,
        );
        expect(trx.transaksi.metodeBayar, MetodeBayar.tempo);
        expect(trx.transaksi.totalBayar, 6000);
        expect(
          (await devA.shiftRepo.hitungRingkasanShift(shift.id)).ekspektasiKas,
          0,
          reason: 'Tempo tidak menambah kas shift',
        );

        final piutang = await devA.keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.transaksi.id,
          namaDebitur: 'Budi Tempo Sync',
          noHpDebitur: '081234567890',
          alamatDebitur: 'Jl. Sinkron No. 19',
          jatuhTempoInput: '2026-12-31',
          apotekerId: apj.id,
        );
        await syncBothDirections();

        // B menerima transaksi tempo + piutang; total piutang sama.
        final piutangDiB = await devB.keuanganRepo.getPiutangDetail(
          piutang.piutang.id,
        );
        expect(piutangDiB, isNotNull);
        expect(piutangDiB!.piutang.totalPiutang, 6000);
        expect(piutangDiB.piutang.sisaPiutang, 6000);
        expect(piutangDiB.piutang.apotekerId, apj.id);
        final trxDiB = await devB.trxRepo.getTransaksiDetail(trx.transaksi.id);
        expect(trxDiB!.transaksi.metodeBayar, MetodeBayar.tempo);

        // Pelunasan dicatat di B (perangkat lain), mengaitkan shift yang sama.
        await devB.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-06',
          nominal: 6000,
          metode: MetodeBayar.tunai,
          kasirId: apj.id,
          shiftId: shift.id,
        );
        await syncBothDirections();

        final lunasDiA = await devA.keuanganRepo.getPiutangDetail(
          piutang.piutang.id,
        );
        expect(lunasDiA!.piutang.sisaPiutang, 0);
        expect(lunasDiA.piutang.status, StatusPiutang.lunas);
        expect(lunasDiA.riwayat, hasLength(1));

        // Ringkasan shift di kedua perangkat: tempo bukan kas, pelunasan masuk.
        for (final env in <_DeviceEnv>[devA, devB]) {
          final ringkasan = await env.shiftRepo.hitungRingkasanShift(shift.id);
          expect(ringkasan.totalTunai, 0, reason: 'Tempo bukan kas');
          expect(ringkasan.totalNonTunai, 0, reason: 'Tempo bukan non-tunai');
          expect(ringkasan.totalPelunasanPiutang, 6000);
          expect(ringkasan.totalPelunasanPiutangTunai, 6000);
          expect(ringkasan.ekspektasiKas, 6000);
        }
      },
    );

    test('RSP dua perangkat: edit draf 2 ke 3, replay dan versi lama', () async {
      await pairAandB();
      await buatStokPatch();
      final apj = await devA.penggunaRepo.buatPengguna(
        nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'SIPA-UJI', sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      await syncBothDirections();
      Future<ResepDetail> simpan(String? id, int qty) => devA.resepRepo.simpanDraftResep(
        resepId: id, tanggalResepInput: '2026-12-05', jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Uji', namaDokter: 'Dokter Uji', aktorId: apj.id,
        items: [ResepItemInput(obatId: obatPatch.id, satuanId: satuanObatPatch.first.id,
            qtyInput: qty, aturanPakai: 'Uji')],
      );
      final awal = await simpan(null, 2);
      final id = awal.resep.id;
      Future<Map<String, Object?>> konfirmasi() async {
        await devA.resepRepo.konfirmasiRsp(
          versiDiperiksa: (await devA.resepRepo.getResepDetail(id))!.versiDiperiksa,
          resepId: id,
            nomorPenanda: awal.resep.nomorResep, apotekerId: apj.id, pin: '123456');
        final rows = await devA.appDb.db.query('sync_outbox',
            where: "event_type = 'resep_synced' AND aggregate_id = ?", whereArgs: [id],
            orderBy: 'id DESC', limit: 1);
        return eventDariOutbox(rows.single);
      }
      final stok = await devB.appDb.db.query('mutasi_stok', orderBy: 'id');
      Future<void> cek(int qty) async {
        await syncBothDirections();
        final b = (await devB.resepRepo.getResepDetail(id))!;
        expect(b.items.map((r) => r.item.qtyInput), [qty]);
        expect(await devB.resepRepo.sudahDicatat(b.resep), isTrue);
        expect(await devB.appDb.db.query('mutasi_stok', orderBy: 'id'), stok);
      }
      final lama = await konfirmasi();
      await cek(2);
      clockA = clockA.add(const Duration(minutes: 2));
      await simpan(id, 3);
      final baru = await konfirmasi();
      await cek(3);
      await kirimEventLama([{...baru, 'event_id': 'ulang-rsp'}]);
      await cek(3);
      await kirimEventLama([{...lama, 'event_id': 'lama-rsp'}]);
      await cek(3);

      clockA = clockA.add(const Duration(minutes: 2));
      await simpan(id, 4);
      final revisi = eventDariOutbox((await devA.appDb.db.query('sync_outbox',
          where: "event_type = 'resep_synced' AND aggregate_id = ?", whereArgs: [id],
          orderBy: 'id DESC', limit: 1)).single);
      final payload = revisi['payload'] as Map<String, Object?>;
      final items = payload['items'] as List;
      final db = devB.appDb.db;
      Future<List<Object>> dataB() async => [
        for (final table in ['resep', 'resep_item', 'mutasi_stok', 'racikan', 'audit_apotek'])
          await db.query(table, orderBy: 'id'),
      ];
      final sebelum = await dataB();
      final lengkap = baru['payload'] as Map<String, Object?>;
      final tanpaStatus = Map<String, Object?>.from(lengkap['resep'] as Map)
        ..remove('status')
        ..['updated_at'] = clockA.toUtc().toIso8601String()
        ..['catatan'] = 'Tidak boleh menimpa catatan lokal';
      await kirimEventLama([{
        ...baru, 'event_id': 'rsp-tanpa-status',
        'payload': {...lengkap, 'dasar_draf': 'berbeda', 'resep': tanpaStatus},
      }]);
      await devB.syncRepo.syncNow();
      expect(await dataB(), sebelum);
      for (final (label, bagian) in [
        ('kosong', <Object?>[]), ('ganda', [items.single, items.single]),
      ]) {
        await kirimEventLama([{
          ...revisi, 'event_id': 'parsial-$label',
          'payload': {...payload, 'items': bagian},
        }]);
        await devB.syncRepo.syncNow();
        expect(await dataB(), sebelum);
      }
      await db.update('resep_item', {'qty_input': 5, 'qty_dasar': 5},
          where: 'resep_id = ?', whereArgs: [id]);
      final konflik = await dataB();
      await kirimEventLama([{...revisi, 'event_id': 'konflik-draf'}]);
      await devB.syncRepo.syncNow();
      expect(await dataB(), konflik);
      final lokal = (await devB.resepRepo.getResepDetail(id))!;
      expect(await devB.resepRepo.sudahDicatat(lokal.resep), isFalse);
      await db.update('resep', {'status': 'dibatalkan'}, where: 'id = ?', whereArgs: [id]);
      final finalB = await dataB();
      await kirimEventLama([{...revisi, 'event_id': 'final-draf'}]);
      await devB.syncRepo.syncNow();
      expect(await dataB(), finalB);
    });

    for (final kasus in ['jumlah', 'siklus', 'skrining']) {
      test('RSP dua perangkat menolak layar lama $kasus', () async {
        final dir = await createDatabaseDirectory('apotek-layar-rsp-');
        Future<void> bukaB() async {
          await devB.close();
          devB = _DeviceEnv(appDb: await AppDatabase.openAtPath(
            '${dir.path}/b.db', factory: databaseFactoryFfiNoIsolate,
          ), clock: () => clockB);
        }
        await bukaB();
        await pairAandB();
        await buatStokPatch();
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
          nomorSipa: 'SIPA-UJI', sipaKadaluarsa: '2028-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        Future<ResepDetail> ubah(String? id, int qty) => devA.resepRepo.simpanDraftResep(
          resepId: id, tanggalResepInput: '2026-12-05', jenisResep: JenisResep.biasa,
          namaPasien: 'Pasien Uji', namaDokter: 'Dokter Uji', aktorId: apj.id,
          items: [ResepItemInput(obatId: obatPatch.id, satuanId: satuanObatPatch.first.id,
              qtyInput: qty, aturanPakai: 'Uji')],
        );
        final r = (await ubah(null, 2)).resep;
        Future<void> tunda() async {
          await devA.resepRepo.simpanSkriningResep(
            versiDiperiksa: (await devA.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
            resepId: r.id, administratif: StatusSkrining.sesuai,
            farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
            statusTujuan: StatusResep.ditangguhkan, apotekerId: apj.id,
          );
        }
        await tunda();
        if (kasus == 'skrining') {
          await devA.resepRepo.konfirmasiRsp(
            versiDiperiksa: (await devA.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
            resepId: r.id, nomorPenanda: r.nomorResep, apotekerId: apj.id, pin: '123456',
          );
        }
        await syncBothDirections();
        final repo = devB.resepRepo;
        Future<ResepDetail> baca() async => (await repo.getResepDetail(r.id))!;
        final lama = await baca();
        expect(lama.items.single.item.qtyInput, 2);
        expect(await repo.sudahDicatat(lama.resep), kasus == 'skrining');
        if (kasus == 'jumlah') {
          await ubah(r.id, 3);
        } else {
          await tunda();
        }
        if (kasus == 'skrining') {
          await devA.resepRepo.konfirmasiRsp(
            versiDiperiksa: (await devA.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
            resepId: r.id, nomorPenanda: r.nomorResep, apotekerId: apj.id, pin: '123456',
          );
        }
        await syncBothDirections();
        final baru = await baca();
        expect(baru.items.single.item.qtyInput, kasus == 'jumlah' ? 3 : 2);
        expect(baru.resep.updatedAt, isNot(lama.resep.updatedAt));
        expect(await repo.sudahDicatat(baru.resep), kasus == 'skrining');
        Future<List<Object>> keadaan() async => [
          for (final t in ['resep', 'resep_item', 'mutasi_stok', 'batch_obat', 'racikan',
              'audit_apotek', 'sync_outbox', 'transaksi', 'jurnal', 'sync_konflik'])
            await devB.appDb.db.query(t, orderBy: 'id'),
        ];
        Future<void> catat(ResepDetail layar) => repo.konfirmasiRsp(
          versiDiperiksa: layar.versiDiperiksa,
          resepId: layar.resep.id, nomorPenanda: layar.resep.nomorResep,
          apotekerId: apj.id, pin: '123456',
        );
        Future<ResepDetail> skrining(ResepDetail layar) => repo.simpanSkriningResep(
          versiDiperiksa: layar.versiDiperiksa,
          resepId: layar.resep.id, administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.terskrin, apotekerId: apj.id,
        );
        final awal = await keadaan();
        final ditolak = throwsA(isA<DomainValidationException>()
            .having((e) => e.message, 'alasan', contains('Muat ulang dan cocokkan')));
        await expectLater(kasus == 'skrining' ? skrining(lama) : catat(lama), ditolak);
        expect(await keadaan(), awal);
        if (kasus != 'skrining') await catat(baru);
        final siap = await baca();
        await skrining(siap);
        final akhir = await keadaan();
        await expectLater(skrining(siap), ditolak);
        expect(await keadaan(), akhir);
        expect((await baca()).items.single.item.qtyInput, kasus == 'jumlah' ? 3 : 2);
        await expectLater(repo.validasiSiapSerahKeKasir(r.id),
            throwsA(isA<DomainValidationException>().having(
              (e) => e.message, 'alasan', contains('hak serah'))));
        if (kasus == 'skrining') {
          await syncBothDirections();
          final diterima = await devA.resepRepo.validasiSiapSerahKeKasir(r.id);
          expect(diterima.resep.catatan, baru.resep.catatan);
          expect(diterima.resep.sourceDeviceId, (await devA.syncRepo.getSyncState()).deviceId);
          await bukaB();
          final b = devB.resepRepo;
          expect(await b.sudahDicatat((await b.getResepDetail(r.id))!.resep), isTrue);
          expect(lama.resep.catatan, isNot(baru.resep.catatan));
          await devB.appDb.db.update('resep', {'catatan': lama.resep.catatan},
              where: 'id = ?', whereArgs: [r.id]);
          final sebelum = await keadaan();
          final usang = (await b.getResepDetail(r.id))!.resep;
          expect(usang.status, StatusResep.terskrin);
          for (final status in StatusResep.values) {
            final salinan = Resep.fromDbMap({
              ...usang.toDbMap(),
              'status': status.dbValue,
            });
            expect(await b.sudahDicatat(salinan), isFalse, reason: status.label);
          }
          await expectLater(b.validasiSiapSerahKeKasir(r.id),
              throwsA(isA<DomainValidationException>().having(
                (e) => e.message, 'alasan', contains('konfirmasi RSP'))));
          expect(await keadaan(), sebelum);
          final row = (await devA.appDb.db.query('resep', where: 'id = ?', whereArgs: [r.id])).single;
          final idB = (await devB.syncRepo.getSyncState()).deviceId;
          final items = await devA.appDb.db.query('resep_item', where: 'resep_id = ?', whereArgs: [r.id]);
          final kiriman = eventDariOutbox((await devA.appDb.db.query('sync_outbox',
              where: "event_type = 'resep_synced' AND aggregate_id = ?", whereArgs: [r.id],
              orderBy: 'id DESC', limit: 1)).single);
          await kirimEventLama([{
            ...kiriman, 'event_id': 'ubah-asal-rsp',
            'payload': {'resep': {...row, 'source_device_id': idB}, 'items': items},
          }]);
          await devB.syncRepo.syncNow();
          final tetap = (await b.getResepDetail(r.id))!.resep;
          expect(tetap.sourceDeviceId, diterima.resep.sourceDeviceId);
          expect(await b.konflikRsp(tetap), isNotNull);
        }
      });
    }

    Future<void> ujiHakSerah(String kasus) async {
      final dir = await createDatabaseDirectory('asal-resep-');
      final path = '${dir.path}/asal.db';
      final izin = await createDatabaseDirectory('izin-terpisah-');
      Future<_DeviceEnv> buka(String file, {int versi = AppDatabase.schemaVersion}) async =>
          _DeviceEnv(appDb: await AppDatabase.openAtPath(file,
              factory: databaseFactoryFfiNoIsolate, version: versi, ruangPerangkat: izin), clock: () => clockA);
      await devA.close();
      devA = await buka(path, versi: 28);
      final asal = (await devA.syncRepo.getSyncState()).deviceId;
      expect(asal, isNot(anyOf('', 'local', (await devB.syncRepo.getSyncState()).deviceId)));
      await buatStokPatch();
      final apj = await devA.penggunaRepo.buatPengguna(
        nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'SIPA-UJI', sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      Future<ResepDetail> buat([String? id]) => devA.resepRepo.simpanDraftResep(
        resepId: id, tanggalResepInput: '2026-12-05', jenisResep: JenisResep.biasa,
        namaPasien: 'Uji', namaDokter: 'Dokter Uji', aktorId: apj.id,
        items: [ResepItemInput(obatId: obatPatch.id, satuanId: satuanObatPatch.first.id,
            qtyInput: 2, aturanPakai: 'Uji')],
      );
      final lama = await buat();
      await devA.appDb.db.execute('DROP TABLE asal_resep_lokal');
      await devA.close();
      devA = await buka(path);
      expect((await devA.syncRepo.getSyncState()).deviceId, asal);
      expect(await devA.resepRepo.alasanTahan(lama.resep), contains('hak serah'));
      for (final nilai in [null, '', 'local']) {
        await devA.appDb.db.update('resep', {'source_device_id': nilai},
            where: 'id = ?', whereArgs: [lama.resep.id]);
        final edit = await buat(lama.resep.id);
        expect(edit.resep.sourceDeviceId, isNot(asal));
        expect(await devA.resepRepo.alasanTahan(edit.resep), contains('hak serah'));
      }
      if (kasus == 'antara') {
        await pairAandB();
        await devA.syncRepo.syncNow();
      }
      Future<Resep> siapkan() async {
        final baru = await buat();
        final r = baru.resep;
        await devA.resepRepo.konfirmasiRsp(versiDiperiksa: baru.versiDiperiksa,
            resepId: r.id, nomorPenanda: r.nomorResep, apotekerId: apj.id, pin: '123456');
        await devA.resepRepo.simpanSkriningResep(
          versiDiperiksa: (await devA.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
          resepId: r.id, administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.terskrin, apotekerId: apj.id,
        );
        return r;
      }
      final r = await siapkan();
      await devA.close();
      final identitasAwal = devA.appDb.instalasiResep;
      expect(identitasAwal, hasLength(36));
      if (kasus == 'lama') {
        await File('$path.instalasi').writeAsString(identitasAwal, flush: true);
      }
      final sebelum = await File(path).copy('${dir.path}/sebelum.db');
      final sebelumInstalasi = await File('$path.instalasi').copy('${dir.path}/sebelum.instalasi');
      final konflik = await sebelum.copy('${dir.path}/konflik.db');
      final cabang = await buka(konflik.path);
      await cabang.appDb.db.insert('sync_konflik', {
        'id': 'rsp:uji', 'entitas_id': r.id, 'tipe_konflik': 'konflik_kode_unik',
        'tingkat': 'sedang', 'status': 'terbuka', 'created_at': clockA.toIso8601String(),
        'ringkasan': 'Konflik resep', 'detail_json': '{}', 'source_device_id': 'B',
      });
      await cabang.close();
      Future<TransaksiDetail> bayarResep(_DeviceEnv dev, String shift, Resep target) async =>
          dev.trxRepo.simpanPenjualan(
            versiDiperiksa: (await dev.resepRepo.getResepDetail(target.id))!.versiDiperiksa,
            items: [CartItemRequest(obat: obatPatch, satuan: satuanObatPatch.first, qtyInput: 2)],
            infoFarmasi: InfoFarmasiInput(resepId: target.id, noResep: target.nomorResep,
                itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
            resepId: target.id, metodeBayar: MetodeBayar.tunai, nominalDiterima: 1000,
            shiftId: shift, petugasId: apj.id,
          );
      Future<TransaksiDetail> bayar(_DeviceEnv dev, String shift) =>
          bayarResep(dev, shift, r);
      devA = await buka(path);
      await devA.resepRepo.validasiSiapSerahKeKasir(r.id);
      final shiftA = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
      Future<List<Object>> efek(_DeviceEnv dev) async => [
          for (final t in ['resep', 'resep_item', 'transaksi', 'mutasi_stok', 'batch_obat',
              'audit_apotek', 'jurnal', 'jurnal_baris', 'sync_outbox', 'sync_konflik', 'shift_kasir'])
            await dev.appDb.db.query(t, orderBy: 'id'),
        ];

      Future<void> cekTertahan(_DeviceEnv dev, String shiftId, String pesan) async {
        final awal = await efek(dev);
        final tolak = throwsA(isA<DomainValidationException>()
            .having((e) => e.message, 'alasan', contains(pesan)));
        await expectLater(dev.resepRepo.validasiSiapSerahKeKasir(r.id), tolak);
        await expectLater(bayar(dev, shiftId), tolak);
        if (pesan != 'konfirmasi RSP') {
          final d = (await dev.resepRepo.getResepDetail(r.id))!;
          await expectLater(dev.resepRepo.catatPeracikan(
            resepId: r.id, versiDiperiksa: d.versiDiperiksa, resepItemId: d.items.single.item.id,
            bentuk: BentukRacikan.puyer, jumlahSediaan: 2, satuanSediaan: 'Bungkus',
            aturanPakai: 'Uji', aktorId: apj.id,
          ), pesan == 'Hanya resep'
              ? throwsA(isA<DomainValidationException>().having(
                  (e) => e.message, 'alasan', contains('Peracikan hanya')))
              : tolak);
        }
        expect(await efek(dev), awal);
      }

      final hak = Directory('$path.serah');
      Future<void> bukaUlang() async {
        await devA.close();
        devA = await buka(path);
      }

      if (kasus == 'antara') {
        final kedua = await siapkan();
        final terakhir = server._events.length;
        await bayar(devA, shiftA.id);
        final antara = await efek(devA);
        expect(await devA.appDb.db.query('transaksi'), hasLength(1));
        await devA.close();
        final data = await File(path).copy('${dir.path}/antara.db');
        final profil = await File('$path.instalasi').copy('${dir.path}/antara.instalasi');
        Future<Directory> salin(Directory sumber, String nama) async {
          final hasil = await Directory('${dir.path}/$nama').create();
          for (final file in sumber.listSync().whereType<File>()) {
            await file.copy('${hasil.path}/${file.uri.pathSegments.last}');
          }
          return hasil;
        }
        final hakAwal = await salin(hak, 'hak-antara');
        final izinAwal = await salin(izin, 'izin-antara');
        devA = await buka(path);
        final asli = await bayarResep(devA, shiftA.id, kedua);
        expect(await devA.appDb.db.query('transaksi'), hasLength(2));
        await devA.close();
        await data.copy(path);
        expect(await File('$path.instalasi').readAsLines(), [identitasAwal, r.id, kedua.id]);
        await hak.rename('${dir.path}/hak-akhir');
        await hakAwal.rename(hak.path);
        await izin.rename('${dir.path}/izin-akhir');
        await izinAwal.rename(izin.path);
        devA = await buka(path);
        expect(await efek(devA), antara);
        expect(devA.appDb.hakSerahTersedia(r.id), isFalse);
        expect(devA.appDb.hakSerahTersedia(kedua.id), isFalse);
        final ditahan = throwsA(isA<DomainValidationException>()
            .having((e) => e.message, 'alasan', contains('hak serah')));
        await expectLater(devA.resepRepo.validasiSiapSerahKeKasir(kedua.id), ditahan);
        await expectLater(bayarResep(devA, shiftA.id, kedua), ditahan);
        expect(await efek(devA), antara);
        await devA.close();
        await profil.copy('$path.instalasi');
        devA = await buka(path);
        expect(await File('$path.instalasi').readAsLines(), [identitasAwal, r.id]);
        expect(devA.appDb.hakSerahTersedia(kedua.id), isTrue);
        clockA = clockA.add(const Duration(days: 1));
        final ulang = await bayarResep(devA, shiftA.id, kedua);
        expect(ulang.transaksi.nomorNota, isNot(asli.transaksi.nomorNota));
        expect(ulang.transaksi.id, isNot(asli.transaksi.id));
        expect(await devA.appDb.db.query('transaksi'), hasLength(2));
        expect(await devA.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 16, 'karantina': 0}]);
        expect(server._events.length, terakhir);
        return;
      }

      if (kasus == 'hapus' || kasus == 'rename') {
        final gagalHapus = kasus == 'hapus';
        final nama = sha256.convert(utf8.encode('$identitasAwal:${r.id}'));
        final aktif = File('${hak.path}/$nama');
        final izinLokal = File('${izin.path}/$nama');
        final terpakai = File('${aktif.path}.terpakai');
        final sasaran = _BerkasGagal(gagalHapus ? izinLokal : aktif);
        // Windows memakai pemisah dan huruf besar/kecil berbeda dari path uji.
        final sasaranPath = p.normalize(p.absolute(sasaran.path)).toLowerCase();
        final asal = Zone.current;
        final awal = await efek(devA);
        expect(devA.appDb.hakSerahTersedia(r.id), isTrue);
        await expectLater(IOOverrides.runZoned(
          () => bayar(devA, shiftA.id),
          createFile: (path) =>
              p.normalize(p.absolute(path)).toLowerCase() == sasaranPath
                  ? sasaran
                  : asal.run(() => File(path)),
        ), throwsA(isA<DomainValidationException>().having(
            (e) => e.message, 'arahan', contains('Minta apoteker memeriksa riwayat pengambilan'))));
        expect(sasaran.percobaan, 1);
        for (var i = 0; i < 3; i++) {
          if (i > 0) await bukaUlang();
          expect(await efek(devA), awal);
          expect(await devA.appDb.db.query('transaksi'), isEmpty);
          expect(devA.appDb.hakSerahTersedia(r.id), isFalse);
          await cekTertahan(devA, shiftA.id, 'hak serah');
          expect(izinLokal.existsSync(), gagalHapus);
          expect(aktif.existsSync(), isTrue);
          expect(terpakai.existsSync(), isFalse);
          expect(await File('$path.instalasi').readAsLines(), [identitasAwal, r.id]);
        }
        return;
      }

      if (kasus == 'jejak') {
        final awal = await efek(devA);
        final penanda = File('$path.instalasi');
        for (final id in [r.id.substring(0, 12), r.id]) {
          await devA.close();
          await penanda.writeAsString('$identitasAwal\n$id', flush: true);
          devA = await buka(path);
          for (var i = 0; i < 2; i++) {
            if (i == 1) await bukaUlang();
            expect(await efek(devA), awal);
            await cekTertahan(devA, shiftA.id, 'hak serah');
            expect(await penanda.readAsLines(), [identitasAwal, id]);
          }
        }
        return;
      }

      if (kasus == 'putus' || kasus == 'lama' || kasus == 'lunas' || kasus == 'bukti') {
        final nama = sha256.convert(utf8.encode('${devA.appDb.instalasiResep}:${r.id}'));
        final izinLokal = File('${izin.path}/$nama');
        final aktif = File('${hak.path}/$nama');
        final terpakai = File('${aktif.path}.terpakai');
        final lunas = kasus != 'putus';
        if (lunas) {
          await bayar(devA, shiftA.id);
          expect(terpakai.existsSync(), isTrue);
        }
        final keadaan = await efek(devA);
        await devA.close();
        if (!lunas) {
          // Keadaan sesudah izin dihapus, sebelum hak berganti nama dan SQLite commit.
          await izinLokal.delete();
        } else if (kasus == 'bukti') {
          await terpakai.rename(aktif.path);
          await izinLokal.create(exclusive: true);
        }
        for (var i = 0; i < 2; i++) {
          devA = await buka(path);
          expect(await efek(devA), keadaan);
          expect(await devA.appDb.db.query('transaksi'), hasLength(lunas ? 1 : 0));
          expect(devA.appDb.instalasiResep, identitasAwal);
          expect(await File('$path.instalasi').readAsLines(), [identitasAwal, if (lunas) r.id]);
          expect(terpakai.existsSync(), lunas && kasus != 'bukti');
          expect(devA.appDb.hakSerahTersedia(r.id), isFalse);
          await cekTertahan(devA, shiftA.id, lunas ? 'Hanya resep' : 'hak serah');
          if (i == 0) await devA.close();
        }
        return;
      }

      if (kasus == 'terpotong') {
        final identitas = File('$path.instalasi');
        final awal = await efek(devA);
        await devA.close();
        final utuh = await identitas.readAsString();
        await identitas.writeAsString(utuh.substring(0, 12), flush: true);
        for (var i = 0; i < 2; i++) {
          await expectLater(buka(path), throwsA(isA<StateError>().having(
              (e) => e.message, 'alasan', 'Identitas instalasi resep tidak valid.')));
          expect(await identitas.readAsString(), utuh.substring(0, 12));
        }
        await identitas.writeAsString(utuh, flush: true);
        devA = await buka(path);
        expect(await efek(devA), awal);
        return;
      }

      if (kasus == 'commit') {
        final db = devA.appDb.db;
        // SQLite baru memeriksa referensi ini ketika COMMIT dijalankan.
        await db.execute('''CREATE TABLE uji_commit (
          id TEXT REFERENCES transaksi(id) DEFERRABLE INITIALLY DEFERRED
        )''');
        await db.execute('''CREATE TRIGGER uji_gagal AFTER INSERT ON transaksi
          BEGIN INSERT INTO uji_commit VALUES ('nota-tidak-ada'); END''');
        final awal = await efek(devA);
        await expectLater(bayar(devA, shiftA.id), throwsA(isA<DatabaseException>().having(
            (e) => e.toString().toLowerCase(), 'galat', contains('foreign key'))));
        expect(await efek(devA), awal);
        await cekTertahan(devA, shiftA.id, 'hak serah');
        expect(hak.listSync().where((f) => f.path.endsWith('.terpakai')), hasLength(1));
        for (var i = 0; i < 2; i++) {
          await bukaUlang();
          if (i == 0) await devA.appDb.db.execute('DROP TRIGGER uji_gagal');
          expect(await devA.appDb.db.query('transaksi'), isEmpty);
          expect(await File('$path.instalasi').readAsLines(), [identitasAwal, r.id]);
          expect(await efek(devA), awal);
          await cekTertahan(devA, shiftA.id, 'hak serah');
        }
        return;
      }

      if (kasus == 'direktori' || kasus == 'lengkap') {
        await devA.close();
        final data = await File(path).copy('${dir.path}/aktif.db');
        final instalasi = await File('$path.instalasi').copy('${dir.path}/aktif.instalasi');
        final cadangan = await Directory('${dir.path}/hak-awal').create();
        for (final file in hak.listSync().whereType<File>()) {
          await file.copy('${cadangan.path}/${file.uri.pathSegments.last}');
        }
        devA = await buka(path);
        final awal = await efek(devA);
        await bayar(devA, shiftA.id);
        await cekTertahan(devA, shiftA.id, 'Hanya resep');
        final lunas = await efek(devA);
        expect(await devA.appDb.db.query('transaksi'), hasLength(1));
        expect(await devA.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 18, 'karantina': 0}]);
        await devA.close();
        await hak.rename('${dir.path}/hak-lunas');
        await cadangan.rename(hak.path);
        if (kasus == 'lengkap') {
          await data.copy(path);
          await instalasi.copy('$path.instalasi');
        }
        devA = await buka(path);
        for (var i = 0; i < 2; i++) {
          if (i == 1) await bukaUlang();
          if (kasus == 'direktori') {
            expect(await efek(devA), lunas);
            await cekTertahan(devA, shiftA.id, 'Hanya resep');
          } else {
            expect(await efek(devA), awal);
            expect(await devA.appDb.db.query('transaksi'), isEmpty);
            await cekTertahan(devA, shiftA.id, 'hak serah');
            expect(await efek(devA), awal);
          }
        }
        return;
      }

      await bayar(devA, shiftA.id);
      expect(await devA.appDb.db.query('transaksi'), hasLength(1));
      expect(await devA.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 18, 'karantina': 0}]);
      await devA.close();
      final sesudahInstalasi = await File('$path.instalasi').copy('${dir.path}/sesudah.instalasi');
      final sesudah = await File(path).copy('${dir.path}/sesudah.db');
      await sebelum.copy(path);
      devA = await buka(path);
      final shiftUlang = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
      await cekTertahan(devA, shiftUlang.id, 'hak serah');
      expect(await devA.appDb.db.query('transaksi'), isEmpty);
      expect(await devA.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 20, 'karantina': 0}]);
      for (final snapshot in [sebelum, konflik, sesudah]) {
        for (final sama in [false, true]) {
          await devB.close();
          final tujuan = '${snapshot.path}-$sama.db';
          await snapshot.copy(tujuan);
          if (sama) await File('$path.instalasi').copy('$tujuan.instalasi');
          devB = await buka(tujuan);
          expect((await devB.syncRepo.getSyncState()).deviceId, asal);
          expect(devB.appDb.instalasiResep == devA.appDb.instalasiResep, sama);
          final db = devB.appDb.db;
          expect(await db.query('sync_konflik', where: 'entitas_id = ?', whereArgs: [r.id]),
              hasLength(snapshot == konflik ? 1 : 0));
          expect(await db.query('audit_apotek',
              where: "entitas_id = ? AND aksi = 'penyerahan_resep'", whereArgs: [r.id]),
              hasLength(snapshot == sesudah ? 1 : 0));
          if (snapshot == sesudah) {
            await cekTertahan(devB, shiftA.id, 'Hanya resep');
            expect(await db.query('transaksi'), hasLength(1));
            expect(await db.rawQuery(saldoBatchPatch), [{'aktif': 18, 'karantina': 0}]);
            expect(await db.rawQuery('''
              SELECT b.debit FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
              WHERE a.kode = ? AND b.debit > 0
            ''', [AkunKode.kas]), [{'debit': 1000}]);
          } else {
            expect(await db.query('transaksi'), isEmpty);
            final shift = await devB.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
            await cekTertahan(devB, shift.id, snapshot == konflik ? 'konfirmasi RSP' : 'hak serah');
          }
        }
      }
      // Pemulihan salinan ke lokasi asal dengan penanda .instalasi yang sama:
      // basis pra-bayar dan basis yang sudah memuat pembayaran sah sama-sama
      // harus menolak pembayaran kedua sebelum efek.
      for (final snapshot in [sebelum, sesudah]) {
        await devA.close();
        await snapshot.copy(path);
        final pulihInstalasi = snapshot == sesudah
            ? sesudahInstalasi
            : sebelumInstalasi;
        await pulihInstalasi.copy('$path.instalasi');
        devA = await buka(path);
        expect(devA.appDb.instalasiResep, identitasAwal);
        expect(await File('$path.instalasi').readAsLines(), [identitasAwal, if (snapshot == sesudah) r.id]);
        // Salinan pra-bayar memuat shift lama yang masih terbuka di basis asal;
        // tutup agar shift pemulihan bisa dibuka.
        for (final sisa in await devA.appDb.db.query('shift_kasir',
            where: "status = 'buka'", columns: ['id'])) {
          final idSisa = sisa['id'] as String;
          final ringkasan = await devA.shiftRepo.hitungRingkasanShift(idSisa);
          await devA.shiftRepo.tutupShift(
              shiftId: idSisa, aktorId: apj.id, kasFisik: ringkasan.ekspektasiKas,
              catatan: 'Tutup shift salinan pemulihan sintetis');
        }
        final shiftPulih = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
        final awal = await efek(devA);
        if (snapshot == sesudah) {
          await cekTertahan(devA, shiftPulih.id, 'Hanya resep');
          expect(await devA.appDb.db.query('transaksi'), hasLength(1));
        } else {
          await cekTertahan(devA, shiftPulih.id, 'hak serah');
          expect(await devA.appDb.db.query('transaksi'), isEmpty);
        }
        expect(await efek(devA), awal);
      }
    }

    test('Putus setelah izin dihapus tetap menahan bayar dan serah', () => ujiHakSerah('putus'));
    test('Jejak terpotong atau utuh sebelum izin dihapus menahan Serah', () => ujiHakSerah('jejak'));
    test('UUID lama tanpa akhir baris tetap utuh setelah bayar', () => ujiHakSerah('lama'));
    test('Sesudah commit satu nota dan satu penanda bertahan', () => ujiHakSerah('lunas'));
    test('Hak dan izin mundur bersama tanpa SQLite tetap menolak bayar', () => ujiHakSerah('bukti'));
    test('Identitas instalasi terpotong tidak dibuat ulang', () => ujiHakSerah('terpotong'));
    test('Batas offline: pulihkan izin di antara dua pembayaran, nota kedua bisa terulang',
        () => ujiHakSerah('antara'));
    test('Hak serah sebelum pairing, salinan SQLite dan asal lama tanpa klaim',
        () => ujiHakSerah('salinan'));
    test('Pulihkan hanya direktori hak, nota tetap menolak penyerahan',
        () => ujiHakSerah('direktori'));
    test('Pemulihan lengkap profil pra-bayar tanpa izin perangkat menolak nota kedua',
        () => ujiHakSerah('lengkap'));
    test('Gagal hapus izin menahan hak tanpa nota', () => ujiHakSerah('hapus'));
    test('Gagal rename hak setelah izin terhapus menahan hak tanpa nota', () => ujiHakSerah('rename'));
    test('Gagal commit setelah hak terpakai menahan resep tanpa nota',
        () => ujiHakSerah('commit'));

    Future<void> ujiSiklusRsp({required bool offline, bool bDulu = false, bool duaTiket = false, int? jumlahA, bool aTerskrin = false, bool tiketSesudahSerah = false}) async {
      final dir = await createDatabaseDirectory('apotek-rsp-b-');
      Future<void> bukaB() async {
        await devB.close();
        devB = _DeviceEnv(appDb: await AppDatabase.openAtPath(
          '${dir.path}/b.db', factory: databaseFactoryFfiNoIsolate,
        ), clock: () => clockB);
      }
      Future<void> bukaA() async {
        await devA.close();
        devA = _DeviceEnv(appDb: await AppDatabase.openAtPath(
          '${dir.path}/a.db', factory: databaseFactoryFfiNoIsolate,
        ), clock: () => clockA);
      }
      if (offline || duaTiket || jumlahA != null || tiketSesudahSerah) await bukaA();
      await bukaB();
      await pairAandB();
      await buatStokPatch();
      final apj = await devA.penggunaRepo.buatPengguna(
        nama: 'APJ Uji', peran: PeranPengguna.apj, pin: '123456',
        nomorSipa: 'SIPA-UJI', sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      await syncBothDirections();
      Future<ResepDetail> simpan(_DeviceEnv dev, String? id, int qty) =>
          dev.resepRepo.simpanDraftResep(
            resepId: id, tanggalResepInput: '2026-12-05', jenisResep: JenisResep.biasa,
            namaPasien: 'Pasien Uji', namaDokter: 'Dokter Uji', aktorId: apj.id,
            items: [ResepItemInput(obatId: obatPatch.id, satuanId: satuanObatPatch.first.id,
                qtyInput: qty, aturanPakai: 'Uji')],
          );
      final r = (await simpan(devA, null, 2)).resep;
      Future<ResepDetail> detail() async => (await devB.resepRepo.getResepDetail(r.id))!;
      Future<bool> sah() async => devB.resepRepo.sudahDicatat((await detail()).resep);
      Future<ResepDetail> skrining(_DeviceEnv dev, StatusResep status) async =>
          dev.resepRepo.simpanSkriningResep(
            versiDiperiksa: (await dev.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
            resepId: r.id, administratif: StatusSkrining.sesuai,
            farmasetik: StatusSkrining.sesuai, klinis: StatusSkrining.sesuai,
            statusTujuan: status, apotekerId: apj.id, catatanKlinis: 'Periksa jumlah',
          );
      Future<void> catat(_DeviceEnv dev, {String? tiket, String pin = '123456'}) async => dev.resepRepo.konfirmasiRsp(
        versiDiperiksa: (await dev.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
        resepId: r.id, nomorPenanda: r.nomorResep, apotekerId: apj.id, pin: pin,
        konfirmasiKonflik: tiket, alasanKonflik: 'Jumlah lokal sesuai resep asli',
      );
      Matcher ditolak(String pesan) => throwsA(isA<DomainValidationException>()
          .having((e) => e.message, 'alasan', contains(pesan)));
      Future<TransaksiDetail> bayar(_DeviceEnv dev, int qty, String shiftId, {String? versi}) async =>
          dev.trxRepo.simpanPenjualan(
            versiDiperiksa: versi ?? (await dev.resepRepo.getResepDetail(r.id))!.versiDiperiksa,
            items: [CartItemRequest(obat: obatPatch, satuan: satuanObatPatch.first, qtyInput: qty)],
            infoFarmasi: InfoFarmasiInput(resepId: r.id, noResep: r.nomorResep,
                itemJumlahSesuaiResep: true, verifikasiResepAsli: true),
            resepId: r.id, metodeBayar: MetodeBayar.tunai, nominalDiterima: qty * 500,
            shiftId: shiftId, petugasId: apj.id,
          );
      Future<List<Object>> keadaan() async => [
        for (final t in ['resep', 'resep_item', 'mutasi_stok', 'batch_obat', 'racikan',
            'racikan_bahan', 'audit_apotek', 'sync_outbox', 'transaksi', 'jurnal', 'sync_konflik'])
          await devB.appDb.db.query(t, orderBy: 'id'),
      ];
      final stok = await devB.appDb.db.query('mutasi_stok', orderBy: 'id');
      await catat(devA);
      await syncBothDirections();
      expect(await sah(), isTrue);
      Future<Map<String, Object?>> terkini() async => eventDariOutbox(
        (await devA.appDb.db.query('sync_outbox',
          where: "event_type = 'resep_synced' AND aggregate_id = ?", whereArgs: [r.id],
          orderBy: 'id DESC', limit: 1)).single);
      Future<Object?> status(Map<String, Object?> event) async => (await devB.appDb.db.query(
          'sync_applied_events', where: 'event_id = ?', whereArgs: [event['event_id']])).single['status'];
      Future<List<Map<String, Object?>>> tiket() => devB.appDb.db.query('sync_konflik',
          where: 'entitas_id = ?', whereArgs: [r.id]);
      Future<void> ulang() async {
        await devB.appDb.db.update('sync_state', {'last_pulled_seq': 0});
        await devB.syncRepo.syncNow();
      }
      if (offline) {
        final awal = await skrining(devA, StatusResep.terskrin);
        await syncBothDirections();
        expect((await detail()).resep.status, StatusResep.terskrin);
        expect((await detail()).resep.catatan, awal.resep.catatan);
        expect(await sah(), isTrue);
        await skrining(devB, StatusResep.ditangguhkan);
        await catat(devB);
        final baru = await skrining(devB, StatusResep.terskrin);
        expect(baru.resep.catatan, isNot(awal.resep.catatan));
        expect(await sah(), isTrue);
        clockA = clockB.add(const Duration(minutes: 2));
        final lama = await skrining(devA, StatusResep.terskrin);
        expect(lama.resep.catatan, awal.resep.catatan);
        expect(lama.items.single.item.id, baru.items.single.item.id);
        expect(DateTime.parse(lama.resep.updatedAt).isAfter(DateTime.parse(baru.resep.updatedAt)), isTrue);
        final kiriman = await terkini();
        await devA.syncRepo.syncNow();
        await devB.syncRepo.syncNow();
        for (var i = 0; i < 2; i++) {
          if (i == 1) {
            await ulang();
            await bukaB();
          }
          expect((await detail()).resep.catatan, baru.resep.catatan,
              reason: 'Skrining offline tidak boleh mengganti bukti baru B');
          expect(await status(kiriman), 'gagal');
          expect((await tiket()).single['status'], 'terbuka');
          expect(await sah(), isFalse);
          await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id), ditolak('konfirmasi RSP'));
          await expectLater(devB.resepRepo.catatPeracikan(
            resepId: r.id, resepItemId: baru.items.single.item.id, bentuk: BentukRacikan.puyer,
            jumlahSediaan: 2, satuanSediaan: 'Bungkus', aturanPakai: 'Uji', aktorId: apj.id,
          ), ditolak('konfirmasi RSP'));
          expect(await devB.appDb.db.query('mutasi_stok', orderBy: 'id'), stok);
        }
        final sebelumBaca = await keadaan();
        final tokenB = await devB.resepRepo.konflikRsp((await detail()).resep);
        expect(tokenB, isNotNull);
        expect(await keadaan(), sebelumBaca);
        await expectLater(catat(devB, tiket: tokenB, pin: '000000'), ditolak('PIN salah'));
        expect(await keadaan(), sebelumBaca);
        expect((await devB.appDb.db.query('pengguna', where: 'id = ?', whereArgs: [apj.id]))
            .single['pin_failed_count'], 1);
        await catat(devB, tiket: tokenB);
        final tutup = await keadaan();
        await expectLater(catat(devB, tiket: tokenB), ditolak('Muat ulang'));
        expect(await keadaan(), tutup);
        final hasil = (await tiket()).single;
        expect(hasil['diselesaikan_oleh'], apj.id);
        expect(hasil['diselesaikan_pada'], isNotEmpty);
        expect(hasil['alasan_rekonsiliasi'], 'Jumlah lokal sesuai resep asli');
        await bukaB();
        expect((await tiket()).single['status'], 'selesai');
        expect(await sah(), isFalse);
        await catat(devB);
        final pulih = await skrining(devB, StatusResep.terskrin);
        expect(pulih.resep.catatan, isNot(baru.resep.catatan));
        await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id), ditolak('keselarasan'));
        await syncBothDirections();
        await ulang();
        await bukaB();
        await bukaA();
        expect((await tiket()).single, hasil);
        expect(await status(kiriman), 'gagal');
        expect((await devB.appDb.db.query('audit_apotek',
            where: "entitas_id = ? AND aksi = 'penyelesaian_konflik_rsp'",
            whereArgs: [r.id])), hasLength(1));
        expect((await detail()).resep.catatan, isNot(awal.resep.catatan));
        for (final dev in [devA, devB]) {
          final lokal = (await dev.resepRepo.getResepDetail(r.id))!.resep;
          expect(await dev.resepRepo.alasanTahan(lokal), contains('keselarasan'));
          final konflik = await dev.resepRepo.konflikRsp(lokal);
          await expectLater(dev.resepRepo.validasiSiapSerahKeKasir(r.id),
              ditolak(konflik != null || !await dev.resepRepo.sudahDicatat(lokal)
                  ? 'konfirmasi RSP' : 'keselarasan'));
          expect(await dev.appDb.db.query('transaksi'), isEmpty);
          expect(await dev.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 20, 'karantina': 0}]);
        }
        return;
      }
      await skrining(devA, StatusResep.ditangguhkan);
      await syncBothDirections();
      await bukaB();
      expect((await detail()).resep.status, StatusResep.ditangguhkan);
      expect(await sah(), isFalse);
      await expectLater(skrining(devB, StatusResep.terskrin), ditolak('konfirmasi RSP'));
      await catat(devA);
      if (jumlahA != null) {
        final shiftB = await devB.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
        await syncBothDirections();
        final awalB = await detail();
        expect(awalB.resep.status, StatusResep.ditangguhkan);
        expect(awalB.items.single.item.qtyInput, 2);
        expect(await sah(), isTrue);

        clockA = clockB.add(const Duration(minutes: 2));
        if (jumlahA == 3) {
          await simpan(devA, r.id, jumlahA);
        } else {
          await skrining(devA, StatusResep.ditangguhkan);
        }
        await catat(devA);
        if (aTerskrin) await skrining(devA, StatusResep.terskrin);
        Future<ResepDetail> bacaA() async => (await devA.resepRepo.getResepDetail(r.id))!;
        final baru = await bacaA();
        expect(baru.resep.catatan, isNot(awalB.resep.catatan));
        expect(await devA.resepRepo.sudahDicatat(baru.resep), isTrue);
        expect((await detail()).resep.catatan, awalB.resep.catatan);
        expect(await sah(), isTrue);

        Future<List<Object>> keuangan() async => [
          for (final dev in [devA, devB])
            for (final tabel in ['transaksi', 'mutasi_stok', 'batch_obat', 'shift_kasir',
                'akun_kas', 'jurnal', 'jurnal_baris'])
              await dev.appDb.db.query(tabel, orderBy: 'id'),
        ];
        Future<List<Map<String, Object?>>> audit(_DeviceEnv dev) =>
            dev.appDb.db.query('audit_apotek', columns: ['id', 'aksi'],
                where: 'entitas_id = ?', whereArgs: [r.id], orderBy: 'id');
        final saldo = await keuangan();
        clockB = clockA.add(const Duration(minutes: 1));
        final lama = await skrining(devB, StatusResep.terskrin);
        expect(lama.items.single.item.qtyInput, 2);
        expect(lama.resep.catatan, awalB.resep.catatan);
        expect(await sah(), isTrue);
        final sebelum = await keadaan();
        await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id,
            versiDiperiksa: lama.versiDiperiksa), ditolak('hak serah'));
        expect(await keadaan(), sebelum);
        await expectLater(bayar(devB, 2, shiftB.id, versi: lama.versiDiperiksa), ditolak('hak serah'));
        expect(await keadaan(), sebelum);
        expect(await keuangan(), saldo);
        final event = (await devB.appDb.db.query('sync_outbox',
            where: "event_type = 'resep_synced' AND aggregate_id = ?",
            whereArgs: [r.id])).single;
        final id = eventDariOutbox(event)['event_id'];
        final asal = [...await audit(devA), ...await audit(devB)];
        final ids = asal.map((row) => row['id']).toSet();
        final auditB = await audit(devB);
        expect(auditB.where((row) => row['aksi'] == 'skrining_resep_terskrin'), hasLength(1));
        await devB.syncRepo.syncNow();
        await devA.syncRepo.syncNow();
        for (var i = 0; i < 2; i++) {
          if (i == 1) {
            await devA.appDb.db.update('sync_state', {'last_pulled_seq': 0});
            await devA.syncRepo.syncNow();
            await bukaA();
            await bukaB();
          }
          final a = await bacaA();
          expect(a.items.single.item.qtyInput, jumlahA);
          expect(a.resep.status, aTerskrin ? StatusResep.terskrin : StatusResep.ditangguhkan);
          expect(a.resep.catatan, baru.resep.catatan);
          expect(await devA.resepRepo.sudahDicatat(a.resep), isFalse);
          expect((await devA.appDb.db.query('sync_applied_events',
              where: 'event_id = ?', whereArgs: [id])).single['status'], 'gagal');
          expect((await devA.appDb.db.query('sync_konflik',
              where: 'entitas_id = ?', whereArgs: [r.id])).single['status'], 'terbuka');
          await expectLater(skrining(devA, StatusResep.terskrin), ditolak('Konflik resep'));
          expect((await audit(devA)).map((row) => row['id']), unorderedEquals(ids));
          expect(await audit(devB), auditB);
          expect(await keuangan(), saldo);
        }

        // A sudah memutar ulang kiriman B. Baru sekarang B menarik revisi A.
        await devB.syncRepo.syncNow();
        for (var i = 0; i < 2; i++) {
          if (i == 1) {
            await ulang();
            await bukaB();
          }
          final b = await detail();
          expect(b.resep.status, StatusResep.terskrin);
          expect(b.items.single.item.qtyInput, 2);
          expect(b.resep.catatan, lama.resep.catatan);
          expect((await tiket()).single['status'], 'terbuka');
          expect(await sah(), isFalse);
          final terkunci = await keadaan();
          await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id,
              versiDiperiksa: b.versiDiperiksa), ditolak('konfirmasi RSP'));
          expect(await keadaan(), terkunci);
          await expectLater(bayar(devB, 2, shiftB.id), ditolak('konfirmasi RSP'));
          expect(await keadaan(), terkunci);
          for (final dev in [devA, devB]) {
            expect((await audit(dev)).map((row) => row['id']), unorderedEquals(ids));
          }
          expect(await keuangan(), saldo);
        }
        return;
      }
      final tanpaAudit = await terkini();
      await kirimEventLama([tanpaAudit]);
      await devB.syncRepo.syncNow();
      expect((await detail()).resep.catatan, contains('[RSP:v1:'));
      expect(await sah(), isFalse);
      await expectLater(skrining(devB, StatusResep.terskrin), ditolak('konfirmasi RSP'));
      await syncBothDirections();
      expect(await sah(), isTrue);
      expect((await detail()).items.single.item.qtyInput, 2);
      clockA = clockA.add(const Duration(minutes: 2));
      await simpan(devA, r.id, 3);
      await catat(devA);
      final revisi = await terkini();
      await syncBothDirections();
      for (var i = 0; i < 2; i++) {
        expect((await detail()).items.single.item.qtyInput, 3);
        expect(await sah(), isTrue);
        expect(await status(revisi), 'applied');
        expect(await tiket(), isEmpty);
        await ulang();
      }

      clockB = clockA.add(const Duration(minutes: 1));
      await simpan(devB, r.id, 4);
      await catat(devB);
      expect(await sah(), isTrue);
      clockA = clockB.add(const Duration(minutes: 1));
      await simpan(devA, r.id, 5);
      await catat(devA);
      final bentrok = await terkini();
      await devA.syncRepo.syncNow();
      expect((await devB.syncRepo.syncNow()).failedCount, greaterThan(0));
      for (var i = 0; i < 2; i++) {
        expect(await status(bentrok), 'gagal');
        expect((await tiket()).single['status'], 'terbuka');
        expect((await detail()).items.single.item.qtyInput, 4);
        expect(await sah(), isFalse);
        await ulang();
        await bukaB();
      }
      final lokal = await detail();
      final token = await devB.resepRepo.konflikRsp(lokal.resep);
      expect(token, isNotNull);
      final shift = await devB.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
      final awal = await keadaan();
      await expectLater(catat(devB), ditolak('Konflik resep'));
      await expectLater(skrining(devB, StatusResep.terskrin), ditolak('Konflik resep'));
      await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id), ditolak('Ditangguhkan'));
      await expectLater(devB.resepRepo.catatPeracikan(
        resepId: r.id, resepItemId: lokal.items.single.item.id, bentuk: BentukRacikan.puyer,
        jumlahSediaan: 4, satuanSediaan: 'Bungkus', aturanPakai: 'Uji', aktorId: apj.id,
      ), ditolak('Ditangguhkan'));
      await expectLater(devB.trxRepo.simpanPenjualan(
        items: [CartItemRequest(obat: obatPatch, satuan: satuanObatPatch.first, qtyInput: 4)],
        infoFarmasi: InfoFarmasiInput(resepId: r.id, noResep: r.nomorResep),
        resepId: r.id, metodeBayar: MetodeBayar.tunai, nominalDiterima: 2000,
        shiftId: shift.id, petugasId: apj.id,
      ), ditolak('Ditangguhkan'));
      expect(await keadaan(), awal);
      if (tiketSesudahSerah) {
        final shiftAsal = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
        await skrining(devA, StatusResep.terskrin);
        final lunas = await bayar(devA, 5, shiftAsal.id);
        expect(devA.appDb.hakSerahTersedia(r.id), isFalse);
        await syncBothDirections();
        await bukaB();
        expect((await tiket()).single['status'], 'terbuka');
        final aktif = await devB.resepRepo.konflikRsp((await detail()).resep);
        expect(aktif, isNotNull);
        Future<List<Object>> saldo() async => [
          for (final dev in [devA, devB])
            for (final tabel in ['transaksi', 'mutasi_stok', 'batch_obat', 'shift_kasir',
                'akun_kas', 'jurnal', 'jurnal_baris'])
              await dev.appDb.db.query(tabel, orderBy: 'id'),
        ];
        final sesudah = await saldo();
        await catat(devB, tiket: aktif);
        expect((await tiket()).single['status'], 'selesai');
        expect((await detail()).resep.status, StatusResep.ditangguhkan);
        await catat(devB);
        await skrining(devB, StatusResep.terskrin);
        await bukaB();
        expect(await sah(), isTrue);
        expect(await devB.resepRepo.alasanTahan((await detail()).resep), contains('riwayat penyerahan'));
        await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id), ditolak('riwayat penyerahan'));
        await expectLater(bayar(devB, 4, shift.id), ditolak('riwayat penyerahan'));
        await expectLater(catat(devA), ditolak('Resep sudah final'));
        await expectLater(bayar(devA, 5, shiftAsal.id), ditolak('Hanya resep'));
        expect(await saldo(), sesudah);
        for (final dev in [devA, devB]) {
          final db = dev.appDb.db;
          expect(dev.appDb.hakSerahTersedia(r.id), isFalse);
          expect((await db.query('transaksi')).single['id'], lunas.transaksi.id);
          expect(await db.query('audit_apotek',
              where: "entitas_id = ? AND aksi = 'penyerahan_resep'", whereArgs: [r.id]), hasLength(1));
          expect(await db.rawQuery(saldoBatchPatch), [{'aktif': 15, 'karantina': 0}]);
        }
        return;
      }
      if (duaTiket) {
        await devA.syncRepo.syncNow();
        final a = (await devA.resepRepo.getResepDetail(r.id))!.resep;
        final tokenA = await devA.resepRepo.konflikRsp(a);
        expect(tokenA, isNotNull);
        await catat(devA, tiket: tokenA);
        await catat(devA);
        await skrining(devA, StatusResep.terskrin);
      }
      await catat(devB, tiket: token);
      await expectLater(catat(devB, tiket: token), ditolak('Muat ulang'));
      await bukaB();
      final selesai = (await tiket()).single;
      expect(selesai['diselesaikan_oleh'], apj.id);
      expect(selesai['diselesaikan_pada'], isNotEmpty);
      expect(selesai['alasan_rekonsiliasi'], 'Jumlah lokal sesuai resep asli');
      expect(await devB.appDb.db.query('audit_apotek',
          where: "entitas_id = ? AND aksi = 'penyelesaian_konflik_rsp'",
          whereArgs: [r.id]), hasLength(1));
      expect((await tiket()).single['status'], 'selesai');
      expect(await sah(), isFalse);
      await expectLater(skrining(devB, StatusResep.terskrin), ditolak('konfirmasi RSP'));
      await catat(devB);
      final pulih = await keadaan();
      await catat(devB);
      expect(await keadaan(), pulih);
      await skrining(devB, StatusResep.terskrin);
      await bukaB();
      expect(await sah(), isTrue);
      if (duaTiket) {
        await bukaA();
        for (final dev in [devA, devB]) {
          final db = dev.appDb.db;
          final jejak = (await db.query('audit_apotek',
              where: "entitas_id = ? AND aksi = 'penyelesaian_konflik_rsp'",
              whereArgs: [r.id])).single;
          expect(jejak['aktor_id'], apj.id);
          expect(jejak['waktu'], isNotEmpty);
          final pilihan = jsonDecode(jejak['detail_json'] as String) as Map;
          expect(pilihan['pilihan'], 'lokal');
          expect((pilihan['baris'] as List).single['qty_input'], dev == devA ? 5 : 4);
          expect(await db.query('audit_apotek',
              where: "entitas_id = ? AND aksi = 'penyerahan_resep'", whereArgs: [r.id]), isEmpty);
          final d = (await dev.resepRepo.getResepDetail(r.id))!;
          expect(d.items.single.item.qtyInput, dev == devA ? 5 : 4);
          final peringatan = await dev.resepRepo.alasanTahan(d.resep);
          expect(peringatan, contains('memilih isi lokal'));
          expect(peringatan, contains('resep asli dan riwayat pengambilan'));
          expect(await dev.resepRepo.sudahDicatat(d.resep), isTrue);
          await expectLater(dev.resepRepo.validasiSiapSerahKeKasir(r.id), ditolak('keselarasan'));
          expect(await dev.appDb.db.query('transaksi'), isEmpty);
          expect(await dev.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 20, 'karantina': 0}]);
        }
        return;
      }
      expect((await tiket()).single['status'], 'selesai');
      expect(await status(bentrok), 'gagal');
      expect(await devB.appDb.db.query('mutasi_stok', orderBy: 'id'), stok);

      final shiftA = await devA.shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 5000);
      await skrining(devA, StatusResep.terskrin);
      final sebelumBayar = await keadaan();
      String? alasan;
      for (final dev in bDulu ? [devB, devA] : [devA, devB]) {
        if (dev == devA) {
          expect(await devA.appDb.db.query('sync_konflik',
              where: 'entitas_id = ?', whereArgs: [r.id]), isEmpty);
          final keranjang = await devA.resepRepo.validasiSiapSerahKeKasir(r.id);
          clockA = clockA.add(const Duration(minutes: 1));
          await skrining(devA, StatusResep.terskrin);
          await expectLater(devA.resepRepo.validasiSiapSerahKeKasir(r.id,
              versiDiperiksa: keranjang.versiDiperiksa), ditolak('Muat ulang'));
          await expectLater(bayar(devA, 5, shiftA.id, versi: keranjang.versiDiperiksa),
              ditolak('Muat ulang'));
          await bayar(devA, 5, shiftA.id);
          await expectLater(catat(devA), ditolak('Resep sudah final'));
          await expectLater(bayar(devA, 5, shiftA.id), ditolak('Hanya resep'));
        } else {
          try {
            await bayar(devB, 4, shift.id);
          } on DomainValidationException catch (e) {
            alasan = e.message;
          }
        }
      }
      Future<int> jumlah(_DeviceEnv d) async => (await d.appDb.db.query('transaksi')).length;
      expect([await jumlah(devA), await jumlah(devB)], [1, 0],
          reason: 'Hanya pembuat A boleh menyerahkan, B dulu = $bDulu');
      final idNotaA = (await devA.appDb.db.query('transaksi')).single['id'];
      expect(idNotaA, isNotNull);
      expect(alasan, contains('keselarasan'));
      await expectLater(devB.resepRepo.validasiSiapSerahKeKasir(r.id), ditolak('keselarasan'));
      expect(await keadaan(), sebelumBayar);
      await syncBothDirections();
      await ulang();
      await bukaB();
      expect((await tiket()).where((t) => t['status'] == 'selesai'), hasLength(1));
      expect(await status(bentrok), 'gagal');
      for (final dev in [devA, devB]) {
        expect(await jumlah(dev), 1);
        final db = dev.appDb.db;
        final nota = (await db.query('transaksi')).single;
        expect(nota['id'], idNotaA);
        expect(nota['resep_id'], r.id);
        expect(await db.rawQuery('''
          SELECT b.debit FROM jurnal_baris b JOIN jurnal j ON j.id = b.jurnal_id
          JOIN akun a ON a.id = b.akun_id WHERE j.sumber_id = ? AND a.kode = ?
        ''', [nota['id'], AkunKode.kas]), [{'debit': 2500}]);
        final serah = (await db.query('audit_apotek',
            where: "entitas_id = ? AND aksi = 'penyerahan_resep'", whereArgs: [r.id])).single;
        expect(serah['aktor_id'], apj.id);
        expect(serah['waktu'], isNotEmpty);
        final bukti = jsonDecode(serah['detail_json'] as String) as Map<String, dynamic>;
        expect(bukti['transaksi_id'], nota['id']);
        expect(bukti['apoteker_skrining_id'], apj.id);
        expect((bukti['jumlah_dasar'] as List).single['qty_diserahkan_dasar'], 5);
        expect(await dev.appDb.db.rawQuery(saldoBatchPatch), [{'aktif': 15, 'karantina': 0}]);
        expect(await dev.appDb.db.query('mutasi_stok'), hasLength(stok.length + 1));
      }
      final dbA = devA.appDb.db;
      await dbA.update('resep', {'status': 'terskrin'}, where: 'id = ?', whereArgs: [r.id]);
      await dbA.update('resep_item', {'qty_diserahkan_dasar': 0},
          where: 'resep_id = ?', whereArgs: [r.id]);
      final sebelum = await dbA.query('mutasi_stok', orderBy: 'id');
      expect(await devA.resepRepo.alasanTahan((await devA.resepRepo.getResepDetail(r.id))!.resep),
          contains('riwayat penyerahan'));
      await expectLater(bayar(devA, 5, shiftA.id), throwsA(isA<DomainValidationException>()));
      expect(await jumlah(devA), 1);
      expect(await dbA.query('mutasi_stok', orderBy: 'id'), sebelum);
    }

    for (final jumlah in [2, 3]) {
      test('B offline skrining 2 sebelum revisi A ke $jumlah, kirim B dahulu',
          () => ujiSiklusRsp(offline: false, jumlahA: jumlah));
      test('A sudah Terskrin $jumlah menerima skrining lama B lalu B menarik revisi',
          () => ujiSiklusRsp(offline: false, jumlahA: jumlah, aTerskrin: true));
    }
    test('RSP Ditangguhkan: bukti baru, edit, konflik, interupsi dan putar ulang',
        () => ujiSiklusRsp(offline: false));
    test('Tiket B aktif setelah serah A, PIN benar tidak membuka hak kedua',
        () => ujiSiklusRsp(offline: false, tiketSesudahSerah: true));
    test('RSP dua tiket ditutup offline tetap menahan jumlah berbeda',
        () => ujiSiklusRsp(offline: false, duaTiket: true));
    test('RSP Ditangguhkan bayar perangkat B dahulu saat offline',
        () => ujiSiklusRsp(offline: false, bDulu: true));
    test('RSP Terskrin ke Terskrin menahan skrining offline dari siklus lama',
        () => ujiSiklusRsp(offline: true));

    test(
      'QA #19b: Resep dan salinan resep tersinkron 2 perangkat, idempoten tanpa duplikasi',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-resep-sync',
          kodeSku: 'OBT-A-0060',
          namaObat: 'Azitromisin Resep Sync Uji',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: true,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 8000,
          hargaBeliReferensi: 3000,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-resep-sync',
          obatId: 'o-qa-resep-sync',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 8000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(
          obat: obat,
          satuanList: const <SatuanObat>[sat],
        );
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-RS-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 20,
          hargaBeliSatuanInput: 3000,
        );

        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'Apt. Nadia Resep Sync',
          peran: PeranPengguna.apj,
          pin: '123456',
          nomorSipa: 'SIPA-RESEP-SYNC',
          sipaKadaluarsa: '2028-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        await syncBothDirections();

        final draft = await devA.resepRepo.simpanDraftResep(
          tanggalResepInput: '2026-12-05',
          jenisResep: JenisResep.biasa,
          namaPasien: 'Pasien Resep Sync',
          namaDokter: 'dr. Sync',
          items: const <ResepItemInput>[
            ResepItemInput(
              obatId: 'o-qa-resep-sync',
              satuanId: 's-qa-resep-sync',
              qtyInput: 2,
              aturanPakai: '2x sehari 1 tablet',
            ),
          ],
          aktorId: apj.id,
        );
        await devA.resepRepo.konfirmasiRsp(
          versiDiperiksa: (await devA.resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
          apotekerId: apj.id, pin: '123456',
        );
        await devA.resepRepo.simpanSkriningResep(
          versiDiperiksa: (await devA.resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
          resepId: draft.resep.id,
          administratif: StatusSkrining.sesuai,
          farmasetik: StatusSkrining.sesuai,
          klinis: StatusSkrining.sesuai,
          statusTujuan: StatusResep.terskrin,
          apotekerId: apj.id,
        );
        final salinan = await devA.resepRepo.buatSalinanResep(
          resepId: draft.resep.id,
          jenis: JenisSalinanResep.salinan,
          statusPenyerahan: StatusPenyerahanSalinan.det,
          apotekerId: apj.id,
        );

        await syncBothDirections();
        // Putaran kedua membuktikan apply remote idempoten (tanpa duplikasi).
        await syncBothDirections();

        final resepDiB = await devB.resepRepo.getResepDetail(draft.resep.id);
        expect(resepDiB, isNotNull);
        expect(resepDiB!.resep.status, StatusResep.terskrin);
        expect(resepDiB.resep.nomorResep, draft.resep.nomorResep);
        expect(resepDiB.items, hasLength(1));
        expect(resepDiB.items.single.item.obatId, obat.id);
        expect(resepDiB.items.single.item.qtyInput, 2);

        final salinanDiB = resepDiB.salinanList
            .where((s) => s.id == salinan.id)
            .toList();
        expect(salinanDiB, hasLength(1), reason: 'Tanpa duplikasi salinan');
        expect(salinanDiB.single.nomorSalinan, salinan.nomorSalinan);
        expect(salinanDiB.single.jenis, JenisSalinanResep.salinan);
        expect(
          salinanDiB.single.statusPenyerahan,
          StatusPenyerahanSalinan.det,
        );
        expect(salinanDiB.single.apotekerId, apj.id);

        // Kembali ke A: salinan tidak berlipat setelah pull berulang.
        final resepDiA = await devA.resepRepo.getResepDetail(draft.resep.id);
        expect(resepDiA!.salinanList, hasLength(1));
      },
    );

    test(
      'QA putaran 4: Retur Tempo sebelum piutang konsisten di 2 perangkat, idempoten',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-qa-retur-tempo',
          kodeSku: 'OBT-A-0061',
          namaObat: 'Amoksisilin Retur Tempo Uji',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 2000,
          hargaBeliReferensi: 500,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-qa-retur-tempo',
          obatId: 'o-qa-retur-tempo',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 2000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(
          obat: obat,
          satuanList: const <SatuanObat>[sat],
        );
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-RT-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 20,
          hargaBeliSatuanInput: 500,
        );
        final apj = await devA.penggunaRepo.buatPengguna(
          nama: 'Apt. Nadia Retur Tempo',
          peran: PeranPengguna.apj,
          pin: '123456',
          nomorSipa: 'SIPA-RETUR-TEMPO',
          sipaKadaluarsa: '2028-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final shift = await devA.shiftRepo.bukaShift(
          penggunaId: apj.id,
          modalAwal: 0,
        );
        await syncBothDirections();

        // A: penjualan Tempo 4 x 2.000 = 8.000, pelanggan belum membayar.
        final trx = await devA.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obat, satuan: sat, qtyInput: 4),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
          shiftId: shift.id,
          petugasId: apj.id,
        );
        await syncBothDirections();

        // A: retur 2 unit (4.000) SEBELUM piutang dibuat. Sisa tagihan 4.000.
        final detailA = (await devA.trxRepo.getTransaksiDetail(
          trx.transaksi.id,
        ))!;
        await devA.trxRepo.catatReturPenjualan(
          transaksiId: trx.transaksi.id,
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: detailA.items.single.item.id,
              batchId: detailA.items.single.batches.single.batchId,
              qtyDasar: 2,
            ),
          ],
          alasanRetur: 'Retur sebelum piutang dibuat',
        );
        // Dua putaran membuktikan apply remote idempoten (tanpa duplikasi retur).
        await syncBothDirections();
        await syncBothDirections();

        for (final env in <_DeviceEnv>[devA, devB]) {
          final d = (await env.trxRepo.getTransaksiDetail(trx.transaksi.id))!;
          expect(
            d.transaksi.statusTransaksi,
            StatusTransaksi.returSebagian,
            reason: 'Status retur sebagian harus sama di kedua perangkat',
          );
          expect(d.transaksi.sisaPiutang, 4000);
          expect(d.transaksi.statusBayar, StatusBayar.returSebagian);
          expect(d.returList, hasLength(1), reason: 'Retur tidak boleh berlipat');
          expect(d.returList.single.retur.totalNilaiRetur, 4000);
        }

        // A: sisa tagihan dibukukan jadi piutang; total piutang = sisa, bukan total nota.
        final piutang = await devA.keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.transaksi.id,
          namaDebitur: 'Budi Retur Tempo',
          noHpDebitur: '081234567891',
          alamatDebitur: 'Jl. Retur Tempo No. 4',
          jatuhTempoInput: '2026-12-31',
          apotekerId: apj.id,
        );
        expect(piutang.piutang.totalPiutang, 4000);
        await syncBothDirections();
        await syncBothDirections();

        final piutangDiB = await devB.keuanganRepo.getPiutangDetail(
          piutang.piutang.id,
        );
        expect(piutangDiB, isNotNull);
        expect(piutangDiB!.piutang.totalPiutang, 4000);
        expect(piutangDiB.piutang.sisaPiutang, 4000);
        expect(piutangDiB.riwayat, isEmpty);

        // B: pelunasan sisa 4.000 tunai, tercatat di shift tempat pembayaran.
        await devB.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-07',
          nominal: 4000,
          metode: MetodeBayar.tunai,
          kasirId: apj.id,
          shiftId: shift.id,
        );
        await syncBothDirections();
        await syncBothDirections();

        for (final env in <_DeviceEnv>[devA, devB]) {
          final p = await env.keuanganRepo.getPiutangDetail(piutang.piutang.id);
          expect(p!.piutang.sisaPiutang, 0, reason: 'Sisa harus nol di A dan B');
          expect(p.piutang.status, StatusPiutang.lunas);
          expect(p.riwayat, hasLength(1), reason: 'Pelunasan tidak berlipat');

          final d = (await env.trxRepo.getTransaksiDetail(trx.transaksi.id))!;
          expect(d.transaksi.sisaPiutang, 0);
          expect(d.transaksi.statusBayar, StatusBayar.lunas);
          expect(d.returList, hasLength(1));

          final ringkasan = await env.shiftRepo.hitungRingkasanShift(shift.id);
          expect(ringkasan.totalTunai, 0, reason: 'Tempo bukan kas');
          expect(ringkasan.totalPelunasanPiutang, 4000);
          expect(ringkasan.totalPelunasanPiutangTunai, 4000);
          expect(ringkasan.ekspektasiKas, 4000);
        }
      },
    );

    test(
      'Register NPP: snapshot mutasi tersinkron 2 perangkat, immutable, & idempoten',
      () async {
        await pairAandB();

        const obatNpp = Obat(
          id: 'o-reg-npp-sync',
          kodeSku: 'OBT-A-0070',
          namaObat: 'Morfin Register Sync',
          bentukSediaan: 'Injeksi',
          kekuatan: '10 mg/mL',
          golonganObat: GolonganObat.narkotika,
          jenisSp: JenisSp.narkotika,
          wajibResep: true,
          lemariKhususNpp: true,
          satuanDasar: 'Ampul',
          hargaJualDasar: 25000,
          hargaBeliReferensi: 18000,
          createdAt: '2026-12-06T10:00:00Z',
          updatedAt: '2026-12-06T10:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-reg-npp-sync',
          obatId: 'o-reg-npp-sync',
          namaSatuan: 'Ampul',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 25000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(
          obat: obatNpp,
          satuanList: const <SatuanObat>[sat],
        );
        await devA.stokRepo.catatStokMasuk(
          obatId: obatNpp.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-REG-NPP-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 20,
          hargaBeliSatuanInput: 18000,
        );
        // Majukan jam agar waktu mutasi penjualan unik dan urutan register
        // deterministik (stok awal dan penjualan tidak bertabrakan detiknya).
        clockA = DateTime(2026, 12, 6, 10, 5);
        final trx = await devA.trxRepo.simpanPenjualan(
          items: const <CartItemRequest>[
            CartItemRequest(obat: obatNpp, satuan: sat, qtyInput: 3),
          ],
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'RSP-NPP-SYNC',
            tanggalResep: '2026-12-06',
            namaPasien: 'Pasien NPP Sync',
            alamatPasien: 'Jl. NPP Sync No. 9',
            namaDokter: 'dr. NPP Sync',
            sipDokter: 'SIP-NPP-SYNC',
            itemJumlahSesuaiResep: true,
            verifikasiResepAsli: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 100000,
        );

        await syncBothDirections();

        Future<int> countMutasi(_DeviceEnv env) async {
          final rows = await env.appDb.db.rawQuery(
            'SELECT COUNT(*) AS c FROM mutasi_stok WHERE obat_id = ?',
            <Object?>[obatNpp.id],
          );
          return (rows.first['c'] as int?) ?? 0;
        }

        Future<RegisterNppResult> muat(_DeviceEnv env) {
          return RegisterNppRepository(env.appDb).muatRegister(
            kategori: RegisterNppKategori.narkotika,
            dari: DateTime(2026, 12, 1),
            sampai: DateTime(2026, 12, 31),
          );
        }

        final hasilB = await muat(devB);
        expect(hasilB.rows, hasLength(2));
        expect(hasilB.saldoAwal, 0);
        expect(hasilB.saldoAkhir, 17);

        final saleB = hasilB.rows.last;
        expect(saleB.namaObat, 'Morfin Register Sync');
        expect(saleB.bentukSediaan, 'Injeksi');
        expect(saleB.kekuatan, '10 mg/mL');
        expect(saleB.golonganLabel, GolonganObat.narkotika.shortLabel);
        expect(saleB.nomorBatch, 'B-REG-NPP-01');
        expect(saleB.tanggalEd, '2028-12-31');
        expect(saleB.pasien, 'Pasien NPP Sync');
        expect(saleB.tujuanPenyerahan, 'Pasien NPP Sync');
        expect(saleB.nomorDokumen, trx.transaksi.nomorNota);
        expect(saleB.petugas, isNotEmpty);
        expect(saleB.saldoSetelah, 17);

        final rowsB = await devB.appDb.db.query(
          'mutasi_stok',
          where: 'obat_id = ?',
          whereArgs: <Object?>[obatNpp.id],
        );
        for (final row in rowsB) {
          expect(row['nama_obat_snapshot'], 'Morfin Register Sync');
          expect(row['golongan_obat_snapshot'], 'narkotika');
          expect(row['jenis_sp_snapshot'], 'narkotika');
        }

        // Master berubah di A: baris register lama tetap memakai snapshot.
        clockA = DateTime(2026, 12, 6, 10, 30);
        await devA.obatRepo.saveObat(
          obat: obatNpp.copyWith(
            namaObat: 'Morfin Nama Baru',
            updatedAt: clockA.toIso8601String(),
          ),
          satuanList: const <SatuanObat>[sat],
        );
        await syncBothDirections();

        for (final env in <_DeviceEnv>[devA, devB]) {
          final hasil = await muat(env);
          expect(hasil.rows.last.namaObat, 'Morfin Register Sync');
        }

        final countA = await countMutasi(devA);
        final countB = await countMutasi(devB);
        expect(countA, 2);
        expect(countB, 2);

        // Putaran sync tambahan tidak menduplikasi baris register.
        await syncBothDirections();
        await syncBothDirections();
        expect(await countMutasi(devA), countA);
        expect(await countMutasi(devB), countB);
        expect((await muat(devB)).saldoAkhir, 17);
      },
    );
  });

  group('v0.8.0 — Sync 2 perangkat untuk absensi, jadwal, target, member', () {
    late _LocalSyncTestServer server;
    late _DeviceEnv devA;
    late _DeviceEnv devB;

    Future<void> pairAandB() async {
      await devA.syncRepo.bootstrapAsPrimary(
        serverUrl: server.baseUrl,
        bootstrapSecret: server.bootstrapSecret,
        deviceName: 'HP Utama SDM',
      );
      final code = await devA.syncRepo.createPairingCode();
      await devB.syncRepo.claimAsCompanion(
        serverUrl: server.baseUrl,
        pairingCode: code.pairingCode,
        deviceName: 'HP Pendamping SDM',
      );
    }

    Future<void> syncBothWays() async {
      await devA.syncRepo.syncNow();
      await devB.syncRepo.syncNow();
      await devA.syncRepo.syncNow();
    }

    setUp(() async {
      server = _LocalSyncTestServer();
      await server.start();
      devA = _DeviceEnv(
        appDb: await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        ),
        clock: () => DateTime(2026, 12, 12, 9, 0),
      );
      devB = _DeviceEnv(
        appDb: await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        ),
        clock: () => DateTime(2026, 12, 12, 9, 1),
      );
    });

    tearDown(() async {
      await devA.close();
      await devB.close();
      await server.stop();
    });

    test(
      'Pemulihan cadangan penuh: dua perangkat membayar nota sama, hanya satu diterima',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-bayar-ganda',
          kodeSku: 'OBT-A-0090',
          namaObat: 'Parasetamol Bayar Ganda Uji',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 20000,
          hargaBeliReferensi: 4000,
          createdAt: '2026-12-12T09:00:00Z',
          updatedAt: '2026-12-12T09:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-bayar-ganda',
          obatId: 'o-bayar-ganda',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 20000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const [sat]);
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-BG-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 30,
          hargaBeliSatuanInput: 4000,
        );
        await syncBothWays();

        // Nota Tempo Rp100.000 dengan piutang.
        final trx = await devA.trxRepo.simpanPenjualan(
          items: const [CartItemRequest(obat: obat, satuan: sat, qtyInput: 5)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
        );
        final piutang = await devA.keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.transaksi.id,
          namaDebitur: 'Debitur Bayar Ganda',
          noHpDebitur: '081200000090',
          alamatDebitur: 'Jl. Uji No. 1',
          jatuhTempoInput: '2026-12-31',
        );
        await syncBothWays();
        await syncBothWays();

        // Simulasi pemulihan cadangan penuh: B dibangun ulang dari salinan
        // lengkap profil A (SQLite + WAL) sebelum pembayaran tercatat.
        await devB.close();
        // Ambil seluruh isi basis A lewat ekspor SQL per tabel pada transaksi
        // baca tunggal sehingga snapshot konsisten seperti cadangan penuh.
        final tables = <String>[
          'pengaturan_apotek', 'pengguna', 'shift_kasir', 'obat',
          'satuan_obat', 'batch_obat', 'mutasi_stok', 'transaksi',
          'transaksi_item', 'transaksi_item_batch', 'transaksi_info_farmasi',
          'piutang', 'piutang_pembayaran', 'jurnal', 'jurnal_baris',
          'sync_applied_events', 'sync_outbox', 'sync_id_alias',
        ];
        final snapshot = <String, List<Map<String, Object?>>>{};
        for (final t in tables) {
          snapshot[t] = await devA.appDb.db.query(t);
        }
        final dbBBaru = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        await dbBBaru.db.transaction((txn) async {
          for (final t in tables) {
            for (final row in snapshot[t]!) {
              await txn.insert(t, row,
                  conflictAlgorithm: ConflictAlgorithm.replace);
            }
          }
        });
        devB = _DeviceEnv(appDb: dbBBaru, clock: () => DateTime(2026, 12, 12, 9, 20));
        await pairAandB();
        await syncBothWays();

        // Salinan penuh membawa nota dan piutang; belum ada pembayaran.
        final piutangDiSalinan = await devB.keuanganRepo.getPiutangDetail(
          piutang.piutang.id,
        );
        expect(piutangDiSalinan, isNotNull);
        expect(piutangDiSalinan!.piutang.sisaPiutang, 100000);
        expect(piutangDiSalinan.riwayat, hasLength(0));

        // B (salinan pemulihan) membayar penuh Rp100.000.
        final pembayaranB = await devB.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-12',
          nominal: 100000,
          metode: MetodeBayar.tunai,
          nomorReferensi: 'BUKTI-B-PULIH',
        );
        expect(pembayaranB.piutang.sisaPiutang, 0);
        expect(pembayaranB.piutang.status, StatusPiutang.lunas);

        // A (salinan asal) belum tahu, membayar penuh Rp100.000 juga.
        final pembayaranA = await devA.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-12',
          nominal: 100000,
          metode: MetodeBayar.tunai,
          nomorReferensi: 'BUKTI-A-GANDA',
        );
        expect(pembayaranA.piutang.sisaPiutang, 0);

        // Tarik pemulihan dua arah: event B dulu lalu A, berulang.
        final hasilPull = <SyncRunResult>[];
        for (final dev in <_DeviceEnv>[devB, devA, devB, devA]) {
          hasilPull.add(await dev.syncRepo.syncNow());
        }
        expect(
          hasilPull.fold<int>(0, (sum, r) => sum + r.failedCount),
          0,
          reason: 'semua event pulih diterapkan tanpa gagal',
        );
        expect(
          hasilPull.fold<int>(0, (sum, r) => sum + r.failedCount),
          0,
          reason: 'semua event pulih diterapkan tanpa gagal',
        );

        for (final env in <_DeviceEnv>[devA, devB]) {
          final p = await env.keuanganRepo.getPiutangDetail(piutang.piutang.id);
          expect(p!.riwayat, hasLength(2),
              reason: 'kedua bukti pembayaran tetap tercatat append-only');
          expect(p.totalDibayar, 200000,
              reason: 'kas di buku dobel: harus terdeteksi');
          // Satu temuan jurnal beracun per nota, terbuka, memuat kedua bukti.
          final temuan = await env.syncRepo.listConflicts();
          final tiket = temuan
              .where((k) =>
                  k.tipeKonflik == TipeKonflikSync.jurnalBeracun &&
                  k.status == StatusKonflikSync.terbuka &&
                  k.detailJson!.contains('"pembayaran"'))
              .toList();
          expect(tiket, hasLength(1),
              reason: 'pembayaran ganda harus terlihat sebagai temuan');
          final detail =
              jsonDecode(tiket.single.detailJson!) as Map<String, Object?>;
          expect(detail['total_dibayar'], 200000);
          expect(detail['tagihan_awal'], 100000);
          expect((detail['pembayaran'] as List).length, 2);
          // Status piutang tetap lunas, kas tercatat Rp200.000 di jurnal.
          expect(p.piutang.status, StatusPiutang.lunas);
          final jurnalRows = await env.appDb.db.query('jurnal',
              where: 'tipe_sumber = ?',
              whereArgs: ['pelunasan_piutang']);
          expect(jurnalRows, hasLength(2),
              reason: 'dua jurnal pelunasan terbukti dobel di buku');
          var kasMasuk = 0;
          for (final j in jurnalRows) {
            final baris = await env.appDb.db.query('jurnal_baris',
                where: 'jurnal_id = ?', whereArgs: [j['id']]);
            kasMasuk += baris.fold<int>(
                0, (sum, b) => sum + (b['debit'] as int? ?? 0));
          }
          expect(kasMasuk, 200000, reason: 'kas dobel terdeteksi oleh uji');
        }

        // Pemulihan v0.18: jurnal balik otomatis mengembalikan kelebihan
        // kas; saldo kas bersih kembali Rp100.000 di kedua perangkat.
        for (final env in <_DeviceEnv>[devA, devB]) {
          final balik = await env.appDb.db.query('jurnal',
              where: 'tipe_sumber = ?',
              whereArgs: ['pembalikan_bayar']);
          expect(balik, hasLength(1),
              reason: 'satu jurnal balik per nota, idempoten');
          final kunci = await env.appDb.db.query('jurnal',
              where: 'kunci_idempoten LIKE ?',
              whereArgs: ['pembalikan_bayar:%:piutang']);
          expect(kunci, hasLength(1));
          var kasDebit = 0;
          var kasKredit = 0;
          var piutangDebit = 0;
          for (final j in balik) {
            final baris = await env.appDb.db.query('jurnal_baris',
                where: 'jurnal_id = ?', whereArgs: [j['id']]);
            for (final b in baris) {
              final akun = (await env.appDb.db.query('akun',
                  where: 'id = ?', whereArgs: [b['akun_id']])).single;
              if (akun['kode'] == AkunKode.kas) {
                kasDebit += b['debit'] as int? ?? 0;
                kasKredit += b['kredit'] as int? ?? 0;
              } else if (akun['kode'] == AkunKode.piutang) {
                piutangDebit += b['debit'] as int? ?? 0;
              }
            }
          }
          expect(kasKredit, 100000, reason: 'kas kelebihan dikembalikan');
          expect(kasDebit, 0);
          expect(piutangDebit, 100000, reason: 'piutang didebit kelebihan');
          final saldoKas = await env.appDb.db.rawQuery('''
            SELECT COALESCE(SUM(b.debit - b.kredit), 0) AS saldo
            FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
            WHERE a.kode = ?
          ''', [AkunKode.kas]);
          expect(saldoKas.single['saldo'], 100000,
              reason: 'kas bersih kembali Rp100.000');
        }

        // Putaran sync tambahan tidak membuat temuan berlipat.
        await syncBothWays();
        await syncBothWays();
        for (final env in <_DeviceEnv>[devA, devB]) {
          final temuan = await env.syncRepo.listConflicts();
          final tiket = temuan
              .where((k) =>
                  k.tipeKonflik == TipeKonflikSync.jurnalBeracun &&
                  k.status == StatusKonflikSync.terbuka &&
                  k.detailJson!.contains('"pembayaran"'))
              .toList();
          expect(tiket, hasLength(1), reason: 'temuan idempoten');
          final tiketPembalikan = temuan
              .where((k) =>
                  k.tipeKonflik == TipeKonflikSync.jurnalBeracun &&
                  k.status == StatusKonflikSync.terbuka &&
                  k.detailJson!.contains('"kelebihan"') &&
                  !k.isRiwayatSaja)
              .toList();
          expect(tiketPembalikan.length,
              lessThanOrEqualTo(1),
              reason: 'tiket pembalikan idempoten per nota (riwayat saja '
                  'boleh diarsipkan detektor)');
          final balik = await env.appDb.db.query('jurnal',
              where: 'tipe_sumber = ?',
              whereArgs: ['pembalikan_bayar']);
          expect(balik, hasLength(1),
              reason: 'sync berulang tidak dobel posting jurnal balik');
        }
      },
    );

    test(
      'Arsip applied tanpa jurnal tiket lama: tagihan lama tidak dibuka ulang, '
      'tanpa jurnal palsu, hanya pelunasan sah yang menutup selisih utang',
      () async {
        await pairAandB();

        const obat = Obat(
          id: 'o-arsip-applied',
          kodeSku: 'OBT-A-0091',
          namaObat: 'Parasetamol Arsip Applied Uji',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 20000,
          hargaBeliReferensi: 4000,
          createdAt: '2026-12-12T09:00:00Z',
          updatedAt: '2026-12-12T09:00:00Z',
        );
        const sat = SatuanObat(
          id: 's-arsip-applied',
          obatId: 'o-arsip-applied',
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 20000,
          isSatuanJualDefault: true,
        );
        await devA.obatRepo.saveObat(obat: obat, satuanList: const [sat]);
        await devA.stokRepo.catatStokMasuk(
          obatId: obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-AR-01',
          tanggalEdInput: '12/2028',
          satuan: sat,
          qtyInput: 30,
          hargaBeliSatuanInput: 4000,
        );
        await syncBothWays();

        // Nota Tempo Rp100.000 dengan piutang di A, tersinkron ke B.
        final trx = await devA.trxRepo.simpanPenjualan(
          items: const [CartItemRequest(obat: obat, satuan: sat, qtyInput: 5)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
        );
        final piutang = await devA.keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.transaksi.id,
          namaDebitur: 'Debitur Arsip Applied',
          noHpDebitur: '081200000091',
          alamatDebitur: 'Jl. Uji No. 2',
          jatuhTempoInput: '2026-12-31',
        );
        await syncBothWays();
        await syncBothWays();

        // Arsip versi lama: piutang_created ditandai applied tanpa jurnal.
        await devB.close();
        final dbBBaru = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        await dbBBaru.db.execute('''
          INSERT INTO sync_applied_events
            (event_id, server_seq, source_device_id, event_type, applied_at, status)
          SELECT e.event_id, e.server_seq, e.source_device_id, e.event_type,
                 '2026-12-12T09:05:00Z', 'applied'
          FROM sync_applied_events e
          WHERE e.event_type = 'piutang_created'
        ''');
        devB = _DeviceEnv(
          appDb: dbBBaru,
          clock: () => DateTime(2026, 12, 12, 9, 30),
        );
        await pairAandB();
        await syncBothWays();

        // Piutang lama tetap ada, tanpa tiket beracun baru dari arsip applied.
        final piutangB = await devB.keuanganRepo.getPiutangDetail(
          piutang.piutang.id,
        );
        expect(piutangB, isNotNull);
        expect(piutangB!.piutang.sisaPiutang, 100000);
        expect(piutangB.riwayat, hasLength(0));
        final tiketArsip = (await devB.appDb.db.query(
          'sync_konflik',
          where: "tipe_konflik = 'jurnal_beracun' AND status = 'terbuka'",
        )).where((r) =>
            (jsonDecode(r['detail_json'] as String? ?? '{}') as Map)['transaksi_id'] ==
            trx.transaksi.id);
        expect(tiketArsip, isEmpty,
            reason: 'arsip applied tidak boleh memicu tiket palsu');

        // Jurnal sebelum pembayaran: hanya jurnal penjualan/piutang, tanpa pelunasan.
        final jurnalSebelum = await devB.appDb.db.query(
          'jurnal',
          where: 'tipe_sumber = ?',
          whereArgs: ['pelunasan_piutang'],
        );
        expect(jurnalSebelum, hasLength(0));

        // A membayar pelunasan Rp100.000, B menarik event pembayaran.
        await devA.keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-12',
          nominal: 100000,
          metode: MetodeBayar.tunai,
          nomorReferensi: 'BUKTI-AR-SAH',
        );
        await syncBothWays();
        await syncBothWays();

        // Hanya jurnal pelunasan sah yang muncul, menutup utang penuh.
        final jurnalSesudah = await devB.appDb.db.query(
          'jurnal',
          where: 'tipe_sumber = ?',
          whereArgs: ['pelunasan_piutang'],
        );
        expect(jurnalSesudah, hasLength(1));
        var kasDebit = 0;
        var piutangKredit = 0;
        for (final j in jurnalSesudah) {
          final baris = await devB.appDb.db.query(
            'jurnal_baris',
            where: 'jurnal_id = ?',
            whereArgs: [j['id']],
          );
          for (final b in baris) {
            final akun = (await devB.appDb.db.query(
              'akun',
              where: 'id = ?',
              whereArgs: [b['akun_id']],
            )).single;
            if (akun['kode'] == AkunKode.kas) {
              kasDebit += b['debit'] as int? ?? 0;
            } else if (akun['kode'] == AkunKode.piutang) {
              piutangKredit += b['kredit'] as int? ?? 0;
            }
          }
        }
        expect(kasDebit, 100000, reason: 'kas masuk sesuai pelunasan sah');
        expect(piutangKredit, 100000, reason: 'piutang terkredit penuh');

        // Piutang lunas di kedua perangkat, tanpa tiket beracun terbuka.
        for (final env in <_DeviceEnv>[devA, devB]) {
          final p = await env.keuanganRepo.getPiutangDetail(piutang.piutang.id);
          expect(p!.piutang.status, StatusPiutang.lunas);
          expect(p.piutang.sisaPiutang, 0);
          expect(p.riwayat, hasLength(1));
          final temuan = await env.syncRepo.listConflicts();
          final tiket = temuan
              .where((k) =>
                  k.tipeKonflik == TipeKonflikSync.jurnalBeracun &&
                  k.status == StatusKonflikSync.terbuka)
              .toList();
          expect(tiket, hasLength(0),
              reason: 'tidak ada jurnal palsu dari arsip applied');
        }
      },
    );

    test('Member, poin, absensi, dan jadwal sampai di perangkat B', () async {
      final apjA = await devA.penggunaRepo.buatPengguna(
        nama: 'Apt. SDM Sync',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-SDM-SYNC',
        pinIterationsOverride: PinHasher.minIterations,
      );
      await pairAandB();
      await syncBothWays();

      final memberRepoA = MemberRepository(devA.appDb, clock: () => DateTime(2026, 12, 12, 9, 5));
      final member = await memberRepoA.simpanMember(
        nama: 'Member Sync',
        telepon: '08123456789',
        aktorId: apjA.id,
      );
      await memberRepoA.catatEarn(
        memberId: member.id,
        poin: 25,
        rujukanTransaksiId: 'trx-sync-1',
        aktorId: apjA.id,
      );

      final absensiRepoA = AbsensiRepository(devA.appDb, clock: () => DateTime(2026, 12, 12, 9, 6));
      await absensiRepoA.catatMasuk(
        petugasId: apjA.id,
        tanggal: '2026-12-12',
        shiftId: 'pagi',
        aktorId: apjA.id,
      );

      final jadwalRepoA = JadwalShiftRepository(devA.appDb, clock: () => DateTime(2026, 12, 12, 9, 7));
      await jadwalRepoA.simpanJadwal(
        tanggal: '2026-12-13',
        shiftId: 'siang',
        petugasId: apjA.id,
        aktorId: apjA.id,
      );

      final targetRepoA = TargetPenjualanRepository(devA.appDb, clock: () => DateTime(2026, 12, 12, 9, 8));
      await targetRepoA.setTarget(
        periode: '2026-12',
        sasaran: SasaranTargetPenjualan.toko,
        aktorId: apjA.id,
        nominal: 1500000,
      );

      await syncBothWays();

      final memberRepoB = MemberRepository(devB.appDb);
      final membersB = await memberRepoB.listMember();
      expect(membersB, hasLength(1));
      expect(membersB.first.member.nama, 'Member Sync');
      expect(membersB.first.saldoPoin, 25);

      final absensiB = await devB.appDb.db.query('absensi');
      expect(absensiB, hasLength(1));
      expect(absensiB.first['shift_id'], 'pagi');

      final jadwalB = await devB.appDb.db.query('jadwal_shift');
      expect(jadwalB, hasLength(1));
      expect(jadwalB.first['tanggal'], '2026-12-13');

      final targetB = await TargetPenjualanRepository(devB.appDb)
          .listTarget('2026-12');
      expect(targetB, hasLength(1));
      expect(targetB.first.nominal, 1500000);

      // Putaran sync tambahan tidak menggandakan poin atau baris.
      await syncBothWays();
      await syncBothWays();
      expect(
        (await memberRepoB.listMember()).first.saldoPoin,
        25,
      );
      expect(await devB.appDb.db.query('absensi'), hasLength(1));
      expect(await devB.appDb.db.query('jadwal_shift'), hasLength(1));
    });
  });

  grupV019();
}

/// grup v0.19.0: 3+ perangkat (2 HP kasir A/B + pendamping C = simulasi
/// Windows), auto-sync berkala, dan jual barengan batch sama.
void grupV019() {
  group('v0.19.0 — Multi-perangkat 3 perangkat, auto-sync, jual barengan', () {
  late _LocalSyncTestServer server;
  late _DeviceEnv devA;
  late _DeviceEnv devB;
  late _DeviceEnv devC;
  late DateTime clockA;
  late DateTime clockB;
  late DateTime clockC;

  Future<void> pairAandBandC() async {
    await devA.syncRepo.bootstrapAsPrimary(
      serverUrl: server.baseUrl,
      bootstrapSecret: server.bootstrapSecret,
      deviceName: 'HP Kasir 1',
    );
    final stateA = await devA.syncRepo.getSyncState();
    devA.deviceCode = stateA.deviceCode;
    devA.deviceId = stateA.deviceId;
    final codeB = await devA.syncRepo.createPairingCode();
    final stateB = await devB.syncRepo.claimAsCompanion(
      serverUrl: server.baseUrl,
      pairingCode: codeB.pairingCode,
      deviceName: 'HP Kasir 2',
    );
    devB.deviceCode = stateB.deviceCode;
    devB.deviceId = stateB.deviceId;
    final codeC = await devA.syncRepo.createPairingCode();
    final stateC = await devC.syncRepo.claimAsCompanion(
      serverUrl: server.baseUrl,
      pairingCode: codeC.pairingCode,
      deviceName: 'Pendamping Windows',
    );
    devC.deviceCode = stateC.deviceCode;
    devC.deviceId = stateC.deviceId;
  }

  Future<void> syncAllDevices() async {
    await devA.syncRepo.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await devB.syncRepo.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await devC.syncRepo.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await devA.syncRepo.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await devB.syncRepo.syncNow();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await devC.syncRepo.syncNow();
  }

  setUp(() async {
    clockA = DateTime(2026, 12, 20, 8, 0);
    clockB = DateTime(2026, 12, 20, 8, 1);
    clockC = DateTime(2026, 12, 20, 8, 2);
    server = _LocalSyncTestServer();
    await server.start();
    devA = _DeviceEnv(
      appDb: await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      ),
      clock: () => clockA,
    );
    devB = _DeviceEnv(
      appDb: await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      ),
      clock: () => clockB,
    );
    devC = _DeviceEnv(
      appDb: await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      ),
      clock: () => clockC,
    );
  });

  tearDown(() async {
    await devA.close();
    await devB.close();
    await devC.close();
    await server.stop();
  });

  test('Semua event dari 3 perangkat sampai, idempoten, server_seq konsisten',
      () async {
    await pairAandBandC();
    const obat = Obat(
      id: 'obat-v019', kodeSku: 'SKU-V019', namaObat: 'Obat Uji 3 Perangkat',
      golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
      wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
      hargaJualDasar: 1000, hargaBeliReferensi: 800,
      createdAt: '2026-12-01T10:00:00Z', updatedAt: '2026-12-01T10:00:00Z',
    );
    const satuan = SatuanObat(
      id: 'v019-tablet', obatId: 'obat-v019', namaSatuan: 'Tablet',
      faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 1000,
      isSatuanJualDefault: true,
    );
    await devA.obatRepo.saveObat(obat: obat, satuanList: const [satuan]);

    // Setiap perangkat menulis data berbeda lewat jalur normal masing-masing.
    final apjC = await devC.penggunaRepo.buatPengguna(
      nama: 'APJ Pendamping C', peran: PeranPengguna.apj, pin: '123456',
      nomorSipa: 'SIPA-C-V019',
      pinIterationsOverride: PinHasher.minIterations,
    );
    final memberC = await MemberRepository(
      devC.appDb, clock: () => clockC,
    ).simpanMember(
      nama: 'Member dari C', telepon: '08111111111',
      aktorId: apjC.id,
    );

    await syncAllDevices();

    // Obat dari A sampai di B dan C; member dari C sampai di A dan B.
    expect(
      (await devB.obatRepo.listObatSummaries(
        hariIni: clockB, query: 'Obat Uji 3 Perangkat',
      ))
          .items,
      hasLength(1),
    );
    expect(
      (await devC.obatRepo.listObatSummaries(
        hariIni: clockC, query: 'Obat Uji 3 Perangkat',
      ))
          .items,
      hasLength(1),
    );
    final memberRepoB = MemberRepository(devB.appDb, clock: () => clockB);
    final memberRepoA = MemberRepository(devA.appDb, clock: () => clockA);
    final memberA = (await memberRepoA.listMember(hanyaAktif: false)).firstOrNull;
    final memberB = (await memberRepoB.listMember(hanyaAktif: false)).firstOrNull;


    expect(memberA, isNotNull, reason: 'member dari C harus sampai di A');
    expect(memberB, isNotNull, reason: 'member dari C harus sampai di B');
    expect(memberA!.member.id, memberC.id);
    expect(memberB!.member.id, memberC.id);

    // Idempoten: sync berulang tidak menambah baris.
    await syncAllDevices();
    await syncAllDevices();
    expect(await memberRepoA.listMember(hanyaAktif: false), hasLength(1));
    expect(await devB.appDb.db.query('obat'), hasLength(1));

    // server_seq di semua perangkat konsisten dengan server.
    final stateA = await devA.syncRepo.getSyncState();
    final stateB = await devB.syncRepo.getSyncState();
    final stateC = await devC.syncRepo.getSyncState();
    expect(stateA.lastPulledSeq, server._events.length);
    expect(stateB.lastPulledSeq, server._events.length);
    expect(stateC.lastPulledSeq, server._events.length);
    expect(server._eventSeqById.values, everyElement(lessThanOrEqualTo(
      server._events.length,
    )));
  });

  test('Jual barengan batch sama dari 2 HP: online dan offline', () async {
    await pairAandBandC();
    const obat = Obat(
      id: 'obat-bareng', kodeSku: 'SKU-BARENG', namaObat: 'Obat Bareng',
      golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
      wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
      hargaJualDasar: 2000, hargaBeliReferensi: 1500,
      createdAt: '2026-12-01T10:00:00Z', updatedAt: '2026-12-01T10:00:00Z',
    );
    const satuan = SatuanObat(
      id: 'bareng-tablet', obatId: 'obat-bareng', namaSatuan: 'Tablet',
      faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 2000,
      isSatuanJualDefault: true,
    );
    await devA.obatRepo.saveObat(obat: obat, satuanList: const [satuan]);
    await devA.stokRepo.catatStokMasuk(
      obatId: obat.id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'BATCH-BARENG',
      tanggalEdInput: '12/2027',
      satuan: satuan,
      qtyInput: 10,
      hargaBeliSatuanInput: 1500,
    );

    // Stok awal sampai ke B dan C.
    await syncAllDevices();
    final saldoB = await devB.stokRepo.listBatchSummaries(obat.id);
    final saldoC = await devC.stokRepo.listBatchSummaries(obat.id);
    expect(saldoB.single.saldoAktif, 10);
    expect(saldoC.single.saldoAktif, 10);

    // Mode online: dua HP menjual batch sama bersamaan.
    Future<TransaksiDetail> jual(_DeviceEnv perangkat, {int qty = 3}) =>
        perangkat.trxRepo.simpanPenjualan(
          items: [
            CartItemRequest(obat: obat, satuan: satuan, qtyInput: qty),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 2000 * qty,
        );

    final jualA = jual(devA);
    final jualB = jual(devB);
    await Future.wait([jualA, jualB]);

    // Stok lokal masing-masing berkurang 3, tidak minus.
    expect((await devA.stokRepo.listBatchSummaries(obat.id)).single.saldoAktif,
        7);
    expect((await devB.stokRepo.listBatchSummaries(obat.id)).single.saldoAktif,
        7);

    await syncAllDevices();

    // Setelah sync: stok akhir = 10 - 2 penjualan = 4 di KETIGA perangkat,
    // tanpa duplikat nota atau mutasi.
    for (final dev in [devA, devB, devC]) {
      final saldo = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
      expect(saldo.saldoAktif, 4, reason: 'stok di perangkat uji');
      expect(
        await dev.appDb.db.query('transaksi'),
        hasLength(2),
        reason: 'nota dari A dan B di perangkat uji',
      );
      final mutasi = await dev.appDb.db.query(
        'mutasi_stok',
        where: 'jenis_mutasi = ?',
        whereArgs: [JenisMutasi.penjualanDispensing.dbValue],
      );
      expect(mutasi, hasLength(2),
          reason: '2 mutasi penjualan di perangkat ketiga');
    }

    // Mode offline: B dan C menjual batch sama tanpa server (server tetap
    // jalan, cukup tidak memanggil sync sampai kedua penjualan selesai).

    final jualB2 = jual(devB, qty: 2);
    final jualC2 = jual(devC, qty: 2);
    await Future.wait([jualB2, jualC2]);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Stok offline masing-masing berkurang dari stok yang diketahui (4).
    expect((await devB.stokRepo.listBatchSummaries(obat.id)).single.saldoAktif,
        2);
    expect((await devC.stokRepo.listBatchSummaries(obat.id)).single.saldoAktif,
        2);

    await syncAllDevices();

    // Setelah sync offline: stok = 4 - 2 - 2 = 0 di ketiganya, tanpa minus.
    for (final dev in [devA, devB, devC]) {
      final saldo = (await dev.stokRepo.listBatchSummaries(obat.id)).single;
      expect(saldo.saldoAktif, 0,
          reason: 'stok akhir offline di perangkat ketiga');
      expect(
        await dev.appDb.db.query('transaksi'),
        hasLength(4),
        reason: '4 nota total di perangkat ketiga',
      );
      final mutasi = await dev.appDb.db.query(
        'mutasi_stok',
        where: 'jenis_mutasi = ?',
        whereArgs: [JenisMutasi.penjualanDispensing.dbValue],
      );
      expect(mutasi, hasLength(4),
          reason: '4 mutasi penjualan di perangkat ketiga');
      expect(saldo.ditahanRekonsiliasi, isFalse,
          reason: 'stok tidak minus, tidak ditahan rekonsiliasi');
    }
  });

  test('Auto-sync: timer 45 detik dan pemicu pasca-penjualan', () async {
    final jamAuto = DateTime(2026, 12, 20, 9, 0);
    final devAuto = _DeviceEnv(
      appDb: await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      ),
      clock: () => jamAuto,
    );
    addTearDown(devAuto.close);
    await devAuto.syncRepo.bootstrapAsPrimary(
      serverUrl: server.baseUrl,
      bootstrapSecret: server.bootstrapSecret,
      deviceName: 'HP Auto',
    );
    final autoSync = AutoSyncCoordinator(
      syncRepository: devAuto.syncRepo,
      transaksiRepository: devAuto.trxRepo,
      interval: const Duration(milliseconds: 50),
    );
    autoSync.start();
    addTearDown(autoSync.dispose);

    // Timer periodik jalan meski tanpa transaksi.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final state = await devAuto.syncRepo.getSyncState();
    expect(state.lastSyncAt, isNotNull);

    // Pemicu pasca-penjualan: transaksi tersimpan lalu event terkirim.
    const obat = Obat(
      id: 'obat-auto', kodeSku: 'SKU-AUTO', namaObat: 'Obat Auto Sync',
      golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
      wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
      hargaJualDasar: 500, hargaBeliReferensi: 400,
      createdAt: '2026-12-01T10:00:00Z', updatedAt: '2026-12-01T10:00:00Z',
    );
    const satuan = SatuanObat(
      id: 'auto-tablet', obatId: 'obat-auto', namaSatuan: 'Tablet',
      faktorKeDasar: 1, isSatuanDasar: true, hargaJual: 500,
      isSatuanJualDefault: true,
    );
    await devAuto.obatRepo.saveObat(obat: obat, satuanList: const [satuan]);
    await devAuto.stokRepo.catatStokMasuk(
      obatId: obat.id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'BATCH-AUTO',
      tanggalEdInput: '12/2027',
      satuan: satuan,
      qtyInput: 5,
      hargaBeliSatuanInput: 400,
    );
    await devAuto.trxRepo.simpanPenjualan(
      items: [
        const CartItemRequest(obat: obat, satuan: satuan, qtyInput: 1),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 500,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // Penjualan di-push ke server oleh pemicu pasca-transaksi.
    expect(server._events.any((e) => e['event_type'] == 'transaksi_created'), isTrue);
  });
  });
}

class FakeClock {
  FakeClock(this.now);
  final DateTime Function() now;
}
