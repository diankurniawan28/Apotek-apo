import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  final today = DateTime(2026, 12, 6, 10, 30);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => today);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => today,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> createObat({
    required String id,
    required String sku,
    required String nama,
    GolonganObat golongan = GolonganObat.bebas,
    JenisSp jenisSp = JenisSp.reguler,
    bool wajibResep = false,
    bool isOwa = false,
    int? batasMaksOwa,
    bool isLasa = false,
    bool lemariKhususNpp = false,
    KondisiSuhu kondisiSuhu = KondisiSuhu.suhuRuang,
    bool statusDijual = true,
    int hargaDasar = 1000,
    int hargaStrip = 9500,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      bentukSediaan: 'Tablet',
      kekuatan: '500 mg',
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: wajibResep,
      isOwa: isOwa,
      batasMaksOwa: batasMaksOwa,
      isLasa: isLasa,
      lemariKhususNpp: lemariKhususNpp,
      kondisiSuhu: kondisiSuhu,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaDasar,
      hargaBeliReferensi: 500,
      statusDijual: statusDijual,
      createdAt: today.toIso8601String(),
      updatedAt: today.toIso8601String(),
    );
    final satuanList = <SatuanObat>[
      SatuanObat(
        id: '$id-s1',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: hargaDasar,
        isSatuanJualDefault: true,
      ),
      SatuanObat(
        id: '$id-s10',
        obatId: id,
        namaSatuan: 'Strip',
        faktorKeDasar: 10,
        hargaJual: hargaStrip,
      ),
    ];
    await obatRepo.saveObat(obat: obat, satuanList: satuanList);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Transaksi Kasir Atomik, FEFO, Kepatuhan Ibnu Sina, Void & Retur', () {
    test('FEFO lintas batch, blokir ED/karantina/arsip/tidak dijual, pembulatan tunai & Non-PKP', () async {
      final d = await createObat(
        id: 'o-fefo',
        sku: 'OBT-0001',
        nama: 'Paracetamol',
        hargaDasar: 530,
        hargaStrip: 5030,
      );
      final tablet = d.satuanList[0];
      final strip = d.satuanList[1];

      // Batch ED harus diblokir otomatis, Batch B1 (5) lalu B2 (12).
      await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-ED',
        tanggalEdInput: '2026-12-06',
        satuan: tablet,
        qtyInput: 50,
        hargaBeliSatuanInput: 300,
      );
      await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-FEFO-1',
        tanggalEdInput: '02/2027',
        satuan: tablet,
        qtyInput: 5,
        hargaBeliSatuanInput: 300,
      );
      await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-FEFO-2',
        tanggalEdInput: '08/2027',
        satuan: tablet,
        qtyInput: 12,
        hargaBeliSatuanInput: 300,
      );

      final cfg = await pengaturanRepo.getPengaturan();
      await pengaturanRepo.savePengaturan(
        cfg.copyWith(pembulatanTunaiKelipatan: 100),
      );

      // 1 Strip (10) + 2 Tablet = 12 unit dasar -> menghabiskan B-FEFO-1 (5) + mengambil 7 dari B-FEFO-2.
      final detail = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: d.obat, satuan: strip, qtyInput: 1),
          CartItemRequest(obat: d.obat, satuan: tablet, qtyInput: 2),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
      );

      expect(detail.transaksi.subtotal, 5030 + 2 * 530); // 6090
      expect(detail.transaksi.pajakNominal, 0); // Non-PKP default
      expect(detail.transaksi.pembulatanNominal, 10); // 6090 -> 6100
      expect(detail.transaksi.totalBayar, 6100);
      expect(detail.transaksi.kembalian, 3900);
      expect(detail.items[0].batches.length, 2);
      expect(detail.items[0].batches[0].nomorBatchSnapshot, 'B-FEFO-1');
      expect(detail.items[0].batches[0].qtyDasar, 5);
      expect(detail.items[0].batches[1].nomorBatchSnapshot, 'B-FEFO-2');
      expect(detail.items[0].batches[1].qtyDasar, 5);
      expect(detail.items[1].batches.single.nomorBatchSnapshot, 'B-FEFO-2');
      expect(detail.items[1].batches.single.qtyDasar, 2);

      final sumAfter = await obatRepo.getObatSummary(d.obat.id, hariIni: today);
      expect(sumAfter!.totalStokLayakJual, 5);
      expect(sumAfter.totalStokEdAktif, 50);

      // Permintaan melebihi stok layak jual ditolak atomik.
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(obat: d.obat, satuan: tablet, qtyInput: 6),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.qris,
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      // Obat Tidak Dijual ditolak.
      final nonSell = await createObat(
        id: 'o-nosell',
        sku: 'OBT-0002',
        nama: 'Racikan Non Jual',
        statusDijual: false,
      );
      await stokRepo.catatStokMasuk(
        obatId: nonSell.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-NS',
        tanggalEdInput: '12/2027',
        satuan: nonSell.satuanList.first,
        qtyInput: 10,
        hargaBeliSatuanInput: 500,
      );
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: nonSell.obat,
              satuan: nonSell.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 2000,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Obat diarsipkan ditolak.
      await obatRepo.arsipkanObat(d.obat.id);
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(obat: d.obat, satuan: tablet, qtyInput: 1),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 1000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('Matriks kepatuhan Ibnu Sina: NPP/OOT Keras, Keras Resep, OWA agregasi lintas 2 baris satuan, Prekursor/OOT BT, LASA, Cold Chain', () async {
      final npp = await createObat(
        id: 'o-npp',
        sku: 'OBT-0010',
        nama: 'Diazepam 5 mg',
        golongan: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        wajibResep: true,
        lemariKhususNpp: true,
      );
      final owa = await createObat(
        id: 'o-owa',
        sku: 'OBT-0011',
        nama: 'Asam Mefenamat 500 mg',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        isOwa: true,
        batasMaksOwa: 20,
      );
      final ootBt = await createObat(
        id: 'o-oot-bt',
        sku: 'OBT-0012',
        nama: 'Sirup Dekstrometorfan BT',
        golongan: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.oot,
      );
      final lasaCold = await createObat(
        id: 'o-cold',
        sku: 'OBT-0013',
        nama: 'Insulin Cold LASA',
        golongan: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        isLasa: true,
        kondisiSuhu: KondisiSuhu.dinginKulkas,
      );

      for (final d in <ObatWithSatuan>[npp, owa, ootBt, lasaCold]) {
        await stokRepo.catatStokMasuk(
          obatId: d.obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-${d.obat.id}',
          tanggalEdInput: '12/2028',
          satuan: d.satuanList.first,
          qtyInput: 100,
          hargaBeliSatuanInput: 500,
        );
      }

      // 1. OWA dalam batas (15 <= 20): wajib nama pasien & edukasi OWA.
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: owa.obat,
              satuan: owa.satuanList.first,
              qtyInput: 15,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(namaPasien: 'Budi'),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      final owaOk = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: owa.obat,
            satuan: owa.satuanList.first,
            qtyInput: 15,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(
          namaPasien: 'Budi',
          konfirmasiEdukasiOwa: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      expect(owaOk.infoFarmasi.kategoriKepatuhan, KategoriKepatuhan.owa);

      // 2. Agregasi OWA lintas 2 baris satuan berbeda (1 Strip=10 + 11 Tablet = 21 > batas 20): naik ke kerasResep!
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: owa.obat,
              satuan: owa.satuanList[1], // Strip (10)
              qtyInput: 1,
            ),
            CartItemRequest(
              obat: owa.obat,
              satuan: owa.satuanList[0], // Tablet (1) -> total 21 > 20
              qtyInput: 11,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(
            namaPasien: 'Budi',
            konfirmasiEdukasiOwa: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 50000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      final overLimitItems = <CartItemRequest>[
        CartItemRequest(obat: owa.obat, satuan: owa.satuanList[1], qtyInput: 1),
        CartItemRequest(obat: owa.obat, satuan: owa.satuanList[0], qtyInput: 11),
      ];
      for (final incompleteInfo in <InfoFarmasiInput>[
        const InfoFarmasiInput(
          namaPasien: 'Budi',
          noResep: 'R/001',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sinta',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: false,
        ),
        const InfoFarmasiInput(
          namaPasien: 'Budi',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sinta',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
        ),
        const InfoFarmasiInput(
          namaPasien: 'Budi',
          noResep: 'R/001',
          namaDokter: 'dr. Sinta',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
        ),
        const InfoFarmasiInput(
          namaPasien: 'Budi',
          noResep: 'R/001',
          tanggalResep: '2026-12-06',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
        ),
        const InfoFarmasiInput(
          namaPasien: 'Budi',
          noResep: 'R/001',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sinta',
          itemJumlahSesuaiResep: true,
        ),
        const InfoFarmasiInput(
          namaPasien: 'Budi',
          noResep: 'R/001',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sinta',
          verifikasiResepAsli: true,
        ),
      ]) {
        await expectLater(
          trxRepo.simpanPenjualan(
            items: overLimitItems,
            infoFarmasi: incompleteInfo,
            metodeBayar: MetodeBayar.tunai,
            nominalDiterima: 50000,
          ),
          throwsA(isA<DomainValidationException>()),
        );
      }
      final owaOverWithResep = await trxRepo.simpanPenjualan(
        items: overLimitItems,
        infoFarmasi: const InfoFarmasiInput(
          namaPasien: 'Budi',
          noResep: 'R/001',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sinta',
          sipDokter: 'SIP-SINTA-01',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 50000,
      );
      expect(
        owaOverWithResep.infoFarmasi.kategoriKepatuhan,
        KategoriKepatuhan.kerasResep,
      );
      expect(owaOverWithResep.infoFarmasi.itemJumlahSesuaiResep, isTrue);

      // 3. OOT Bebas Terbatas: wajib nama pembeli + verifikasi identitas + konfirmasi usia >= 18 & wajar.
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: ootBt.obat,
              satuan: ootBt.satuanList.first,
              qtyInput: 2,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(namaPasien: 'Sari'),
          metodeBayar: MetodeBayar.transfer,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      final ootBtOk = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: ootBt.obat,
            satuan: ootBt.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(
          namaPasien: 'Sari',
          verifikasiIdentitas18: 'KTP terverifikasi (>= 18 th)',
          konfirmasiUsia18Wajar: true,
        ),
        metodeBayar: MetodeBayar.transfer,
      );
      expect(
        ootBtOk.infoFarmasi.kategoriKepatuhan,
        KategoriKepatuhan.prekursorOotBt,
      );

      // 3b. Prekursor Golongan Keras wajib kerasResep penuh (tidak boleh diberi status OWA & tidak boleh turun ke prekursorOotBt).
      final prekursorKeras = await createObat(
        id: 'o-pre-krs',
        sku: 'OBT-0014',
        nama: 'Prekursor Keras Uji',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.prekursor,
        wajibResep: true,
      );
      await stokRepo.catatStokMasuk(
        obatId: prekursorKeras.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-PRE-KRS',
        tanggalEdInput: '12/2028',
        satuan: prekursorKeras.satuanList.first,
        qtyInput: 20,
        hargaBeliSatuanInput: 500,
      );
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: prekursorKeras.obat,
              satuan: prekursorKeras.satuanList.first,
              qtyInput: 2,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(
            namaPasien: 'Pasien Prekursor',
            verifikasiIdentitas18: 'KTP terverifikasi (>= 18 th)',
            konfirmasiUsia18Wajar: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 5000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      final prekursorKerasOk = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: prekursorKeras.obat,
            satuan: prekursorKeras.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(
          noResep: 'R/PRE-01',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Sinta',
          sipDokter: 'SIP-SINTA-01',
          namaPasien: 'Pasien Prekursor',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 5000,
      );
      expect(
        prekursorKerasOk.infoFarmasi.kategoriKepatuhan,
        KategoriKepatuhan.kerasResep,
      );

      // 4. NPP + LASA + Cold Chain: hard-block jika salah satu field NPP atau cek LASA kosong.
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: npp.obat,
              satuan: npp.satuanList.first,
              qtyInput: 2,
            ),
            CartItemRequest(
              obat: lasaCold.obat,
              satuan: lasaCold.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'NPP-01',
            tanggalResep: '2026-12-06',
            namaDokter: 'dr. Andi',
            sipDokter: 'SIP-ANDI-01',
            namaPasien: 'Pasien A',
            alamatPasien: 'Jl. Merdeka 1',
            verifikasiResepAsli: true,
            itemJumlahSesuaiResep: true,
            konfirmasiCekLasa: false, // LASA belum dicentang!
          ),
          metodeBayar: MetodeBayar.qris,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      final nppOk = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: npp.obat,
            satuan: npp.satuanList.first,
            qtyInput: 2,
          ),
          CartItemRequest(
            obat: lasaCold.obat,
            satuan: lasaCold.satuanList.first,
            qtyInput: 1,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(
          noResep: 'NPP-01',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Andi',
          sipDokter: 'SIP-ANDI-01',
          namaPasien: 'Pasien A',
          alamatPasien: 'Jl. Merdeka 1',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
          konfirmasiCekLasa: true,
        ),
        metodeBayar: MetodeBayar.qris,
      );
      expect(nppOk.infoFarmasi.kategoriKepatuhan, KategoriKepatuhan.nppOotKeras);
      expect(nppOk.infoFarmasi.konfirmasiCekLasa, isTrue);
      expect(nppOk.infoFarmasi.peringatanRantaiDinginTampil, isTrue);
    });

    test('Void (batal_transaksi_masuk) vs Retur Pelanggan (retur_pelanggan_karantina) dan semua guard-nya', () async {
      final d = await createObat(
        id: 'o-vr',
        sku: 'OBT-0020',
        nama: 'Amoxicillin Uji',
        hargaDasar: 1000,
      );
      final tablet = d.satuanList.first;
      final b1 = await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-VR-1',
        tanggalEdInput: '12/2027',
        satuan: tablet,
        qtyInput: 10,
        hargaBeliSatuanInput: 600,
      );

      // Transaksi 1 untuk uji Void.
      final trx1 = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: d.obat, satuan: tablet, qtyInput: 4),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 4000,
      );
      expect((await obatRepo.getObatSummary(d.obat.id))!.totalStokLayakJual, 6);

      // Void tanpa konfirmasi fisik belum keluar atau tanpa alasan ditolak.
      await expectLater(
        trxRepo.batalkanTransaksi(
          transaksiId: trx1.transaksi.id,
          alasanBatal: 'Salah input',
          konfirmasiFisikBelumKeluar: false,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        trxRepo.batalkanTransaksi(
          transaksiId: trx1.transaksi.id,
          alasanBatal: '   ',
          konfirmasiFisikBelumKeluar: true,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Void valid -> kembalikan stok aktif jadi 10.
      final voided = await trxRepo.batalkanTransaksi(
        transaksiId: trx1.transaksi.id,
        alasanBatal: 'Salah tekan item',
        konfirmasiFisikBelumKeluar: true,
      );
      expect(voided.transaksi.statusTransaksi, StatusTransaksi.dibatalkan);
      expect((await obatRepo.getObatSummary(d.obat.id))!.totalStokLayakJual, 10);

      // Anti-cross-state: transaksi dibatalkan tidak bisa di-void ulang maupun diretur.
      await expectLater(
        trxRepo.batalkanTransaksi(
          transaksiId: trx1.transaksi.id,
          alasanBatal: 'Ulang',
          konfirmasiFisikBelumKeluar: true,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        trxRepo.catatReturPenjualan(
          transaksiId: trx1.transaksi.id,
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: trx1.items.single.item.id,
              batchId: b1.batch.id,
              qtyDasar: 1,
            ),
          ],
          alasanRetur: 'Coba retur nota batal',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Transaksi 2: beli seluruh sisa 10 unit (saldo aktif batch menjadi 0) -> Retur sebagian 3, lalu sisanya 7.
      final trx2 = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: d.obat, satuan: tablet, qtyInput: 10),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
      );
      final item2Id = trx2.items.single.item.id;

      // Over-retur (termasuk duplikat baris) ditolak.
      await expectLater(
        trxRepo.catatReturPenjualan(
          transaksiId: trx2.transaksi.id,
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: item2Id,
              batchId: b1.batch.id,
              qtyDasar: 6,
            ),
            ReturItemRequest(
              transaksiItemId: item2Id,
              batchId: b1.batch.id,
              qtyDasar: 5,
            ),
          ],
          alasanRetur: 'Over retur',
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Retur sebagian 3 unit: masuk karantina, tidak menambah layak jual, status_batch tetap aktif.
      final rPartial = await trxRepo.catatReturPenjualan(
        transaksiId: trx2.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item2Id,
            batchId: b1.batch.id,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Kemasan sobek',
      );
      expect(rPartial.transaksi.statusTransaksi, StatusTransaksi.returSebagian);
      final sumMid = await obatRepo.getObatSummary(d.obat.id);
      expect(sumMid!.totalStokLayakJual, 0);
      expect(sumMid.totalStokKarantina, 3);
      final batchMid = (await stokRepo.listBatchSummaries(d.obat.id)).single;
      expect(batchMid.batch.statusBatch, StatusBatch.aktif);

      // Transaksi yang sudah diretur tidak boleh di-void.
      await expectLater(
        trxRepo.batalkanTransaksi(
          transaksiId: trx2.transaksi.id,
          alasanBatal: 'Coba void setelah retur',
          konfirmasiFisikBelumKeluar: true,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Retur penuh sisa 7 unit -> status jadi retur_penuh, over-retur >7 ditolak.
      await expectLater(
        trxRepo.catatReturPenjualan(
          transaksiId: trx2.transaksi.id,
          items: <ReturItemRequest>[
            ReturItemRequest(
              transaksiItemId: item2Id,
              batchId: b1.batch.id,
              qtyDasar: 8,
            ),
          ],
          alasanRetur: 'Melebihi sisa',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      final rFull = await trxRepo.catatReturPenjualan(
        transaksiId: trx2.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item2Id,
            batchId: b1.batch.id,
            qtyDasar: 7,
          ),
        ],
        alasanRetur: 'Sisa dikembalikan',
      );
      expect(rFull.transaksi.statusTransaksi, StatusTransaksi.returPenuh);
      expect((await obatRepo.getObatSummary(d.obat.id))!.totalStokKarantina, 10);

      // Transaksi 3: Void ditolak jika batch asal non-aktif (status lot karantinaLot).
      await stokRepo.catatStokMasuk(
        obatId: d.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-VR-1',
        tanggalEdInput: '12/2027',
        satuan: tablet,
        qtyInput: 5,
        hargaBeliSatuanInput: 600,
      );
      final trx3 = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: d.obat, satuan: tablet, qtyInput: 2),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 2000,
      );
      await stokRepo.ubahStatusLotBatch(
        obatId: d.obat.id,
        batchId: b1.batch.id,
        statusBaru: StatusBatch.karantinaLot,
      );
      await expectLater(
        trxRepo.batalkanTransaksi(
          transaksiId: trx3.transaksi.id,
          alasanBatal: 'Batch sudah karantina lot',
          konfirmasiFisikBelumKeluar: true,
        ),
        throwsA(isA<BatchStatusException>()),
      );
    });
  });
}
