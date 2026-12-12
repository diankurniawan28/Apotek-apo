import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akun_kas_repository.dart';
import 'package:apotek_app/data/repositories/buku_kas_repository.dart';
import 'package:apotek_app/data/repositories/defecta_repository.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/rak_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/akun_kas.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/rak.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/utils/buku_kas_csv.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.7.0 Paket A: buku kas turunan jurnal, defecta + SP idempoten, master
/// rak terstruktur, migrasi v11, dan dua perbaikan audit sync.
class _InMemorySyncHub {
  final List<Map<String, Object?>> _events = <Map<String, Object?>>[];
  final Map<String, int> _seqById = <String, int>{};
  final Map<String, String> _pairingCodes = <String, String>{};
  int _nextToken = 1;
  int _nextDeviceIdx = 1;

  int injectEvent({
    required String eventType,
    required String sourceDeviceId,
    required Map<String, Object?> payload,
    String? eventId,
  }) {
    final id = eventId ?? 'ev-${_events.length + 1}';
    final existing = _seqById[id];
    if (existing != null) return existing;
    final seq = _events.length + 1;
    _seqById[id] = seq;
    _events.add(<String, Object?>{
      'server_seq': seq,
      'event_id': id,
      'source_device_id': sourceDeviceId,
      'aggregate_type': 'uji',
      'aggregate_id': id,
      'event_type': eventType,
      'hlc_timestamp': '1765335600000-0000-A',
      'payload': payload,
      'created_at': '2026-12-10T03:00:00Z',
      'received_at': '2026-12-10T03:00:00Z',
    });
    return seq;
  }

  SyncPairingResult bootstrap({required String deviceId}) {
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
      expiresAt: '2026-12-31T12:00:00Z',
    );
  }

  SyncPairingResult claimPairingCode({
    required String pairingCode,
    required String deviceId,
  }) {
    final upper = pairingCode.trim().toUpperCase();
    if (_pairingCodes[upper] != 'open') {
      throw const SyncClientException(
        'Kode pairing tidak valid.',
        statusCode: 400,
      );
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
      final existingSeq = _seqById[id];
      if (existingSeq != null) {
        results.add(
          SyncPushItemResult(
            eventId: id,
            serverSeq: existingSeq,
            status: 'duplicate',
          ),
        );
      } else {
        final seq = _events.length + 1;
        _seqById[id] = seq;
        _events.add(<String, Object?>{
          'server_seq': seq,
          'event_id': id,
          'source_device_id': ev['source_device_id'],
          'aggregate_type': ev['aggregate_type'],
          'aggregate_id': ev['aggregate_id'],
          'event_type': ev['event_type'],
          'hlc_timestamp': ev['hlc_timestamp'],
          'payload': ev['payload'],
          'created_at': ev['created_at'] ?? '2026-12-10T03:00:00Z',
          'received_at': '2026-12-10T03:00:00Z',
        });
        results.add(
          SyncPushItemResult(eventId: id, serverSeq: seq, status: 'inserted'),
        );
      }
    }
    return SyncPushResponse(results: results, latestServerSeq: _events.length);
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

  @override
  Future<SyncHealthResponse> checkHealth(String serverUrl) async =>
      const SyncHealthResponse(status: 'ok', latestServerSeq: 0);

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
  }) async =>
      hub.pushEvents(events);

  @override
  Future<SyncPullResponse> pullEvents({
    required String serverUrl,
    required String authToken,
    required int sinceSeq,
    int limit = 100,
  }) async =>
      hub.pullEvents(sinceSeq: sinceSeq, limit: limit);

  @override
  Future<List<RegisteredSyncDevice>> listDevices({
    required String serverUrl,
    required String authToken,
  }) async =>
      const <RegisteredSyncDevice>[];

  @override
  Future<void> revokeDevice({
    required String serverUrl,
    required String targetDeviceId,
    required String authToken,
  }) async {}
}

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 12, 10, 9, 0);

  group('Migrasi v11 dan seed akun kas', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v11_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('DB baru v11 punya akun_kas, rak, rak_id, kunci SP, dan seed kas',
        () async {
      final appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(appDb.close);
      final db = appDb.db;

      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = tables.map((r) => r['name']).toSet();
      expect(names, containsAll(<String>['akun_kas', 'rak']));

      final obatCols = await db.rawQuery('PRAGMA table_info(obat)');
      expect(
        obatCols.map((r) => r['name']),
        contains('rak_id'),
        reason: 'obat harus punya FK rak_id',
      );
      final spCols = await db.rawQuery('PRAGMA table_info(surat_pesanan)');
      expect(spCols.map((r) => r['name']), contains('kunci_idempoten'));

      final kas = await db.query('akun_kas');
      expect(kas.length, 2, reason: 'dua akun kas bawaan');
      expect(kas.where((r) => r['is_default'] == 1).length, 1,
          reason: 'unique partial index hanya izinkan satu default');

      // Tipe konflik v11 diterima CHECK baru.
      await db.insert('sync_konflik', <String, Object?>{
        'id': 'sk-v11-1',
        'tipe_konflik': 'jurnal_beracun',
        'tingkat': 'sedang',
        'status': 'terbuka',
        'ringkasan': 'uji',
        'created_at': '2026-12-10T00:00:00Z',
      });
      await db.insert('sync_konflik', <String, Object?>{
        'id': 'sk-v11-2',
        'tipe_konflik': 'konflik_saldo_awal_nominal',
        'tingkat': 'sedang',
        'status': 'terbuka',
        'ringkasan': 'uji',
        'created_at': '2026-12-10T00:00:00Z',
      });
      expect((await db.query('sync_konflik')).length, 2);
    });

    test('Upgrade v10 -> v11 membackfill rak 1:1 dan idempoten', () async {
      final dbPath = '${tempDir.path}/apotek_v10.db';
      final v10 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 10,
      );
      Future<void> seedObat(String id, String? lokasi) async {
        await v10.db.insert('obat', <String, Object?>{
          'id': id,
          'kode_sku': 'SKU-$id',
          'nama_obat': 'Obat $id',
          'golongan_obat': 'bebas',
          'jenis_sp': 'reguler',
          'wajib_resep': 0,
          'lemari_khusus_npp': 0,
          'satuan_dasar': 'Tablet',
          'lokasi_rak': lokasi,
          'created_at': '2026-12-01T00:00:00Z',
          'updated_at': '2026-12-01T00:00:00Z',
        });
      }

      await seedObat('o-1', 'Rak A ');
      await seedObat('o-2', 'Rak A');
      await seedObat('o-3', 'Rak B');
      await seedObat('o-4', null);
      await v10.close();

      final v11 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(v11.close);

      final rakRows = await v11.db.query('rak', orderBy: 'kode ASC');
      expect(rakRows.length, 2,
          reason: '#rak harus = #unik lokasi_rak (trim)');
      expect(rakRows.map((r) => r['nama']), <String>['Rak A', 'Rak B']);
      expect(rakRows.first['kode'], 'RAK-001');

      final obatRows = await v11.db.query('obat', orderBy: 'id ASC');
      final byId = <String, Map<String, Object?>>{
        for (final row in obatRows) row['id'] as String: row,
      };
      expect(byId['o-1']!['rak_id'], isNotNull);
      expect(byId['o-2']!['rak_id'], byId['o-1']!['rak_id']);
      expect(byId['o-3']!['rak_id'], isNotNull);
      expect(byId['o-4']!['rak_id'], isNull);

      // Jalankan ulang migrasi: tidak menggandakan rak atau seed.
      await AppDatabase.applyV11Schema(v11.db);
      expect((await v11.db.query('rak')).length, 2);
      expect((await v11.db.query('akun_kas')).length, 2);
      final defaultRows = await v11.db.query(
        'akun_kas',
        where: 'is_default = 1',
      );
      expect(defaultRows.length, 1);
    });
  });

  group('Buku kas diturunkan dari jurnal', () {
    late AppDatabase appDb;
    late BukuKasRepository bukuKasRepo;
    late String kasAkunId;
    late String modalAkunId;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      bukuKasRepo = BukuKasRepository(appDb);
      kasAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      modalAkunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['3-1000'],
      ))
          .single['id'] as String;
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<void> catatJurnal({
      required String id,
      required String tanggal,
      required int nominal,
      String? keterangan,
    }) async {
      await appDb.db.insert('jurnal', <String, Object?>{
        'id': id,
        'nomor_jurnal': 'JU-$id',
        'tanggal': tanggal,
        'tanggal_kas': tanggal,
        'waktu_posting': '${tanggal}T10:00:00.000Z',
        'tipe_sumber': 'modal',
        'sumber_id': id,
        'kunci_idempoten': 'uji:$id',
        'keterangan': keterangan,
        'jumlah_baris': 2,
        'total_debit': nominal,
        'total_kredit': nominal,
        'created_at': '${tanggal}T10:00:00.000Z',
      });
      await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$id-d',
        'jurnal_id': id,
        'akun_id': kasAkunId,
        'debit': nominal,
        'kredit': 0,
        'urutan': 0,
      });
      await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$id-k',
        'jurnal_id': id,
        'akun_id': modalAkunId,
        'debit': 0,
        'kredit': nominal,
        'urutan': 1,
      });
    }

    test('Saldo berjalan = SUM(debit - kredit), bukan angka tersimpan',
        () async {
      await catatJurnal(
        id: 'j1',
        tanggal: '2026-12-01',
        nominal: 1000000,
        keterangan: 'Setor modal, awal',
      );
      await catatJurnal(id: 'j2', tanggal: '2026-12-05', nominal: 250000);

      final akunKas = await bukuKasRepo.listAkunKas();
      expect(akunKas.length, 2);
      final kasKecil =
          akunKas.firstWhere((a) => a.kode == 'KAS-01');
      expect(kasKecil.isDefault, isTrue);

      final cols = await appDb.db.rawQuery('PRAGMA table_info(akun_kas)');
      expect(cols.map((r) => r['name']), isNot(contains('saldo')),
          reason: 'buku kas tidak menyimpan saldo sendiri');

      expect(
        await bukuKasRepo.saldoSampai(kasKecil.id),
        1250000,
      );

      final rekap = await bukuKasRepo.bukuKas(
        akunKasId: kasKecil.id,
        tanggalAwal: '2026-12-04',
        tanggalAkhir: '2026-12-10',
      );
      expect(rekap.saldoAwal, 1000000);
      expect(rekap.baris.length, 1);
      expect(rekap.baris.single.saldo, 1250000);
      expect(rekap.saldoAkhir, 1250000);
      expect(rekap.totalDebit, 250000);
      expect(rekap.totalKredit, 0);

      // Jurnal baru langsung mengubah saldo tanpa menyentuh akun_kas.
      await catatJurnal(id: 'j3', tanggal: '2026-12-09', nominal: 100000);
      expect(await bukuKasRepo.saldoSampai(kasKecil.id), 1350000);
    });

    test('CSV Buku Kas memakai baris rekap yang sama dan meng-escape koma',
        () async {
      await catatJurnal(
        id: 'jcsv',
        tanggal: '2026-12-02',
        nominal: 500000,
        keterangan: 'Setor tunai, kasir A',
      );
      final rekap = await bukuKasRepo.bukuKas(
        akunKasId: 'akunkas-kas-kecil',
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-31',
      );
      final csv = buildBukuKasCsv(rekap, withBom: false);
      expect(csv, contains('Buku Kas,Kas Kecil,1-1000'));
      expect(csv, contains('Saldo awal,0'));
      expect(csv, contains('"Setor tunai, kasir A"'));
      expect(csv, contains('TOTAL,,,,,,,,500000,0,500000'));
      expect(buildBukuKasCsv(rekap).startsWith('\uFEFF'), isTrue);
    });

    test('RBAC: kasir ditolak, APJ dan apoteker pendamping boleh baca',
        () async {
      await catatJurnal(id: 'jrbac', tanggal: '2026-12-03', nominal: 100000);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      final apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Uji APJ',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-UJI-1',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final pendamping = await penggunaRepo.buatPengguna(
        nama: 'Apt. Uji Pendamping',
        peran: PeranPengguna.apotekerPendamping,
        pin: '123456',
        nomorSipa: 'SIPA-UJI-2',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final kasir = await penggunaRepo.buatPengguna(
        nama: 'Kasir Uji',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );

      await expectLater(
        bukuKasRepo.bukuKas(
          akunKasId: 'akunkas-kas-kecil',
          tanggalAwal: '2026-12-01',
          tanggalAkhir: '2026-12-31',
          aktorId: kasir.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      for (final aktor in <String>[apj.id, pendamping.id]) {
        final rekap = await bukuKasRepo.bukuKas(
          akunKasId: 'akunkas-kas-kecil',
          tanggalAwal: '2026-12-01',
          tanggalAkhir: '2026-12-31',
          aktorId: aktor,
        );
        expect(rekap.saldoAkhir, 100000);
      }
    });
  });

  group('Defecta deterministik dan SP idempoten', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late DefectaRepository defectaRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      defectaRepo = DefectaRepository(
        appDb,
        obatRepository: obatRepo,
        pembelianRepository: pembelianRepo,
        clock: () => now,
      );
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-def',
          kodeSupplier: 'SUP-DEF',
          namaSupplier: 'PT PBF Defecta',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat({
      required String id,
      required String nama,
      required int stokMinimal,
      JenisSp jenisSp = JenisSp.reguler,
    }) async {
      final obat = Obat(
        id: id,
        kodeSku: 'SKU-$id',
        namaObat: nama,
        bentukSediaan: 'Tablet',
        kekuatan: '500 mg',
        golonganObat: GolonganObat.bebas,
        jenisSp: jenisSp,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1500,
        hargaBeliReferensi: 800,
        stokMinimal: stokMinimal,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      final satuan = SatuanObat(
        id: '$id-s1',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1500,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(id))!;
    }

    test('Daftar defecta stabil, memakai stok layak jual dan melewati ED',
        () async {
      final kurang = await buatObat(
        id: 'o-def-1',
        nama: 'Paracetamol Defecta',
        stokMinimal: 20,
      );
      await stokRepo.catatStokMasuk(
        obatId: kurang.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-DEF-1',
        tanggalEdInput: '12/2028',
        satuan: kurang.satuanList.first,
        qtyInput: 8,
        hargaBeliSatuanInput: 800,
      );

      final edLewat = await buatObat(
        id: 'o-def-2',
        nama: 'Amoxicillin Defecta',
        stokMinimal: 10,
      );
      await stokRepo.catatStokMasuk(
        obatId: edLewat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-DEF-2',
        tanggalEdInput: '11/2026',
        satuan: edLewat.satuanList.first,
        qtyInput: 30,
        hargaBeliSatuanInput: 800,
      );

      // Tanpa stok minimal tidak pernah masuk defecta.
      await buatObat(
        id: 'o-def-3',
        nama: 'Bebas Tanpa Minimal',
        stokMinimal: 0,
      );

      final list1 = await defectaRepo.listDefecta(hariIni: now);
      final list2 = await defectaRepo.listDefecta(hariIni: now);
      expect(
        list1.map((e) => '${e.obat.id}:${e.qtyUsul}').toList(),
        list2.map((e) => '${e.obat.id}:${e.qtyUsul}').toList(),
        reason: 'data dan hari sama harus menghasilkan daftar identik',
      );
      expect(list1.map((e) => e.obat.id), <String>['o-def-2', 'o-def-1'],
          reason: 'urut nama obat (A sebelum P), tanpa obat stok_minimal 0');
      final amox = list1.firstWhere((e) => e.obat.id == 'o-def-2');
      expect(amox.stokLayakJual, 0,
          reason: 'batch ED lewat tidak dihitung layak jual');
      expect(amox.qtyUsul, 10);
      final pct = list1.firstWhere((e) => e.obat.id == 'o-def-1');
      expect(pct.qtyUsul, 12);
    });

    test('Jadikan SP dua kali tidak menduplikasi (kunci idempoten)', () async {
      final obat = await buatObat(
        id: 'o-sp-1',
        nama: 'Cetirizine SP',
        stokMinimal: 15,
      );
      await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-SP-1',
        tanggalEdInput: '12/2028',
        satuan: obat.satuanList.first,
        qtyInput: 5,
        hargaBeliSatuanInput: 800,
      );
      final items = await defectaRepo.listDefecta(hariIni: now);
      expect(items.single.qtyUsul, 10);

      final sp1 = await defectaRepo.jadikanSp(
        items: items,
        supplierId: 'sup-def',
        jenisSp: JenisSp.reguler,
        tanggal: now,
      );
      final sp2 = await defectaRepo.jadikanSp(
        items: items,
        supplierId: 'sup-def',
        jenisSp: JenisSp.reguler,
        tanggal: now,
      );
      expect(sp2.suratPesanan.id, sp1.suratPesanan.id);
      final rows = await appDb.db.query(
        'surat_pesanan',
        where: 'kunci_idempoten = ?',
        whereArgs: <Object?>[
          defectaRepo.kunciIdempoten(
            tanggal: now,
            supplierId: 'sup-def',
            items: items,
            jenisSp: JenisSp.reguler,
          ),
        ],
      );
      expect(rows.length, 1, reason: 'tekan dua kali tidak membuat SP kedua');
      expect(sp1.items.single.qtyPesanInput, 10);
    });

    test('Kunci idempoten tidak peduli urutan item, tapi peduli hari/supplier',
        () async {
      final a = await buatObat(id: 'o-k1', nama: 'A', stokMinimal: 5);
      final b = await buatObat(id: 'o-k2', nama: 'B', stokMinimal: 5);
      final items = await defectaRepo.listDefecta(hariIni: now);
      expect(items.length, 2);
      final reversed = items.reversed.toList();

      final k1 = defectaRepo.kunciIdempoten(
        tanggal: now,
        supplierId: 'sup-def',
        items: items,
      );
      final k2 = defectaRepo.kunciIdempoten(
        tanggal: now,
        supplierId: 'sup-def',
        items: reversed,
      );
      expect(k2, k1);
      expect(
        defectaRepo.kunciIdempoten(
          tanggal: now.add(const Duration(days: 1)),
          supplierId: 'sup-def',
          items: items,
        ),
        isNot(k1),
      );
      expect(
        defectaRepo.kunciIdempoten(
          tanggal: now,
          supplierId: 'sup-lain',
          items: items,
        ),
        isNot(k1),
      );
      expect(a.obat.id, 'o-k1');
      expect(b.obat.id, 'o-k2');
    });

    test('Item campuran jenis SP ditolak', () async {
      final reguler = await buatObat(
        id: 'o-camp-1',
        nama: 'Reguler Campur',
        stokMinimal: 5,
      );
      final oot = await buatObat(
        id: 'o-camp-2',
        nama: 'OOT Campur',
        stokMinimal: 5,
        jenisSp: JenisSp.oot,
      );
      final items = await defectaRepo.listDefecta(hariIni: now);
      expect(
        items.map((e) => e.obat.id).toSet(),
        <String>{reguler.obat.id, oot.obat.id},
      );
      await expectLater(
        defectaRepo.jadikanSp(
          items: items,
          supplierId: 'sup-def',
          jenisSp: JenisSp.reguler,
          tanggal: now,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect((await appDb.db.query('surat_pesanan')).length, 0);
    });
  });

  group('Master rak terstruktur', () {
    late AppDatabase appDb;
    late RakRepository rakRepo;
    late AkunKasRepository akunKasRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      rakRepo = RakRepository(appDb, clock: () => now);
      akunKasRepo = AkunKasRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Rak jadi data: simpan rak menyinkronkan teks lokasi obat',
        () async {
      final kasAkun = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      await appDb.db.insert('obat', <String, Object?>{
        'id': 'o-rak-1',
        'kode_sku': 'SKU-RAK-1',
        'nama_obat': 'Obat Rak',
        'golongan_obat': 'bebas',
        'jenis_sp': 'reguler',
        'wajib_resep': 0,
        'lemari_khusus_npp': 0,
        'satuan_dasar': 'Tablet',
        'lokasi_rak': 'Rak Lama',
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });

      final petaAwal = await rakRepo.petaRakPerObat();
      expect(petaAwal['o-rak-1'], 'Rak Lama',
          reason: 'fallback teks lama saat rak_id kosong');

      final saved = await rakRepo.saveRak(
        const Rak(
          id: '',
          kode: 'RAK-UJI-1',
          nama: 'Rak Baru',
          zonaSuhu: ZonaSuhuRak.sejuk,
          isAktif: true,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
      expect(saved.id, isNotEmpty);
      final rakList = await rakRepo.listRak(hanyaAktif: true);
      expect(rakList.single.nama, 'Rak Baru');

      await appDb.db.update(
        'obat',
        <String, Object?>{'rak_id': saved.id},
        where: 'id = ?',
        whereArgs: <Object?>['o-rak-1'],
      );
      await rakRepo.saveRak(
        Rak(
          id: saved.id,
          kode: saved.kode,
          nama: 'Rak Baru Rename',
          zonaSuhu: ZonaSuhuRak.sejuk,
          isAktif: true,
          createdAt: saved.createdAt,
          updatedAt: saved.updatedAt,
        ),
      );
      final obatRow = (await appDb.db.query(
        'obat',
        where: 'id = ?',
        whereArgs: <Object?>['o-rak-1'],
      ))
          .single;
      expect(obatRow['lokasi_rak'], 'Rak Baru Rename');
      expect((await rakRepo.petaRakPerObat())['o-rak-1'], 'Rak Baru Rename');

      await rakRepo.arsipkanRak(saved.id);
      expect(await rakRepo.listRak(hanyaAktif: true), isEmpty);

      final outbox = await appDb.db.query(
        'sync_outbox',
        where: 'aggregate_type = ?',
        whereArgs: <Object?>['rak'],
      );
      expect(outbox, isNotEmpty, reason: 'rak_upserted masuk outbox sync');
      expect(outbox.last['event_type'], 'rak_upserted');
      expect(kasAkun, isNotEmpty);
    });

    test('RBAC rak dan akun kas: kasir ditolak, APJ boleh', () async {
      final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      final apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Rak APJ',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-RAK-1',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final kasir = await penggunaRepo.buatPengguna(
        nama: 'Kasir Rak',
        peran: PeranPengguna.kasir,
        pin: '123456',
        pinIterationsOverride: PinHasher.minIterations,
      );

      const rakBaru = Rak(
        id: '',
        kode: 'RAK-RBAC-1',
        nama: 'Rak RBAC',
        isAktif: true,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      await expectLater(
        rakRepo.saveRak(rakBaru, aktorId: kasir.id),
        throwsA(isA<AuthorizationException>()),
      );
      await rakRepo.saveRak(rakBaru, aktorId: apj.id);

      final akunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      final akunBaru = AkunKas(
        id: '',
        akunId: akunId,
        kode: 'AK-RBAC-1',
        nama: 'Kas RBAC',
        jenis: JenisAkunKas.kasKecil,
        isDefault: false,
        isAktif: true,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      await expectLater(
        akunKasRepo.saveAkunKas(akunBaru, aktorId: kasir.id),
        throwsA(isA<AuthorizationException>()),
      );
      final saved = await akunKasRepo.saveAkunKas(akunBaru, aktorId: apj.id);
      expect(saved.kode, 'AK-RBAC-1');

      final outbox = await appDb.db.query(
        'sync_outbox',
        where: 'aggregate_type = ?',
        whereArgs: <Object?>['akun_kas'],
      );
      expect(outbox, isNotEmpty, reason: 'akun_kas_upserted masuk outbox');
      expect(outbox.last['event_type'], 'akun_kas_upserted');
    });

    test('Default akun kas berpindah dan kode ganda ditolak', () async {
      final akunId = (await appDb.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;
      expect((await akunKasRepo.getAkunKasDefault())!.kode, 'KAS-01');

      final baru = await akunKasRepo.saveAkunKas(
        AkunKas(
          id: '',
          akunId: akunId,
          kode: 'KAS-02',
          nama: 'Kas Tokoh',
          jenis: JenisAkunKas.kasTokoh,
          isDefault: true,
          isAktif: true,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
      final defaults = await appDb.db.query(
        'akun_kas',
        where: 'is_default = 1',
      );
      expect(defaults.length, 1);
      expect(defaults.single['id'], baru.id);
      expect((await akunKasRepo.getAkunKasDefault())!.kode, 'KAS-02');

      await expectLater(
        akunKasRepo.saveAkunKas(
          AkunKas(
            id: '',
            akunId: akunId,
            kode: 'KAS-02',
            nama: 'Duplikat',
            jenis: JenisAkunKas.kasKecil,
            isDefault: false,
            isAktif: true,
            createdAt: '2026-12-01T00:00:00Z',
            updatedAt: '2026-12-01T00:00:00Z',
          ),
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Stok opname per rak membaca master rak dan cakupan rak benar',
        () async {
      final obatRepo = ObatRepository(appDb, clock: () => now);
      final stokRepo = StokRepository(appDb, clock: () => now);
      final pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      final soRepo = StokOpnameRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );

      Future<ObatWithSatuan> obatDiRak(String id, String rak) async {
        final obat = Obat(
          id: id,
          kodeSku: 'SKU-$id',
          namaObat: 'Obat $id',
          bentukSediaan: 'Tablet',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          hargaJualDasar: 1000,
          hargaBeliReferensi: 500,
          lokasiRak: rak,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        );
        final satuan = SatuanObat(
          id: '$id-s1',
          obatId: id,
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1000,
        );
        await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
        return (await obatRepo.getObatWithSatuan(id))!;
      }

      final diA = await obatDiRak('o-so-a', 'Rak OP-A');
      await obatDiRak('o-so-b', 'Rak OP-B');
      await stokRepo.catatStokMasuk(
        obatId: diA.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-SO-A',
        tanggalEdInput: '12/2028',
        satuan: diA.satuanList.first,
        qtyInput: 7,
        hargaBeliSatuanInput: 500,
      );
      await rakRepo.saveRak(
        const Rak(
          id: 'rak-op-a',
          kode: 'RAK-OP-A',
          nama: 'Rak OP-A',
          isAktif: true,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
      await rakRepo.saveRak(
        const Rak(
          id: 'rak-op-b',
          kode: 'RAK-OP-B',
          nama: 'Rak OP-B',
          isAktif: false,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
      final rakAktif = await soRepo.listLokasiRakAktif();
      expect(rakAktif, <String>['Rak OP-A'],
          reason: 'opname parsial hanya menawarkan rak aktif dari master');

      await expectLater(
        soRepo.mulaiSesiOpname(modeOpname: ModeOpname.parsialRak),
        throwsA(isA<DomainValidationException>()),
      );
      final sesi = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.parsialRak,
        lokasiRak: 'Rak OP-A',
      );
      expect(sesi.items.length, 1);
      expect(sesi.items.single.obatId, 'o-so-a');
      expect(sesi.opname.cakupanLabel, contains('Rak OP-A'));
    });
  });

  group('Perbaikan audit sync v0.7.0', () {
    Future<(AppDatabase, AppDatabase, SyncRepository, String)>
        pairDevices(_InMemorySyncHub hub) async {
      final utama = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      final pendamping = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      final syncUtama = SyncRepository(
        utama,
        client: _HubClient(hub),
        clock: () => now,
        jurnalRepository: JurnalRepository(utama, clock: () => now),
      );
      await syncUtama.bootstrapAsPrimary(
        serverUrl: 'https://apotek-sync.tailnet.ts.net',
        bootstrapSecret: 'rahasia-uji',
        deviceName: 'Utama',
      );
      final pcode = await syncUtama.createPairingCode();
      final syncPendamping = SyncRepository(
        pendamping,
        client: _HubClient(hub),
        clock: () => now,
        jurnalRepository: JurnalRepository(pendamping, clock: () => now),
      );
      await syncPendamping.claimAsCompanion(
        serverUrl: 'https://apotek-sync.tailnet.ts.net',
        pairingCode: pcode.pairingCode,
        deviceName: 'Pendamping',
      );
      final deviceIdUtama = (await syncUtama.getSyncState()).deviceId;
      return (utama, pendamping, syncPendamping, deviceIdUtama);
    }

    test('Event beracun di tengah halaman dicatat, event lain tetap jalan',
        () async {
      final hub = _InMemorySyncHub();
      final (utama, pendamping, syncPendamping, deviceIdUtama) =
          await pairDevices(hub);
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      hub.injectEvent(
        eventType: 'rak_upserted',
        sourceDeviceId: deviceIdUtama,
        eventId: 'ev-rak-1',
        payload: <String, Object?>{
          'rak': <String, Object?>{
            'id': 'rak-remote-1',
            'kode': 'RAK-R1',
            'nama': 'Rak Remote 1',
            'zona_suhu': null,
            'is_aktif': 1,
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-01T00:00:00Z',
          },
        },
      );
      hub.injectEvent(
        eventType: 'jurnal_posted',
        sourceDeviceId: deviceIdUtama,
        eventId: 'ev-beracun',
        payload: <String, Object?>{
          'jurnal': <String, Object?>{
            'id': 'jurnal-beracun',
            'nomor_jurnal': 'JU-BERACUN-1',
            'tanggal': '2026-12-09',
            'tanggal_kas': '2026-12-09',
            'waktu_posting': '2026-12-09T10:00:00.000Z',
            'tipe_sumber': 'koreksi',
            'sumber_id': 'jurnal-beracun',
            'kunci_idempoten': 'uji:jurnal-beracun',
            'jumlah_baris': 2,
            'total_debit': 5000,
            'total_kredit': 4000,
            'created_at': '2026-12-09T10:00:00.000Z',
          },
          'baris': <Map<String, Object?>>[],
        },
      );
      hub.injectEvent(
        eventType: 'rak_upserted',
        sourceDeviceId: deviceIdUtama,
        eventId: 'ev-rak-2',
        payload: <String, Object?>{
          'rak': <String, Object?>{
            'id': 'rak-remote-2',
            'kode': 'RAK-R2',
            'nama': 'Rak Remote 2',
            'zona_suhu': null,
            'is_aktif': 1,
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-01T00:00:00Z',
          },
        },
      );

      final result = await syncPendamping.syncNow();
      expect(result.failedCount, 1);
      expect(result.pulledCount, 3);
      expect(result.appliedCount, 2);
      final rakIds = (await pendamping.db.query('rak'))
          .map((r) => r['id'])
          .toSet();
      expect(rakIds, containsAll(<String>['rak-remote-1', 'rak-remote-2']));
      expect(
        await pendamping.db.query(
          'jurnal',
          where: 'id = ?',
          whereArgs: <Object?>['jurnal-beracun'],
        ),
        isEmpty,
      );

      final tiket = await pendamping.db.query(
        'sync_konflik',
        where: "tipe_konflik = 'jurnal_beracun'",
      );
      expect(tiket.length, 1);
      expect(tiket.single['entitas_id'], 'ev-beracun');
      expect(tiket.single['ringkasan'], contains('gagal diterapkan'));
      final gagal = await pendamping.db.query(
        'sync_applied_events',
        where: 'event_id = ?',
        whereArgs: <Object?>['ev-beracun'],
      );
      expect(gagal.single['status'], 'gagal');

      final state = await syncPendamping.getSyncState();
      expect(state.lastPulledSeq, 3,
          reason: 'cursor tetap maju walau ada event gagal');

      // Sync ulang tidak menggandakan tiket dan tidak mengulang event.
      final again = await syncPendamping.syncNow();
      expect(again.failedCount, 0);
      expect(
        (await pendamping.db.query(
          'sync_konflik',
          where: "tipe_konflik = 'jurnal_beracun'",
        ))
            .length,
        1,
      );
    });

    test('Final beku nominal sama dengan id berbeda dipertahankan tanpa tiket',
        () async {
      final hub = _InMemorySyncHub();
      final (utama, pendamping, syncPendamping, deviceIdUtama) =
          await pairDevices(hub);
      addTearDown(utama.close);
      addTearDown(pendamping.close);

      final kasAkunId = (await pendamping.db.query(
        'akun',
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
      ))
          .single['id'] as String;

      // Final beku lokal di perangkat pendamping.
      await pendamping.db.insert('saldo_awal_akun', <String, Object?>{
        'id': 'final-lokal-sama',
        'akun_id': kasAkunId,
        'tanggal_bukti': '2026-12-01',
        'nominal': 5000000,
        'no_bukti': 'BA-LOKAL',
        'status': 'final',
        'dibekukan_pada': '2026-12-05T00:00:00Z',
        'created_at': '2026-12-05T00:00:00Z',
        'updated_at': '2026-12-05T00:00:00Z',
      });

      hub.injectEvent(
        eventType: 'saldo_awal_difinalisasi',
        sourceDeviceId: deviceIdUtama,
        eventId: 'ev-saldo-sama',
        payload: <String, Object?>{
          'dibekukan_pada': '2026-12-10T09:00:00.000Z',
          'baris': <Map<String, Object?>>[
            <String, Object?>{
              'id': 'final-remote-sama',
              'akun_id': kasAkunId,
              'tanggal_bukti': '2026-12-01',
              'nominal': 5000000,
              'no_bukti': 'BA-REMOTE',
              'keterangan': null,
              'created_at': '2026-12-06T00:00:00.000Z',
            },
          ],
        },
      );

      await syncPendamping.syncNow();
      final rows = await pendamping.db.query(
        'saldo_awal_akun',
        where: 'akun_id = ?',
        whereArgs: <Object?>[kasAkunId],
      );
      expect(rows.length, 1);
      expect(rows.single['id'], 'final-lokal-sama');
      expect(rows.single['nominal'], 5000000,
          reason: 'final beku tidak boleh diubah tanpa jurnal koreksi');
      expect(
        await pendamping.db.query(
          'sync_konflik',
          where: "tipe_konflik = 'konflik_saldo_awal_nominal'",
        ),
        isEmpty,
        reason: 'nominal sama bukan konflik',
      );
    });
  });
}
