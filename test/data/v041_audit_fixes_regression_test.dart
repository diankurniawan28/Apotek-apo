import 'dart:async';
import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/hlc_clock.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Env {
  _Env({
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
  }

  final AppDatabase appDb;
  final DateTime Function() clock;
  final ObatRepository obatRepo;
  final StokRepository stokRepo;
  final PengaturanRepository pengaturanRepo;
  final SupplierRepository supplierRepo;
  final PembelianRepository pembelianRepo;
  final SyncRepository syncRepo;
  late final TransaksiRepository trxRepo;
  late final StokOpnameRepository soRepo;

  Future<void> close() => appDb.close();
}

class _InMemorySyncHub {
  final List<Map<String, Object?>> _events = <Map<String, Object?>>[];
  final Map<String, int> _eventSeqById = <String, int>{};
  final Map<String, String> _pairingCodes = <String, String>{};
  int _nextDeviceIdx = 1;
  int _nextToken = 1;

  _HubClient createClient() => _HubClient(this);

  SyncPairingResult bootstrap({
    required String deviceId,
  }) {
    return SyncPairingResult(
      deviceId: deviceId,
      deviceCode: 'A',
      deviceRole: DeviceRole.utama,
      authToken: 'tok-${_nextToken++}',
    );
  }

  SyncPairingCodeResult createPairingCode() {
    final code = 'PAIR${100 + _pairingCodes.length}';
    _pairingCodes[code] = 'open';
    return SyncPairingCodeResult(
      pairingCode: code,
      expiresAt: '2026-12-07T12:00:00Z',
    );
  }

  SyncPairingResult claimPairingCode({
    required String pairingCode,
    required String deviceId,
  }) {
    final upper = pairingCode.trim().toUpperCase();
    if (_pairingCodes[upper] != 'open') {
      throw const SyncClientException('Kode pairing tidak valid.', statusCode: 400);
    }
    _pairingCodes[upper] = 'used';
    final code = String.fromCharCode(65 + _nextDeviceIdx++);
    return SyncPairingResult(
      deviceId: deviceId,
      deviceCode: code,
      deviceRole: DeviceRole.pendamping,
      authToken: 'tok-${_nextToken++}',
    );
  }

  SyncPushResponse pushEvents(List<Map<String, Object?>> events) {
    final results = <SyncPushItemResult>[];
    for (final ev in events) {
      final id = ev['event_id'] as String;
      if (_eventSeqById.containsKey(id)) {
        results.add(
          SyncPushItemResult(
            eventId: id,
            serverSeq: _eventSeqById[id]!,
            status: 'duplicate',
          ),
        );
      } else {
        final seq = _events.length + 1;
        _eventSeqById[id] = seq;
        _events.add(<String, Object?>{
          'server_seq': seq,
          'event_id': id,
          'source_device_id': ev['source_device_id'],
          'aggregate_type': ev['aggregate_type'],
          'aggregate_id': ev['aggregate_id'],
          'event_type': ev['event_type'],
          'hlc_timestamp': ev['hlc_timestamp'],
          'payload': ev['payload'],
          'created_at': ev['created_at'] ?? '2026-12-07T10:00:00Z',
          'received_at': '2026-12-07T10:00:00Z',
        });
        results.add(
          SyncPushItemResult(
            eventId: id,
            serverSeq: seq,
            status: 'inserted',
          ),
        );
      }
    }
    return SyncPushResponse(
      results: results,
      latestServerSeq: _events.length,
    );
  }

  SyncPullResponse pullEvents({required int sinceSeq, int limit = 100}) {
    final slice = _events
        .where((e) => (e['server_seq'] as int) > sinceSeq)
        .take(limit)
        .map(SyncPullEvent.fromJson)
        .toList();
    final nextSeq = slice.isEmpty ? sinceSeq : slice.last.serverSeq;
    return SyncPullResponse(
      events: slice,
      nextSeq: nextSeq,
      latestServerSeq: _events.length,
      hasMore: nextSeq < _events.length,
    );
  }
}

class _HubClient implements SyncApiClient {
  _HubClient(this.hub);

  final _InMemorySyncHub hub;
  int pushCalls = 0;
  int pullCalls = 0;
  Completer<void>? pushGate;
  Completer<void>? pushEntered;
  bool failNextPull = false;
  int? pullPageLimit;
  int? failOnPullCallNumber;

  @override
  Future<SyncHealthResponse> checkHealth(String serverUrl) async =>
      SyncHealthResponse(status: 'ok', latestServerSeq: hub._events.length);

  @override
  Future<SyncPairingResult> bootstrap({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceId,
    required String deviceName,
  }) async =>
      hub.bootstrap(deviceId: deviceId);

  @override
  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  }) async =>
      hub.createPairingCode();

  @override
  Future<SyncPairingResult> claimPairingCode({
    required String serverUrl,
    required String pairingCode,
    required String deviceId,
    required String deviceName,
  }) async =>
      hub.claimPairingCode(pairingCode: pairingCode, deviceId: deviceId);

  @override
  Future<SyncPushResponse> pushEvents({
    required String serverUrl,
    required String authToken,
    required List<Map<String, Object?>> events,
  }) async {
    pushCalls++;
    if (pushEntered != null && !pushEntered!.isCompleted) {
      pushEntered!.complete();
    }
    if (pushGate != null) {
      await pushGate!.future;
    }
    return hub.pushEvents(events);
  }

  @override
  Future<SyncPullResponse> pullEvents({
    required String serverUrl,
    required String authToken,
    required int sinceSeq,
    int limit = 100,
  }) async {
    pullCalls++;
    if (failNextPull ||
        (failOnPullCallNumber != null && pullCalls == failOnPullCallNumber)) {
      failNextPull = false;
      if (failOnPullCallNumber == pullCalls) {
        failOnPullCallNumber = null;
      }
      throw const SyncClientException('Simulasi gagal pull jaringan.');
    }
    return hub.pullEvents(
      sinceSeq: sinceSeq,
      limit: pullPageLimit ?? limit,
    );
  }

  @override
  Future<List<RegisteredSyncDevice>> listDevices({
    required String serverUrl,
    required String authToken,
  }) async =>
      const <RegisteredSyncDevice>[];

  @override
  Future<void> revokeDevice({
    required String serverUrl,
    required String authToken,
    required String targetDeviceId,
  }) async {}
}

Obat _makeObat({
  required String id,
  required String sku,
  required String nama,
  GolonganObat golongan = GolonganObat.bebas,
  JenisSp jenisSp = JenisSp.reguler,
  int hargaJual = 10000,
  int hargaBeli = 6000,
}) {
  return Obat(
    id: id,
    kodeSku: sku,
    namaObat: nama,
    golonganObat: golongan,
    jenisSp: jenisSp,
    wajibResep: golongan.defaultWajibResep,
    lemariKhususNpp: golongan.isNpp,
    satuanDasar: 'Tablet',
    hargaJualDasar: hargaJual,
    hargaBeliReferensi: hargaBeli,
    createdAt: '2026-12-07T08:00:00Z',
    updatedAt: '2026-12-07T08:00:00Z',
  );
}

SatuanObat _makeSatuan({
  required String id,
  required String obatId,
  int hargaJual = 10000,
  String? barcode,
}) {
  return SatuanObat(
    id: id,
    obatId: obatId,
    namaSatuan: 'Tablet',
    faktorKeDasar: 1,
    isSatuanDasar: true,
    hargaJual: hargaJual,
    barcode: barcode,
    isSatuanJualDefault: true,
    isSatuanBeliDefault: true,
  );
}

Supplier _makeSupplier({
  required String id,
  required String kode,
  required String nama,
}) {
  return Supplier(
    id: id,
    kodeSupplier: kode,
    namaSupplier: nama,
    jenisPemasok: JenisPemasok.pbfResmi,
    noIzinPbf: 'PBF-2026-001',
    createdAt: '2026-12-07T08:00:00Z',
    updatedAt: '2026-12-07T08:00:00Z',
  );
}

Future<void> _pairDevices(_Env utama, _Env pendamping) async {
  await utama.syncRepo.bootstrapAsPrimary(
    serverUrl: 'https://apotek-sync.tailnet.ts.net',
    bootstrapSecret: 'rahasia-uji',
    deviceName: 'HP Utama',
  );
  final pcode = await utama.syncRepo.createPairingCode();
  await pendamping.syncRepo.claimAsCompanion(
    serverUrl: 'https://apotek-sync.tailnet.ts.net',
    pairingCode: pcode.pairingCode,
    deviceName: 'HP Pendamping',
  );
}

void main() {
  sqfliteFfiInit();

  group('Regresi Audit v0.4.1 — F1, F2, F3, F4, B6.2, B6.3 & Carryover #1/#3/#4', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_v041_reg_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('F1: Upgrade v5 -> v6 tanpa outbox lama, enqueueInitialSnapshot + sync ke Pendamping nol error FK & penuh paritas', () async {
      final dbPath = p.join(tempDir.path, 'legacy_v5_f1.db');
      var now = DateTime(2026, 12, 7, 9, 0);
      final oldDb = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 5,
      );
      final oldObatRepo = ObatRepository(oldDb, clock: () => now);
      final oldStokRepo = StokRepository(oldDb, clock: () => now);
      final oldPengaturanRepo = PengaturanRepository(oldDb, clock: () => now);
      final oldTrxRepo = TransaksiRepository(
        oldDb,
        pengaturanRepository: oldPengaturanRepo,
        clock: () => now,
      );

      final obat = _makeObat(id: 'o-f1', sku: 'OBT-F1-01', nama: 'Paracetamol F1');
      final sat = _makeSatuan(id: 's-f1', obatId: obat.id);
      await oldObatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);

      final b1 = await oldStokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-F1-01',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 10,
        hargaBeliSatuanInput: 6000,
      );
      now = now.add(const Duration(minutes: 1));
      await oldTrxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: obat, satuan: sat, qtyInput: 3),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 30000,
      );
      now = now.add(const Duration(minutes: 1));
      await oldStokRepo.catatMutasiBatchSpesifik(
        obatId: obat.id,
        batchId: b1.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: sat,
        qtyInput: 2,
        catatan: 'Kemasan penyok',
      );
      now = now.add(const Duration(minutes: 1));
      await oldStokRepo.catatMutasiBatchSpesifik(
        obatId: obat.id,
        batchId: b1.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: sat,
        qtyInput: 1,
        noDokumenRef: 'BAP-F1-001',
        catatan: 'Dimusnahkan 1 tab',
      );
      await oldDb.close();

      // Upgrade nyata ke v6.
      final hub = _InMemorySyncHub();
      final upgradedDb = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final companionDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      final utama = _Env(
        appDb: upgradedDb,
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: companionDb,
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);
      final queued = await utama.syncRepo.enqueueInitialSnapshot();
      expect(queued, greaterThan(0));

      final pushRes = await utama.syncRepo.syncNow();
      expect(pushRes.pushedCount, greaterThan(0));
      final pullRes = await pendamping.syncRepo.syncNow();
      expect(pullRes.appliedCount, greaterThan(0));
      expect(await pendamping.syncRepo.countOpenConflicts(), 0);

      final compBatches = await pendamping.stokRepo.listBatchSummaries(obat.id);
      expect(compBatches, hasLength(1));
      expect(compBatches.single.saldoAktif, 5);
      expect(compBatches.single.saldoKarantina, 1);
      final compTrx = await pendamping.trxRepo.listTransaksiSummaries();
      expect(compTrx, hasLength(1));
    });

    test('F2: Batch A negatif/held tidak melumpuhkan Batch B pada kasir, FEFO, retur, void, stok masuk, pembelian, dan Stok Opname', () async {
      final hub = _InMemorySyncHub();
      var now = DateTime(2026, 12, 7, 9, 0);
      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);

      final obat = _makeObat(id: 'o-f2', sku: 'OBT-F2-01', nama: 'Ambroxol F2');
      final sat = _makeSatuan(id: 's-f2', obatId: obat.id);
      final supplier = _makeSupplier(id: 'sup-f2', kode: 'SUP-F2', nama: 'PBF F2');
      await utama.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await utama.supplierRepo.saveSupplier(supplier);

      // Batch A (stok 2) -> akan dibuat oversell offline sehingga saldo -2 (held).
      final batchA = await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-F2-NEG',
        tanggalEdInput: '06/2027',
        satuan: sat,
        qtyInput: 2,
        hargaBeliSatuanInput: 6000,
      );
      // Batch B (stok 5) -> batch sehat.
      final batchB = await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-F2-OK',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 5,
        hargaBeliSatuanInput: 6000,
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();

      // Oversell offline di kedua perangkat pada Batch A (ED lebih dekat).
      now = now.add(const Duration(minutes: 1));
      await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      await pendamping.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );

      // Tambahkan penjualan besar pada Batch B sehingga total saldo obat bisa negatif bila perlu,
      // namun Batch A = -2 dan Batch B = 5 -> lalu uji operasi saat Batch A negatif dan obat totalnya bahkan negatif!
      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      await utama.syncRepo.syncNow();

      expect(await utama.syncRepo.countOpenConflicts(), greaterThan(0));
      final summariesAfterOversell = await utama.stokRepo.listBatchSummaries(obat.id);
      final aAfter = summariesAfterOversell.firstWhere((b) => b.batch.id == batchA.batch.id);
      expect(aAfter.saldoAktif, -2);
      expect(await utama.soRepo.countHeldOrNegativeBatches(), 1);

      // 1) Penjualan kasir harus berhasil memotong Batch B tanpa gagal CHECK saldo_akhir_obat >= 0.
      now = now.add(const Duration(minutes: 2));
      final trxB = await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      expect(trxB.items.single.batches.single.batchId, batchB.batch.id);

      // 2) Retur pelanggan pada trxB berhasil tanpa error CHECK.
      now = now.add(const Duration(minutes: 1));
      await utama.trxRepo.catatReturPenjualan(
        transaksiId: trxB.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trxB.items.single.item.id,
            batchId: batchB.batch.id,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Uji retur saat batch lain negatif',
      );

      // 3) Penjualan lain pada Batch B lalu void berhasil.
      now = now.add(const Duration(minutes: 1));
      final trxVoid = await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 1)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
      );
      now = now.add(const Duration(minutes: 1));
      await utama.trxRepo.batalkanTransaksi(
        transaksiId: trxVoid.transaksi.id,
        alasanBatal: 'Void uji F2',
        konfirmasiFisikBelumKeluar: true,
      );

      // 4) Stok masuk saldo awal pada Batch B berhasil.
      now = now.add(const Duration(minutes: 1));
      await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-F2-OK',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 1,
        hargaBeliSatuanInput: 6000,
      );

      // 5) Pembelian PBF posting & reversal pada Batch C baru berhasil walau Batch A negatif.
      now = now.add(const Duration(minutes: 1));
      final draftPbf = await utama.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: await utama.pembelianRepo.generateNextNomorPenerimaan(),
        nomorFaktur: 'FKT-F2-01',
        supplierId: supplier.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: sat,
            nomorBatch: 'B-F2-PBF',
            tanggalEdInput: '12/2029',
            qtyBeliInput: 2,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      final postedPbf = await utama.pembelianRepo.postingPembelian(draftPbf.pembelian.id);
      now = now.add(const Duration(minutes: 1));
      final reversedPbf = await utama.pembelianRepo.batalkanPembelian(
        pembelianId: postedPbf.pembelian.id,
        alasanBatal: 'Uji reversal F2 saat batch lain negatif',
      );
      expect(reversedPbf.pembelian.statusFaktur, StatusFaktur.dibatalkan);

      // 6) Stok Opname: sertakanSaldoNol=true mengecualikan Batch A (negatif/held),
      // mendukung tambahBatchTemuan & finalisasiStokOpname dengan qtyFisikRusakEd > 0 tanpa crash CHECK.
      now = now.add(const Duration(minutes: 1));
      final soDraft = await utama.soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.penuh,
        sertakanSaldoNol: true,
      );
      expect(
        soDraft.items.any((i) => i.batchId == batchA.batch.id),
        isFalse,
      );
      final itemB = soDraft.items.firstWhere((i) => i.batchId == batchB.batch.id);
      await utama.soRepo.updateItemHitung(
        stokOpnameId: soDraft.opname.id,
        itemId: itemB.id,
        qtyFisikLayak: itemB.stokSistemAwal - 1,
        qtyFisikRusakEd: 1,
        alasanSelisih: '1 rusak saat SO',
      );
      await utama.soRepo.tambahBatchTemuan(
        stokOpnameId: soDraft.opname.id,
        obatId: obat.id,
        nomorBatch: 'B-F2-TEMUAN',
        tanggalEdInput: '11/2029',
        qtyFisikLayak: 2,
        alasanSelisih: 'Temuan di rak belakang',
      );
      final soFinal = await utama.soRepo.finalisasiStokOpname(
        stokOpnameId: soDraft.opname.id,
      );
      expect(soFinal.opname.statusOpname, StatusOpname.finalized);
    });

    test('F3: Snapshot kausal penuh (pembelian, saldo awal, karantina, pemusnahan dimusnahkan_lot, SO temuan, rekonsiliasi) ke Pendamping kosong -> 0 tiket konflik palsu & event_id per device_id', () async {
      final hub = _InMemorySyncHub();
      var now = DateTime(2026, 12, 7, 9, 0);
      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      final obat = _makeObat(id: 'o-f3', sku: 'OBT-F3-01', nama: 'Cetirizine F3');
      final sat = _makeSatuan(id: 's-f3', obatId: obat.id);
      final supplier = _makeSupplier(id: 'sup-f3', kode: 'SUP-F3', nama: 'PBF F3');
      await utama.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await utama.supplierRepo.saveSupplier(supplier);

      // 1) Saldo awal -> karantina -> pemusnahan habis -> dimusnahkan_lot.
      final bDestroy = await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-F3-DESTROY',
        tanggalEdInput: '10/2027',
        satuan: sat,
        qtyInput: 3,
        hargaBeliSatuanInput: 6000,
      );
      now = now.add(const Duration(minutes: 1));
      await utama.stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.id,
        batchId: bDestroy.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: sat,
        qtyInput: 3,
        catatan: 'Rusak semua',
      );
      now = now.add(const Duration(minutes: 1));
      await utama.stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.id,
        batchId: bDestroy.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: sat,
        qtyInput: 3,
        noDokumenRef: 'BAP-F3-001',
        catatan: 'Musnah sesuai BAP',
      );
      await utama.stokRepo.ubahStatusLotBatch(
        obatId: obat.id,
        batchId: bDestroy.batch.id,
        statusBaru: StatusBatch.dimusnahkanLot,
      );

      // 2) Pembelian PBF -> jual sebagian -> SO + batch temuan.
      now = now.add(const Duration(minutes: 1));
      final pbfDraft = await utama.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: await utama.pembelianRepo.generateNextNomorPenerimaan(),
        nomorFaktur: 'FKT-F3-01',
        supplierId: supplier.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: sat,
            nomorBatch: 'B-F3-PBF',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 8,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      await utama.pembelianRepo.postingPembelian(pbfDraft.pembelian.id);
      now = now.add(const Duration(minutes: 1));
      await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 3)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 30000,
      );
      now = now.add(const Duration(minutes: 1));
      final soDraft = await utama.soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      await utama.soRepo.tambahBatchTemuan(
        stokOpnameId: soDraft.opname.id,
        obatId: obat.id,
        nomorBatch: 'B-F3-TEMUAN',
        tanggalEdInput: '12/2029',
        qtyFisikLayak: 4,
        alasanSelisih: 'Batch temuan F3',
      );
      await utama.soRepo.finalisasiStokOpname(stokOpnameId: soDraft.opname.id);

      // Kosongkan outbox lama untuk menguji murni jalur enqueueInitialSnapshot() pada Utama.
      await utama.appDb.db.delete('sync_outbox');

      await _pairDevices(utama, pendamping);
      final enqueued = await utama.syncRepo.enqueueInitialSnapshot();
      expect(enqueued, greaterThan(0));

      // Pastikan seluruh event_id snapshot memakai device_id perangkat (tidak global bentrok).
      final utamaState = await utama.syncRepo.getSyncState();
      final outboxRows = await utama.appDb.db.query('sync_outbox');
      expect(
        outboxRows.every(
          (r) => (r['event_id'] as String).contains(utamaState.deviceId),
        ),
        isTrue,
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();

      // Nol tiket konflik (baik terbuka maupun tertutup) di Pendamping!
      final allConflicts = await pendamping.syncRepo.listConflicts();
      expect(allConflicts, isEmpty);

      final compBatches = await pendamping.stokRepo.listBatchSummaries(obat.id);
      final compDestroy = compBatches.firstWhere(
        (b) => b.batch.nomorBatch == 'B-F3-DESTROY',
      );
      expect(compDestroy.batch.statusBatch, StatusBatch.dimusnahkanLot);
      expect(compDestroy.saldoAktif, 0);
      expect(compDestroy.saldoKarantina, 0);
      final compPbf = compBatches.firstWhere(
        (b) => b.batch.nomorBatch == 'B-F3-PBF',
      );
      expect(compPbf.saldoAktif, 5);
      final compTemuan = compBatches.firstWhere(
        (b) => b.batch.nomorBatch == 'B-F3-TEMUAN',
      );
      expect(compTemuan.saldoAktif, 4);
    });

    test('F4: Reversal auto-SP -> re-post nomor_sp sama + tabrakan 6 nomor dokumen UNIQUE offline tersinkron bersih tanpa crash FK', () async {
      final hub = _InMemorySyncHub();
      var now = DateTime(2026, 12, 7, 10, 0);
      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);

      final obat = _makeObat(id: 'o-f4', sku: 'OBT-F4-01', nama: 'Vitamin B F4');
      final sat = _makeSatuan(id: 's-f4', obatId: obat.id);
      final supplier = _makeSupplier(id: 'sup-f4', kode: 'SUP-F4', nama: 'PBF F4');
      await utama.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await utama.supplierRepo.saveSupplier(supplier);
      await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-F4-BASE',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 20,
        hargaBeliSatuanInput: 6000,
      );
      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();

      // Bagian 1: Auto-SP pembelian post -> reverse -> re-post memakai nomor_sp yang sama.
      final p1Draft = await utama.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: 'PB-A-20261207-0001',
        nomorFaktur: 'FKT-F4-AUTO-1',
        supplierId: supplier.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: sat,
            nomorBatch: 'B-F4-AUTO-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 4,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      final p1Posted = await utama.pembelianRepo.postingPembelian(p1Draft.pembelian.id);
      final autoSpId = p1Posted.pembelian.suratPesananId!;
      final autoSpBefore = await utama.pembelianRepo.getSuratPesananDetail(autoSpId);
      final reusedNomorSp = autoSpBefore!.suratPesanan.nomorSp;

      now = now.add(const Duration(minutes: 1));
      await utama.pembelianRepo.batalkanPembelian(
        pembelianId: p1Posted.pembelian.id,
        alasanBatal: 'Batal lalu pakai ulang nomor SP',
      );
      // Buat SP baru memakai nomor_sp yang dilepas.
      now = now.add(const Duration(minutes: 1));
      final spReuse = await utama.pembelianRepo.saveDraftSuratPesanan(
        nomorSp: reusedNomorSp,
        jenisSp: JenisSp.reguler,
        supplierId: supplier.id,
        tanggalSpInput: '2026-12-07',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(obat: obat, satuan: sat, qtyPesanInput: 4),
        ],
      );
      await utama.pembelianRepo.kirimSuratPesanan(
        spReuse.suratPesanan.id,
        namaApoteker: 'apt. Uji',
        nomorSipa: 'SIPA-UJI-01',
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      final spListComp = await pendamping.pembelianRepo.listSuratPesanan();
      expect(spListComp.length, greaterThanOrEqualTo(2));

      // Bagian 2: Simulasikan tabrakan 6 nomor dokumen UNIQUE antara 2 perangkat offline.
      // Paksa device_code keduanya sementara sama agar generator memproduksi nomor persis sama!
      await pendamping.appDb.db.update(
        'sync_state',
        <String, Object?>{'device_code': 'A'},
        where: "id = 'default'",
      );

      now = now.add(const Duration(minutes: 2));
      // 1) nomor_nota + 2) nomor_retur
      final trxU = await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      final trxP = await pendamping.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      expect(trxU.transaksi.nomorNota, trxP.transaksi.nomorNota);

      await utama.trxRepo.catatReturPenjualan(
        transaksiId: trxU.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trxU.items.single.item.id,
            batchId: trxU.items.single.batches.single.batchId,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Retur U',
      );
      await pendamping.trxRepo.catatReturPenjualan(
        transaksiId: trxP.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trxP.items.single.item.id,
            batchId: trxP.items.single.batches.single.batchId,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Retur P',
      );

      // 3) nomor_sp + 4) nomor_penerimaan
      const sharedSpNo = 'SP-REG-A-20261207-0099';
      final spU = await utama.pembelianRepo.saveDraftSuratPesanan(
        nomorSp: sharedSpNo,
        jenisSp: JenisSp.reguler,
        supplierId: supplier.id,
        tanggalSpInput: '2026-12-07',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(obat: obat, satuan: sat, qtyPesanInput: 2),
        ],
      );
      await utama.pembelianRepo.kirimSuratPesanan(
        spU.suratPesanan.id,
        namaApoteker: 'apt. Uji',
        nomorSipa: 'SIPA-UJI-01',
      );
      final spP = await pendamping.pembelianRepo.saveDraftSuratPesanan(
        nomorSp: sharedSpNo,
        jenisSp: JenisSp.reguler,
        supplierId: supplier.id,
        tanggalSpInput: '2026-12-07',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(obat: obat, satuan: sat, qtyPesanInput: 2),
        ],
      );
      await pendamping.pembelianRepo.kirimSuratPesanan(
        spP.suratPesanan.id,
        namaApoteker: 'apt. Uji',
        nomorSipa: 'SIPA-UJI-01',
      );

      const sharedPbNo = 'PB-A-20261207-0099';
      final pbU = await utama.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: sharedPbNo,
        nomorFaktur: 'FKT-COL-U',
        supplierId: supplier.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: sat,
            nomorBatch: 'B-COL-U',
            tanggalEdInput: '12/2029',
            qtyBeliInput: 2,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      await utama.pembelianRepo.postingPembelian(pbU.pembelian.id);
      final pbP = await pendamping.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: sharedPbNo,
        nomorFaktur: 'FKT-COL-P',
        supplierId: supplier.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat,
            satuan: sat,
            nomorBatch: 'B-COL-P',
            tanggalEdInput: '12/2029',
            qtyBeliInput: 2,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      await pendamping.pembelianRepo.postingPembelian(pbP.pembelian.id);

      // 5) nomor_ba (cancelled SO collision)
      final soU = await utama.soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      final soP = await pendamping.soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
      await pendamping.appDb.db.update(
        'stok_opname',
        <String, Object?>{'nomor_ba': soU.opname.nomorBa},
        where: 'id = ?',
        whereArgs: <Object?>[soP.opname.id],
      );
      await utama.soRepo.batalkanDraftOpname(soU.opname.id);
      await pendamping.soRepo.batalkanDraftOpname(soP.opname.id);

      // 6) nomor_rekonsiliasi collision (inject 2 konflik selesai dengan nomor_rekonsiliasi sama)
      await utama.appDb.db.insert('sync_konflik', <String, Object?>{
        'id': 'k-rec-u',
        'nomor_rekonsiliasi': 'REC-A-20261207-0077',
        'tipe_konflik': TipeKonflikSync.konflikAtributObat.dbValue,
        'tingkat': TingkatKonflikSync.sedang.dbValue,
        'status': StatusKonflikSync.selesai.dbValue,
        'is_obat_terkendali': 0,
        'ringkasan': 'Konflik U',
        'created_at': '2026-12-07T10:00:00Z',
      });
      await pendamping.appDb.db.insert('sync_konflik', <String, Object?>{
        'id': 'k-rec-p',
        'tipe_konflik': TipeKonflikSync.konflikAtributObat.dbValue,
        'tingkat': TingkatKonflikSync.sedang.dbValue,
        'status': StatusKonflikSync.terbuka.dbValue,
        'is_obat_terkendali': 0,
        'ringkasan': 'Konflik P',
        'created_at': '2026-12-07T10:00:00Z',
      });
      // Simulasikan event rekonsiliasi_sync_selesai dengan nomor_rekonsiliasi bentrok ke hub.
      hub.pushEvents(<Map<String, Object?>>[
        <String, Object?>{
          'event_id': 'ev-rec-col-1',
          'source_device_id': (await pendamping.syncRepo.getSyncState()).deviceId,
          'aggregate_type': 'sync_konflik',
          'aggregate_id': 'k-rec-p',
          'event_type': 'rekonsiliasi_sync_selesai',
          'hlc_timestamp': '1796638000000-0001-B',
          'payload': <String, Object?>{
            'konflik': <String, Object?>{
              'id': 'k-rec-p',
              'nomor_rekonsiliasi': 'REC-A-20261207-0077',
              'tipe_konflik': TipeKonflikSync.konflikAtributObat.dbValue,
              'tingkat': TingkatKonflikSync.sedang.dbValue,
              'status': StatusKonflikSync.selesai.dbValue,
              'is_obat_terkendali': 0,
              'ringkasan': 'Konflik P selesai',
              'created_at': '2026-12-07T10:00:00Z',
            },
          },
        },
      ]);

      // Kembalikan device_code pendamping ke 'B' lalu sinkronisasi 2 arah.
      await pendamping.appDb.db.update(
        'sync_state',
        <String, Object?>{'device_code': 'B'},
        where: "id = 'default'",
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      await utama.syncRepo.syncNow();

      // Semua transaksi, retur, SP, pembelian, SO batal, dan konflik rekonsiliasi tersimpan tanpa crash!
      expect((await utama.trxRepo.listTransaksiSummaries()).length, 2);
      expect((await pendamping.trxRepo.listTransaksiSummaries()).length, 2);
      final konflikUtama = await utama.syncRepo.listConflicts();
      expect(
        konflikUtama.where((c) => c.tipeKonflik == TipeKonflikSync.konflikKodeUnik).length,
        greaterThanOrEqualTo(5),
      );
    });

    test('B6.2 & B6.3: Kunci Pendamping pada 6 endpoint terkendali, audit unlock sync, karantina reconcile, supplier reactivate, hapus barcode, guard dimusnahkan_lot, stale obat_upserted, HLC lokal', () async {
      final hub = _InMemorySyncHub();
      var now = DateTime.utc(2026, 12, 7, 11, 0);
      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);

      final obatOot = _makeObat(
        id: 'o-oot-b6',
        sku: 'OBT-OOT-01',
        nama: 'Tramadol Uji',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.oot,
      );
      final satOot = _makeSatuan(
        id: 's-oot-b6',
        obatId: obatOot.id,
        barcode: '8990001112223',
      );
      final supplier = _makeSupplier(id: 'sup-b6', kode: 'SUP-B6', nama: 'PBF B6');
      await utama.obatRepo.saveObat(obat: obatOot, satuanList: <SatuanObat>[satOot]);
      await utama.supplierRepo.saveSupplier(supplier);
      final bOot = await utama.stokRepo.catatStokMasuk(
        obatId: obatOot.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-OOT-01',
        tanggalEdInput: '12/2028',
        satuan: satOot,
        qtyInput: 10,
        hargaBeliSatuanInput: 6000,
      );
      await utama.stokRepo.catatMutasiBatchSpesifik(
        obatId: obatOot.id,
        batchId: bOot.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: satOot,
        qtyInput: 2,
        catatan: 'Karantina awal',
      );

      // Siapkan SP OOT resmi dan faktur PBF OOT di Utama untuk menguji blokir di Pendamping.
      final spOotDraft = await utama.pembelianRepo.saveDraftSuratPesanan(
        nomorSp: await utama.pembelianRepo.generateNextNomorSp(JenisSp.oot),
        jenisSp: JenisSp.oot,
        supplierId: supplier.id,
        tanggalSpInput: '2026-12-07',
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-B6-01',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(obat: obatOot, satuan: satOot, qtyPesanInput: 10),
        ],
      );
      await utama.pembelianRepo.kirimSuratPesanan(
        spOotDraft.suratPesanan.id,
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-B6-01',
      );
      final pbfOotDraft = await utama.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: await utama.pembelianRepo.generateNextNomorPenerimaan(),
        nomorFaktur: 'FKT-OOT-01',
        supplierId: supplier.id,
        suratPesananId: spOotDraft.suratPesanan.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        namaApotekerVerifikasi: 'apt. Dian',
        nomorSipaVerifikasi: 'SIPA-B6-01',
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obatOot,
            satuan: satOot,
            nomorBatch: 'B-OOT-PBF',
            tanggalEdInput: '12/2029',
            qtyBeliInput: 5,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      final pbfOotPosted = await utama.pembelianRepo.postingPembelian(pbfOotDraft.pembelian.id);

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();

      // B6.2: Pendamping terkunci -> ditolak pada seluruh 6 endpoint.
      // 1) catatStokMasuk
      await expectLater(
        pendamping.stokRepo.catatStokMasuk(
          obatId: obatOot.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-BLOCK',
          tanggalEdInput: '12/2028',
          satuan: satOot,
          qtyInput: 1,
          hargaBeliSatuanInput: 6000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      // 2) catatMutasiBatchSpesifik (pemusnahan)
      await expectLater(
        pendamping.stokRepo.catatMutasiBatchSpesifik(
          obatId: obatOot.id,
          batchId: bOot.batch.id,
          jenisMutasi: JenisMutasi.pemusnahan,
          satuan: satOot,
          qtyInput: 1,
          noDokumenRef: 'BAP-BLK',
          catatan: 'Harus ditolak',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      // 3) ubahStatusLotBatch
      await expectLater(
        pendamping.stokRepo.ubahStatusLotBatch(
          obatId: obatOot.id,
          batchId: bOot.batch.id,
          statusBaru: StatusBatch.karantinaLot,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      // 4) postingPembelian
      final draftCompOot = await pendamping.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: await pendamping.pembelianRepo.generateNextNomorPenerimaan(),
        nomorFaktur: 'FKT-COMP-OOT',
        supplierId: supplier.id,
        suratPesananId: spOotDraft.suratPesanan.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        namaApotekerVerifikasi: 'apt. Dian',
        nomorSipaVerifikasi: 'SIPA-B6-01',
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obatOot,
            satuan: satOot,
            nomorBatch: 'B-COMP-OOT',
            tanggalEdInput: '12/2029',
            qtyBeliInput: 2,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      await expectLater(
        pendamping.pembelianRepo.postingPembelian(draftCompOot.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );
      // 5) batalkanPembelian
      await expectLater(
        pendamping.pembelianRepo.batalkanPembelian(
          pembelianId: pbfOotPosted.pembelian.id,
          alasanBatal: 'Coba batal dari pendamping',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      // 6) selesaikanRekonsiliasiStok (ditolak di Pendamping walaupun nanti dibuka kunci!)
      const konflikId = 'k-b6-reconcile';
      await pendamping.appDb.db.insert('sync_konflik', <String, Object?>{
        'id': konflikId,
        'tipe_konflik': TipeKonflikSync.stokNegatifGabungan.dbValue,
        'tingkat': TingkatKonflikSync.kritisTerkendali.dbValue,
        'status': StatusKonflikSync.terbuka.dbValue,
        'obat_id': obatOot.id,
        'batch_id': bOot.batch.id,
        'is_obat_terkendali': 1,
        'ringkasan': 'Uji rekonsiliasi B6',
        'created_at': '2026-12-07T11:00:00Z',
      });
      await expectLater(
        pendamping.syncRepo.selesaikanRekonsiliasiStok(
          konflikId: konflikId,
          qtyFisikAktual: 8,
          kategoriTemuan: KategoriTemuanSync.selisihAdministratifSync,
          alasanRekonsiliasi: 'Harus ditolak di pendamping',
          hasilInvestigasi: 'Investigasi',
          namaApoteker: 'apt. Dian',
          nomorSipa: 'SIPA-01',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // B6.2: Buka-kunci APJ di Pendamping menyinkronkan audit log ke Utama.
      await pendamping.syncRepo.setBatasiTerkendaliUtama(
        batasi: false,
        namaApoteker: 'apt. Dian, S.Farm',
        nomorSipa: 'SIPA-B6-01',
        alasan: 'Darurat shift malam',
      );
      await pendamping.syncRepo.syncNow();
      await utama.syncRepo.syncNow();
      final logsUtama = await utama.syncRepo.listAuditLogs(limit: 20);
      expect(
        logsUtama.any((l) => l.aksi == 'buka_kunci_terkendali_pendamping'),
        isTrue,
      );

      // B6.3: Rekonsiliasi stok di Utama dengan qtyKarantinaAktual sync kedua mutasi ke Pendamping.
      await utama.appDb.db.insert('sync_konflik', <String, Object?>{
        'id': konflikId,
        'tipe_konflik': TipeKonflikSync.stokNegatifGabungan.dbValue,
        'tingkat': TingkatKonflikSync.kritisTerkendali.dbValue,
        'status': StatusKonflikSync.terbuka.dbValue,
        'obat_id': obatOot.id,
        'batch_id': bOot.batch.id,
        'is_obat_terkendali': 1,
        'ringkasan': 'Uji rekonsiliasi B6 aktif + karantina',
        'created_at': '2026-12-07T11:00:00Z',
      });
      await utama.syncRepo.selesaikanRekonsiliasiStok(
        konflikId: konflikId,
        qtyFisikAktual: 7,
        qtyKarantinaAktual: 4,
        kategoriTemuan: KategoriTemuanSync.selisihAdministratifSync,
        alasanRekonsiliasi: 'Koreksi aktif dan karantina',
        hasilInvestigasi: 'Hitung fisik ulang',
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-B6-01',
      );
      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      final compB = (await pendamping.stokRepo.listBatchSummaries(obatOot.id))
          .firstWhere((b) => b.batch.id == bOot.batch.id);
      expect(compB.saldoAktif, 7);
      expect(compB.saldoKarantina, 4);

      // B6.3: Supplier deactivate -> reactivate round-trip.
      now = now.add(const Duration(minutes: 1));
      await utama.supplierRepo.arsipkanSupplier(supplier.id);
      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      expect((await pendamping.supplierRepo.getSupplierById(supplier.id))!.isAktif, isFalse);

      now = now.add(const Duration(minutes: 1));
      await utama.supplierRepo.aktifkanKembaliSupplier(supplier.id);
      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      expect((await pendamping.supplierRepo.getSupplierById(supplier.id))!.isAktif, isTrue);

      // B6.3: Hapus barcode (null) tersinkron ke peer.
      now = now.add(const Duration(minutes: 1));
      await utama.obatRepo.saveObat(
        obat: obatOot.copyWith(namaObat: 'Tramadol Uji Rev2', updatedAt: now.toIso8601String()),
        satuanList: <SatuanObat>[_makeSatuan(id: satOot.id, obatId: obatOot.id, barcode: null)],
      );
      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      final compObat = await pendamping.obatRepo.getObatWithSatuan(obatOot.id);
      expect(compObat!.satuanList.single.barcode, isNull);

      // B6.3: ubahStatusLotBatch menolak dimusnahkanLot tanpa saldo 0 & BAP pemusnahan.
      await expectLater(
        utama.stokRepo.ubahStatusLotBatch(
          obatId: obatOot.id,
          batchId: bOot.batch.id,
          statusBaru: StatusBatch.dimusnahkanLot,
        ),
        throwsA(isA<BatchStatusException>()),
      );

      // B6.3: Event obat_upserted yang lebih lama (stale, non-concurrent) tidak menimpa obat & satuan terbaru.
      hub.pushEvents(<Map<String, Object?>>[
        <String, Object?>{
          'event_id': 'ev-stale-obat-1',
          'source_device_id': (await utama.syncRepo.getSyncState()).deviceId,
          'aggregate_type': 'obat',
          'aggregate_id': obatOot.id,
          'event_type': 'obat_upserted',
          'hlc_timestamp': '1700000000001-0001-A',
          'payload': <String, Object?>{
            'obat': obatOot.copyWith(namaObat: 'NAMA LAMA STALE').toDbMap(),
            'satuan_list': <Map<String, Object?>>[
              _makeSatuan(
                id: satOot.id,
                obatId: obatOot.id,
                hargaJual: 999,
                barcode: 'STALE-BARCODE',
              ).toDbMap(),
            ],
          },
        },
      ]);
      await pendamping.syncRepo.syncNow();
      final compAfterStale = await pendamping.obatRepo.getObatWithSatuan(obatOot.id);
      expect(compAfterStale!.obat.namaObat, 'Tramadol Uji Rev2');
      expect(compAfterStale.satuanList.single.hargaJual, 10000);
      expect(compAfterStale.satuanList.single.barcode, isNull);

      // B6.3: HlcClock.parseWaktuToEpochMs memakai waktu lokal konsisten untuk string naive.
      final expectedLocal = DateTime(2026, 12, 7, 10, 30, 15).millisecondsSinceEpoch;
      expect(HlcClock.parseWaktuToEpochMs('2026-12-07 10:30:15'), expectedLocal);
    });

    test('Carryover #1: Dua koneksi SQLite ke file sama memanggil simpanPenjualan bersamaan -> 2 nomor nota unik', () async {
      final dbPath = p.join(tempDir.path, 'concurrent_nota.db');
      final now = DateTime(2026, 12, 7, 12, 0);
      final db1 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfi,
      );
      final db2 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfi,
      );
      addTearDown(db1.close);
      addTearDown(db2.close);

      final obatRepo = ObatRepository(db1, clock: () => now);
      final stokRepo = StokRepository(db1, clock: () => now);
      final obat = _makeObat(id: 'o-c1', sku: 'OBT-C1', nama: 'Paracetamol C1');
      final sat = _makeSatuan(id: 's-c1', obatId: obat.id);
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-C1',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 10,
        hargaBeliSatuanInput: 6000,
      );

      final trxRepo1 = TransaksiRepository(
        db1,
        pengaturanRepository: PengaturanRepository(db1, clock: () => now),
        clock: () => now,
      );
      final trxRepo2 = TransaksiRepository(
        db2,
        pengaturanRepository: PengaturanRepository(db2, clock: () => now),
        clock: () => now,
      );

      final results = await Future.wait<TransaksiDetail>(<Future<TransaksiDetail>>[
        trxRepo1.simpanPenjualan(
          items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        ),
        trxRepo2.simpanPenjualan(
          items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 3)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 30000,
        ),
      ]);

      expect(results[0].transaksi.nomorNota, isNot(results[1].transaksi.nomorNota));
      final all = await trxRepo1.listTransaksiSummaries();
      expect(all, hasLength(2));
      final batch = (await stokRepo.listBatchSummaries(obat.id)).single;
      expect(batch.saldoAktif, 5);
    });

    test('Carryover #3: konflik_void_vs_retur tidak mengurangi omzet dua kali (same-day & lintas hari) dan menandai flag detail/summary', () async {
      final hub = _InMemorySyncHub();
      var now = DateTime(2026, 12, 7, 10, 0);
      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);

      final obat = _makeObat(id: 'o-c3', sku: 'OBT-C3', nama: 'Antasida C3', hargaJual: 10000);
      final sat = _makeSatuan(id: 's-c3', obatId: obat.id, hargaJual: 10000);
      await utama.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-C3',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 20,
        hargaBeliSatuanInput: 6000,
      );

      // Nota 1 (Rp 20.000) akan mengalami void vs retur; Nota 2 (Rp 30.000) normal.
      final trxConflict = await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 3)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 30000,
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();

      // Offline: Utama void Nota 1, Pendamping retur Nota 1 di hari yang sama.
      now = DateTime(2026, 12, 7, 11, 0);
      await utama.trxRepo.batalkanTransaksi(
        transaksiId: trxConflict.transaksi.id,
        alasanBatal: 'Void offline Utama',
        konfirmasiFisikBelumKeluar: true,
      );
      await pendamping.trxRepo.catatReturPenjualan(
        transaksiId: trxConflict.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trxConflict.items.single.item.id,
            batchId: trxConflict.items.single.batches.single.batchId,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur offline Pendamping',
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      await utama.syncRepo.syncNow();

      // Verifikasi flag konflik pada detail, summary, dan RingkasanHarian.
      final detail = await utama.trxRepo.getTransaksiDetail(trxConflict.transaksi.id);
      expect(detail!.hasKonflikVoidVsRetur, isTrue);

      final summaries = await utama.trxRepo.listTransaksiSummaries();
      final conflictSummary = summaries.firstWhere(
        (s) => s.transaksi.id == trxConflict.transaksi.id,
      );
      expect(conflictSummary.hasKonflikVoidVsRetur, isTrue);

      final ringkasan = await utama.trxRepo.getRingkasanHarian(
        tanggal: DateTime(2026, 12, 7),
      );
      // Nota 1 sudah void (0 di omzet kotor); retur pada nota batal TIDAK boleh dikurangkan lagi!
      // Jadi omzet kotor = 30.000, retur = 0, omzet bersih = 30.000 (bukan 10.000!).
      expect(ringkasan.totalOmzetKotor, 30000);
      expect(ringkasan.totalReturHariIni, 0);
      expect(ringkasan.totalOmzetBersih, 30000);
      expect(ringkasan.totalTunai, 30000);
      expect(ringkasan.jumlahKonflikVoidVsRetur, 1);
    });

    test('Carryover #4: syncNow() paralel hanya menjalankan 1 siklus dan reset bersih saat gagal tanpa unhandled error', () async {
      final hub = _InMemorySyncHub();
      final client = hub.createClient();
      final now = DateTime(2026, 12, 7, 13, 0);
      final env = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: client,
      );
      addTearDown(env.close);

      await env.syncRepo.bootstrapAsPrimary(
        serverUrl: 'https://apotek-sync.tailnet.ts.net',
        bootstrapSecret: 'rahasia',
        deviceName: 'HP Utama',
      );
      await env.obatRepo.saveObat(
        obat: _makeObat(id: 'o-c4', sku: 'OBT-C4', nama: 'Zinc C4'),
        satuanList: <SatuanObat>[_makeSatuan(id: 's-c4', obatId: 'o-c4')],
      );

      // Tahan push agar dua pemanggilan syncNow() berjalan tumpang tindih.
      client.pushGate = Completer<void>();
      client.pushEntered = Completer<void>();

      final f1 = env.syncRepo.syncNow();
      await client.pushEntered!.future;
      final f2 = env.syncRepo.syncNow();
      client.pushGate!.complete();

      final results = await Future.wait<SyncRunResult>(<Future<SyncRunResult>>[f1, f2]);
      expect(client.pushCalls, 1);
      expect(client.pullCalls, 1);
      expect(results[0].pushedCount, results[1].pushedCount);

      // Kegagalan jaringan harus me-reset _syncInFlight tanpa unhandled exception dan mengizinkan retry.
      client.pushGate = null;
      client.pushEntered = null;
      client.failNextPull = true;
      await expectLater(env.syncRepo.syncNow(), throwsA(isA<SyncClientException>()));

      final afterRetry = await env.syncRepo.syncNow();
      expect(afterRetry.latestServerSeq, greaterThanOrEqualTo(0));
    });

    test('QA R1 #1: Kegagalan jaringan di halaman pull ke-2 tetap membuka tiket stok_negatif_gabungan untuk batch dari halaman ke-1 yang sudah ter-commit', () async {
      final hub = _InMemorySyncHub();
      final utamaClient = hub.createClient();
      final pendampingClient = hub.createClient();
      var now = DateTime(2026, 12, 7, 14, 0);

      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: utamaClient,
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: pendampingClient,
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);

      final obat = _makeObat(id: 'o-qa1', sku: 'OBT-QA1-01', nama: 'Paracetamol QA1');
      final sat = _makeSatuan(id: 's-qa1', obatId: obat.id);
      await utama.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      final batch = await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-QA1-01',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 2,
        hargaBeliSatuanInput: 6000,
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      final seqBeforePull = (await pendamping.syncRepo.getSyncState()).lastPulledSeq;

      // Offline serentak: kedua perangkat menghabiskan 2 tablet dari batch yang sama (-> saldo gabungan -2).
      // Utama juga menghasilkan event ke-2 yang tidak terkait agar pull terpecah 2 halaman (limit = 1).
      now = now.add(const Duration(minutes: 1));
      await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      now = now.add(const Duration(minutes: 1));
      final obatLain = _makeObat(id: 'o-qa1-extra', sku: 'OBT-QA1-02', nama: 'Vitamin C QA1');
      await utama.obatRepo.saveObat(
        obat: obatLain,
        satuanList: <SatuanObat>[_makeSatuan(id: 's-qa1-extra', obatId: obatLain.id)],
      );

      await pendamping.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );

      await utama.syncRepo.syncNow();

      // Paksa pull paginasi kecil: satu penjualan kini menghasilkan 3 event
      // (jurnal pendapatan, jurnal HPP, transaksi). Halaman 1 memuat ketiganya
      // dan memajukan last_pulled_seq, lalu halaman 2 (obat_upserted) gagal
      // jaringan.
      pendampingClient.pullPageLimit = 3;
      pendampingClient.failOnPullCallNumber = pendampingClient.pullCalls + 2;

      await expectLater(
        pendamping.syncRepo.syncNow(),
        throwsA(isA<SyncClientException>()),
      );

      // Halaman 1 sudah ter-commit (last_pulled_seq maju), dan tiket konflik WAJIB sudah terbuka!
      final stateAfterFail = await pendamping.syncRepo.getSyncState();
      expect(stateAfterFail.lastPulledSeq, greaterThan(seqBeforePull));
      expect(stateAfterFail.lastSyncStatus, SyncStatus.gagal);

      final conflictsAfterFail = await pendamping.syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.terbuka,
      );
      expect(conflictsAfterFail, hasLength(1));
      expect(conflictsAfterFail.single.tipeKonflik, TipeKonflikSync.stokNegatifGabungan);
      expect(conflictsAfterFail.single.batchId, batch.batch.id);
      expect(conflictsAfterFail.single.saldoGabungan, -2);
      expect(await pendamping.soRepo.countHeldOrNegativeBatches(), 1);

      // Sync berikutnya menuntaskan halaman 2: konflik TIDAK boleh hilang dan status sync harus peringatanKonflik.
      pendampingClient.pullPageLimit = null;
      final retryRes = await pendamping.syncRepo.syncNow();
      expect(retryRes.openConflictCount, 1);
      final stateAfterRetry = await pendamping.syncRepo.getSyncState();
      expect(stateAfterRetry.lastSyncStatus, SyncStatus.peringatanKonflik);

      final conflictsAfterRetry = await pendamping.syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.terbuka,
      );
      expect(conflictsAfterRetry, hasLength(1));
      expect(conflictsAfterRetry.single.batchId, batch.batch.id);
      expect(conflictsAfterRetry.single.status, StatusKonflikSync.terbuka);
    });

    test('QA R1 #2: Tiket konflik oversell riil (obat terkendali OOT & reguler) TIDAK pernah tertutup otomatis oleh stok masuk / pembelian PBF baru tanpa BA APJ', () async {
      final hub = _InMemorySyncHub();
      var now = DateTime(2026, 12, 7, 15, 0);

      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);

      final supplier = _makeSupplier(id: 'sup-qa2', kode: 'SUP-QA2', nama: 'PBF QA2');
      await utama.supplierRepo.saveSupplier(supplier);

      final obatOot = _makeObat(
        id: 'o-qa2-oot',
        sku: 'OBT-QA2-OOT',
        nama: 'Dextromethorphan QA2 OOT',
        golongan: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.oot,
      );
      final satOot = _makeSatuan(id: 's-qa2-oot', obatId: obatOot.id);
      await utama.obatRepo.saveObat(obat: obatOot, satuanList: <SatuanObat>[satOot]);

      final obatReg = _makeObat(
        id: 'o-qa2-reg',
        sku: 'OBT-QA2-REG',
        nama: 'Paracetamol QA2 Reg',
      );
      final satReg = _makeSatuan(id: 's-qa2-reg', obatId: obatReg.id);
      await utama.obatRepo.saveObat(obat: obatReg, satuanList: <SatuanObat>[satReg]);

      final batchOot = await utama.stokRepo.catatStokMasuk(
        obatId: obatOot.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-QA2-OOT',
        tanggalEdInput: '12/2028',
        satuan: satOot,
        qtyInput: 2,
        hargaBeliSatuanInput: 6000,
      );
      final batchReg = await utama.stokRepo.catatStokMasuk(
        obatId: obatReg.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-QA2-REG',
        tanggalEdInput: '12/2028',
        satuan: satReg,
        qtyInput: 2,
        hargaBeliSatuanInput: 6000,
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();

      // Buka kunci APJ sementara pada Pendamping agar oversell offline obat terkendali (OOT) dapat disimulasikan.
      await pendamping.syncRepo.setBatasiTerkendaliUtama(
        batasi: false,
        namaApoteker: 'apt. Dian, S.Farm',
        nomorSipa: 'SIPA-QA2-001',
        alasan: 'Uji regresi konflik oversell obat terkendali',
      );

      // Siklus 1: Oversell offline serentak pada batch OOT dan batch reguler (saldo gabungan masing-masing -2).
      now = now.add(const Duration(minutes: 1));
      await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: obatOot, satuan: satOot, qtyInput: 2),
          CartItemRequest(obat: obatReg, satuan: satReg, qtyInput: 2),
        ],
        infoFarmasi: const InfoFarmasiInput(
          namaPasien: 'Pasien Uji Utama',
          verifikasiIdentitas18: 'KTP-DUMMY-QA2-A',
          konfirmasiUsia18Wajar: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 40000,
      );
      await pendamping.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: obatOot, satuan: satOot, qtyInput: 2),
          CartItemRequest(obat: obatReg, satuan: satReg, qtyInput: 2),
        ],
        infoFarmasi: const InfoFarmasiInput(
          namaPasien: 'Pasien Uji Pendamping',
          verifikasiIdentitas18: 'KTP-DUMMY-QA2-B',
          konfirmasiUsia18Wajar: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 40000,
      );

      await utama.syncRepo.syncNow();
      await pendamping.syncRepo.syncNow();
      await utama.syncRepo.syncNow();

      expect(await utama.syncRepo.countOpenConflicts(), 2);
      expect(await pendamping.syncRepo.countOpenConflicts(), 2);

      // Siklus 2: Sebelum BA Rekonsiliasi APJ dilakukan, Utama menambahkan stok baru ke batch yang sama
      // (catatStokMasuk untuk OOT, postingPembelian PBF untuk reguler) sehingga saldo gabungan >= 0 (+3).
      now = now.add(const Duration(minutes: 2));
      await utama.stokRepo.catatStokMasuk(
        obatId: obatOot.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-QA2-OOT',
        tanggalEdInput: '12/2028',
        satuan: satOot,
        qtyInput: 5,
        hargaBeliSatuanInput: 6000,
      );
      final pbfDraft = await utama.pembelianRepo.saveDraftPembelian(
        nomorPenerimaan: await utama.pembelianRepo.generateNextNomorPenerimaan(),
        nomorFaktur: 'FKT-QA2-001',
        supplierId: supplier.id,
        tanggalFakturInput: '2026-12-07',
        tanggalTerimaInput: '2026-12-07',
        metodePembayaran: MetodePembayaranPembelian.tunai,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obatReg,
            satuan: satReg,
            nomorBatch: 'B-QA2-REG',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 5,
            hargaBeliSatuan: 6000,
          ),
        ],
      );
      await utama.pembelianRepo.postingPembelian(pbfDraft.pembelian.id);

      await utama.syncRepo.syncNow();
      final pendampingRes = await pendamping.syncRepo.syncNow();

      // Pastikan stok masuk & faktur PBF benar-benar tiba di Pendamping (saldo aktif +3).
      final compOotBatch = (await pendamping.stokRepo.listBatchSummaries(obatOot.id))
          .firstWhere((b) => b.batch.id == batchOot.batch.id);
      final compRegBatch = (await pendamping.stokRepo.listBatchSummaries(obatReg.id))
          .firstWhere((b) => b.batch.id == batchReg.batch.id);
      expect(compOotBatch.saldoAktif, 3);
      expect(compRegBatch.saldoAktif, 3);

      // KEDUA perangkat wajib tetap mempertahankan tiket konflik dalam status terbuka
      // tanpa auto-close sepihak dan tanpa mem-bypass BA APJ + SIPA!
      final openUtama = await utama.syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.terbuka,
      );
      final openPendamping = await pendamping.syncRepo.listConflicts(
        statusFilter: StatusKonflikSync.terbuka,
      );
      expect(openUtama, hasLength(2));
      expect(openPendamping, hasLength(2));
      expect(pendampingRes.openConflictCount, 2);
      expect(pendampingRes.openCriticalConflictCount, 1);

      for (final c in <SyncKonflik>[...openUtama, ...openPendamping]) {
        expect(c.tipeKonflik, TipeKonflikSync.stokNegatifGabungan);
        expect(c.status, StatusKonflikSync.terbuka);
        expect(c.diselesaikanOleh, isNull);
        expect(c.diselesaikanPada, isNull);
      }

      expect(
        (await utama.syncRepo.getSyncState()).lastSyncStatus,
        SyncStatus.peringatanKonflik,
      );
      expect(
        (await pendamping.syncRepo.getSyncState()).lastSyncStatus,
        SyncStatus.peringatanKonflik,
      );
      expect(await pendamping.soRepo.countHeldOrNegativeBatches(), 2);

      // Batch tetap ditahan dari FEFO hingga rekonsiliasi APJ resmi diselesaikan.
      await expectLater(
        pendamping.trxRepo.simpanPenjualan(
          items: <CartItemRequest>[CartItemRequest(obat: obatReg, satuan: satReg, qtyInput: 1)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 10000,
        ),
        throwsA(isA<InsufficientStockException>()),
      );
    });

    test('QA R1 #2b: Tiket provisional dari pull snapshot init-... terputus pada obat non-terkendali tertutup otomatis hanya saat snapshot selesai', () async {
      final hub = _InMemorySyncHub();
      final pendampingClient = hub.createClient();
      final now = DateTime(2026, 12, 7, 16, 0);

      final utama = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: hub.createClient(),
      );
      final pendamping = _Env(
        appDb: await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate),
        clock: () => now,
        syncClient: pendampingClient,
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      await _pairDevices(utama, pendamping);
      final utamaDeviceId = (await utama.syncRepo.getSyncState()).deviceId;

      final obat = _makeObat(id: 'o-qa2b', sku: 'OBT-QA2B', nama: 'Antasida QA2B');
      final sat = _makeSatuan(id: 's-qa2b', obatId: obat.id);
      await utama.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      final batch = await utama.stokRepo.catatStokMasuk(
        obatId: obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-QA2B-01',
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: 5,
        hargaBeliSatuanInput: 6000,
      );
      await utama.trxRepo.simpanPenjualan(
        items: <CartItemRequest>[CartItemRequest(obat: obat, satuan: sat, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );

      // Sinkronkan master obat & header batch terlebih dahulu ke Pendamping tanpa mutasi.
      final mutRows = await utama.appDb.db.query(
        'mutasi_stok',
        where: 'batch_id = ?',
        whereArgs: <Object?>[batch.batch.id],
      );
      final inflowMut = Map<String, Object?>.from(
        mutRows.firstWhere((r) => (r['efek_stok_aktif'] as int) > 0),
      );
      final outflowMut = Map<String, Object?>.from(
        mutRows.firstWhere((r) => (r['efek_stok_aktif'] as int) < 0),
      );
      final batchRow = Map<String, Object?>.from(
        (await utama.appDb.db.query(
          'batch_obat',
          where: 'id = ?',
          whereArgs: <Object?>[batch.batch.id],
        ))
            .single,
      );

      // Kosongkan outbox otomatis Utama lalu dorong 2 event snapshot init-... terbalik (outflow dulu, inflow menyusul).
      await utama.appDb.db.delete('sync_outbox');
      await pendamping.obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await pendamping.appDb.db.delete('sync_outbox');

      hub.pushEvents(<Map<String, Object?>>[
        <String, Object?>{
          'event_id': 'init-$utamaDeviceId-batch-hdr-${batch.batch.id}',
          'source_device_id': utamaDeviceId,
          'aggregate_type': 'batch_obat',
          'aggregate_id': batch.batch.id,
          'event_type': 'batch_snapshot_synced',
          'hlc_timestamp': '1765120000001-0001-A',
          'payload': <String, Object?>{
            'batch': batchRow,
            'mutasi_list': <Map<String, Object?>>[outflowMut],
          },
        },
        <String, Object?>{
          'event_id': 'init-$utamaDeviceId-batch-in-${batch.batch.id}',
          'source_device_id': utamaDeviceId,
          'aggregate_type': 'batch_obat',
          'aggregate_id': batch.batch.id,
          'event_type': 'stok_masuk_recorded',
          'hlc_timestamp': '1765120000002-0001-A',
          'payload': <String, Object?>{
            'batch': batchRow,
            'mutasi': inflowMut,
          },
        },
      ]);

      // Halaman 1 (init-... outflow) sukses -> saldo -2 -> gagal jaringan sebelum halaman 2 (init-... inflow).
      pendampingClient.pullPageLimit = 1;
      pendampingClient.failOnPullCallNumber = pendampingClient.pullCalls + 2;
      await expectLater(
        pendamping.syncRepo.syncNow(),
        throwsA(isA<SyncClientException>()),
      );
      expect(await pendamping.syncRepo.countOpenConflicts(), 1);

      // Halaman 2 (init-... inflow) selesai -> saldo +3 -> tiket provisional snapshot tertutup otomatis.
      pendampingClient.pullPageLimit = null;
      final res2 = await pendamping.syncRepo.syncNow();
      expect(res2.openConflictCount, 0);
      expect(
        (await pendamping.syncRepo.getSyncState()).lastSyncStatus,
        SyncStatus.sukses,
      );
      final allConflicts = await pendamping.syncRepo.listConflicts();
      expect(allConflicts, hasLength(1));
      expect(allConflicts.single.status, StatusKonflikSync.selesai);
      expect(allConflicts.single.diselesaikanOleh, 'Sync');
    });
  });
}
