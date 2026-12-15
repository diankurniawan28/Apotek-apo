import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/buku_kas_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/sync_models.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/domain/utils/tanggal_ed_parser.dart';
import 'package:apotek_app/services/sync_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _harga = 10000;
const _biaya = 6000;
const _obatId = 'p1-obat-bebas';
const _batchAwal = 'P1-ED-AWAL';
const _batchAkhir = 'P1-ED-AKHIR';
const _satuan = SatuanObat(
  id: 'p1-tablet',
  obatId: _obatId,
  namaSatuan: 'Tablet',
  faktorKeDasar: 1,
  isSatuanDasar: true,
  hargaJual: _harga,
  isSatuanJualDefault: true,
);
final _tanggalMulai = DateTime(2026, 7, 1, 8);

void main() {
  sqfliteFfiInit();
  test('Fixture riwayat P1 melalui server sinkronisasi sementara', () async {
    final mode = Platform.environment['APOTEK_P1_MODE']!;
    final version = Platform.environment['APOTEK_P1_VERSION']!;
    final tempat = Directory(Platform.environment['APOTEK_P1_DIRECTORY']!);
    final url = Platform.environment['APOTEK_P1_SERVER']!;
    final uri = Uri.parse(url);
    expect((uri.scheme, uri.host, uri.hasPort, uri.path, uri.query),
        ('http', '127.0.0.1', true, '', ''));
    final secret = Platform.environment['APOTEK_P1_BOOTSTRAP']!;
    final client = HttpSyncClient();
    expect((await client.checkHealth(url)).latestServerSeq, 0,
        reason: 'Gunakan server uji yang baru dan kosong');
    expect(_tanggalMulai.timeZoneOffset, const Duration(hours: 7));

    final scratch = await Directory.systemTemp.createTemp('apotek-fixture-p1-');
    try {
      final penerima = await _bukaDb(scratch, 'penerima');
      try {
        if (mode == 'replay') {
          await _isiUlang(client, url, secret, version, tempat, penerima);
        } else {
          final sumber = await _bukaDb(scratch, 'sumber');
          try {
            await _hasilkan(client, url, secret, version, tempat, sumber, penerima,
                penuh: mode == 'full');
          } finally {
            await sumber.close();
          }
        }
      } finally {
        await penerima.close();
      }
    } finally {
      await scratch.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 35)));
}

Future<AppDatabase> _bukaDb(Directory scratch, String nama) => AppDatabase.openAtPath(
  '${scratch.path}/$nama.sqlite',
  factory: databaseFactoryFfiNoIsolate,
);

Future<SyncRepository> _pasangkanPendamping(
  HttpSyncClient client, String url, String token, AppDatabase db,
) async {
  final kode = await client.createPairingCode(serverUrl: url, authToken: token);
  final penerima = SyncRepository(db, client: client);
  await penerima.claimAsCompanion(
    serverUrl: url, pairingCode: kode.pairingCode, deviceName: 'Pendamping P1',
  );
  return penerima;
}

Future<void> _hasilkan(
  HttpSyncClient client,
  String url,
  String secret,
  String version,
  Directory tempat,
  AppDatabase sumber,
  AppDatabase penerima, {
  required bool penuh,
}) async {
  final hari = penuh ? 100 : 2;
  final notaPerShift = penuh ? 100 : 3;
  final kapasitasBatch = penuh ? 6000 : 4;
  var jam = _tanggalMulai.subtract(const Duration(hours: 1));
  final syncSumber = SyncRepository(sumber, client: client, clock: () => jam);
  final utama = await syncSumber.bootstrapAsPrimary(
    serverUrl: url, bootstrapSecret: secret, deviceName: 'Sumber P1',
  );
  final token = utama.authToken!;
  final syncPenerima = await _pasangkanPendamping(client, url, token, penerima);

  final akun = await PenggunaRepository(sumber, clock: () => jam).buatPengguna(
    nama: 'APJ Fiktif P1', peran: PeranPengguna.apj, pin: _pinSekaliPakai(),
    nomorSipa: 'SIPA-SINTETIS-P1', sipaKadaluarsa: '2099-12-31',
  );
  final waktu = jam.toUtc().toIso8601String();
  final obat = Obat(
    id: _obatId, kodeSku: 'OBT-P1-0001', namaObat: 'Obat Bebas Contoh P1',
    golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
    wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
    hargaJualDasar: _harga, hargaBeliReferensi: _biaya,
    createdAt: waktu, updatedAt: waktu,
  );
  await ObatRepository(sumber, clock: () => jam).saveObat(obat: obat, satuanList: [_satuan]);
  final stok = StokRepository(sumber, clock: () => jam);
  for (final (nomor, ed) in [(_batchAwal, '01/2027'), (_batchAkhir, '02/2027')]) {
    await stok.catatStokMasuk(
      obatId: obat.id, jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: nomor, tanggalEdInput: ed, satuan: _satuan,
      qtyInput: kapasitasBatch, hargaBeliSatuanInput: _biaya,
    );
  }
  final shiftRepo = ShiftRepository(sumber, clock: () => jam);
  final kasir = TransaksiRepository(sumber, clock: () => jam);
  final catatan = <String>[];
  Future<void> jual(int indeksHari, int banyak, int sudahTerjual) async {
    jam = _tanggalMulai.add(Duration(days: indeksHari));
    final shift = await shiftRepo.bukaShift(penggunaId: akun.id, modalAwal: 0);
    for (var indeks = 0; indeks < banyak; indeks++) {
      jam = jam.add(const Duration(seconds: 1));
      final nota = await kasir.simpanPenjualan(
        items: [CartItemRequest(obat: obat, satuan: _satuan, qtyInput: 1)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai, nominalDiterima: _harga,
        shiftId: shift.id, petugasId: akun.id,
      );
      final batch = sudahTerjual + indeks < kapasitasBatch ? _batchAwal : _batchAkhir;
      expect(nota.items.single.batches.single.nomorBatchSnapshot, batch);
      catatan.add(nota.transaksi.id);
    }
    jam = jam.add(const Duration(hours: 8));
    final hasil = await shiftRepo.tutupShift(
      shiftId: shift.id, aktorId: akun.id, kasFisik: banyak * _harga,
    );
    expect(hasil.ekspektasiKas, banyak * _harga);
    expect(hasil.shift.selisihKas, 0);
  }
  for (var indeks = 0; indeks < hari; indeks++) {
    await jual(indeks, notaPerShift, indeks * notaPerShift);
    if ((indeks + 1) % 10 == 0) stdout.writeln('Shift fixture selesai ${indeks + 1}/$hari');
  }

  final tanggalAkhir = formatIsoDate(jam);
  final awal = await _sinkron(syncSumber, syncPenerima);
  final baseline = await _metrik(sumber, tanggalAkhir);
  final jumlahNota = hari * notaPerShift;
  _periksaAngka(baseline, hari, jumlahNota, kapasitasBatch, notaPerShift);
  expect(await _metrik(penerima, tanggalAkhir), baseline);
  expect(awal['pushed'], awal['pulled']);
  expect(awal['failed'], 0);

  await tempat.create(recursive: true);
  final arsip = File('${tempat.path}/events.jsonl');
  final ekspor = await _ekspor(client, url, token, arsip);
  expect(ekspor, awal['pushed']);

  await jual(hari, 1, jumlahNota);
  final ulang = <Map<String, int>>[];
  for (var putaran = 0; putaran < 3; putaran++) {
    ulang.add(await _sinkron(syncSumber, syncPenerima));
  }
  expect(ulang.first['pushed'], greaterThan(0));
  for (final putaran in ulang.skip(1)) {
    expect((putaran['pushed'], putaran['pulled']), (0, 0));
  }
  final setelah = await _metrik(sumber, formatIsoDate(jam));
  _periksaAngka(setelah, hari + 1, jumlahNota + 1, kapasitasBatch, notaPerShift, probe: true);
  expect(await _metrik(penerima, formatIsoDate(jam)), setelah);
  for (final db in [sumber, penerima]) {
    final bukti = await db.db.query('transaksi', columns: ['id'],
      where: 'id = ?', whereArgs: [catatan.last],
    );
    expect(bukti, hasLength(1));
  }

  await _tulisJson(File('${tempat.path}/manifest.json'), {
    'format': 1, 'source_version': version,
    'timezone': 'Asia/Jakarta', 'first_date': formatIsoDate(_tanggalMulai),
    'last_date': tanggalAkhir, 'sales_per_shift': notaPerShift,
    'initial_units_per_batch': kapasitasBatch,
    'exported_events': ekspor,
    'events_sha256': (await sha256.bind(arsip.openRead()).first).toString(),
    'baseline': baseline, 'sync': awal,
    'after_one_more_sale': setelah, 'probe_syncs': ulang,
  });
  stdout.writeln('Fixture $version: $jumlahNota nota, $ekspor rekaman, sumber dan penerima cocok.');
}

Future<Map<String, int>> _sinkron(SyncRepository sumber, SyncRepository penerima) async {
  final kirim = await sumber.syncNow();
  final terima = await penerima.syncNow();
  expect(kirim.failedCount + terima.failedCount, 0);
  expect(kirim.openConflictCount + terima.openConflictCount, 0);
  expect(terima.latestServerSeq, kirim.latestServerSeq);
  expect(terima.pulledCount, kirim.pushedCount);
  return {
    'pushed': kirim.pushedCount, 'pulled': terima.pulledCount,
    'applied': terima.appliedCount, 'failed': terima.failedCount,
  };
}

Future<Map<String, Object?>> _metrik(AppDatabase app, String tanggalAkhir) async {
  final db = app.db;
  final shift = (await db.rawQuery('''
    SELECT COUNT(*) AS shifts,
      SUM(kas_fisik) AS physical_cash,
      SUM(kas_fisik - selisih_kas) AS expected_cash,
      MIN(kas_fisik) AS min_shift_cash, MAX(kas_fisik) AS max_shift_cash,
      SUM(CASE WHEN status = 'ditutup' AND selisih_kas = 0
        AND total_tunai = kas_fisik THEN 0 ELSE 1 END) AS bad_shifts
    FROM shift_kasir
  ''')).single;
  final penjualan = (await db.rawQuery('''
    SELECT COUNT(*) AS sales, COUNT(DISTINCT nomor_nota) AS unique_receipts
    FROM transaksi WHERE status_transaksi = 'selesai' AND metode_bayar = 'tunai'
  ''')).single;
  final alokasi = await db.rawQuery('''
    SELECT t.id, t.nomor_nota, t.shift_id, b.nomor_batch_snapshot, b.qty_dasar
    FROM transaksi_item_batch b
    JOIN transaksi_item i ON i.id = b.transaksi_item_id
    JOIN transaksi t ON t.id = i.transaksi_id
    ORDER BY t.waktu_transaksi, t.nomor_nota
  ''');
  final detail = (await db.rawQuery('''
    SELECT COUNT(*) AS movements
    FROM mutasi_stok
  ''')).single;
  final jurnal = (await db.rawQuery('''
    SELECT COUNT(*) AS journals, SUM(n) AS journal_lines,
      SUM(debit) AS debit, SUM(kredit) AS credit,
      SUM(CASE WHEN debit != kredit
        OR debit != total_debit OR kredit != total_kredit THEN 1 ELSE 0 END) AS bad_journals
    FROM (
      SELECT j.total_debit, j.total_kredit, COUNT(b.id) AS n,
        COALESCE(SUM(b.debit), 0) AS debit, COALESCE(SUM(b.kredit), 0) AS kredit
      FROM jurnal j LEFT JOIN jurnal_baris b ON b.jurnal_id = j.id
      GROUP BY j.id
    )
  ''')).single;
  final hpp = (await db.rawQuery('''
    SELECT SUM(total_debit) AS cost_of_sales FROM jurnal WHERE tipe_sumber = 'hpp_penjualan'
  ''')).single;
  final stok = await StokRepository(app).listBatchSummaries(_obatId);
  expect(stok, hasLength(2));
  final aktor = (await PenggunaRepository(app).listPengguna(hanyaAktif: true)).single;
  final buku = await BukuKasRepository(app).bukuKas(
    akunKasId: 'akunkas-kas-kecil',
    tanggalAwal: formatIsoDate(_tanggalMulai), tanggalAkhir: tanggalAkhir,
    aktorId: aktor.id,
  );
  return {
    ...shift, ...penjualan, ...detail, ...jurnal, ...hpp,
    'cash_base': buku.saldoAwal,
    'cash_in': buku.totalDebit,
    'cash_out': buku.totalKredit,
    'cash_end': buku.saldoAkhir,
    'receipt_batch_sha256': sha256.convert(utf8.encode(jsonEncode(alokasi))).toString(),
    'early_batch_units': stok.singleWhere((b) => b.batch.nomorBatch == _batchAwal).saldoAktif,
    'late_batch_units': stok.singleWhere((b) => b.batch.nomorBatch == _batchAkhir).saldoAktif,
    'quarantine_units': stok.fold<int>(0, (n, b) => n + b.saldoKarantina),
    'stock_value': stok.fold<int>(0, (n, b) => n + b.saldoAktif * b.batch.hargaBeliSatuanDasar),
  };
}

void _periksaAngka(
  Map<String, Object?> data, int shift, int nota, int kapasitasBatch, int notaPerShift,
  {bool probe = false}
) {
  expect(data, containsPair('shifts', shift));
  expect(data, containsPair('sales', nota));
  expect(data, containsPair('unique_receipts', nota));
  expect(data['movements'], nota + 2);
  expect(data['bad_shifts'], 0);
  expect(data['physical_cash'], nota * _harga);
  expect(data['expected_cash'], nota * _harga);
  expect(data['min_shift_cash'], probe ? _harga : notaPerShift * _harga);
  expect(data['max_shift_cash'], notaPerShift * _harga);
  expect(data['cash_in'], nota * _harga);
  expect(data['cash_out'], 0);
  expect(data['cash_end'], (data['cash_base'] as int) + nota * _harga);
  expect(data['early_batch_units'], 0);
  expect(data['late_batch_units'], 2 * kapasitasBatch - nota);
  expect(data['quarantine_units'], 0);
  expect(data['cost_of_sales'], nota * _biaya);
  expect(data['stock_value'], (2 * kapasitasBatch - nota) * _biaya);
  expect(data['bad_journals'], 0);
  expect(data['debit'], data['credit']);
}

Future<int> _ekspor(HttpSyncClient client, String url, String token, File arsip) async {
  final output = arsip.openWrite();
  var cursor = 0;
  try {
    while (true) {
      final halaman = await client.pullEvents(
        serverUrl: url, authToken: token, sinceSeq: cursor, limit: 500,
      );
      for (final event in halaman.events) {
        final payload = event.payload;
        if (event.eventType == 'pengguna_upserted') {
          final pengguna = payload['pengguna'] as Map<String, Object?>;
          pengguna.remove('pin_hash');
          pengguna.remove('pin_salt');
        }
        output.writeln(jsonEncode({
          'event_id': event.eventId, 'source_device_id': event.sourceDeviceId,
          'aggregate_type': event.aggregateType, 'aggregate_id': event.aggregateId,
          'event_type': event.eventType, 'hlc_timestamp': event.hlcTimestamp,
          'created_at': event.createdAt, 'payload': payload,
        }));
      }
      await output.flush();
      if (halaman.events.isNotEmpty) expect(halaman.nextSeq, greaterThan(cursor));
      cursor = halaman.nextSeq;
      if (!halaman.hasMore) return cursor;
    }
  } finally {
    await output.close();
  }
}

Future<void> _isiUlang(
  HttpSyncClient client, String url, String secret, String version,
  Directory tempat, AppDatabase db,
) async {
  final manifest = jsonDecode(await File('${tempat.path}/manifest.json').readAsString())
      as Map<String, Object?>;
  expect(manifest['format'], 1);
  final arsip = File('${tempat.path}/events.jsonl');
  expect((await sha256.bind(arsip.openRead()).first).toString(), manifest['events_sha256']);

  final batch = <Map<String, Object?>>[];
  SyncPairingResult? utama;
  var kirim = 0;
  Future<void> push(SyncPairingResult perangkat) async {
    final hasil = await client.pushEvents(
      serverUrl: url, authToken: perangkat.authToken, events: batch,
    );
    expect(hasil.results, hasLength(batch.length));
    expect(hasil.results.every((e) => e.status == 'inserted'), isTrue);
    kirim += hasil.results.length;
    batch.clear();
  }

  await for (final baris in arsip.openRead().transform(utf8.decoder).transform(const LineSplitter())) {
    final event = jsonDecode(baris) as Map<String, Object?>;
    final id = event['source_device_id'] as String;
    final perangkat = utama ??= await client.bootstrap(
      serverUrl: url, bootstrapSecret: secret, deviceId: id, deviceName: 'Pemuat P1',
    );
    expect(id, perangkat.deviceId);
    if (event['event_type'] == 'pengguna_upserted') {
      final payload = event['payload'] as Map<String, Object?>;
      final pengguna = payload['pengguna'] as Map<String, Object?>;
      expect(pengguna.containsKey('pin_hash') || pengguna.containsKey('pin_salt'), isFalse);
      final pin = PinHasher.hashPin(_pinSekaliPakai());
      pengguna['pin_hash'] = pin.hashHex;
      pengguna['pin_salt'] = pin.saltHex;
      pengguna['pin_iterations'] = pin.iterations;
    }
    batch.add(event);
    if (batch.length == 200) await push(perangkat);
  }
  expect(utama, isNotNull);
  if (batch.isNotEmpty) await push(utama!);
  expect(kirim, manifest['exported_events']);
  final sync = await _pasangkanPendamping(client, url, utama!.authToken, db);
  final terima = await sync.syncNow();
  final data = await _metrik(db, manifest['last_date'] as String);
  expect(data, manifest['baseline']);
  expect(terima.pulledCount, kirim);
  expect(terima.failedCount + terima.openConflictCount, 0);
  await _tulisJson(File('${tempat.path}/replay-$version.json'), {
    'receiver_version': version, 'baseline': data,
    'pushed': kirim, 'pulled': terima.pulledCount,
    'applied': terima.appliedCount, 'failed': terima.failedCount,
    'events_sha256': manifest['events_sha256'],
  });
  stdout.writeln('Replay $version: $kirim rekaman, metrik baseline cocok.');
}

String _pinSekaliPakai() => (100000 + Random.secure().nextInt(900000)).toString();

Future<void> _tulisJson(File file, Map<String, Object?> data) async {
  await file.writeAsString('${const JsonEncoder.withIndent('  ').convert(data)}\n');
}
