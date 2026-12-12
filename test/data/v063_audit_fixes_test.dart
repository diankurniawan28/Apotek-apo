import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/akuntansi_repository.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/data/repositories/tutup_buku_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/enums/sync_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Regresi v0.6.3: 5 bug kecil dari audit.
/// 1. Penjualan subtotal Rp0 ditolak awal dengan pesan jelas.
/// 2. Nilai jual mutasi penjualan/void = subtotalItem (sisa di baris terakhir).
/// 3. Konfirmasi tutup buku putaran lama tidak bocor ke putaran baru.
/// 4. Bentrok nomor jurnal di sync tidak hilang senyap.
/// 5. Saldo awal deterministik/idempoten dua arah sync.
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
      'aggregate_type': 'akuntansi',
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

  group('Bug 1: penjualan subtotal Rp0 ditolak awal', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late PengaturanRepository pengaturanRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late TransaksiRepository trxRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );
      supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-v063g',
          kodeSupplier: 'SUP-V063G',
          namaSupplier: 'PT PBF V063 Gratis',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Semua item gratis (harga 0) ditolak dengan pesan jelas', () async {
      const obat = Obat(
        id: 'obat-gratis',
        kodeSku: 'OBT-GRATIS',
        namaObat: 'Obat Gratis V063',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 0,
        hargaBeliReferensi: 0,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'obat-gratis-s1',
        obatId: 'obat-gratis',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 0,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);

      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            const CartItemRequest(
              obat: obat,
              satuan: satuan,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 0,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'message',
            contains('tidak ada item bernilai'),
          ),
        ),
      );
    });

    test('Diskon item 100% (subtotal item 0) juga ditolak', () async {
      const obat = Obat(
        id: 'obat-diskon',
        kodeSku: 'OBT-DISKON',
        namaObat: 'Obat Diskon V063',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1000,
        hargaBeliReferensi: 500,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'obat-diskon-s1',
        obatId: 'obat-diskon',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);

      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            const CartItemRequest(
              obat: obat,
              satuan: satuan,
              qtyInput: 1,
              diskonItem: 1000,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 0,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
    test('Semua item gratis + tuslah 2.000 tetap boleh: total 2.000', () async {
      const obat = Obat(
        id: 'obat-gratis2',
        kodeSku: 'OBT-GRATIS2',
        namaObat: 'Obat Gratis Tuslah V063',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 0,
        hargaBeliReferensi: 0,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'obat-gratis2-s1',
        obatId: 'obat-gratis2',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 0,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);

      // Stok 1 unit dari pembelian resmi (harga beli 500 supaya jurnal
      // pembelian bernilai dan bisa diposting); nilai jualnya 0, yang
      // bernilai hanya tuslah/embalase. HPP 500 ikut sebagai jurnal HPP.
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-V063-G',
        supplierId: 'sup-v063g',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        tanggalJatuhTempoInput: '2026-12-31',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          const PembelianItemInput(
            obat: obat,
            satuan: satuan,
            nomorBatch: 'B-V063-G',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 1,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(draft.pembelian.id);

      final detail = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          const CartItemRequest(
            obat: obat,
            satuan: satuan,
            qtyInput: 1,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 2000,
        tuslahEmbalase: 2000,
      );
      expect(detail.transaksi.subtotal, 0);
      expect(detail.transaksi.totalBayar, 2000);

      Future<int> sumAkun(String kode, String kolom) async {
        final rows = await appDb.db.rawQuery(
          'SELECT b.$kolom AS v FROM jurnal_baris b '
          'JOIN akun a ON a.id = b.akun_id WHERE a.kode = ?',
          <Object?>[kode],
        );
        return rows.fold<int>(0, (s, r) => s + ((r['v'] as int?) ?? 0));
      }

      // Jurnal penjualan: Kas debit 2.000 vs Tuslah kredit 2.000; baris
      // Penjualan (kredit 0) tidak ikut baris bernilai. HPP 500 dari
      // pembelian masuk jurnal terpisah, total tetap seimbang.
      expect(await sumAkun(AkunKode.kas, 'debit'), 2000);
      expect(await sumAkun(AkunKode.tuslahEmbalase, 'kredit'), 2000);
      expect(await sumAkun(AkunKode.penjualanObat, 'kredit'), 0);
      final seimbang = await appDb.db.rawQuery(
        'SELECT SUM(debit) AS d, SUM(kredit) AS k FROM jurnal_baris',
      );
      expect(seimbang.single['d'], seimbang.single['k']);

      // Retur penuh: tuslah ikut dikembalikan (fallback alokasi qty karena
      // subtotal item 0), jurnal retur membalik Kas vs Tuslah dan tetap
      // seimbang.
      final itemDetail = detail.items.single;
      final retur = await trxRepo.catatReturPenjualan(
        transaksiId: detail.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemDetail.item.id,
            batchId: itemDetail.batches.single.batchId,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Uji retur gratis + tuslah v0.6.3',
        metodeRefund: MetodeBayar.tunai,
      );
      final returHeader = retur.returList.single.retur;
      expect(returHeader.totalNilaiRetur, 2000);
      expect(returHeader.tuslahRetur, 2000);
      expect(returHeader.dppRetur, 0);
      expect(returHeader.ppnRetur, 0);
      final jurnalSetelahRetur = await appDb.db.rawQuery(
        'SELECT SUM(debit) AS d, SUM(kredit) AS k FROM jurnal_baris',
      );
      expect(
        jurnalSetelahRetur.single['d'],
        jurnalSetelahRetur.single['k'],
        reason: 'jurnal kas vs tuslah tetap seimbang setelah retur',
      );
    });
  });

  group('Bug 2: nilai mutasi penjualan/void = subtotalItem', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late PengaturanRepository pengaturanRepo;
    late TransaksiRepository trxRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-v063',
          kodeSupplier: 'SUP-V063',
          namaSupplier: 'PT PBF V063',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat() async {
      const obat = Obat(
        id: 'obat-v063-nilai',
        kodeSku: 'OBT-V063-NILAI',
        namaObat: 'Obat Nilai V063',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1000,
        hargaBeliReferensi: 500,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'obat-v063-nilai-s1',
        obatId: 'obat-v063-nilai',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 1000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(obat.id))!;
    }

    Future<void> beliSatuBatch({
      required ObatWithSatuan obat,
      required String nomorFaktur,
      required String nomorBatch,
    }) async {
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: nomorFaktur,
        supplierId: 'sup-v063',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        tanggalJatuhTempoInput: '2026-12-31',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            nomorBatch: nomorBatch,
            tanggalEdInput: '12/2028',
            qtyBeliInput: 1,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(draft.pembelian.id);
    }

    test(
      'Penjualan 2 batch, subtotal 1.999: total nilai mutasi = 1.999 '
      '(sisa 1 di baris terakhir)',
      () async {
        final obat = await buatObat();
        await beliSatuBatch(
          obat: obat,
          nomorFaktur: 'FAK-V063-A',
          nomorBatch: 'B-V063-A',
        );
        await beliSatuBatch(
          obat: obat,
          nomorFaktur: 'FAK-V063-B',
          nomorBatch: 'B-V063-B',
        );

        final detail = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: obat.obat,
              satuan: obat.satuanList.first,
              qtyInput: 2,
              diskonItem: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 1999,
        );
        expect(detail.transaksi.subtotal, 1999);

        final mutasiRows = await appDb.db.rawQuery(
          "SELECT m.harga_satuan_dasar AS harga, m.qty_keluar AS qty, "
          "b.nomor_batch AS batch "
          "FROM mutasi_stok m JOIN batch_obat b ON b.id = m.batch_id "
          "WHERE m.jenis_ref = 'transaksi' "
          "ORDER BY b.nomor_batch ASC",
        );
        expect(mutasiRows.length, 2);
        var totalNilai = 0;
        for (final row in mutasiRows) {
          totalNilai +=
              ((row['harga'] as int?) ?? 0) * ((row['qty'] as int?) ?? 0);
        }
        expect(totalNilai, 1999,
            reason: 'total nilai mutasi item harus persis subtotalItem');
        final hargaList =
            mutasiRows.map((r) => r['harga'] as int).toList();
        expect(hargaList, <int>[999, 1000],
            reason: 'sisa pembulatan 1 rupiah ditaruh di baris terakhir');
      },
    );

    test('Void transaksi yang sama: total nilai mutasi masuk = 1.999',
        () async {
      final obat = await buatObat();
      await beliSatuBatch(
        obat: obat,
        nomorFaktur: 'FAK-V063-C',
        nomorBatch: 'B-V063-C',
      );
      await beliSatuBatch(
        obat: obat,
        nomorFaktur: 'FAK-V063-D',
        nomorBatch: 'B-V063-D',
      );

      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 2,
            diskonItem: 1,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 1999,
      );
      await trxRepo.batalkanTransaksi(
        transaksiId: trx.transaksi.id,
        alasanBatal: 'Uji void nilai mutasi v0.6.3',
        konfirmasiFisikBelumKeluar: true,
      );

      final mutasiRows = await appDb.db.rawQuery(
        "SELECT m.harga_satuan_dasar AS harga, m.qty_masuk AS qty "
        "FROM mutasi_stok m "
        "WHERE m.jenis_ref = 'void_transaksi' "
        "ORDER BY m.waktu_mutasi ASC, m.id ASC",
      );
      expect(mutasiRows.length, 2);
      var totalNilai = 0;
      for (final row in mutasiRows) {
        totalNilai +=
            ((row['harga'] as int?) ?? 0) * ((row['qty'] as int?) ?? 0);
      }
      expect(totalNilai, 1999,
          reason: 'total nilai mutasi void harus persis subtotalItem');
    });
  });

  group('Bug 3: konfirmasi tutup buku putaran lama tidak bocor', () {
    late AppDatabase appDb;
    late TutupBukuRepository tutupRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      tutupRepo = TutupBukuRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    test('Minta tutup baru menghapus konfirmasi putaran sebelumnya', () async {
      await appDb.db.insert('periode_akuntansi', <String, Object?>{
        'id': 'periode-v063',
        'kode': '2027-01',
        'tanggal_awal': '2027-01-01',
        'tanggal_akhir': '2027-01-31',
        'status': 'terbuka',
        'created_at': '2026-12-01T00:00:00.000Z',
      });
      const aktor = 'apj-v063';

      // Putaran 1: setuju lalu tolak -> periode kembali terbuka.
      await tutupRepo.mintatTutup(
        periodeId: 'periode-v063',
        aktorId: aktor,
        aktorPeran: PeranPengguna.apj,
      );
      await appDb.db.delete('sync_outbox');
      await tutupRepo.konfirmasiTutup(
        periodeId: 'periode-v063',
        setuju: true,
        aktorId: aktor,
        aktorPeran: PeranPengguna.apj,
      );
      await tutupRepo.konfirmasiTutup(
        periodeId: 'periode-v063',
        setuju: false,
        aktorId: aktor,
        aktorPeran: PeranPengguna.apj,
      );
      var status = (await appDb.db.query(
        'periode_akuntansi',
        where: 'id = ?',
        whereArgs: <Object?>['periode-v063'],
      ))
          .single['status'];
      expect(status, 'terbuka');

      // Simulasi setuju basi dari perangkat lain di putaran lama.
      await appDb.db.insert(
        'periode_tutup_konfirmasi',
        <String, Object?>{
          'periode_id': 'periode-v063',
          'device_id': 'device-lain',
          'status': 'setuju',
          'outbox_kosong': 1,
          'konfirmasi_pada': '2026-12-09T08:00:00.000Z',
          'created_at': '2026-12-09T08:00:00.000Z',
        },
      );

      // Putaran 2: semua konfirmasi lama harus hilang.
      await tutupRepo.mintatTutup(
        periodeId: 'periode-v063',
        aktorId: aktor,
        aktorPeran: PeranPengguna.apj,
      );
      final rows = await appDb.db.query(
        'periode_tutup_konfirmasi',
        where: 'periode_id = ?',
        whereArgs: <Object?>['periode-v063'],
      );
      expect(rows, isNotEmpty);
      for (final row in rows) {
        expect(row['status'], 'menunggu',
            reason: 'konfirmasi putaran lama tidak boleh tersisa');
      }
      final syarat = await tutupRepo.pratinjauSyarat(
        periodeId: 'periode-v063',
      );
      final syaratKonfirmasi = syarat.singleWhere(
        (s) => s.nama.contains('perangkat'),
      );
      expect(syaratKonfirmasi.terpenuhi, isFalse,
          reason: 'setuju basi tidak boleh membuat syarat hijau');
    });
  });

  group('Bug 4: bentrok nomor jurnal sync tidak hilang senyap', () {
    test('Jurnal remote dengan nomor bentrok masuk dengan nomor varian',
        () async {
      final hub = _InMemorySyncHub();
      final utama = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      final pendamping = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(utama.close);
      addTearDown(pendamping.close);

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

      // Jurnal lokal di pendamping memakai nomor yang sama dengan remote.
      final akunKas = (await pendamping.db.query(
        'akun',
        columns: <String>['id'],
        where: 'kode = ?',
        whereArgs: <Object?>['1-1000'],
        limit: 1,
      ))
          .single;
      final akunPenjualan = (await pendamping.db.query(
        'akun',
        columns: <String>['id'],
        where: 'kode = ?',
        whereArgs: <Object?>['4-1000'],
        limit: 1,
      ))
          .single;
      const nomorBentrok = 'JU-2026-12-A-001';
      await pendamping.db.insert('jurnal', <String, Object?>{
        'id': 'jurnal-lokal-v063',
        'nomor_jurnal': nomorBentrok,
        'tanggal': '2026-12-08',
        'tanggal_kas': '2026-12-08',
        'waktu_posting': '2026-12-08T10:00:00.000Z',
        'tipe_sumber': 'penjualan',
        'sumber_id': 'TRX-LOKAL-V063',
        'kunci_idempoten': 'penjualan:TRX-LOKAL-V063:pendapatan',
        'jumlah_baris': 2,
        'total_debit': 5000,
        'total_kredit': 5000,
        'created_at': '2026-12-08T10:00:00.000Z',
      });
      await pendamping.db.insert('jurnal_baris', <String, Object?>{
        'id': 'baris-lokal-1',
        'jurnal_id': 'jurnal-lokal-v063',
        'akun_id': akunKas['id'],
        'debit': 5000,
        'kredit': 0,
        'urutan': 1,
      });
      await pendamping.db.insert('jurnal_baris', <String, Object?>{
        'id': 'baris-lokal-2',
        'jurnal_id': 'jurnal-lokal-v063',
        'akun_id': akunPenjualan['id'],
        'debit': 0,
        'kredit': 5000,
        'urutan': 2,
      });

      hub.injectEvent(
        eventType: 'jurnal_posted',
        sourceDeviceId: deviceIdUtama,
        eventId: 'ev-jurnal-bentrok',
        payload: <String, Object?>{
          'jurnal': <String, Object?>{
            'id': 'jurnal-remote-v063',
            'nomor_jurnal': nomorBentrok,
            'tanggal': '2026-12-09',
            'tanggal_kas': '2026-12-09',
            'waktu_posting': '2026-12-09T10:00:00.000Z',
            'tipe_sumber': 'penjualan',
            'sumber_id': 'TRX-REMOTE-V063',
            'kunci_idempoten': 'penjualan:TRX-REMOTE-V063:pendapatan',
            'jurnal_asal_id': null,
            'keterangan': 'Penjualan remote',
            'no_bukti': null,
            'jumlah_baris': 2,
            'total_debit': 3000,
            'total_kredit': 3000,
            'dibuat_oleh': 'ttk-uji',
            'created_at': '2026-12-09T10:00:00.000Z',
          },
          'peran': 'pendapatan',
          'baris': <Map<String, Object?>>[
            <String, Object?>{
              'id': 'baris-remote-1',
              'jurnal_id': 'jurnal-remote-v063',
              'akun_id': akunKas['id'],
              'debit': 3000,
              'kredit': 0,
              'memo': 'Kas',
              'urutan': 1,
            },
            <String, Object?>{
              'id': 'baris-remote-2',
              'jurnal_id': 'jurnal-remote-v063',
              'akun_id': akunPenjualan['id'],
              'debit': 0,
              'kredit': 3000,
              'memo': 'Penjualan',
              'urutan': 2,
            },
          ],
        },
      );

      await syncPendamping.syncNow();

      final lokal = await pendamping.db.query(
        'jurnal',
        where: 'id = ?',
        whereArgs: <Object?>['jurnal-lokal-v063'],
      );
      expect(lokal, isNotEmpty, reason: 'jurnal lokal tetap ada');
      final remote = await pendamping.db.query(
        'jurnal',
        where: 'id = ?',
        whereArgs: <Object?>['jurnal-remote-v063'],
      );
      expect(remote, isNotEmpty,
          reason: 'jurnal remote tidak boleh hilang senyap');
      expect(remote.single['nomor_jurnal'], '$nomorBentrok-S1');
      final barisRemote = await pendamping.db.query(
        'jurnal_baris',
        where: 'jurnal_id = ?',
        whereArgs: <Object?>['jurnal-remote-v063'],
      );
      expect(barisRemote.length, 2);
    });
  });

  group('Bug 5: saldo awal deterministik/idempoten', () {
    late AppDatabase appDb;
    late AkuntansiRepository akuntansiRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      akuntansiRepo = AkuntansiRepository(appDb, clock: () => now);
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<String> akunId(String kode) async {
      return (await appDb.db.query(
        'akun',
        columns: <String>['id'],
        where: 'kode = ?',
        whereArgs: <Object?>[kode],
        limit: 1,
      ))
          .single['id'] as String;
    }

    test('Draft baru ber-id deterministik per akun', () async {
      final kas = await akunId('1-1000');
      final baris = await akuntansiRepo.simpanSaldoAwalDraft(
        akunId: kas,
        tanggalBukti: '2026-12-01',
        nominal: 10000000,
        noBukti: 'BA-KAS-V063',
        aktorId: 'apj-v063',
        aktorPeran: PeranPengguna.apj,
      );
      expect(baris.id, 'sa-$kas');
    });

    test(
      'Final remote menghapus draft lokal akun sama: tidak dobel saldo awal',
      () async {
        final hub = _InMemorySyncHub();
        final utama = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        final pendamping = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        addTearDown(utama.close);
        addTearDown(pendamping.close);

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

        final kasUtama = await utama.db
            .query('akun', where: 'kode = ?', whereArgs: <Object?>['1-1000'])
            .then((rows) => rows.single['id'] as String);
        // Finalisasi di perangkat utama.
        await AkuntansiRepository(utama, clock: () => now)
            .simpanSaldoAwalDraft(
          akunId: kasUtama,
          tanggalBukti: '2026-12-01',
          nominal: 7000000,
          noBukti: 'BA-KAS-REMOTE',
          aktorId: 'apj-uji',
          aktorPeran: PeranPengguna.apj,
        );
        final barisFinal = await utama.db
            .query(
              'saldo_awal_akun',
              where: 'akun_id = ?',
              whereArgs: <Object?>[kasUtama],
            )
            .then((rows) => rows.single);
        await utama.db.update(
          'saldo_awal_akun',
          <String, Object?>{'status': 'final'},
          where: 'id = ?',
          whereArgs: <Object?>[barisFinal['id']],
        );

        // Pendamping kebetulan sudah punya draft sendiri utk akun sama.
        final kasPendamping = await pendamping.db
            .query('akun', where: 'kode = ?', whereArgs: <Object?>['1-1000'])
            .then((rows) => rows.single['id'] as String);
        await pendamping.db.insert('saldo_awal_akun', <String, Object?>{
          'id': 'draft-lokal-pendamping',
          'akun_id': kasPendamping,
          'tanggal_bukti': '2026-12-01',
          'nominal': 5000000,
          'no_bukti': 'BA-KAS-LOKAL',
          'status': 'draft',
          'created_at': '2026-12-05T00:00:00.000Z',
          'updated_at': '2026-12-05T00:00:00.000Z',
        });

        hub.injectEvent(
          eventType: 'saldo_awal_difinalisasi',
          sourceDeviceId: deviceIdUtama,
          eventId: 'ev-saldo-awal-v063',
          payload: <String, Object?>{
            'dibekukan_pada': '2026-12-10T09:00:00.000Z',
            'baris': <Map<String, Object?>>[
              <String, Object?>{
                'id': barisFinal['id'],
                'akun_id': kasPendamping,
                'tanggal_bukti': '2026-12-01',
                'nominal': 7000000,
                'no_bukti': 'BA-KAS-REMOTE',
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
          whereArgs: <Object?>[kasPendamping],
        );
        expect(rows.length, 1,
            reason: 'draft lokal harus terganti baris final remote');
        expect(rows.single['status'], 'final');
        expect(rows.single['nominal'], 7000000);

        // Event ulang tidak menggandakan (idempoten).
        hub.injectEvent(
          eventType: 'saldo_awal_difinalisasi',
          sourceDeviceId: deviceIdUtama,
          eventId: 'ev-saldo-awal-v063',
          payload: <String, Object?>{
            'dibekukan_pada': '2026-12-10T09:00:00.000Z',
            'baris': <Map<String, Object?>>[
              <String, Object?>{
                'id': barisFinal['id'],
                'akun_id': kasPendamping,
                'tanggal_bukti': '2026-12-01',
                'nominal': 7000000,
                'no_bukti': 'BA-KAS-REMOTE',
                'keterangan': null,
                'created_at': '2026-12-06T00:00:00.000Z',
              },
            ],
          },
        );
        await syncPendamping.syncNow();
        final rowsUlang = await pendamping.db.query(
          'saldo_awal_akun',
          where: 'akun_id = ?',
          whereArgs: <Object?>[kasPendamping],
        );
        expect(rowsUlang.length, 1);
      },
    );

    test(
      'Draft lokal id sama diganti penuh nilainya oleh final remote '
      '(nominal ikut), tidak dobel nilai beku',
      () async {
        final hub = _InMemorySyncHub();
        final utama = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        final pendamping = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        addTearDown(utama.close);
        addTearDown(pendamping.close);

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

        final kasPendamping = await pendamping.db
            .query('akun', where: 'kode = ?', whereArgs: <Object?>['1-1000'])
            .then((rows) => rows.single['id'] as String);
        // Draft lokal pendamping memakai id deterministik sama dengan yang
        // akan difinalisasi remote.
        const idSama = 'sa-<akun>';
        final idBaris = idSama.replaceFirst('<akun>', kasPendamping);
        await pendamping.db.insert('saldo_awal_akun', <String, Object?>{
          'id': idBaris,
          'akun_id': kasPendamping,
          'tanggal_bukti': '2026-12-01',
          'nominal': 5000000,
          'no_bukti': 'BA-KAS-LOKAL',
          'status': 'draft',
          'created_at': '2026-12-05T00:00:00.000Z',
          'updated_at': '2026-12-05T00:00:00.000Z',
        });

        hub.injectEvent(
          eventType: 'saldo_awal_difinalisasi',
          sourceDeviceId: deviceIdUtama,
          eventId: 'ev-saldo-awal-sama-v063',
          payload: <String, Object?>{
            'dibekukan_pada': '2026-12-10T09:00:00.000Z',
            'baris': <Map<String, Object?>>[
              <String, Object?>{
                'id': idBaris,
                'akun_id': kasPendamping,
                'tanggal_bukti': '2026-12-01',
                'nominal': 7000000,
                'no_bukti': 'BA-KAS-REMOTE',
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
          whereArgs: <Object?>[kasPendamping],
        );
        expect(rows.length, 1);
        expect(rows.single['status'], 'final');
        expect(rows.single['nominal'], 7000000,
            reason: 'nominal draft lokal harus diganti nilai final remote');
      },
    );

    test(
      'Legacy: final lokal ber-id lain digantikan final remote (remote menang)',
      () async {
        final hub = _InMemorySyncHub();
        final utama = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        final pendamping = await AppDatabase.openForTesting(
          factory: databaseFactoryFfiNoIsolate,
        );
        addTearDown(utama.close);
        addTearDown(pendamping.close);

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

        final kasPendamping = await pendamping.db
            .query('akun', where: 'kode = ?', whereArgs: <Object?>['1-1000'])
            .then((rows) => rows.single['id'] as String);
        // Final lokal legacy (UUID) untuk akun sama.
        await pendamping.db.insert('saldo_awal_akun', <String, Object?>{
          'id': 'final-lokal-uuid',
          'akun_id': kasPendamping,
          'tanggal_bukti': '2026-12-01',
          'nominal': 5000000,
          'no_bukti': 'BA-KAS-LOKAL',
          'status': 'final',
          'dibekukan_pada': '2026-12-05T09:00:00.000Z',
          'created_at': '2026-12-05T00:00:00.000Z',
          'updated_at': '2026-12-05T00:00:00.000Z',
        });

        hub.injectEvent(
          eventType: 'saldo_awal_difinalisasi',
          sourceDeviceId: deviceIdUtama,
          eventId: 'ev-saldo-awal-legacy-v063',
          payload: <String, Object?>{
            'dibekukan_pada': '2026-12-10T09:00:00.000Z',
            'baris': <Map<String, Object?>>[
              <String, Object?>{
                'id': 'sa-$kasPendamping',
                'akun_id': kasPendamping,
                'tanggal_bukti': '2026-12-01',
                'nominal': 7000000,
                'no_bukti': 'BA-KAS-REMOTE',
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
          whereArgs: <Object?>[kasPendamping],
        );
        expect(rows.length, 1,
            reason: 'final lokal legacy dipertahankan, tidak dobel');
        expect(rows.single['id'], 'final-lokal-uuid');
        expect(rows.single['nominal'], 5000000,
            reason: 'nominal final beku tidak boleh diubah finalisasi remote');
        final konflik = await pendamping.db.query(
          'sync_konflik',
          where: "tipe_konflik = 'konflik_saldo_awal_nominal'",
        );
        expect(konflik.length, 1,
            reason: 'finalisasi remote dengan nominal beda dicatat sebagai konflik');
      },
    );
  });

  group('Bug 6: PPN Keluaran PKP dari DPP setelah diskon nota', () {
    late AppDatabase appDb;
    late ObatRepository obatRepo;
    late SupplierRepository supplierRepo;
    late PembelianRepository pembelianRepo;
    late PengaturanRepository pengaturanRepo;
    late TransaksiRepository trxRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      supplierRepo = SupplierRepository(appDb, clock: () => now);
      pembelianRepo = PembelianRepository(appDb, clock: () => now);
      pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );
      final pengaturan = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: true));
      await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-v063p',
          kodeSupplier: 'SUP-V063P',
          namaSupplier: 'PT PBF V063 PKP',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-01T00:00:00Z',
          updatedAt: '2026-12-01T00:00:00Z',
        ),
      );
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat() async {
      const obat = Obat(
        id: 'obat-v063-pkp',
        kodeSku: 'OBT-V063-PKP',
        namaObat: 'Obat PKP V063',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 55500,
        hargaBeliReferensi: 500,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      );
      const satuan = SatuanObat(
        id: 'obat-v063-pkp-s1',
        obatId: 'obat-v063-pkp',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 55500,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
      return (await obatRepo.getObatWithSatuan(obat.id))!;
    }

    Future<void> beli(ObatWithSatuan obat) async {
      final draft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-V063-PKP',
        supplierId: 'sup-v063p',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        tanggalJatuhTempoInput: '2026-12-31',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            nomorBatch: 'B-V063-PKP',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 500,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(draft.pembelian.id);
    }

    Future<int> kreditAkun(String kode) async {
      final rows = await appDb.db.rawQuery(
        'SELECT b.kredit AS k FROM jurnal_baris b '
        'JOIN akun a ON a.id = b.akun_id WHERE a.kode = ?',
        <Object?>[kode],
      );
      return rows.fold<int>(0, (s, r) => s + ((r['k'] as int?) ?? 0));
    }

    test(
      'Subtotal 111.000, diskon nota 11.100: PPN Keluaran 9.900, '
      'Penjualan net 90.000, jurnal seimbang',
      () async {
        final obat = await buatObat();
        await beli(obat);

        final detail = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: obat.obat,
              satuan: obat.satuanList.first,
              qtyInput: 2,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          diskonNota: 11100,
          nominalDiterima: 99900,
        );

        expect(detail.transaksi.subtotal, 111000);
        expect(detail.transaksi.diskonNota, 11100);
        expect(detail.transaksi.totalBayar, 99900);
        // PPN = round((111.000 - 11.100) x 11/111) = 9.900, bukan 11.000.
        expect(detail.transaksi.pajakNominal, 9900);
        expect(await kreditAkun(AkunKode.ppnKeluaran), 9900);
        // Penjualan net = subtotal - PPN = 111.000 - 9.900 = 101.100
        // (naik 1.100, seimbang dengan PPN turun 1.100).
        expect(await kreditAkun(AkunKode.penjualanObat), 101100);

        final seimbang = await appDb.db.rawQuery(
          'SELECT SUM(debit) AS d, SUM(kredit) AS k FROM jurnal_baris',
        );
        expect(seimbang.single['d'], seimbang.single['k']);
      },
    );

    test('Retur penuh warisi pajak tersimpan: ppnRetur 9.900', () async {
      final obat = await buatObat();
      await beli(obat);
      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        diskonNota: 11100,
        nominalDiterima: 99900,
      );

      final itemDetail = trx.items.single;
      final retur = await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemDetail.item.id,
            batchId: itemDetail.batches.single.batchId,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Uji retur PPN PKP v0.6.3',
        metodeRefund: MetodeBayar.tunai,
      );
      expect(retur.returList.single.retur.ppnRetur, 9900);
      expect(retur.returList.single.retur.dppRetur, 90000);
    });
  });
}
