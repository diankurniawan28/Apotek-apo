import 'dart:convert';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/jurnal_repository.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Mesin posting Fase 5: penjualan/HPP/tempo/pelunasan/piutang/utang PBF.
/// Semua jurnal seimbang, append-only, dan idempoten per peran sumber.
void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PenggunaRepository penggunaRepo;
  late PengaturanRepository pengaturanRepo;
  late ShiftRepository shiftRepo;
  late TransaksiRepository trxRepo;
  late KeuanganRepository keuanganRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late JurnalRepository jurnalRepo;
  final now = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => now);
    stokRepo = StokRepository(appDb, clock: () => now);
    penggunaRepo = PenggunaRepository(appDb, clock: () => now);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
    shiftRepo = ShiftRepository(
      appDb,
      penggunaRepository: penggunaRepo,
      clock: () => now,
    );
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => now,
    );
    keuanganRepo = KeuanganRepository(appDb, clock: () => now);
    supplierRepo = SupplierRepository(appDb, clock: () => now);
    pembelianRepo = PembelianRepository(appDb, clock: () => now);
    jurnalRepo = JurnalRepository(appDb, clock: () => now);
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<Pengguna> buatApj() {
    return penggunaRepo.buatPengguna(
      nama: 'Apt. Nadia Posting',
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA-POSTING-1',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
  }

  Future<ObatWithSatuan> buatObatDenganStok({
    String idSuffix = 'pst',
    int hargaJual = 5000,
    int hargaBeli = 500,
    int qtyStok = 50,
  }) async {
    final obat = Obat(
      id: 'obat-$idSuffix',
      kodeSku: 'OBT-${idSuffix.toUpperCase()}',
      namaObat: 'Obat Posting Uji $idSuffix',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: hargaBeli,
      createdAt: '2026-12-01T00:00:00Z',
      updatedAt: '2026-12-01T00:00:00Z',
    );
    final satuan = SatuanObat(
      id: 'obat-$idSuffix-s1',
      obatId: 'obat-$idSuffix',
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaJual,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
    await stokRepo.catatStokMasuk(
      obatId: obat.id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'B-$idSuffix',
      tanggalEdInput: '12/2028',
      satuan: satuan,
      qtyInput: qtyStok,
      hargaBeliSatuanInput: hargaBeli,
    );
    return (await obatRepo.getObatWithSatuan(obat.id))!;
  }

  /// Obat tanpa stok awal; stok diisi lewat [beliStokFaktur] supaya kolom
  /// HPP batch lahir dari alur pembelian, bukan disemprot manual.
  Future<ObatWithSatuan> buatObatTanpaStok({
    String idSuffix = 'pst',
    int hargaJual = 5000,
    int hargaBeli = 500,
  }) async {
    final obat = Obat(
      id: 'obat-$idSuffix',
      kodeSku: 'OBT-${idSuffix.toUpperCase()}',
      namaObat: 'Obat Posting Uji $idSuffix',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: hargaBeli,
      createdAt: '2026-12-01T00:00:00Z',
      updatedAt: '2026-12-01T00:00:00Z',
    );
    final satuan = SatuanObat(
      id: 'obat-$idSuffix-s1',
      obatId: 'obat-$idSuffix',
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaJual,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[satuan]);
    return (await obatRepo.getObatWithSatuan(obat.id))!;
  }

  /// Penerimaan pembelian tempo via alur resmi (draft + posting).
  Future<void> beliStokFaktur({
    required ObatWithSatuan obat,
    required String nomorFaktur,
    required int qty,
    required int hargaBeliSatuan,
    int ppnMasukanItem = 0,
    String nomorBatch = 'B-BELI-UJI',
  }) async {
    await supplierRepo.saveSupplier(
      const Supplier(
        id: 'sup-pbf-post',
        kodeSupplier: 'SUP-POST-1',
        namaSupplier: 'PT PBF Posting',
        jenisPemasok: JenisPemasok.pbfResmi,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      ),
    );
    final draft = await pembelianRepo.saveDraftPembelian(
      nomorFaktur: nomorFaktur,
      supplierId: 'sup-pbf-post',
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
          qtyBeliInput: qty,
          hargaBeliSatuan: hargaBeliSatuan,
          ppnMasukanItem: ppnMasukanItem,
        ),
      ],
    );
    await pembelianRepo.postingPembelian(draft.pembelian.id);
  }

  /// Baris jurnal gabungan akun: {kode: (debit, kredit)}.
  Future<Map<String, List<int>>> barisJurnal(String jurnalId) async {
    final rows = await appDb.db.rawQuery('''
      SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit
      FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id
      WHERE b.jurnal_id = ?
      ORDER BY b.urutan
    ''', <Object?>[jurnalId]);
    return <String, List<int>>{
      for (final row in rows)
        row['kode'] as String: <int>[
          (row['debit'] as int?) ?? 0,
          (row['kredit'] as int?) ?? 0,
        ],
    };
  }

  test('Penjualan tunai mempost jurnal pendapatan dan HPP seimbang',
      () async {
    final obat = await buatObatDenganStok();
    final detail = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 3),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 15000,
    );
    expect(detail.transaksi.totalBayar, 15000);

    final penjualan = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['penjualan'],
    ))
        .single;
    expect(penjualan['total_debit'], 15000);
    expect(penjualan['total_kredit'], 15000);
    expect(penjualan['jumlah_baris'], 2);
    expect(penjualan['tanggal'], '2026-12-06');
    expect(penjualan['tanggal_kas'], '2026-12-06');
    expect(penjualan['nomor_jurnal'], 'JU-2026-12-A-001');
    final barisPenjualan = await barisJurnal(penjualan['id'] as String);
    expect(barisPenjualan['1-1000'], <int>[15000, 0]);
    expect(barisPenjualan['4-1000'], <int>[0, 15000]);

    final hpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['hpp_penjualan'],
    ))
        .single;
    expect(hpp['total_debit'], 1500);
    final barisHpp = await barisJurnal(hpp['id'] as String);
    expect(barisHpp['5-1000'], <int>[1500, 0]);
    expect(barisHpp['1-1300'], <int>[0, 1500]);

    // Semua jurnal di DB seimbang dan jumlah baris nyata = kepala.
    for (final j in await appDb.db.query('jurnal')) {
      expect(j['total_debit'], j['total_kredit']);
      final count = await appDb.db.rawQuery(
        'SELECT COUNT(*) AS c FROM jurnal_baris WHERE jurnal_id = ?',
        <Object?>[j['id']],
      );
      expect(count.first['c'], j['jumlah_baris']);
    }
  });

  test('PKP: PPN Keluaran diakui dan HPP memakai biaya eksklusi PPN',
      () async {
    final pengaturan = await pengaturanRepo.getPengaturan();
    await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: true));

    final obat = await buatObatTanpaStok(idSuffix: 'pkp2', hargaJual: 5500);
    // Pembelian PKP: DPP 450/unit + PPN 50/unit. Batch harus otomatis
    // membawa hpp_tanpa_ppn=450 dan ppn_satuan_dasar=50 dari alur pembelian.
    await beliStokFaktur(
      obat: obat,
      nomorFaktur: 'FAK-PKP-2',
      qty: 1,
      hargaBeliSatuan: 450,
      ppnMasukanItem: 50,
    );

    final detail = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 1),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 6050,
      pajakNominal: 550,
    );
    expect(detail.transaksi.pajakNominal, 550);
    expect(detail.transaksi.totalBayar, 6050);

    final penjualan = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['penjualan'],
    ))
        .single;
    expect(penjualan['total_debit'], 6050);
    expect(penjualan['total_kredit'], 6050);
    final barisPenjualan = await barisJurnal(penjualan['id'] as String);
    expect(barisPenjualan['1-1000'], <int>[6050, 0]);
    expect(barisPenjualan['4-1000'], <int>[0, 5500]);
    expect(barisPenjualan['2-1100'], <int>[0, 550]);

    final hpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['hpp_penjualan'],
    ))
        .single;
    expect(hpp['total_debit'], 450,
        reason: 'HPP PKP eksklusi PPN (450, bukan 500)');
    final barisHpp = await barisJurnal(hpp['id'] as String);
    expect(barisHpp['5-1000'], <int>[450, 0]);
    expect(barisHpp['1-1300'], <int>[0, 450]);
  });

  test('Pembelian tempo PKP: persediaan DPP + PPN Masukan + utang PBF',
      () async {
    final pengaturan = await pengaturanRepo.getPengaturan();
    await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: true));
    await supplierRepo.saveSupplier(
      const Supplier(
        id: 'sup-pbf-post',
        kodeSupplier: 'SUP-POST-1',
        namaSupplier: 'PT PBF Posting',
        jenisPemasok: JenisPemasok.pbfResmi,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      ),
    );
    final obat = await buatObatDenganStok(idSuffix: 'beli2', qtyStok: 1);

    final draft = await pembelianRepo.saveDraftPembelian(
      nomorFaktur: 'FAK-POST-2',
      supplierId: 'sup-pbf-post',
      tanggalFakturInput: '2026-12-06',
      tanggalTerimaInput: '2026-12-06',
      metodePembayaran: MetodePembayaranPembelian.tempo,
      tanggalJatuhTempoInput: '2026-12-31',
      verifikasiFisikSesuai: true,
      items: <PembelianItemInput>[
        PembelianItemInput(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          nomorBatch: 'B-BELI-2',
          tanggalEdInput: '12/2028',
          qtyBeliInput: 10,
          hargaBeliSatuan: 5000,
          ppnMasukanItem: 5000,
        ),
      ],
    );
    await pembelianRepo.postingPembelian(draft.pembelian.id);

    final pembelian = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['pembelian'],
    ))
        .single;
    expect(pembelian['total_debit'], 55000);
    expect(pembelian['tanggal_kas'], isNull);
    final barisPembelian = await barisJurnal(pembelian['id'] as String);
    expect(barisPembelian['1-1300'], <int>[50000, 0],
        reason: 'PKP: persediaan senilai DPP bersih');
    expect(barisPembelian['1-1400'], <int>[5000, 0]);
    expect(barisPembelian['2-1000'], <int>[0, 55000]);
  });

  test('Penjualan tempo mempost piutang tanpa tanggal kas; pelunasan piutang mempost kas',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(idSuffix: 'tmp2');
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 10000,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 1),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );

    final penjualan = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['penjualan'],
    ))
        .single;
    expect(penjualan['tanggal_kas'], isNull);
    final barisPenjualan = await barisJurnal(penjualan['id'] as String);
    expect(barisPenjualan['1-1200'], <int>[5000, 0]);
    expect(barisPenjualan['4-1000'], <int>[0, 5000]);

    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Budi Posting',
      noHpDebitur: '081234567890',
      alamatDebitur: 'Jl. Posting No. 1',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    await keuanganRepo.catatPembayaranPiutang(
      piutangId: piutang.piutang.id,
      tanggalInput: '2026-12-07',
      nominal: 2000,
      metode: MetodeBayar.tunai,
      kasirId: shift.penggunaId,
      shiftId: shift.id,
    );

    final pelunasan = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['pelunasan_piutang'],
    ))
        .single;
    expect(pelunasan['total_debit'], 2000);
    expect(pelunasan['tanggal'], '2026-12-07');
    expect(pelunasan['tanggal_kas'], '2026-12-07');
    final barisPelunasan = await barisJurnal(pelunasan['id'] as String);
    expect(barisPelunasan['1-1000'], <int>[2000, 0]);
    expect(barisPelunasan['1-1200'], <int>[0, 2000]);
  });

  test('Non-PKP: pajakNominal diabaikan gate mode_pkp, HPP termasuk PPN',
      () async {
    final obat = await buatObatTanpaStok(idSuffix: 'npkp', hargaJual: 5500);
    // Pembelian dengan PPN (DPP 450 + PPN 50) di mode non-PKP: biaya tetap
    // termasuk PPN (500/unit) dan HPP non-PKP memakai harga_beli_satuan_dasar.
    await beliStokFaktur(
      obat: obat,
      nomorFaktur: 'FAK-NPKP-1',
      qty: 1,
      hargaBeliSatuan: 450,
      ppnMasukanItem: 50,
    );

    final detail = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 1),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 5500,
      pajakNominal: 550,
    );
    expect(detail.transaksi.pajakNominal, 0,
        reason: 'Gate mode_pkp (QA v0.2.0) memaksa non-PKP');

    final penjualan = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['penjualan'],
    ))
        .single;
    expect(penjualan['total_debit'], 5500);
    final barisPenjualan = await barisJurnal(penjualan['id'] as String);
    expect(barisPenjualan['1-1000'], <int>[5500, 0]);
    expect(barisPenjualan['4-1000'], <int>[0, 5500]);
    expect(barisPenjualan.containsKey('2-1100'), isFalse,
        reason: 'Non-PKP tidak punya PPN Keluaran');

    final hpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['hpp_penjualan'],
    ))
        .single;
    expect(hpp['total_debit'], 500,
        reason: 'HPP non-PKP termasuk PPN (harga_beli_satuan_dasar)');
  });

  test('Pembelian tempo non-PKP: PPN masuk biaya persediaan; pembayaran utang mempost kas',
      () async {
    await supplierRepo.saveSupplier(
      const Supplier(
        id: 'sup-pbf-post',
        kodeSupplier: 'SUP-POST-1',
        namaSupplier: 'PT PBF Posting',
        jenisPemasok: JenisPemasok.pbfResmi,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      ),
    );
    final obat = await buatObatDenganStok(idSuffix: 'beli', qtyStok: 1);

    final draft = await pembelianRepo.saveDraftPembelian(
      nomorFaktur: 'FAK-POST-1',
      supplierId: 'sup-pbf-post',
      tanggalFakturInput: '2026-12-06',
      tanggalTerimaInput: '2026-12-06',
      metodePembayaran: MetodePembayaranPembelian.tempo,
      tanggalJatuhTempoInput: '2026-12-31',
      verifikasiFisikSesuai: true,
      items: <PembelianItemInput>[
        PembelianItemInput(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          nomorBatch: 'B-BELI-1',
          tanggalEdInput: '12/2028',
          qtyBeliInput: 10,
          hargaBeliSatuan: 5000,
          ppnMasukanItem: 5000,
        ),
      ],
    );
    await pembelianRepo.postingPembelian(draft.pembelian.id);

    final pembelian = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['pembelian'],
    ))
        .single;
    expect(pembelian['total_debit'], 55000);
    expect(pembelian['tanggal_kas'], isNull);
    final barisPembelian = await barisJurnal(pembelian['id'] as String);
    expect(barisPembelian['1-1300'], <int>[55000, 0],
        reason: 'Non-PKP: PPN masuk biaya perolehan persediaan');
    expect(barisPembelian.containsKey('1-1400'), isFalse);
    expect(barisPembelian['2-1000'], <int>[0, 55000]);

    await keuanganRepo.catatPembayaranUtangPbf(
      pembelianId: draft.pembelian.id,
      tanggalInput: '2026-12-20',
      nominal: 20000,
      metode: MetodeBayar.tunai,
      nomorReferensi: 'BKK-POST-1',
    );
    final bayar = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['pembayaran_utang'],
    ))
        .single;
    expect(bayar['total_debit'], 20000);
    expect(bayar['tanggal_kas'], '2026-12-20');
    final barisBayar = await barisJurnal(bayar['id'] as String);
    expect(barisBayar['2-1000'], <int>[20000, 0]);
    expect(barisBayar['1-1000'], <int>[0, 20000]);
  });

  test('Posting idempoten: kunci sama tidak membuat jurnal ganda', () async {
    await appDb.db.transaction((txn) async {
      final id1 = await jurnalRepo.postInTxn(
        txn,
        tipeSumber: 'beban',
        sumberId: 'beban-uji-1',
        peran: 'utama',
        tanggal: '2026-12-06',
        baris: <JurnalBarisInput>[
          const JurnalBarisInput(kodeAkun: AkunKode.bebanGaji, debit: 1000),
          const JurnalBarisInput(kodeAkun: AkunKode.kas, kredit: 1000),
        ],
      );
      final id2 = await jurnalRepo.postInTxn(
        txn,
        tipeSumber: 'beban',
        sumberId: 'beban-uji-1',
        peran: 'utama',
        tanggal: '2026-12-06',
        baris: <JurnalBarisInput>[
          const JurnalBarisInput(kodeAkun: AkunKode.bebanGaji, debit: 1000),
          const JurnalBarisInput(kodeAkun: AkunKode.kas, kredit: 1000),
        ],
      );
      expect(id2, id1);
    });
    final rows = await appDb.db.query('jurnal');
    expect(rows.length, 1);
    expect(rows.first['nomor_jurnal'], 'JU-2026-12-A-001');
  });

  test('Jurnal tidak seimbang dan baris tunggal ditolak', () async {
    await expectLater(
      appDb.db.transaction((txn) async {
        await jurnalRepo.postInTxn(
          txn,
          tipeSumber: 'beban',
          sumberId: 'beban-uji-2',
          peran: 'utama',
          tanggal: '2026-12-06',
          baris: <JurnalBarisInput>[
            const JurnalBarisInput(kodeAkun: AkunKode.bebanGaji, debit: 1000),
            const JurnalBarisInput(kodeAkun: AkunKode.kas, kredit: 999),
          ],
        );
      }),
      throwsA(isA<DomainValidationException>()),
    );
    await expectLater(
      appDb.db.transaction((txn) async {
        await jurnalRepo.postInTxn(
          txn,
          tipeSumber: 'beban',
          sumberId: 'beban-uji-3',
          peran: 'utama',
          tanggal: '2026-12-06',
          baris: <JurnalBarisInput>[
            const JurnalBarisInput(kodeAkun: AkunKode.bebanGaji, debit: 1000),
          ],
        );
      }),
      throwsA(isA<DomainValidationException>()),
    );
    expect((await appDb.db.query('jurnal')).isEmpty, isTrue);
  });

  test('Periode ditutup menolak jurnal baru pada tanggal maupun tanggal kas',
      () async {
    // Brief 4.10: periode yang sudah tutup buku tidak menerima jurnal baru,
    // termasuk retur backdated lewat waktuReturOverride. Periode ditutup
    // langsung di DB untuk mensimulasikan hasil tutup buku.
    await appDb.db.insert('periode_akuntansi', <String, Object?>{
      'id': 'periode-tutup-uji',
      'kode': '2026-12',
      'tanggal_awal': '2026-12-01',
      'tanggal_akhir': '2026-12-31',
      'status': 'ditutup',
      'created_at': now.toIso8601String(),
    });
    await expectLater(
      appDb.db.transaction((txn) async {
        await jurnalRepo.postInTxn(
          txn,
          tipeSumber: 'retur_penjualan',
          sumberId: 'retur-backdated-uji',
          peran: 'pendapatan',
          tanggal: '2026-12-15',
          baris: <JurnalBarisInput>[
            const JurnalBarisInput(kodeAkun: AkunKode.returPenjualan, debit: 1000),
            const JurnalBarisInput(kodeAkun: AkunKode.kas, kredit: 1000),
          ],
        );
      }),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'pesan',
          contains('ditutup'),
        ),
      ),
    );
    // Tanggal di periode terbuka tetapi tanggal kas jatuh di periode
    // ditutup: tetap ditolak karena arus kasnya masuk periode lampau.
    await expectLater(
      appDb.db.transaction((txn) async {
        await jurnalRepo.postInTxn(
          txn,
          tipeSumber: 'pelunasan_piutang',
          sumberId: 'pelunasan-backdated-uji',
          peran: 'piutang',
          tanggal: '2027-01-10',
          tanggalKas: '2026-12-20',
          baris: <JurnalBarisInput>[
            const JurnalBarisInput(kodeAkun: AkunKode.kas, debit: 1000),
            const JurnalBarisInput(kodeAkun: AkunKode.piutang, kredit: 1000),
          ],
        );
      }),
      throwsA(isA<DomainValidationException>()),
    );
    expect((await appDb.db.query('jurnal')).isEmpty, isTrue);
  });

  test('Retur penjualan tunai mempost nilai retur dan HPP batch kembali',
      () async {
    final obat = await buatObatDenganStok(
      idSuffix: 'retur1',
      hargaJual: 5000,
      hargaBeli: 500,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 3),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 15000,
    );
    final item = trx.items.single;
    await trxRepo.catatReturPenjualan(
      transaksiId: trx.transaksi.id,
      items: <ReturItemRequest>[
        ReturItemRequest(
          transaksiItemId: item.item.id,
          batchId: item.batches.first.batchId,
          qtyDasar: 1,
        ),
      ],
      alasanRetur: 'Pasien mengembalikan 1 tablet',
    );

    final retur = (await appDb.db.query('retur_penjualan')).single;
    expect(retur['total_nilai_retur'], 5000);
    expect(retur['dpp_retur'], 5000);
    expect(retur['ppn_retur'], 0);
    expect(retur['tuslah_retur'], 0);
    expect(retur['pembulatan_retur'], 0);

    final nilai = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['retur_penjualan'],
    ))
        .single;
    expect(nilai['total_debit'], 5000);
    expect(nilai['kunci_idempoten'], 'retur_penjualan:${retur['id']}:nilai');
    final barisNilai = await barisJurnal(nilai['id'] as String);
    expect(barisNilai['4-1200'], <int>[5000, 0]);
    expect(barisNilai['1-1000'], <int>[0, 5000]);

    final hpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['hpp_retur'],
    ))
        .single;
    expect(hpp['total_debit'], 500);
    final barisHpp = await barisJurnal(hpp['id'] as String);
    expect(barisHpp['1-1300'], <int>[500, 0]);
    expect(barisHpp['5-1000'], <int>[0, 500]);
  });

  test('Retur PKP memisahkan PPN keluaran proporsional', () async {
    final pengaturan = await pengaturanRepo.getPengaturan();
    await pengaturanRepo.savePengaturan(pengaturan.copyWith(modePkp: true));

    final obat = await buatObatTanpaStok(
      idSuffix: 'returpkp',
      hargaJual: 5500,
    );
    // Pembelian PKP: DPP 450 + PPN 50; batch otomatis eksklusi PPN.
    await beliStokFaktur(
      obat: obat,
      nomorFaktur: 'FAK-RETUR-PKP',
      qty: 1,
      hargaBeliSatuan: 450,
      ppnMasukanItem: 50,
    );

    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 1),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 6050,
      pajakNominal: 550,
    );
    final item = trx.items.single;
    await trxRepo.catatReturPenjualan(
      transaksiId: trx.transaksi.id,
      items: <ReturItemRequest>[
        ReturItemRequest(
          transaksiItemId: item.item.id,
          batchId: item.batches.first.batchId,
          qtyDasar: 1,
        ),
      ],
      alasanRetur: 'Pasien mengembalikan',
    );

    final retur = (await appDb.db.query('retur_penjualan')).single;
    expect(retur['total_nilai_retur'], 6050);
    expect(retur['dpp_retur'], 5500);
    expect(retur['ppn_retur'], 550);

    final nilai = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['retur_penjualan'],
    ))
        .single;
    expect(nilai['total_debit'], 6050);
    final barisNilai = await barisJurnal(nilai['id'] as String);
    expect(barisNilai['4-1200'], <int>[5500, 0]);
    expect(barisNilai['2-1100'], <int>[550, 0]);
    expect(barisNilai['1-1000'], <int>[0, 6050]);

    final hpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['hpp_retur'],
    ))
        .single;
    expect(hpp['total_debit'], 450, reason: 'HPP retur PKP eksklusi PPN');
  });

  test('Void penjualan membalik penuh jurnal pendapatan dan HPP', () async {
    final obat = await buatObatDenganStok(idSuffix: 'void1');
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 2),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 10000,
    );
    await trxRepo.batalkanTransaksi(
      transaksiId: trx.transaksi.id,
      alasanBatal: 'Salah input kasir',
      konfirmasiFisikBelumKeluar: true,
    );

    final voidPend = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_penjualan'],
    ))
        .single;
    expect(voidPend['total_debit'], 10000);
    expect(voidPend['kunci_idempoten'],
        'void_penjualan:${trx.transaksi.id}:pendapatan');
    final barisPend = await barisJurnal(voidPend['id'] as String);
    expect(barisPend['4-1000'], <int>[10000, 0]);
    expect(barisPend['1-1000'], <int>[0, 10000]);

    final voidHpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_hpp'],
    ))
        .single;
    expect(voidHpp['total_debit'], 1000);
    expect(voidHpp['kunci_idempoten'], 'void_hpp:${trx.transaksi.id}:hpp');
    final barisHpp = await barisJurnal(voidHpp['id'] as String);
    expect(barisHpp['1-1300'], <int>[1000, 0]);
    expect(barisHpp['5-1000'], <int>[0, 1000]);
  });

  test('Void tunai dengan shift: jurnal terbalik penuh, kas shift kembali ke modal, tutup shift tanpa selisih',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(idSuffix: 'voidsh', hargaJual: 5000, hargaBeli: 500);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 20000,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(obat: obat.obat, satuan: obat.satuanList.first, qtyInput: 2),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 10000,
      shiftId: shift.id,
      petugasId: apj.id,
    );

    var ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.totalTunai, 10000);
    expect(ringkasan.ekspektasiKas, 30000);
    expect(ringkasan.totalVoid, 0);

    await trxRepo.batalkanTransaksi(
      transaksiId: trx.transaksi.id,
      alasanBatal: 'Salah input kasir',
      konfirmasiFisikBelumKeluar: true,
      petugas: apj.nama,
      aktorId: apj.id,
    );

    // Jurnal void sama seperti void tanpa shift: pendapatan dan HPP terbalik.
    final voidPend = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_penjualan'],
    ))
        .single;
    expect(voidPend['total_debit'], 10000);
    expect(voidPend['kunci_idempoten'],
        'void_penjualan:${trx.transaksi.id}:pendapatan');
    final barisPend = await barisJurnal(voidPend['id'] as String);
    expect(barisPend['4-1000'], <int>[10000, 0]);
    expect(barisPend['1-1000'], <int>[0, 10000]);
    final voidHpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_hpp'],
    ))
        .single;
    expect(voidHpp['total_debit'], 1000);
    final barisHpp = await barisJurnal(voidHpp['id'] as String);
    expect(barisHpp['1-1300'], <int>[1000, 0]);
    expect(barisHpp['5-1000'], <int>[0, 1000]);

    // Transaksi void tetap terhitung jumlah, tapi keluar dari kas dan masuk
    // total_void informasional.
    ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.jumlahTransaksi, 1);
    expect(ringkasan.totalTunai, 0);
    expect(ringkasan.totalVoid, 10000);
    expect(ringkasan.ekspektasiKas, 20000, reason: 'kembali ke modal awal');
    expect(ringkasan.totalReturTunai, 0);
    expect(ringkasan.totalPelunasanPiutangTunai, 0);

    // Mutasi void mengembalikan stok batch asal.
    final mutasiVoid = await appDb.db.query('mutasi_stok',
        where: 'jenis_ref = ? AND no_dokumen_ref = ?',
        whereArgs: ['void_transaksi', trx.transaksi.nomorNota]);
    expect(mutasiVoid, hasLength(1));
    expect(mutasiVoid.single['qty_masuk'], 2);
    expect(mutasiVoid.single['efek_stok_aktif'], 2);

    // Tutup shift dengan kas fisik sesuai ekspektasi: tanpa selisih, tanpa catatan.
    final ditutup = await shiftRepo.tutupShift(
      shiftId: shift.id,
      aktorId: apj.id,
      kasFisik: ringkasan.ekspektasiKas,
    );
    expect(ditutup.shift.status, StatusShift.ditutup);
    expect(ditutup.shift.kasFisik, 20000);
    expect(ditutup.shift.selisihKas, 0);
    expect(ditutup.shift.totalTunai, 0);
    expect(ditutup.shift.totalVoid, 10000);

    final auditTutup = await appDb.db.query('audit_apotek',
        where: "entitas_id = ? AND aksi = 'tutup_shift'", whereArgs: [shift.id]);
    expect(auditTutup, hasLength(1));
    final detailTutup =
        jsonDecode(auditTutup.single['detail_json'] as String) as Map<String, Object?>;
    expect(detailTutup['ekspektasi_kas'], 20000);
    expect(detailTutup['kas_fisik'], 20000);
    expect(detailTutup['selisih_kas'], 0);
  });

  test('Pemakaian internal mempost beban 6-1400 dan persediaan keluar',
      () async {
    final obat = await buatObatDenganStok(idSuffix: 'pmi1', hargaBeli: 400);
    final mutasiList = await stokRepo.catatKeluarFefo(
      obatId: obat.obat.id,
      jenisMutasi: JenisMutasi.pemakaianInternal,
      satuan: obat.satuanList.first,
      qtyInput: 2,
      catatan: 'Dipakai klinik',
    );
    expect(mutasiList.length, 1);

    final jurnal = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['pemakaian_internal'],
    ))
        .single;
    expect(jurnal['total_debit'], 800);
    expect(jurnal['kunci_idempoten'],
        'pemakaian_internal:${mutasiList.single.id}:persediaan');
    final baris = await barisJurnal(jurnal['id'] as String);
    expect(baris['6-1400'], <int>[800, 0]);
    expect(baris['1-1300'], <int>[0, 800]);
  });

  test('Pemusnahan batch mempost beban susut 8-1200 & recall tanpa perlakuan ditolak',
      () async {
    final obat = await buatObatDenganStok(
      idSuffix: 'msh1',
      hargaBeli: 500,
      qtyStok: 10,
    );
    final batch = (await stokRepo.listBatchSummaries(obat.obat.id)).single;
    await stokRepo.catatMutasiBatchSpesifik(
      obatId: obat.obat.id,
      batchId: batch.batch.id,
      jenisMutasi: JenisMutasi.karantinaMasuk,
      satuan: obat.satuanList.first,
      qtyInput: 3,
    );
    final m = await stokRepo.catatMutasiBatchSpesifik(
      obatId: obat.obat.id,
      batchId: batch.batch.id,
      jenisMutasi: JenisMutasi.pemusnahan,
      satuan: obat.satuanList.first,
      qtyInput: 3,
      noDokumenRef: 'BAP-001',
      catatan: 'Rusak terbakar',
    );

    final jurnal = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['pemusnahan'],
    ))
        .single;
    expect(jurnal['total_debit'], 1500);
    expect(jurnal['kunci_idempoten'], 'pemusnahan:${m.id}:persediaan');
    final baris = await barisJurnal(jurnal['id'] as String);
    expect(baris['8-1200'], <int>[1500, 0]);
    expect(baris['1-1300'], <int>[0, 1500]);

    await expectLater(
      stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.penarikanRecall,
        satuan: obat.satuanList.first,
        qtyInput: 1,
      ),
      throwsA(isA<DomainValidationException>()),
    );
  });

  test('Penarikan recall mempost akun debit sesuai perlakuan', () async {
    for (final perlakuan in PerlakuanRecall.values) {
      final obat = await buatObatDenganStok(
        idSuffix: 'rcl${perlakuan.dbValue}',
        hargaBeli: 600,
        qtyStok: 10,
      );
      final batch = (await stokRepo.listBatchSummaries(obat.obat.id)).single;
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: obat.satuanList.first,
        qtyInput: 2,
      );
      final m = await stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.penarikanRecall,
        satuan: obat.satuanList.first,
        qtyInput: 2,
        dariKarantina: true,
        perlakuanRecall: perlakuan,
        catatan: 'Recall BPOM',
      );

      final jurnal = (await appDb.db.query(
        'jurnal',
        where: 'tipe_sumber = ? AND sumber_id = ?',
        whereArgs: <Object?>['penarikan_recall', m.id],
      ))
          .single;
      expect(jurnal['total_debit'], 1200);
      final baris = await barisJurnal(jurnal['id'] as String);
      final akunDebit = switch (perlakuan) {
        PerlakuanRecall.digantiPbf => '2-1000',
        PerlakuanRecall.tunai => '1-1000',
        PerlakuanRecall.tanpaGanti => '8-1200',
      };
      expect(baris[akunDebit], <int>[1200, 0],
          reason: 'perlakuan ${perlakuan.label}');
      expect(baris['1-1300'], <int>[0, 1200]);
    }
  });

  test('Opname kurang mempost selisih kurang 8-1100 per item', () async {
    await buatObatDenganStok(
      idSuffix: 'so1',
      hargaBeli: 800,
      qtyStok: 20,
    );
    final soRepo = StokOpnameRepository(appDb, clock: () => now);
    final draft = await soRepo.mulaiSesiOpname(modeOpname: ModeOpname.penuh);
    await soRepo.updateItemHitung(
      stokOpnameId: draft.opname.id,
      itemId: draft.items.single.id,
      qtyFisikLayak: 18,
      qtyFisikRusakEd: 0,
      alasanSelisih: 'Selisih hitung fisik',
    );
    await soRepo.finalisasiStokOpname(stokOpnameId: draft.opname.id);

    final jurnal = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['opname'],
    ))
        .single;
    expect(jurnal['total_debit'], 1600);
    expect(jurnal['kunci_idempoten'],
        'opname:${draft.opname.id}:${draft.items.single.id}');
    final baris = await barisJurnal(jurnal['id'] as String);
    expect(baris['8-1100'], <int>[1600, 0]);
    expect(baris['1-1300'], <int>[0, 1600]);
  });

  test('Batal faktur pembelian terposting membalik penuh jurnal pembelian',
      () async {
    await supplierRepo.saveSupplier(
      const Supplier(
        id: 'sup-pbf-post',
        kodeSupplier: 'SUP-POST-1',
        namaSupplier: 'PT PBF Posting',
        jenisPemasok: JenisPemasok.pbfResmi,
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      ),
    );
    final obat = await buatObatDenganStok(idSuffix: 'batal', qtyStok: 1);
    final draft = await pembelianRepo.saveDraftPembelian(
      nomorFaktur: 'FAK-POST-3',
      supplierId: 'sup-pbf-post',
      tanggalFakturInput: '2026-12-06',
      tanggalTerimaInput: '2026-12-06',
      metodePembayaran: MetodePembayaranPembelian.tempo,
      tanggalJatuhTempoInput: '2026-12-31',
      verifikasiFisikSesuai: true,
      items: <PembelianItemInput>[
        PembelianItemInput(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          nomorBatch: 'B-BATAL-1',
          tanggalEdInput: '12/2028',
          qtyBeliInput: 10,
          hargaBeliSatuan: 5000,
          ppnMasukanItem: 5000,
        ),
      ],
    );
    await pembelianRepo.postingPembelian(draft.pembelian.id);
    await pembelianRepo.batalkanPembelian(
      pembelianId: draft.pembelian.id,
      alasanBatal: 'Faktur salah kirim',
    );

    final batal = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['batal_faktur_pbf'],
    ))
        .single;
    expect(batal['total_debit'], 55000);
    expect(batal['tanggal'], '2026-12-06');
    final barisBatal = await barisJurnal(batal['id'] as String);
    expect(barisBatal['2-1000'], <int>[55000, 0]);
    expect(barisBatal['1-1300'], <int>[0, 55000]);
  });
}
