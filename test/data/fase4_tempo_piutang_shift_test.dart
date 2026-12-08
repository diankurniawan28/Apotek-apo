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
import 'package:apotek_app/domain/models/keuangan.dart';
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
    expect(trx.metodeBayar, MetodeBayar.tempo);
    expect(trx.totalBayar, 15000);
    expect(trx.nominalDiterima, 15000);
    expect(trx.kembalian, 0);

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
      transaksiId: trx.id,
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
          contains('sudah lunas'),
        ),
      ),
    );
  });
}
