import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Keputusan owner putaran 2 PR #8:
/// 1. Transaksi bermetode Tempo tidak menambah kas shift; totalnya menjadi piutang.
/// 2. Piutang hanya dari transaksi Tempo dan hanya dibuat APJ/Apoteker Pendamping.
void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PenggunaRepository penggunaRepo;
  late PengaturanRepository pengaturanRepo;
  late ShiftRepository shiftRepo;
  late TransaksiRepository trxRepo;
  late KeuanganRepository keuanganRepo;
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
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<Pengguna> buatApj({String nama = 'Apt. Nadia Tempo'}) {
    return penggunaRepo.buatPengguna(
      nama: nama,
      peran: PeranPengguna.apj,
      pin: '123456',
      nomorSipa: 'SIPA-TEMPO-1',
      sipaKadaluarsa: '2028-12-31',
      pinIterationsOverride: PinHasher.minIterations,
    );
  }

  Future<ObatWithSatuan> buatObatDenganStok({
    String idSuffix = 'tmp',
    int hargaJual = 1000,
    int qtyStok = 50,
  }) async {
    final obat = Obat(
      id: 'obat-$idSuffix',
      kodeSku: 'OBT-${idSuffix.toUpperCase()}',
      namaObat: 'Obat Tempo Uji $idSuffix',
      golonganObat: GolonganObat.bebas,
      jenisSp: JenisSp.reguler,
      wajibResep: false,
      lemariKhususNpp: false,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: 500,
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
      hargaBeliSatuanInput: 500,
    );
    return (await obatRepo.getObatWithSatuan(obat.id))!;
  }

  test(
      'Transaksi Tempo tidak mengubah kas shift; pelunasan piutang masuk total_pelunasan_piutang',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 10000,
    );

    // Penjualan Tempo Rp 3 x 5.000 = 15.000.
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 3,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    expect(trx.transaksi.metodeBayar, MetodeBayar.tempo);
    expect(trx.transaksi.totalBayar, 15000);
    expect(trx.transaksi.nominalDiterima, 15000);
    expect(trx.transaksi.kembalian, 0);

    var ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.jumlahTransaksi, 1);
    expect(ringkasan.totalTunai, 0, reason: 'Tempo tidak menambah kas tunai');
    expect(
      ringkasan.totalNonTunai,
      0,
      reason: 'Tempo tidak masuk total_non_tunai shift',
    );
    expect(ringkasan.totalPelunasanPiutang, 0);
    expect(
      ringkasan.ekspektasiKas,
      10000,
      reason: 'Kas ekspektasi hanya modal awal saat belum ada pelunasan',
    );

    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Budi Tempo Uji',
      noHpDebitur: '081234567890',
      alamatDebitur: 'Jl. Tempo No. 1',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    expect(piutang.piutang.totalPiutang, 15000);
    expect(piutang.piutang.sisaPiutang, 15000);

    // Cicilan pertama Rp 5.000 tunai pada shift yang sama.
    final cicilan1 = await keuanganRepo.catatPembayaranPiutang(
      piutangId: piutang.piutang.id,
      tanggalInput: '2026-12-06',
      nominal: 5000,
      metode: MetodeBayar.tunai,
      kasirId: shift.penggunaId,
      shiftId: shift.id,
    );
    expect(cicilan1.totalDibayar, 5000);
    expect(cicilan1.piutang.sisaPiutang, 10000);
    expect(cicilan1.piutang.status, StatusPiutang.aktif);

    ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.totalTunai, 0);
    expect(ringkasan.totalNonTunai, 0);
    expect(ringkasan.totalPelunasanPiutang, 5000);
    expect(ringkasan.totalPelunasanPiutangTunai, 5000);
    expect(ringkasan.ekspektasiKas, 15000);

    // Overpay ditolak.
    await expectLater(
      keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: 10001,
        metode: MetodeBayar.tunai,
        kasirId: shift.penggunaId,
        shiftId: shift.id,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'pesan',
          contains('melebihi sisa piutang'),
        ),
      ),
    );

    // Pelunasan tepat saat sisa 0: Rp 10.000 via transfer.
    final pelunasan = await keuanganRepo.catatPembayaranPiutang(
      piutangId: piutang.piutang.id,
      tanggalInput: '2026-12-07',
      nominal: 10000,
      metode: MetodeBayar.transfer,
      nomorReferensi: 'TRF-TEMPO-1',
      kasirId: shift.penggunaId,
      shiftId: shift.id,
    );
    expect(pelunasan.piutang.sisaPiutang, 0);
    expect(pelunasan.piutang.status, StatusPiutang.lunas);

    ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.totalPelunasanPiutang, 15000);
    expect(ringkasan.totalPelunasanPiutangTunai, 5000);
    expect(
      ringkasan.totalPelunasanPiutang - ringkasan.totalPelunasanPiutangTunai,
      10000,
      reason: 'Pelunasan transfer tidak masuk laci tetapi tetap tercatat per metode',
    );
    expect(ringkasan.ekspektasiKas, 15000);

    // Piutang lunas tidak dapat menerima pembayaran baru.
    await expectLater(
      keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-08',
        nominal: 1000,
        metode: MetodeBayar.tunai,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'pesan',
          contains('tidak dapat menerima pembayaran baru'),
        ),
      ),
    );
  });

  test('Guard: satu piutang per transaksi dan sisa tagihan wajib positif',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 1,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    expect(trx.transaksi.statusBayar, StatusBayar.belumLunas);
    expect(trx.transaksi.totalTagihan, 5000);
    expect(trx.transaksi.dibayarDp, 0);
    expect(trx.transaksi.sisaPiutang, 5000);

    await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Debitur Guard',
      noHpDebitur: '081200000001',
      alamatDebitur: 'Jl. Guard No. 1',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );

    await expectLater(
      keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx.transaksi.id,
        namaDebitur: 'Debitur Guard Ganda',
        noHpDebitur: '081200000002',
        alamatDebitur: 'Jl. Guard No. 2',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'pesan',
          contains('sudah tercatat dalam buku besar piutang'),
        ),
      ),
    );
  });

  test('Void Tempo sebelum ada pembayaran membatalkan piutang', () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 2,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Debitur Void',
      noHpDebitur: '081200000003',
      alamatDebitur: 'Jl. Void No. 3',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    expect(piutang.piutang.dibuatOleh, PeranPengguna.apj);

    await trxRepo.batalkanTransaksi(
      transaksiId: trx.transaksi.id,
      alasanBatal: 'Uji void Tempo sebelum bayar',
      konfirmasiFisikBelumKeluar: true,
      petugas: apj.nama,
      aktorId: apj.id,
    );

    final piutangSetelah =
        await keuanganRepo.getPiutangDetail(piutang.piutang.id);
    expect(piutangSetelah!.piutang.status, StatusPiutang.dibatalkan);
    expect(piutangSetelah.piutang.voidedAt, isNotNull);
    expect(piutangSetelah.piutang.sisaPiutang, 0);

    final trxSetelah = await trxRepo.getTransaksiDetail(trx.transaksi.id);
    expect(trxSetelah!.transaksi.statusTransaksi, StatusTransaksi.dibatalkan);
    expect(trxSetelah.transaksi.statusBayar, StatusBayar.voided);
    expect(trxSetelah.transaksi.sisaPiutang, 0);
  });

  test('Void Tempo setelah pembayaran: piutang sisa dikredit, selisih refund',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 2,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Debitur Void Bayar',
      noHpDebitur: '081200000004',
      alamatDebitur: 'Jl. Void No. 4',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    await keuanganRepo.catatPembayaranPiutang(
      piutangId: piutang.piutang.id,
      tanggalInput: '2026-12-06',
      nominal: 1000,
      metode: MetodeBayar.tunai,
    );

    // Brief 4.8: void tetap boleh; sisi penjualan dibalik penuh, Piutang
    // hanya dikredit sebesar sisa, selisihnya jadi refund ke pilihan owner.
    await trxRepo.batalkanTransaksi(
      transaksiId: trx.transaksi.id,
      alasanBatal: 'Uji void setelah bayar',
      konfirmasiFisikBelumKeluar: true,
      petugas: apj.nama,
      aktorId: apj.id,
    );
    final piutangSetelah =
        await keuanganRepo.getPiutangDetail(piutang.piutang.id);
    expect(piutangSetelah!.piutang.status, StatusPiutang.dibatalkan);
    expect(piutangSetelah.piutang.sisaPiutang, 0);

    final voidPend = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_penjualan'],
    ))
        .single;
    expect(voidPend['total_debit'], 10000);
    final baris = <String, List<int>>{};
    final barisRows = await appDb.db.rawQuery(
      'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit '
      'FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id '
      'WHERE b.jurnal_id = ?',
      <Object?>[voidPend['id']],
    );
    for (final r in barisRows) {
      baris[r['kode'] as String] = <int>[
        (r['debit'] as int?) ?? 0,
        (r['kredit'] as int?) ?? 0,
      ];
    }
    expect(baris['4-1000'], <int>[10000, 0]);
    expect(baris['1-1200'], <int>[0, 9000], reason: 'Piutang sisa 9000');
    expect(baris['1-1000'], <int>[0, 1000], reason: 'Refund kas 1000');

    final voidHpp = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_hpp'],
    ))
        .single;
    expect(voidHpp['total_debit'], 1000);
  });

  test('Void Tempo setelah lunas: seluruh nilai jadi refund saldo pelanggan',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 2,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Debitur Lunas Void',
      noHpDebitur: '081200000005',
      alamatDebitur: 'Jl. Void No. 5',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    await keuanganRepo.catatPembayaranPiutang(
      piutangId: piutang.piutang.id,
      tanggalInput: '2026-12-06',
      nominal: 10000,
      metode: MetodeBayar.tunai,
    );

    await trxRepo.batalkanTransaksi(
      transaksiId: trx.transaksi.id,
      alasanBatal: 'Uji void lunas via saldo pelanggan',
      konfirmasiFisikBelumKeluar: true,
      petugas: apj.nama,
      aktorId: apj.id,
      tujuanRefund: TujuanRefundVoid.saldoPelanggan,
    );

    final voidPend = (await appDb.db.query(
      'jurnal',
      where: 'tipe_sumber = ?',
      whereArgs: <Object?>['void_penjualan'],
    ))
        .single;
    expect(voidPend['total_debit'], 10000);
    final barisRows = await appDb.db.rawQuery(
      'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit '
      'FROM jurnal_baris b JOIN akun a ON a.id = b.akun_id '
      'WHERE b.jurnal_id = ?',
      <Object?>[voidPend['id']],
    );
    final baris = <String, List<int>>{
      for (final r in barisRows)
        r['kode'] as String: <int>[
          (r['debit'] as int?) ?? 0,
          (r['kredit'] as int?) ?? 0,
        ],
    };
    expect(baris['1-1200'], isNull, reason: 'Piutang lunas: tidak ada baris 0');
    expect(baris['2-1300'], <int>[0, 10000]);
    expect(baris['4-1000'], <int>[10000, 0]);
  });

  test(
      'Retur Tempo memotong piutang dulu; kelebihan retur menjadi uang kembali tunai',
      () async {
    final apj = await buatApj();
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );
    final trx = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 3,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    final piutang = await keuanganRepo.buatPiutangDariTransaksi(
      transaksiId: trx.transaksi.id,
      namaDebitur: 'Debitur Retur',
      noHpDebitur: '081200000005',
      alamatDebitur: 'Jl. Retur No. 5',
      jatuhTempoInput: '2026-12-31',
      apotekerId: apj.id,
    );
    await keuanganRepo.catatPembayaranPiutang(
      piutangId: piutang.piutang.id,
      tanggalInput: '2026-12-06',
      nominal: 5000,
      metode: MetodeBayar.tunai,
      kasirId: shift.penggunaId,
      shiftId: shift.id,
    );

    final detailAwal = (await trxRepo.getTransaksiDetail(trx.transaksi.id))!;
    final itemId = detailAwal.items.first.item.id;
    final batchId = detailAwal.items.first.batches.first.batchId;

    // Retur 1 unit (Rp 5.000) saat sisa piutang Rp 10.000: potong piutang, tanpa refund.
    await trxRepo.catatReturPenjualan(
      transaksiId: trx.transaksi.id,
      items: <ReturItemRequest>[
        ReturItemRequest(
          transaksiItemId: itemId,
          batchId: batchId,
          qtyDasar: 1,
        ),
      ],
      alasanRetur: 'Uji retur potong piutang',
    );

    var detailPiutang =
        await keuanganRepo.getPiutangDetail(piutang.piutang.id);
    expect(detailPiutang!.piutang.sisaPiutang, 5000);
    expect(detailPiutang.piutang.status, StatusPiutang.aktif);
    var detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
    expect(detailTrx!.returList.single.retur.nilaiPotongPiutang, 5000);
    expect(detailTrx.returList.single.retur.metodeRefund, isNull);
    expect(detailTrx.transaksi.sisaPiutang, 5000);
    expect(detailTrx.transaksi.statusBayar, StatusBayar.returSebagian);

    var ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(
      ringkasan.totalReturTunai,
      0,
      reason: 'Nilai retur yang memotong piutang bukan uang keluar laci',
    );

    // Retur 2 unit sisanya (Rp 10.000) saat sisa piutang Rp 5.000:
    // Rp 5.000 memotong piutang, Rp 5.000 kembali tunai dari laci.
    await trxRepo.catatReturPenjualan(
      transaksiId: trx.transaksi.id,
      items: <ReturItemRequest>[
        ReturItemRequest(
          transaksiItemId: itemId,
          batchId: batchId,
          qtyDasar: 2,
        ),
      ],
      alasanRetur: 'Uji retur melebihi sisa piutang',
      metodeRefund: MetodeBayar.tunai,
    );

    detailPiutang = await keuanganRepo.getPiutangDetail(piutang.piutang.id);
    expect(detailPiutang!.piutang.sisaPiutang, 0);
    expect(detailPiutang.piutang.status, StatusPiutang.lunas);

    detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
    expect(detailTrx!.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
    expect(detailTrx.transaksi.sisaPiutang, 0);
    expect(detailTrx.transaksi.statusBayar, StatusBayar.lunas);

    ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
    expect(ringkasan.totalRetur, 15000);
    expect(ringkasan.totalReturTunai, 5000);
    expect(
      ringkasan.ekspektasiKas,
      0,
      reason: 'Tunai masuk 5.000 dari pelunasan, keluar 5.000 refund retur',
    );
  });

  test(
    'Retur Tempo sebelum piutang dibuat memotong sisa piutang, tanpa refund kas',
    () async {
      final apj = await buatApj(nama: 'Apt. Retur Sebelum Piutang');
      final obat = await buatObatDenganStok(hargaJual: 5000);
      final shift = await shiftRepo.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );
      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 4,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo,
        shiftId: shift.id,
        petugasId: apj.id,
      );
      // Pelanggan belum membayar dan piutang memang belum dibuat.
      expect(trx.transaksi.sisaPiutangEfektif, 20000);
      expect(
        await keuanganRepo.listPiutang(),
        isEmpty,
      );

      final detailAwal = (await trxRepo.getTransaksiDetail(trx.transaksi.id))!;
      final itemId = detailAwal.items.first.item.id;
      final batchId = detailAwal.items.first.batches.first.batchId;

      // Retur 2 unit (Rp 10.000) tanpa metode refund: tidak boleh keluar kas.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemId,
            batchId: batchId,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur sebelum piutang dibuat',
      );

      var detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
      expect(detailTrx!.transaksi.statusTransaksi, StatusTransaksi.returSebagian);
      expect(detailTrx.transaksi.sisaPiutang, 10000);
      expect(detailTrx.transaksi.statusBayar, StatusBayar.returSebagian);
      final returPertama = detailTrx.returList.single.retur;
      expect(returPertama.nilaiPotongPiutang, 10000);
      expect(returPertama.metodeRefund, isNull);

      var ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
      expect(ringkasan.totalReturTunai, 0, reason: 'Tidak ada uang keluar');
      expect(ringkasan.ekspektasiKas, 0, reason: 'Kas shift tetap nol');

      // Retur sisa 2 unit: sisa piutang jadi nol, status lunas, tetap tanpa kas.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemId,
            batchId: batchId,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur penuh sebelum piutang dibuat',
      );

      detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
      expect(detailTrx!.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect(detailTrx.transaksi.sisaPiutang, 0);
      expect(detailTrx.transaksi.statusBayar, StatusBayar.lunas);

      ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
      expect(ringkasan.totalReturTunai, 0);
      expect(ringkasan.ekspektasiKas, 0);
    },
  );

  test(
      'Piutang dari Tempo retur sebagian: total = sisa, pelunasan masuk catatan shift',
      () async {
      final apj = await buatApj(nama: 'Apt. Retur Piutang');
      final obat = await buatObatDenganStok(hargaJual: 5000);
      final shift = await shiftRepo.bukaShift(
        penggunaId: apj.id,
        modalAwal: 0,
      );
      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 4,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tempo,
        shiftId: shift.id,
        petugasId: apj.id,
      );

      final detailAwal = (await trxRepo.getTransaksiDetail(trx.transaksi.id))!;
      final itemId = detailAwal.items.first.item.id;
      final batchId = detailAwal.items.first.batches.first.batchId;
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: itemId,
            batchId: batchId,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur sebelum piutang, sisa ditagihkan',
      );

      final piutang = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx.transaksi.id,
        namaDebitur: 'Debitur Retur Sebagian',
        noHpDebitur: '081200000021',
        alamatDebitur: 'Jl. Retur Sebagian No. 21',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      );
      expect(
        piutang.piutang.totalPiutang,
        10000,
        reason: 'Total piutang memakai sisa setelah retur, bukan total nota',
      );
      expect(piutang.piutang.sisaPiutang, 10000);
      expect(piutang.piutang.status, StatusPiutang.aktif);

      var detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
      expect(
        detailTrx!.transaksi.statusBayar,
        StatusBayar.returSebagian,
        reason: 'Status bayar tidak berubah hanya karena piutang dibuat',
      );

      // Cicilan tunai Rp 4.000: sisa berkurang, kas shift bertambah lewat catatan pelunasan.
      final cicilan = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: 4000,
        metode: MetodeBayar.tunai,
        kasirId: apj.id,
        shiftId: shift.id,
      );
      expect(cicilan.piutang.sisaPiutang, 6000);

      detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
      expect(detailTrx!.transaksi.sisaPiutang, 6000);
      expect(
        detailTrx.transaksi.statusBayar,
        StatusBayar.returSebagian,
        reason: 'Retur sebagian dipertahankan sampai sisa nol',
      );

      var ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
      expect(ringkasan.totalTunai, 0);
      expect(ringkasan.totalPelunasanPiutang, 4000);
      expect(ringkasan.totalPelunasanPiutangTunai, 4000);
      expect(ringkasan.ekspektasiKas, 4000);

      await expectLater(
        keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-06',
          nominal: 6001,
          metode: MetodeBayar.tunai,
          kasirId: apj.id,
          shiftId: shift.id,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('melebihi sisa piutang'),
          ),
        ),
      );

      final lunas = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-07',
        nominal: 6000,
        metode: MetodeBayar.transfer,
        nomorReferensi: 'TRF-RETUR-SISA',
        kasirId: apj.id,
        shiftId: shift.id,
      );
      expect(lunas.piutang.sisaPiutang, 0);
      expect(lunas.piutang.status, StatusPiutang.lunas);

      detailTrx = await trxRepo.getTransaksiDetail(trx.transaksi.id);
      expect(detailTrx!.transaksi.sisaPiutang, 0);
      expect(detailTrx.transaksi.statusBayar, StatusBayar.lunas);

      ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
      expect(ringkasan.totalPelunasanPiutang, 10000);
      expect(
        ringkasan.totalPelunasanPiutangTunai,
        4000,
        reason: 'Pelunasan transfer tidak masuk laci',
      );
      expect(ringkasan.ekspektasiKas, 4000);
    },
  );

  test('Piutang ditolak untuk transaksi tunai lunas dan tempo tanpa sisa',
      () async {
    final apj = await buatApj(nama: 'Apt. Guard Sisa');
    final obat = await buatObatDenganStok(hargaJual: 5000);
    final shift = await shiftRepo.bukaShift(
      penggunaId: apj.id,
      modalAwal: 0,
    );

    final trxTunai = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 1,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 5000,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    await expectLater(
      keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trxTunai.transaksi.id,
        namaDebitur: 'Debitur Tunai',
        noHpDebitur: '081200000031',
        alamatDebitur: 'Jl. Tunai No. 31',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'pesan',
          contains('hanya dapat dibuat dari transaksi bermetode Tempo'),
        ),
      ),
    );

    final trxTanpaSisa = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 1,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      shiftId: shift.id,
      petugasId: apj.id,
    );
    // Kondisi sisa nol pada Tempo dapat datang dari data hasil sinkronisasi;
    // guard repo tetap wajib menolak meski statusnya masih Selesai.
    await appDb.db.rawUpdate(
      'UPDATE transaksi SET sisa_piutang = 0 WHERE id = ?',
      <Object?>[trxTanpaSisa.transaksi.id],
    );
    await expectLater(
      keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trxTanpaSisa.transaksi.id,
        namaDebitur: 'Debitur Tanpa Sisa',
        noHpDebitur: '081200000032',
        alamatDebitur: 'Jl. Tanpa Sisa No. 32',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      ),
      throwsA(
        isA<DomainValidationException>().having(
          (e) => e.message,
          'pesan',
          contains('tidak memiliki sisa tagihan'),
        ),
      ),
    );
  });
}
