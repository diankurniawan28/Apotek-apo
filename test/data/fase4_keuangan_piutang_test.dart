import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/keuangan_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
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

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  late KeuanganRepository keuanganRepo;
  late PenggunaRepository penggunaRepo;
  final now = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => now);
    stokRepo = StokRepository(appDb, clock: () => now);
    supplierRepo = SupplierRepository(appDb, clock: () => now);
    pembelianRepo = PembelianRepository(appDb, clock: () => now);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
    penggunaRepo = PenggunaRepository(appDb, clock: () => now);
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

  const obatBebas = Obat(
    id: 'obat-keu-1',
    kodeSku: 'OBT-KEU-1',
    namaObat: 'Paracetamol Keuangan (Uji)',
    golonganObat: GolonganObat.bebas,
    jenisSp: JenisSp.reguler,
    wajibResep: false,
    lemariKhususNpp: false,
    satuanDasar: 'Tablet',
    hargaJualDasar: 1000,
    hargaBeliReferensi: 600,
    createdAt: '2026-12-01T00:00:00Z',
    updatedAt: '2026-12-01T00:00:00Z',
  );

  const satuanBebas = SatuanObat(
    id: 'obat-keu-1-s1',
    obatId: 'obat-keu-1',
    namaSatuan: 'Tablet',
    faktorKeDasar: 1,
    isSatuanDasar: true,
    hargaJual: 1000,
    isSatuanJualDefault: true,
  );

  const obatTempo = Obat(
    id: 'obat-tempo-1',
    kodeSku: 'OBT-TEMPO-1',
    namaObat: 'Obat Tempo (Uji)',
    golonganObat: GolonganObat.bebas,
    jenisSp: JenisSp.reguler,
    wajibResep: false,
    lemariKhususNpp: false,
    satuanDasar: 'Tablet',
    hargaJualDasar: 1000,
    hargaBeliReferensi: 600,
    createdAt: '2026-12-01T00:00:00Z',
    updatedAt: '2026-12-01T00:00:00Z',
  );

  const satuanTempo = SatuanObat(
    id: 'obat-tempo-1-s1',
    obatId: 'obat-tempo-1',
    namaSatuan: 'Tablet',
    faktorKeDasar: 1,
    isSatuanDasar: true,
    hargaJual: 1000,
    isSatuanJualDefault: true,
  );

  Future<ObatWithSatuan> createObatBebasDenganStok() async {
    await obatRepo.saveObat(
      obat: obatBebas,
      satuanList: const <SatuanObat>[satuanBebas],
    );
    await stokRepo.catatStokMasuk(
      obatId: obatBebas.id,
      jenisMutasi: JenisMutasi.saldoAwal,
      nomorBatch: 'B-KEU-1',
      tanggalEdInput: '12/2028',
      satuan: satuanBebas,
      qtyInput: 20,
      hargaBeliSatuanInput: 600,
    );
    return (await obatRepo.getObatWithSatuan(obatBebas.id))!;
  }

  Future<void> buatFakturTempoTerposting() async {
    await obatRepo.saveObat(
      obat: obatTempo,
      satuanList: const <SatuanObat>[satuanTempo],
    );
    await supplierRepo.saveSupplier(
      const Supplier(
        id: 'sup-pbf-keu',
        kodeSupplier: 'SUP-KEU-1',
        namaSupplier: 'PBF Uji Sejahtera',
        jenisPemasok: JenisPemasok.pbfResmi,
        noIzinPbf: 'IZIN-PBF-01',
        createdAt: '2026-12-01T00:00:00Z',
        updatedAt: '2026-12-01T00:00:00Z',
      ),
    );
    final draft = await pembelianRepo.saveDraftPembelian(
      nomorFaktur: 'FAK-TEMPO-01',
      supplierId: 'sup-pbf-keu',
      tanggalFakturInput: '2026-12-01',
      tanggalTerimaInput: '2026-12-01',
      metodePembayaran: MetodePembayaranPembelian.tempo,
      tanggalJatuhTempoInput: '2026-12-31',
      verifikasiFisikSesuai: true,
      items: const <PembelianItemInput>[
        PembelianItemInput(
          obat: obatTempo,
          satuan: satuanTempo,
          nomorBatch: 'B-TEMPO-1',
          tanggalEdInput: '12/2028',
          qtyBeliInput: 20,
          hargaBeliSatuan: 1000,
        ),
      ],
    );
    await pembelianRepo.postingPembelian(draft.pembelian.id);
  }

  Future<Transaksi> selesaikanPenjualanTunai() async {
    final obat = await createObatBebasDenganStok();
    final detail = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 4,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 10000,
      namaKasir: 'Kasir Uji',
    );
    return detail.transaksi;
  }

  Future<Transaksi> selesaikanPenjualanTempo() async {
    final obat = await createObatBebasDenganStok();
    final detail = await trxRepo.simpanPenjualan(
      items: <CartItemRequest>[
        CartItemRequest(
          obat: obat.obat,
          satuan: obat.satuanList.first,
          qtyInput: 4,
        ),
      ],
      infoFarmasi: const InfoFarmasiInput(),
      metodeBayar: MetodeBayar.tempo,
      namaKasir: 'Kasir Uji',
    );
    return detail.transaksi;
  }

  group('Utang PBF tempo', () {
    test(
        'Daftar utang, cicilan append-only, potongan retur, aging, dan penolakan overpay',
        () async {
      await buatFakturTempoTerposting();

      final awal = await keuanganRepo.listUtangPbf(
        tanggalAcuan: now,
        hanyaBelumLunas: true,
      );
      expect(awal, hasLength(1));
      final utang0 = awal.single;
      expect(utang0.pembelian.nomorFaktur, 'FAK-TEMPO-01');
      expect(utang0.namaSupplier, 'PBF Uji Sejahtera');
      expect(utang0.totalDibayar, 0);
      expect(utang0.sisaUtang, utang0.pembelian.totalFaktur);
      expect(utang0.pembelian.totalFaktur, 20000);
      expect(utang0.agingBucket, AgingBucketUtang.belumJatuhTempo);
      expect(utang0.umurHari, lessThan(0));
      expect(utang0.riwayat, isEmpty);

      final bayar = await keuanganRepo.catatPembayaranUtangPbf(
        pembelianId: utang0.pembelian.id,
        tanggalInput: '2026-12-03',
        nominal: 5000,
        metode: MetodeBayar.transfer,
        nomorReferensi: 'TRF-001',
        namaApjManual: 'Apt. Tia',
      );
      expect(bayar.totalDibayar, 5000);
      expect(bayar.sisaUtang, 15000);
      expect(bayar.riwayat, hasLength(1));
      expect(bayar.riwayat.single.jenisEntri, JenisEntriUtangPbf.pembayaran);
      expect(bayar.riwayat.single.namaApjSnapshot, 'Apt. Tia');

      await expectLater(
        keuanganRepo.catatPembayaranUtangPbf(
          pembelianId: utang0.pembelian.id,
          tanggalInput: '2026-12-03',
          nominal: 999999,
          metode: MetodeBayar.tunai,
          namaApjManual: 'Apt. Tia',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final potongan = await keuanganRepo.catatPotonganReturUtangPbf(
        pembelianId: utang0.pembelian.id,
        tanggalInput: '2026-12-04',
        nominal: 2000,
        nomorBaRetur: 'BA-RET-01',
        namaApj: 'Apt. Tia',
      );
      expect(potongan.totalPotonganRetur, 2000);
      expect(potongan.sisaUtang, 13000);
      expect(potongan.riwayat, hasLength(2));
      expect(
        potongan.riwayat.last.jenisEntri,
        JenisEntriUtangPbf.potonganRetur,
      );
      expect(potongan.riwayat.last.nomorBaRetur, 'BA-RET-01');

      final detail =
          await keuanganRepo.getUtangPbfDetail(utang0.pembelian.id);
      expect(detail!.sisaUtang, 13000);
      expect(detail.riwayat, hasLength(2));

      final filter = await keuanganRepo.listUtangPbf(
        tanggalAcuan: now,
        hanyaBelumLunas: true,
      );
      expect(filter.single.sisaUtang, 13000);
    });

    test('Potongan retur wajib nomor BA dan nama APJ', () async {
      await buatFakturTempoTerposting();
      final utang = (await keuanganRepo.listUtangPbf()).single;

      await expectLater(
        keuanganRepo.catatPotonganReturUtangPbf(
          pembelianId: utang.pembelian.id,
          tanggalInput: '2026-12-04',
          nominal: 1000,
          nomorBaRetur: '',
          namaApj: 'Apt. Tia',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        keuanganRepo.catatPotonganReturUtangPbf(
          pembelianId: utang.pembelian.id,
          tanggalInput: '2026-12-04',
          nominal: 1000,
          nomorBaRetur: 'BA-RET-02',
          namaApj: '',
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('Piutang pelanggan', () {
    test('Buat piutang dari transaksi selesai, cicilan parsial, dan lunas',
        () async {
      final trx = await selesaikanPenjualanTempo();
      expect(trx.statusTransaksi, StatusTransaksi.selesai);
      expect(trx.metodeBayar, MetodeBayar.tempo);

      final piutang = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx.id,
        namaDebitur: 'Budi Santoso',
        noHpDebitur: '081234567890',
        alamatDebitur: 'Jl. Uji No. 1',
        jatuhTempoInput: '2026-12-31',
      );
      expect(piutang.piutang.nomorPiutang, startsWith('PTG'));
      expect(piutang.piutang.totalPiutang, trx.totalBayar);
      expect(piutang.piutang.sisaPiutang, trx.totalBayar);
      expect(piutang.piutang.status, StatusPiutang.aktif);
      expect(piutang.nomorNota, trx.nomorNota);

      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.id,
          namaDebitur: 'Budi Santoso',
          noHpDebitur: '081234567890',
          alamatDebitur: 'Jl. Uji No. 1',
          jatuhTempoInput: '2026-12-31',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final bayar1 = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-05',
        nominal: 2000,
        metode: MetodeBayar.tunai,
      );
      expect(bayar1.totalDibayar, 2000);
      expect(bayar1.piutang.sisaPiutang, trx.totalBayar - 2000);
      expect(bayar1.piutang.status, StatusPiutang.aktif);

      await expectLater(
        keuanganRepo.catatPembayaranPiutang(
          piutangId: piutang.piutang.id,
          tanggalInput: '2026-12-05',
          nominal: 999999,
          metode: MetodeBayar.tunai,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final bayar2 = await keuanganRepo.catatPembayaranPiutang(
        piutangId: piutang.piutang.id,
        tanggalInput: '2026-12-06',
        nominal: trx.totalBayar - 2000,
        metode: MetodeBayar.qris,
        nomorReferensi: 'QRIS-01',
      );
      expect(bayar2.piutang.status, StatusPiutang.lunas);
      expect(bayar2.piutang.sisaPiutang, 0);

      final aktif = await keuanganRepo.listPiutang(
        statusFilter: StatusPiutang.aktif,
      );
      expect(aktif, isEmpty);
      final lunas = await keuanganRepo.listPiutang(
        statusFilter: StatusPiutang.lunas,
      );
      expect(lunas.single.piutang.totalPiutang, trx.totalBayar);
    });

    test('Transaksi tunai/transfer/QRIS yang sudah lunas ditolak menjadi piutang',
        () async {
      final trxTunai = await selesaikanPenjualanTunai();
      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trxTunai.id,
          namaDebitur: 'Budi Tunai',
          noHpDebitur: '081234567890',
          alamatDebitur: 'Jl. Uji No. 9',
          jatuhTempoInput: '2026-12-31',
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('hanya dapat dibuat dari transaksi bermetode Tempo'),
          ),
        ),
      );
      expect(await keuanganRepo.listPiutang(), isEmpty);
    });

    test('RBAC: hanya APJ dan Apoteker Pendamping yang boleh membuat piutang',
        () async {
      final obat = await createObatBebasDenganStok();
      Future<Transaksi> jualTempo() async {
        final detail = await trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: obat.obat,
              satuan: obat.satuanList.first,
              qtyInput: 2,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tempo,
          namaKasir: 'Kasir Uji',
        );
        return detail.transaksi;
      }

      // Transaksi dibuat sebelum akun RBAC aktif agar penjualan tidak menuntut shift.
      final trx1 = await jualTempo();
      final trx2 = await jualTempo();

      final apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Nadia Piutang',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-PTG-1',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final pendamping = await penggunaRepo.buatPengguna(
        nama: 'Apt. Pendamping Piutang',
        peran: PeranPengguna.apotekerPendamping,
        pin: '123456',
        nomorSipa: 'SIPA-PTG-2',
        sipaKadaluarsa: '2028-12-31',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );
      final ttk = await penggunaRepo.buatPengguna(
        nama: 'Sari TTK Piutang',
        peran: PeranPengguna.ttk,
        pin: '123456',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );
      final kasir = await penggunaRepo.buatPengguna(
        nama: 'Budi Kasir Piutang',
        peran: PeranPengguna.kasir,
        pin: '123456',
        aktorId: apj.id,
        pinIterationsOverride: PinHasher.minIterations,
      );

      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx1.id,
          namaDebitur: 'Debitur Kasir',
          noHpDebitur: '081200000011',
          alamatDebitur: 'Jl. Uji 11',
          jatuhTempoInput: '2026-12-31',
          apotekerId: kasir.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx1.id,
          namaDebitur: 'Debitur TTK',
          noHpDebitur: '081200000012',
          alamatDebitur: 'Jl. Uji 12',
          jatuhTempoInput: '2026-12-31',
          apotekerId: ttk.id,
        ),
        throwsA(isA<AuthorizationException>()),
      );
      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx1.id,
          namaDebitur: 'Tanpa Aktor',
          noHpDebitur: '081200000013',
          alamatDebitur: 'Jl. Uji 13',
          jatuhTempoInput: '2026-12-31',
        ),
        throwsA(isA<AuthorizationException>()),
      );
      expect(await keuanganRepo.listPiutang(), isEmpty);

      final dariApj = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx1.id,
        namaDebitur: 'Debitur APJ',
        noHpDebitur: '081200000014',
        alamatDebitur: 'Jl. Uji 14',
        jatuhTempoInput: '2026-12-31',
        apotekerId: apj.id,
      );
      expect(dariApj.piutang.apotekerId, apj.id);

      final dariPendamping = await keuanganRepo.buatPiutangDariTransaksi(
        transaksiId: trx2.id,
        namaDebitur: 'Debitur Pendamping',
        noHpDebitur: '081200000015',
        alamatDebitur: 'Jl. Uji 15',
        jatuhTempoInput: '2026-12-31',
        apotekerId: pendamping.id,
      );
      expect(dariPendamping.piutang.apotekerId, pendamping.id);
    });

    test('Validasi identitas debitur dan jatuh tempo sebelum tanggal nota',
        () async {
      final trx = await selesaikanPenjualanTempo();

      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.id,
          namaDebitur: 'Tanpa HP',
          noHpDebitur: '',
          alamatDebitur: 'Jl. Uji No. 2',
          jatuhTempoInput: '2026-12-31',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.id,
          namaDebitur: 'Tanpa Alamat',
          noHpDebitur: '081234567890',
          alamatDebitur: '',
          jatuhTempoInput: '2026-12-31',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        keuanganRepo.buatPiutangDariTransaksi(
          transaksiId: trx.id,
          namaDebitur: 'Jatuh Tempo Mundur',
          noHpDebitur: '081234567890',
          alamatDebitur: 'Jl. Uji No. 3',
          jatuhTempoInput: '2026-11-30',
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });
}
