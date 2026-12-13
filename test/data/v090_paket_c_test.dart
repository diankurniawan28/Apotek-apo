import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/analitik_pembelian_repository.dart';
import 'package:apotek_app/data/repositories/kpi_repository.dart';
import 'package:apotek_app/data/repositories/laporan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/data/repositories/usul_belanja_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v0.9.0 Paket C tahap 1: analitik pembelian, usul belanja, KPI.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final now = DateTime(2026, 12, 12, 9, 0);
  late Pengguna analitikAktor;
  late AksesLaporan aksesAnalitik;
  Future<ObatWithSatuan> buatObat(
    ObatRepository repo, {
    required String id,
    required String nama,
    int stokMinimal = 0,
    int leadTime = 0,
    int safetyStock = 0,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: 'SKU-$id',
      namaObat: nama,
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: 1000,
      hargaBeliReferensi: 600,
      stokMinimal: stokMinimal,
      leadTimeHari: leadTime == 0 ? null : leadTime,
      safetyStock: safetyStock == 0 ? null : safetyStock,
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
      isSatuanJualDefault: true,
      isSatuanBeliDefault: true,
    );
    await repo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
    return (await repo.getObatWithSatuan(id))!;
  }

  Future<void> buatSupplier(AppDatabase appDb, String id, String nama) async {
    await appDb.db.insert('supplier', <String, Object?>{
      'id': id,
      'kode_supplier': 'SUP-$id',
      'nama_supplier': nama,
      'jenis_pemasok': 'pbf_resmi',
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
    });
  }

  Future<void> buatPenggunaAdmin(PenggunaRepository repo) async {
    final apj = await repo.buatPengguna(
      nama: 'Apt. Analitik',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA-ANALITIK',
      pinIterationsOverride: PinHasher.minIterations,
    );
    await repo.buatPengguna(
      nama: 'Kasir Analitik',
      peran: PeranPengguna.kasir,
      pin: '123456',
      pinIterationsOverride: PinHasher.minIterations,
    );
    analitikAktor = apj;
    aksesAnalitik = await repo.verifikasiAksesLaporan(
      penggunaId: apj.id,
      pin: '123456',
    );
  }

  group('Migrasi kolom analitik', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek_mig_v13c_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('DB user_version 13 lama mendapat kolom lead time/safety idempoten',
        () async {
      final dbPath = p.join(tempDir.path, 'apotek_v13c.db');
      final v12 = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
        version: 12,
      );
      await v12.db.insert('obat', <String, Object?>{
        'id': 'o-lama',
        'kode_sku': 'SKU-LAMA',
        'nama_obat': 'Obat Lama',
        'golongan_obat': 'bebas',
        'jenis_sp': 'reguler',
        'wajib_resep': 0,
        'is_owa': 0,
        'is_lasa': 0,
        'lemari_khusus_npp': 0,
        'kondisi_suhu': 'suhu_ruang',
        'satuan_dasar': 'Tablet',
        'harga_jual_dasar': 1000,
        'harga_beli_referensi': 500,
        'stok_minimal': 0,
        'status_retur_pbf': 'bebas',
        'status_dijual': 1,
        'is_aktif': 1,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      // Simulasikan DB yang sudah v13 tetapi belum punya kolom v0.9.0.
      await v12.db.execute('PRAGMA user_version = 13');
      await v12.close();

      final latest = await AppDatabase.openAtPath(
        dbPath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final cols = await latest.db.rawQuery('PRAGMA table_info(obat)');
      final names = cols.map((row) => row['name']).toSet();
      expect(names, contains('lead_time_hari'));
      expect(names, contains('safety_stock'));
      final row = (await latest.db.query('obat')).single;
      expect(row['lead_time_hari'], isNull);
      expect(row['safety_stock'], isNull);
      expect((await latest.db.query('obat')), hasLength(1));

      await AppDatabase.applyV13Schema(latest.db);
      await AppDatabase.applyV13Schema(latest.db);
      final cols2 = await latest.db.rawQuery('PRAGMA table_info(obat)');
      expect(
        cols2.where((r) => r['name'] == 'lead_time_hari').length,
        1,
      );
      await latest.close();
    });
  });

  group('Analitik pembelian (Pareto)', () {
    late AppDatabase appDb;
    late AnalitikPembelianRepository repo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      repo = AnalitikPembelianRepository(appDb);
      final obatRepo = ObatRepository(appDb);
      await buatSupplier(appDb, 's1', 'PBF Satu');
      await buatObat(obatRepo, id: 'oa', nama: 'Paracetamol');
      await buatObat(obatRepo, id: 'ob', nama: 'Amoxicillin');
      final penggunaRepo = PenggunaRepository(appDb);
      await buatPenggunaAdmin(penggunaRepo);

      Future<void> faktur({
        required String id,
        required String nomor,
        required String tanggal,
        required String status,
        required int total,
        int diskonFaktur = 0,
        required List<List<Object?>> items,
      }) async {
        await appDb.db.insert('pembelian', <String, Object?>{
          'id': id,
          'nomor_penerimaan': 'NP-$id',
          'nomor_faktur': nomor,
          'supplier_id': 's1',
          'tanggal_faktur': tanggal,
          'tanggal_terima': tanggal,
          'status_faktur': status,
          'total_faktur': total,
          'diskon_faktur': diskonFaktur,
          'created_at': '${tanggal}T00:00:00Z',
          'updated_at': '${tanggal}T00:00:00Z',
        });
        for (final (index, item) in items.indexed) {
          await appDb.db.insert('pembelian_item', <String, Object?>{
            'id': '${id}_${item[0]}',
            'pembelian_id': id,
            'obat_id': item[0],
            'satuan_id': '${item[0]}-s1',
            'nama_obat_snapshot': item[1],
            'satuan_nama_snapshot': 'Tablet',
            'faktor_konversi': 1,
            'nomor_batch': 'B-$id-${item[0]}',
            'tanggal_ed': '2027-12-31',
            'qty_beli_input': item[2],
            'qty_total_dasar': item[2],
            'harga_beli_satuan': item.length > 4 ? item[4] : 1000,
            'diskon_item': item.length > 4 ? item[5] : 0,
            'ppn_masukan_item': item.length > 4 ? item[6] : 0,
            'total_biaya_item': item[3],
            'urutan_baris': index + 1,
          });
        }
      }

      await faktur(
        id: 'p1',
        nomor: 'F-1',
        tanggal: '2026-12-05',
        status: 'diposting',
        total: 300000,
        items: <List<Object?>>[
          <Object?>['oa', 'Paracetamol', 10, 300000, 30000, 0, 0],
        ],
      );
      await faktur(
        id: 'p2',
        nomor: 'F-2',
        tanggal: '2026-12-06',
        status: 'diposting',
        total: 100000,
        diskonFaktur: 1,
        items: <List<Object?>>[
          <Object?>['oa', 'Paracetamol', 5, 60000, 12000, 1000, 1000],
          <Object?>['ob', 'Amoxicillin', 2, 40001, 20000, 100, 101],
        ],
      );
      await faktur(
        id: 'p3',
        nomor: 'F-3',
        tanggal: '2026-12-07',
        status: 'draft',
        total: 999000,
        items: <List<Object?>>[
          <Object?>['ob', 'Amoxicillin', 9, 999000],
        ],
      );
      await faktur(
        id: 'p4',
        nomor: 'F-4',
        tanggal: '2026-11-30',
        status: 'diposting',
        total: 500000,
        items: <List<Object?>>[
          <Object?>['ob', 'Amoxicillin', 5, 500000],
        ],
      );
    });

    tearDown(() async => appDb.close());

    test('ringkasan cocok dengan faktur diposting periode, bukan draft',
        () async {
      final hasil = await repo.hitung(
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-31',
        akses: aksesAnalitik,
      );
      expect(hasil.ringkasan.totalNilai, 400000);
      expect(hasil.ringkasan.totalQty, 17);
      expect(hasil.ringkasan.jumlahNota, 2);
      expect(hasil.ringkasan.jumlahSupplier, 1);
      expect(hasil.ringkasan.hargaRataRataPerUnit, 23529);

      expect(hasil.paretoObat.first.kunci, 'oa');
      expect(hasil.paretoObat.first.nilai, 359999);
      expect(hasil.paretoObat.last.nilai, 40001);
      expect(
        hasil.paretoObat.fold(0, (total, baris) => total + baris.nilai),
        hasil.paretoSupplier.single.nilai,
      );
      expect(hasil.paretoSupplier.single.nilai, hasil.ringkasan.totalNilai);
      expect(hasil.paretoObat.first.qty, 15);
      expect(hasil.paretoObat.first.dalamKelompok80, isTrue);
      expect(hasil.paretoSupplier.single.label, 'PBF Satu');
      expect(hasil.trenBulanan.single.bulan, '2026-12');
      expect(hasil.trenBulanan.single.nilai, 400000);
      expect(hasil.trenBulanan.single.qty, 17);
    });

    test('periode kosong tampil nol tanpa error', () async {
      final hasil = await repo.hitung(
        tanggalAwal: '2025-01-01',
        tanggalAkhir: '2025-01-31',
        akses: aksesAnalitik,
      );
      expect(hasil.ringkasan.totalNilai, 0);
      expect(hasil.ringkasan.totalQty, 0);
      expect(hasil.ringkasan.jumlahNota, 0);
      expect(hasil.paretoObat, isEmpty);
      expect(hasil.paretoSupplier, isEmpty);
      expect(hasil.trenBulanan, isEmpty);
    });

    test('kasir tidak boleh membuka analitik', () async {
      final kasir = (await appDb.db.query(
        'pengguna',
        where: 'peran = ?',
        whereArgs: <Object?>['kasir'],
      )).single;
      await expectLater(
        repo.hitung(
          tanggalAwal: '2026-12-01',
          tanggalAkhir: '2026-12-31',
          akses: await PenggunaRepository(appDb).verifikasiAksesLaporan(
            penggunaId: kasir['id'] as String, pin: '123456',
          ),
        ),
        throwsA(isA<AuthorizationException>()),
      );
    });
  });

  group('Usul belanja berbasis pemakaian', () {
    late AppDatabase appDb;
    late UsulBelanjaRepository repo;
    late StokRepository stokRepo;
    late ObatRepository obatRepo;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      repo = UsulBelanjaRepository(
        appDb,
        obatRepository: obatRepo,
        clock: () => now,
      );
      final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      await buatPenggunaAdmin(penggunaRepo);
    });

    tearDown(() async => appDb.close());

    Future<void> jual({
      required ObatWithSatuan obat,
      required int qty,
      required String tanggal,
    }) async {
      final transaksiId = 't-${obat.obat.id}-$tanggal';
      await appDb.db.insert('transaksi', <String, Object?>{
        'id': transaksiId,
        'nomor_nota': 'N-$transaksiId',
        'waktu_transaksi': '${tanggal}T10:00:00.000Z',
        'subtotal': qty * 1000,
        'total_bayar': qty * 1000,
        'metode_bayar': 'tunai',
        'status_bayar': 'lunas',
        'nominal_diterima': qty * 1000,
        'kembalian': 0,
        'nama_kasir': 'Kasir',
        'created_at': '${tanggal}T10:00:00.000Z',
      });
      await appDb.db.insert('transaksi_item', <String, Object?>{
        'id': 'ti-$transaksiId',
        'transaksi_id': transaksiId,
        'obat_id': obat.obat.id,
        'satuan_id': obat.satuanList.single.id,
        'nama_obat_snapshot': obat.obat.namaObat,
        'golongan_obat_snapshot': obat.obat.golonganObat.dbValue,
        'jenis_sp_snapshot': obat.obat.jenisSp.dbValue,
        'is_owa_snapshot': 0,
        'is_lasa_snapshot': 0,
        'kondisi_suhu_snapshot': obat.obat.kondisiSuhu.dbValue,
        'satuan_nama_snapshot': 'Tablet',
        'faktor_konversi': 1,
        'qty_input': qty,
        'qty_dasar': qty,
        'harga_satuan': 1000,
        'diskon_item': 0,
        'subtotal_item': qty * 1000,
      });
    }

    test('fast mover tanpa stok minimal muncul, stok cukup tidak muncul',
        () async {
      final fast = await buatObat(
        obatRepo,
        id: 'fast',
        nama: 'Fast Mover',
        leadTime: 7,
      );
      final cukup = await buatObat(
        obatRepo,
        id: 'cukup',
        nama: 'Stok Cukup',
        stokMinimal: 10,
      );
      await stokRepo.catatStokMasuk(
        obatId: cukup.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-CUKUP',
        tanggalEdInput: '12/2028',
        satuan: cukup.satuanList.single,
        qtyInput: 100,
        hargaBeliSatuanInput: 600,
      );
      for (var i = 0; i < 10; i++) {
        await jual(obat: fast, qty: 30, tanggal: '2026-12-${(i + 1).toString().padLeft(2, '0')}');
      }

      final rekap = await repo.susun(
        hariIni: now,
        periodeHari: 30,
        akses: aksesAnalitik,
      );
      final fastItem = rekap.items.where((e) => e.obat.id == 'fast');
      expect(fastItem, hasLength(1));
      // 300 unit / 30 hari = 10/hari x 7 hari lead time = 70.
      expect(fastItem.single.usul, 70);
      expect(fastItem.single.pemakaianHarianPermil, 10000);
      expect(rekap.items.where((e) => e.obat.id == 'cukup'), isEmpty);
    });

    test('periode acuan mengubah usul dan on order mengurangi usul', () async {
      final obat = await buatObat(
        obatRepo,
        id: 'lambat',
        nama: 'Penjualan Lama',
        leadTime: 7,
      );
      // 300 unit terjual 20 hari lalu: masuk acuan 30 hari, tidak masuk 7 hari.
      await jual(obat: obat, qty: 300, tanggal: '2026-11-22');
      final tigaPuluh = await repo.susun(
        hariIni: now,
        periodeHari: 30,
        akses: aksesAnalitik,
      );
      expect(tigaPuluh.items.single.usul, 70);

      final tujuh = await repo.susun(
        hariIni: now,
        periodeHari: 7,
        akses: aksesAnalitik,
      );
      expect(tujuh.items, isEmpty);


      await buatSupplier(appDb, 's1', 'PBF Satu');
      await appDb.db.insert('surat_pesanan', <String, Object?>{
        'id': 'sp1',
        'nomor_sp': 'SP-1',
        'jenis_sp': 'reguler',
        'supplier_id': 's1',
        'tanggal_sp': '2026-12-01',
        'status_sp': 'draft',
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      });
      await appDb.db.insert('surat_pesanan_item', <String, Object?>{
        'id': 'spi1',
        'surat_pesanan_id': 'sp1',
        'obat_id': 'lambat',
        'satuan_id': 'lambat-s1',
        'nama_obat_snapshot': 'Penjualan Lama',
        'satuan_nama_snapshot': 'Tablet',
        'faktor_konversi': 1,
        'qty_pesan_input': 50,
        'qty_pesan_dasar': 50,
        'qty_diterima_dasar': 0,
      });
      for (final (status, qtyDiterima, onOrder) in [
        ('draft', 0, 0),
        ('dikirim', 0, 50),
        ('parsial', 30, 20),
        ('parsial', 50, 0),
        ('selesai', 30, 0),
        ('dibatalkan', 0, 0),
      ]) {
        await appDb.db.update('surat_pesanan', {'status_sp': status});
        await appDb.db.update(
          'surat_pesanan_item', {'qty_diterima_dasar': qtyDiterima},
        );
        final rekap = await repo.susun(
          hariIni: now, periodeHari: 30, akses: aksesAnalitik,
        );
        expect(rekap.items.single.onOrder, onOrder, reason: status);
        expect(rekap.items.single.usul, 70 - onOrder, reason: status);
      }

    });

    test('pemakaian bersih menjumlahkan retur sampai akhir periode', () async {
      final obat = await buatObat(
        obatRepo, id: 'neto', nama: 'Obat Uji Neto', stokMinimal: 100,
      );
      final satuan = obat.satuanList.single;
      await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-NETO',
        tanggalEdInput: '12/2027',
        satuan: satuan,
        qtyInput: 50,
        hargaBeliSatuanInput: 600,
      );
      final shift = await ShiftRepository(
        appDb,
        penggunaRepository: PenggunaRepository(appDb, clock: () => now),
        clock: () => now,
      ).bukaShift(penggunaId: analitikAktor.id, modalAwal: 0);
      final transaksi = TransaksiRepository(
        appDb,
        pengaturanRepository: PengaturanRepository(appDb, clock: () => now),
        clock: () => now,
      );
      final batal = await transaksi.simpanPenjualan(
        items: [CartItemRequest(obat: obat.obat, satuan: satuan, qtyInput: 2)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 2000,
        shiftId: shift.id,
        petugasId: analitikAktor.id,
      );
      await transaksi.batalkanTransaksi(
        transaksiId: batal.transaksi.id,
        alasanBatal: 'Nota uji dibatalkan.',
        konfirmasiFisikBelumKeluar: true,
      );
      final nota = await transaksi.simpanPenjualan(
        items: [CartItemRequest(obat: obat.obat, satuan: satuan, qtyInput: 21)],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 21000,
        shiftId: shift.id,
        petugasId: analitikAktor.id,
      );
      final item = nota.items.single;
      for (final (qty, hari) in [(6, 12), (8, 12), (7, 13)]) {
        await transaksi.catatReturPenjualan(
          transaksiId: nota.transaksi.id,
          items: [
            ReturItemRequest(
              transaksiItemId: item.item.id,
              batchId: item.batches.single.batchId,
              qtyDasar: qty,
            ),
          ],
          alasanRetur: 'Retur uji pemakaian bersih.',
          waktuReturOverride: DateTime(2026, 12, hari, 12),
        );
      }
      for (final (hari, periode, harapan) in [(11, 7, 0), (12, 1, 7), (13, 7, 0), (13, 1, 0)]) {
        final rekap = await repo.susun(
          hariIni: DateTime(2026, 12, hari),
          periodeHari: periode,
          akses: aksesAnalitik,
        );
        expect(rekap.items.single.pemakaianPeriode, harapan);
      }
    });

    test('obat tanpa pemakaian di bawah stok minimal tetap diusulkan',
        () async {
      await buatObat(
        obatRepo,
        id: 'minim',
        nama: 'Di Bawah Minimal',
        stokMinimal: 12,
      );
      final rekap = await repo.susun(
        hariIni: now,
        periodeHari: 30,
        akses: aksesAnalitik,
      );
      expect(rekap.items.single.obat.id, 'minim');
      expect(rekap.items.single.usul, 12);
    });
  });

  group('KPI dashboard', () {
    late AppDatabase appDb;
    late KpiRepository kpi;
    late Future<void> Function(
      String id, {
      required String debitKode,
      required String kreditKode,
      required int nominal,
      String tipeSumber,
    }) jurnal;
    late LaporanRepository laporan;

    setUp(() async {
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      kpi = KpiRepository(appDb, clock: () => now);
      laporan = LaporanRepository(appDb);
      final penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      await buatPenggunaAdmin(penggunaRepo);
      final akun = await appDb.db.query('akun');
      final Map<String, String> akunId = <String, String>{
        for (final row in akun) row['kode'] as String: row['id'] as String,
      };
      jurnal = (
        String id, {
        required String debitKode,
        required String kreditKode,
        required int nominal,
        String tipeSumber = 'penjualan',
      }) async {
        await appDb.db.insert('jurnal', <String, Object?>{
          'id': id,
          'nomor_jurnal': 'JU-$id',
          'tanggal': '2026-12-12',
          'waktu_posting': '2026-12-12T10:00:00Z',
          'tipe_sumber': tipeSumber,
          'kunci_idempoten': 'kunci-$id',
          'jumlah_baris': 2,
          'total_debit': nominal,
          'total_kredit': nominal,
          'created_at': '2026-12-12T10:00:00Z',
        });
        await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$id-d',
        'jurnal_id': id,
        'akun_id': akunId[debitKode],
        'debit': nominal,
        'kredit': 0,
        'urutan': 1,
        });
        await appDb.db.insert('jurnal_baris', <String, Object?>{
        'id': '$id-k',
        'jurnal_id': id,
        'akun_id': akunId[kreditKode],
        'debit': 0,
        'kredit': nominal,
        'urutan': 2,
        });
      };

      await jurnal('j1', debitKode: '1-1000', kreditKode: '4-1000', nominal: 100000);
      await jurnal('j2', debitKode: '5-1000', kreditKode: '1-1000', nominal: 60000);

      for (final i in <int>[1, 2]) {
        await appDb.db.insert('transaksi', <String, Object?>{
          'id': 'nota$i',
          'nomor_nota': 'N-NOTA-$i',
          'waktu_transaksi': '2026-12-12T0$i:00:00.000Z',
          'subtotal': 50000,
          'total_bayar': 50000,
          'metode_bayar': 'tunai',
          'status_bayar': 'lunas',
          'nominal_diterima': 50000,
          'kembalian': 0,
          'nama_kasir': 'Kasir',
          'created_at': '2026-12-12T0$i:00:00.000Z',
        });
      }

      final obatRepo = ObatRepository(appDb, clock: () => now);
      final stokRepo = StokRepository(appDb, clock: () => now);
      final obat = await buatObat(obatRepo, id: 'stok', nama: 'Obat Stok');
      await stokRepo.catatStokMasuk(
        obatId: obat.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-STOK',
        tanggalEdInput: '12/2026', // 2026-12-31 -> 19 hari dari 12 Des.
        satuan: obat.satuanList.single,
        qtyInput: 10,
        hargaBeliSatuanInput: 5000,
      );
    });

    tearDown(() async => appDb.close());

    test('angka cocok dengan Laba Rugi periode sama, tanpa float', () async {
      final hasil = await kpi.ringkasan(akses: aksesAnalitik);
      final lr = await laporan.labaRugi(
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-12',
        aktorId: analitikAktor.id,
      );
      int nilai(String label) =>
          lr.baris.firstWhere((b) => b.label == label).nilai;

      expect(hasil.penjualanHariIni, nilai('Pendapatan neto'));
      expect(hasil.penjualanBulan, nilai('Pendapatan neto'));
      expect(hasil.marginKotorBulan, nilai('Laba kotor'));
      expect(hasil.jumlahNotaBulan, 2);
      expect(hasil.rataRataNotaBulan, 50000);
      expect(hasil.nilaiStok, 50000);
      expect(hasil.batchEd30, 1);
      expect(hasil.batchEd60, 1);
      expect(hasil.tren, hasLength(12));
      expect(hasil.tren.last.bulan, '2026-12');
      expect(hasil.tren.last.penjualan, 100000);
      expect(hasil.tren.last.marginKotor, 40000);
    });

    test('penjualan dan margin cocok dengan Laba Rugi setelah void dan retur',
        () async {
      await jurnal(
        'void-pendapatan',
        debitKode: '4-1000', kreditKode: '1-1000', nominal: 20000,
        tipeSumber: 'void_penjualan',
      );
      await jurnal(
        'void-hpp',
        debitKode: '1-1000', kreditKode: '5-1000', nominal: 12000,
        tipeSumber: 'void_hpp',
      );
      await jurnal(
        'retur-pendapatan',
        debitKode: '4-1000', kreditKode: '1-1000', nominal: 10000,
        tipeSumber: 'retur_penjualan',
      );
      await jurnal(
        'retur-hpp',
        debitKode: '1-1000', kreditKode: '5-1000', nominal: 6000,
        tipeSumber: 'hpp_retur',
      );

      final hasil = await kpi.ringkasan(akses: aksesAnalitik);
      final lr = await laporan.labaRugi(
        tanggalAwal: '2026-12-01',
        tanggalAkhir: '2026-12-12',
        aktorId: analitikAktor.id,
      );
      int nilai(String label) =>
          lr.baris.firstWhere((b) => b.label == label).nilai;
      expect(hasil.penjualanBulan, 70000);
      expect(hasil.penjualanBulan, nilai('Pendapatan neto'));
      expect(hasil.marginKotorBulan, 28000);
      expect(hasil.marginKotorBulan, nilai('Laba kotor'));
      expect(hasil.tren.last.marginKotor, hasil.marginKotorBulan);
    });

    test('retur penuh dan parsial mengurangi pergerakan obat', () async {
      final obatRepo = ObatRepository(appDb);
      final stokRepo = StokRepository(appDb, clock: () => now);
      final shiftRepo = ShiftRepository(
        appDb,
        penggunaRepository: PenggunaRepository(appDb, clock: () => now),
        clock: () => now,
      );
      final shift = await shiftRepo.bukaShift(
        penggunaId: analitikAktor.id,
        modalAwal: 0,
      );
      final transaksiRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: PengaturanRepository(appDb, clock: () => now),
        clock: () => now,
      );

      Future<TransaksiDetail> jual(String id, int qty) async {
        final obat = await buatObat(obatRepo, id: id, nama: 'Obat Uji $id');
        final satuan = obat.satuanList.single;
        await stokRepo.catatStokMasuk(
          obatId: id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-$id',
          tanggalEdInput: '12/2027',
          satuan: satuan,
          qtyInput: qty,
          hargaBeliSatuanInput: 600,
        );
        return transaksiRepo.simpanPenjualan(
          items: [CartItemRequest(obat: obat.obat, satuan: satuan, qtyInput: qty)],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 1000 * qty,
          shiftId: shift.id,
          petugasId: analitikAktor.id,
        );
      }

      Future<void> retur(TransaksiDetail nota, int qty) async {
        final detail = nota.items.single;
        await transaksiRepo.catatReturPenjualan(
          transaksiId: nota.transaksi.id,
          items: [
            ReturItemRequest(
              transaksiItemId: detail.item.id,
              batchId: detail.batches.single.batchId,
              qtyDasar: qty,
            ),
          ],
          alasanRetur: 'Retur uji KPI',
        );
      }

      final notaReturPenuh = await jual('retur-penuh', 30);
      final notaReturParsial = await jual('retur-parsial', 32);
      final sebelum = await kpi.ringkasan(akses: aksesAnalitik);
      expect(sebelum.jumlahFastMoving, 2);
      expect(sebelum.jumlahSlowMoving, 0);

      await retur(notaReturPenuh, 30);
      await retur(notaReturParsial, 10);
      await retur(notaReturParsial, 19);
      final sesudah = await kpi.ringkasan(akses: aksesAnalitik);
      expect(sesudah.jumlahFastMoving, 0);
      expect(sesudah.jumlahSlowMoving, 1);
    });

    test('nilai stok mengikuti dasar batch yang sama dengan diagnostik Neraca',
        () async {
      final db = appDb.db;
      final arsipJurnal = await db.query('jurnal', orderBy: 'id');
      final arsipBaris = await db.query('jurnal_baris', orderBy: 'id');
      final arsipMutasi = await db.query('mutasi_stok', orderBy: 'id');
      for (final (pkp, hpp, nilaiSatuan) in [
        (true, 100000, 100000),
        (true, 0, 111000),
        (false, 100000, 111000),
      ]) {
        expect(await db.update('pengaturan_apotek', {'mode_pkp': pkp ? 1 : 0}), 1);
        expect(await db.update(
          'batch_obat', {'hpp_tanpa_ppn': hpp, 'harga_beli_satuan_dasar': 111000},
          where: 'nomor_batch = ?', whereArgs: ['B-STOK'],
        ), 1);
        final ringkasan = await kpi.ringkasan(akses: aksesAnalitik);
        final diagnostik = await laporan.diagnostikSubledger(
          tanggal: '2026-12-12', ambangPersen: 2, aktorId: analitikAktor.id,
        );
        final persediaan = diagnostik.baris.singleWhere(
          (baris) => baris.nama.startsWith('Persediaan'),
        );
        expect(ringkasan.nilaiStok, 10 * nilaiSatuan);
        expect(ringkasan.nilaiStok, persediaan.nilaiSubledger);
        expect(await db.query('jurnal', orderBy: 'id'), arsipJurnal);
        expect(await db.query('jurnal_baris', orderBy: 'id'), arsipBaris);
        expect(await db.query('mutasi_stok', orderBy: 'id'), arsipMutasi);
      }
    });

    test('nilai dan hitungan ED memakai batch aktif layak jual', () async {
      final obatRepo = ObatRepository(appDb);
      final stokRepo = StokRepository(appDb, clock: () => now);
      final obat = (await obatRepo.getObatWithSatuan('stok'))!;
      for (final hari in [-1, 0, 30, 31, 60, 61, 90, 91]) {
        final tanggal = now.add(Duration(days: hari)).toIso8601String();
        await stokRepo.catatStokMasuk(
          obatId: 'stok',
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'ED-$hari',
          tanggalEdInput: tanggal.substring(0, 10),
          satuan: obat.satuanList.single,
          qtyInput: 1,
          hargaBeliSatuanInput: 1000,
        );
      }
      await stokRepo.catatStokMasuk(
        obatId: 'stok', jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'KARANTINA', tanggalEdInput: '2027-01-01',
        satuan: obat.satuanList.single, qtyInput: 9, hargaBeliSatuanInput: 1000,
      );
      await appDb.db.update(
        'batch_obat', {'status_batch': StatusBatch.karantinaLot.dbValue},
        where: 'nomor_batch = ?', whereArgs: ['KARANTINA'],
      );
      final batch = (await appDb.db.query(
        'batch_obat', where: 'nomor_batch = ?', whereArgs: ['ED-30'],
      )).single;
      final mutasi = (await appDb.db.query(
        'mutasi_stok', where: 'batch_id = ?', whereArgs: [batch['id']],
      )).single;
      await appDb.db.insert('mutasi_stok', {
        ...mutasi,
        'id': 'mutasi-keluar-uji-kpi',
        'jenis_mutasi': 'penjualan_dispensing',
        'qty_masuk': 0,
        'qty_keluar': 1,
        'efek_stok_aktif': -1,
        'saldo_akhir_batch': 0,
      });
      final hasil = await kpi.ringkasan(akses: aksesAnalitik);
      expect(hasil.nilaiStok, 55000);
      expect([hasil.batchEd30, hasil.batchEd60, hasil.batchEd90], [1, 3, 5]);
    });

    test('kasir tidak melihat KPI/margin', () async {
      final kasir = (await appDb.db.query(
        'pengguna',
        where: 'peran = ?',
        whereArgs: <Object?>['kasir'],
      )).single;
      await expectLater(
        kpi.ringkasan(akses: await PenggunaRepository(appDb).verifikasiAksesLaporan(
            penggunaId: kasir['id'] as String, pin: '123456',
          )),
        throwsA(isA<AuthorizationException>()),
      );
    });
  });
}
