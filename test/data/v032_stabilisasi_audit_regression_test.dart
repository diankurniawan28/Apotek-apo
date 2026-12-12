import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_opname_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/opname_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/kepatuhan_evaluator.dart';
import 'package:apotek_app/domain/utils/obat_rules.dart';
import 'package:apotek_app/domain/utils/pembayaran_calculator.dart';
import 'package:apotek_app/domain/utils/pembelian_calculator.dart';
import 'package:apotek_app/domain/utils/pembelian_rules.dart';
import 'package:apotek_app/domain/utils/pharmacy_barcode_parser.dart';
import 'package:apotek_app/domain/utils/receipt_formatter.dart';
import 'package:apotek_app/domain/utils/retur_calculator.dart';
import 'package:apotek_app/domain/utils/rupiah.dart';
import 'package:apotek_app/domain/utils/terbilang.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late ObatRepository obatRepo;
  late StokRepository stokRepo;
  late PengaturanRepository pengaturanRepo;
  late TransaksiRepository trxRepo;
  late SupplierRepository supplierRepo;
  late PembelianRepository pembelianRepo;
  late StokOpnameRepository soRepo;
  var nowClock = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    nowClock = DateTime(2026, 12, 6, 10, 0);
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => nowClock);
    stokRepo = StokRepository(appDb, clock: () => nowClock);
    pengaturanRepo = PengaturanRepository(appDb, clock: () => nowClock);
    trxRepo = TransaksiRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => nowClock,
    );
    supplierRepo = SupplierRepository(appDb, clock: () => nowClock);
    pembelianRepo = PembelianRepository(appDb, clock: () => nowClock);
    soRepo = StokOpnameRepository(
      appDb,
      pengaturanRepository: pengaturanRepo,
      clock: () => nowClock,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<ObatWithSatuan> seedObat({
    required String id,
    required String sku,
    required String nama,
    GolonganObat golongan = GolonganObat.bebas,
    JenisSp jenisSp = JenisSp.reguler,
    bool? wajibResep,
    bool isOwa = false,
    int? batasMaksOwa,
    KondisiSuhu kondisiSuhu = KondisiSuhu.suhuRuang,
    int hargaJual = 1000,
    int qtyAwal = 50,
    String tanggalEd = '12/2028',
    String? barcode,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      bentukSediaan: 'Tablet',
      kekuatan: '500 mg',
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: wajibResep ?? golongan.defaultWajibResep,
      isOwa: isOwa,
      batasMaksOwa: batasMaksOwa,
      lemariKhususNpp: golongan.isNpp,
      kondisiSuhu: kondisiSuhu,
      satuanDasar: 'Tablet',
      hargaJualDasar: hargaJual,
      hargaBeliReferensi: hargaJual ~/ 2,
      createdAt: nowClock.toIso8601String(),
      updatedAt: nowClock.toIso8601String(),
    );
    final sat = SatuanObat(
      id: '$id-s1',
      obatId: id,
      namaSatuan: 'Tablet',
      faktorKeDasar: 1,
      isSatuanDasar: true,
      hargaJual: hargaJual,
      barcode: barcode,
      isSatuanJualDefault: true,
    );
    await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
    if (qtyAwal > 0) {
      await stokRepo.catatStokMasuk(
        obatId: id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: 'B-$sku',
        tanggalEdInput: tanggalEd,
        satuan: sat,
        qtyInput: qtyAwal,
        hargaBeliSatuanInput: hargaJual ~/ 2,
      );
    }
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Stabilisasi v0.3.2 — Regresi Domain & Data (P0, P1, P2, P3)', () {
    test('P0-1: Non-resep menyapu tanggal_resep jadi null; tanggal_resep masa depan ditolak pada resep', () async {
      final otc = await seedObat(id: 'o-p01', sku: 'OBT-P01', nama: 'Vitamin OTC');
      final keras = await seedObat(
        id: 'o-p01k',
        sku: 'OBT-P01K',
        nama: 'Amoxicillin Resep',
        golongan: GolonganObat.keras,
        wajibResep: true,
      );

      // Walau caller mengirim tanggalResep pada nota OTC, DB menyimpan null.
      final otcTrx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: otc.obat,
            satuan: otc.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(tanggalResep: '2026-12-06'),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 2000,
      );
      expect(otcTrx.infoFarmasi.tanggalResep, isNull);

      // Tanggal resep di masa depan (2026-12-07 > 2026-12-06) ditolak pada nota resep.
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(
              obat: keras.obat,
              satuan: keras.satuanList.first,
              qtyInput: 1,
            ),
          ],
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'R/FUT-01',
            tanggalResep: '2026-12-07',
            namaDokter: 'dr. Budi',
            sipDokter: 'SIP-01',
            namaPasien: 'Pasien',
            verifikasiResepAsli: true,
            itemJumlahSesuaiResep: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 1000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('P1-1, P1-2, P1-3: Transliterasi satuan dosis struk, wrapping lr() tanpa potong nominal, ringkasan retur, & PPN historis', () {
      const cfg = PengaturanApotek(
        namaApotek: 'Apotek Uji',
        footerStruk: 'Terima kasih.',
        lebarKertasMm: 58,
        modePkp: false,
        updatedAt: '2026-12-06T00:00:00Z',
      );
      const detail = TransaksiDetail(
        transaksi: Transaksi(
          id: 'trx-str',
          nomorNota: 'TRX-20261206-0099',
          waktuTransaksi: '2026-12-06 10:00:00',
          statusTransaksi: StatusTransaksi.returSebagian,
          subtotal: 120000000,
          diskonNota: 0,
          pajakNominal: 13200000,
          pembulatanNominal: 0,
          totalBayar: 133200000,
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 140000000,
          kembalian: 6800000,
          createdAt: '2026-12-06T10:00:00Z',
        ),
        infoFarmasi: TransaksiInfoFarmasi(
          id: 'inf-str',
          transaksiId: 'trx-str',
          kategoriKepatuhan: KategoriKepatuhan.reguler,
          createdAt: '2026-12-06T10:00:00Z',
        ),
        items: <TransaksiItemDetail>[
          TransaksiItemDetail(
            item: TransaksiItem(
              id: 'ti-str',
              transaksiId: 'trx-str',
              obatId: 'o-str',
              satuanId: 's-str',
              namaObatSnapshot: 'Levothyroxine 50 µg ½ Tab ±2°C ×10',
              golonganObatSnapshot: GolonganObat.keras,
              jenisSpSnapshot: JenisSp.reguler,
              isOwaSnapshot: false,
              isLasaSnapshot: false,
              kondisiSuhuSnapshot: KondisiSuhu.suhuRuang,
              satuanNamaSnapshot: 'Strip',
              faktorKonversi: 10,
              qtyInput: 100,
              qtyDasar: 1000,
              hargaSatuan: 1200000,
              diskonItem: 0,
              subtotalItem: 120000000,
            ),
            batches: <TransaksiItemBatch>[],
            qtyDireturPerBatch: <String, int>{},
          ),
        ],
        returList: <ReturPenjualanDetail>[
          ReturPenjualanDetail(
            retur: ReturPenjualan(
              id: 'ret-1',
              nomorRetur: 'RTR-1',
              transaksiId: 'trx-str',
              waktuRetur: '2026-12-06 11:00:00',
              alasanRetur: 'Rusak',
              totalNilaiRetur: 33200000,
              createdAt: '2026-12-06T11:00:00Z',
            ),
            items: <ReturPenjualanItem>[],
          ),
        ],
      );

      final lines = formatReceiptLines(detail: detail, pengaturan: cfg);
      for (final line in lines) {
        expect(line.length, lessThanOrEqualTo(32));
        expect(RegExp(r'^[\x20-\x7E]+$').hasMatch(line), isTrue);
      }
      final joined = lines.join('\n');
      // P1-1: µg -> mcg, ½ -> 1/2, ± -> +/-, °C -> C, × -> x (tidak jadi '?').
      final normalized = lines.join(' ').replaceAll(RegExp(r'\s+'), ' ');
      expect(normalized, contains('50 mcg'));
      expect(normalized, contains('1/2'));
      expect(normalized, contains('+/-2 C'));
      expect(normalized, contains('x10'));
      expect(joined, isNot(contains('?')));
      // P1-2: nominal besar tidak terpotong & ringkasan retur tampil.
      expect(joined, contains('Rp 133.200.000'));
      expect(joined, contains('Total Retur / Refund'));
      expect(joined, contains('-Rp 33.200.000'));
      expect(joined, contains('Netto Setelah Retur'));
      expect(joined, contains('Rp 100.000.000'));
      // P1-3: PPN historis tampil walau modePkp == false.
      expect(joined, contains('PPN'));
      expect(joined, contains('Rp 13.200.000'));
    });

    test('P1-11: Parser barcode ]e0, AI 3/4-digit, kurung di batch, HID tanpa FNC1, & SKU fallback BPOM QR', () async {
      final sym = parsePharmacyBarcode(']e001089912345678931728123110LOTX123');
      expect(sym.gtin14, '08991234567893');
      expect(sym.expiryDateIso, '2028-12-31');
      expect(sym.batchNumber, 'LOTX123');

      final ai4 = parsePharmacyBarcode(
        '(01)08991234567893(3102)000500(17)280630(10)B(2026)A(21)SN99',
      );
      expect(ai4.gtin14, '08991234567893');
      expect(ai4.expiryDateIso, '2028-06-30');
      expect(ai4.batchNumber, 'B(2026)A');

      // HID tanpa \x1D setelah AI 10 diikuti AI 17.
      final hid = parsePharmacyBarcode('010899123456789310BATCH9917280815');
      expect(hid.gtin14, '08991234567893');
      expect(hid.batchNumber, 'BATCH99');
      expect(hid.expiryDateIso, '2028-08-15');

      // BPOM QR dengan fallback raw + lookup case-insensitive aktif di ObatRepository.
      const bpomRaw = '(90)DBL1234567801A1(10)B01(17)281231';
      final bpomQr = parsePharmacyBarcode(bpomRaw);
      expect(bpomQr.kind, BarcodeKind.bpomQr);
      expect(bpomQr.barcodeCandidates, contains(bpomRaw));

      final obat = await seedObat(
        id: 'o-sku-ci',
        sku: 'OBT-CI01',
        nama: 'Obat SKU Case Insensitive',
      );
      final found = await obatRepo.findObatByScannedBarcode('obt-ci01');
      expect(found, isNotNull);
      expect(found!.obatSummary.obat.id, obat.obat.id);
      await obatRepo.arsipkanObat(obat.obat.id);
      expect(await obatRepo.findObatByScannedBarcode('obt-ci01'), isNull);
    });

    test('P1-12 & P1-13 (R1): Keranjang komposit menegakkan seluruh checklist kepatuhan sekaligus (Prekursor BT + OWA + Keras Resep)', () async {
      final preBt = await seedObat(
        id: 'o-comp-pre',
        sku: 'OBT-CP1',
        nama: 'Sirup Prekursor BT',
        golongan: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.prekursor,
        wajibResep: false,
      );
      final owa = await seedObat(
        id: 'o-comp-owa',
        sku: 'OBT-CP2',
        nama: 'Asam Mefenamat OWA',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        isOwa: true,
        batasMaksOwa: 20,
      );
      final keras = await seedObat(
        id: 'o-comp-krs',
        sku: 'OBT-CP3',
        nama: 'Cefadroxil Resep',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: true,
      );

      final items = <CartItemRequest>[
        CartItemRequest(obat: preBt.obat, satuan: preBt.satuanList.first, qtyInput: 1),
        CartItemRequest(obat: owa.obat, satuan: owa.satuanList.first, qtyInput: 5),
        CartItemRequest(obat: keras.obat, satuan: keras.satuanList.first, qtyInput: 2),
      ];
      final eval = evaluasiKepatuhanKeranjang(items);
      expect(eval.kategori, KategoriKepatuhan.kerasResep);
      expect(eval.requiresResep, isTrue);
      expect(eval.requiresOwaCheck, isTrue);
      expect(eval.requiresPrekursorOotBtCheck, isTrue);

      // Kurang edukasi OWA -> ditolak!
      await expectLater(
        trxRepo.simpanPenjualan(
          items: items,
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'R/COMP-1',
            tanggalResep: '2026-12-06',
            namaDokter: 'dr. Rina',
            sipDokter: 'SIP-RINA-01',
            namaPasien: 'Pasien Komposit',
            verifikasiResepAsli: true,
            itemJumlahSesuaiResep: true,
            verifikasiIdentitas18: 'KTP-3271',
            konfirmasiUsia18Wajar: true,
            konfirmasiEdukasiOwa: false,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Kurang verifikasiIdentitas18 Prekursor BT -> ditolak!
      await expectLater(
        trxRepo.simpanPenjualan(
          items: items,
          infoFarmasi: const InfoFarmasiInput(
            noResep: 'R/COMP-1',
            tanggalResep: '2026-12-06',
            namaDokter: 'dr. Rina',
            sipDokter: 'SIP-RINA-01',
            namaPasien: 'Pasien Komposit',
            verifikasiResepAsli: true,
            itemJumlahSesuaiResep: true,
            verifikasiIdentitas18: null,
            konfirmasiUsia18Wajar: true,
            konfirmasiEdukasiOwa: true,
          ),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 20000,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Lengkap semua (Resep + SIP + OWA + Identitas 18 Prekursor) -> sukses dan tersimpan ke kolom v5.
      final ok = await trxRepo.simpanPenjualan(
        items: items,
        infoFarmasi: const InfoFarmasiInput(
          noResep: 'R/COMP-1',
          tanggalResep: '2026-12-06',
          namaDokter: 'dr. Rina',
          sipDokter: 'SIP-RINA-01',
          dokterKontak: '08123456789',
          namaPasien: 'Pasien Komposit',
          pasienIdentitasRingkas: 'KTP-3271',
          verifikasiResepAsli: true,
          itemJumlahSesuaiResep: true,
          verifikasiIdentitas18: 'KTP dicek (>= 18 th)',
          konfirmasiUsia18Wajar: true,
          konfirmasiEdukasiOwa: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
      );
      expect(ok.infoFarmasi.sipDokter, 'SIP-RINA-01');
      expect(ok.infoFarmasi.dokterKontak, '08123456789');
      expect(ok.infoFarmasi.pasienIdentitasRingkas, 'KTP-3271');
      expect(ok.infoFarmasi.verifikasiIdentitas18, 'KTP dicek (>= 18 th)');
    });

    test('P1-14, P1-15, P2-8: Aturan OWA ketat, blokir jalur manual mutasi transaksional, & verifikasi satuan DB', () async {
      const sat = SatuanObat(
        id: 's-owa-bad',
        obatId: 'o-owa-bad',
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
      );
      // P1-14: OWA tidak boleh untuk Bebas, Keras + OOT, atau saat wajibResep = true.
      for (final badObat in <Obat>[
        const Obat(
          id: 'o-owa-bad',
          kodeSku: 'OBT-B1',
          namaObat: 'Bebas OWA',
          golonganObat: GolonganObat.bebas,
          jenisSp: JenisSp.reguler,
          wajibResep: false,
          isOwa: true,
          batasMaksOwa: 10,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
        const Obat(
          id: 'o-owa-bad',
          kodeSku: 'OBT-B2',
          namaObat: 'OOT OWA',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.oot,
          wajibResep: false,
          isOwa: true,
          batasMaksOwa: 10,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
        const Obat(
          id: 'o-owa-bad',
          kodeSku: 'OBT-B3',
          namaObat: 'Wajib Resep + OWA',
          golonganObat: GolonganObat.keras,
          jenisSp: JenisSp.reguler,
          wajibResep: true,
          isOwa: true,
          batasMaksOwa: 10,
          lemariKhususNpp: false,
          satuanDasar: 'Tablet',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      ]) {
        expect(
          () => validateObatDanSatuan(obat: badObat, satuanList: const <SatuanObat>[sat]),
          throwsA(isA<DomainValidationException>()),
        );
      }

      // P1-15: StokRepository menolak mutasi transaksional pada jalur manual.
      final ob = await seedObat(id: 'o-p15', sku: 'OBT-P15', nama: 'Obat P15');
      final batch = (await stokRepo.listBatchSummaries(ob.obat.id)).single;
      await expectLater(
        stokRepo.catatStokMasuk(
          obatId: ob.obat.id,
          jenisMutasi: JenisMutasi.pembelianPbf,
          nomorBatch: 'B-X',
          tanggalEdInput: '12/2028',
          satuan: ob.satuanList.first,
          qtyInput: 5,
          hargaBeliSatuanInput: 500,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        stokRepo.catatKeluarFefo(
          obatId: ob.obat.id,
          jenisMutasi: JenisMutasi.penjualanDispensing,
          satuan: ob.satuanList.first,
          qtyInput: 1,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      await expectLater(
        stokRepo.catatMutasiBatchSpesifik(
          obatId: ob.obat.id,
          batchId: batch.batch.id,
          jenisMutasi: JenisMutasi.returPelangganKarantina,
          satuan: ob.satuanList.first,
          qtyInput: 1,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // P2-8: Satuan palsu / faktorKeDasar diubah ditolak.
      final tamperedSatuan = ob.satuanList.first.copyWith(faktorKeDasar: 10);
      await expectLater(
        stokRepo.catatStokMasuk(
          obatId: ob.obat.id,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'B-TAMP',
          tanggalEdInput: '12/2028',
          satuan: tamperedSatuan,
          qtyInput: 1,
          hargaBeliSatuanInput: 500,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('P1-16 (R2), P1-17, P2-4, P2-5, P2-7: Cold Chain multi-zona Kulkas+Beku, pelunasan tempo, & hardening SP/faktur', () async {
      final pbf = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-r2',
          kodeSupplier: 'SUP-R2',
          namaSupplier: 'PBF Multi Zona CCP',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-R2',
          terminHariDefault: 14,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final kulkas = await seedObat(
        id: 'o-r2-k',
        sku: 'OBT-R2K',
        nama: 'Insulin Kulkas',
        kondisiSuhu: KondisiSuhu.dinginKulkas,
        qtyAwal: 0,
      );
      final beku = await seedObat(
        id: 'o-r2-b',
        sku: 'OBT-R2B',
        nama: 'Vaksin Beku',
        kondisiSuhu: KondisiSuhu.beku,
        qtyAwal: 0,
      );

      // Faktur campuran Kulkas + Beku tanpa suhu zona Beku ditolak.
      final mixMissingBeku = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-MIX-MISS',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaKulkasCSepuluh: 45,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: kulkas.obat,
            satuan: kulkas.satuanList.first,
            nomorBatch: 'B-K1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
          ),
          PembelianItemInput(
            obat: beku.obat,
            satuan: beku.satuanList.first,
            nomorBatch: 'B-B1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 15000,
          ),
        ],
      );
      await expectLater(
        pembelianRepo.postingPembelian(mixMissingBeku.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );

      // Faktur campuran Kulkas (4,5 C) + Beku (-18,0 C) berhasil diposting!
      final mixOk = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-MIX-OK',
        supplierId: pbf.id,
        nomorSpReferensi: 'SP-FISIK-REUSE',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        suhuTerimaKulkasCSepuluh: 45,
        suhuTerimaBekuCSepuluh: -180,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        statusVvm: StatusVvm.a,
        kondisiVvmKontainer: 'Logger #77 OK',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: kulkas.obat,
            satuan: kulkas.satuanList.first,
            nomorBatch: 'B-K2',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
          ),
          PembelianItemInput(
            obat: beku.obat,
            satuan: beku.satuanList.first,
            nomorBatch: 'B-B2',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 15000,
          ),
        ],
      );
      final postedMix = await pembelianRepo.postingPembelian(mixOk.pembelian.id);
      expect(postedMix.pembelian.suhuTerimaKulkasCSepuluh, 45);
      expect(postedMix.pembelian.suhuTerimaBekuCSepuluh, -180);
      expect(postedMix.pembelian.kondisiVvmKontainer, 'Logger #77 OK');

      // P2-4: Reversal faktur auto-SP membebaskan nomor SP referensi 'SP-FISIK-REUSE'.
      await pembelianRepo.batalkanPembelian(
        pembelianId: postedMix.pembelian.id,
        alasanBatal: 'Uji rilis nomor SP auto',
      );
      final reuseDraft = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-MIX-REUSE',
        supplierId: pbf.id,
        nomorSpReferensi: 'SP-FISIK-REUSE',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaKulkasCSepuluh: 50,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: kulkas.obat,
            satuan: kulkas.satuanList.first,
            nomorBatch: 'B-K3',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 1,
            hargaBeliSatuan: 10000,
          ),
        ],
      );
      final reused = await pembelianRepo.postingPembelian(reuseDraft.pembelian.id);
      expect(reused.pembelian.nomorSpReferensi, 'SP-FISIK-REUSE');

      // P2-5: Duplikat obatId di SP ditolak.
      await expectLater(
        pembelianRepo.saveDraftSuratPesanan(
          nomorSp: 'SP-DUP-01',
          jenisSp: JenisSp.reguler,
          supplierId: pbf.id,
          tanggalSpInput: '2026-12-06',
          items: <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: kulkas.obat,
              satuan: kulkas.satuanList.first,
              qtyPesanInput: 2,
            ),
            SuratPesananItemInput(
              obat: kulkas.obat,
              satuan: kulkas.satuanList.first,
              qtyPesanInput: 3,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // P2-7: kirimSuratPesanan menolak obat yang baru diarsipkan pasca-draft.
      final spArch = await pembelianRepo.saveDraftSuratPesanan(
        nomorSp: 'SP-ARCH-01',
        jenisSp: JenisSp.reguler,
        supplierId: pbf.id,
        tanggalSpInput: '2026-12-06',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(
            obat: beku.obat,
            satuan: beku.satuanList.first,
            qtyPesanInput: 2,
          ),
        ],
      );
      await obatRepo.arsipkanObat(beku.obat.id);
      await expectLater(
        pembelianRepo.kirimSuratPesanan(
          spArch.suratPesanan.id,
          namaApoteker: 'apt. Uji',
          nomorSipa: 'SIPA-UJI-01',
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('P1-18 (R3): Pemusnahan parsial tidak mengunci lot; recall/karantinaLot blokir jual tapi tetap terima retur pelanggan', () async {
      final ob = await seedObat(
        id: 'o-r3',
        sku: 'OBT-R3',
        nama: 'Obat R3 Lot',
        qtyAwal: 10,
      );
      final sat = ob.satuanList.first;
      final batch = (await stokRepo.listBatchSummaries(ob.obat.id)).single;

      // Jual habis 10 unit.
      final trx = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(obat: ob.obat, satuan: sat, qtyInput: 10),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 10000,
      );

      // Retur 2 unit ke karantina lalu musnahkan 2 unit -> saldo 0 & 0, tapi statusBatch TETAP aktif!
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx.items.single.item.id,
            batchId: batch.batch.id,
            qtyDasar: 2,
          ),
        ],
        alasanRetur: 'Retur tahap 1',
      );
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: ob.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.pemusnahan,
        satuan: sat,
        qtyInput: 2,
        noDokumenRef: 'BAP-R3-1',
        catatan: 'Musnahkan 2 unit retur tahap 1',
      );
      final afterDestroy = (await stokRepo.listBatchSummaries(ob.obat.id)).single;
      expect(afterDestroy.batch.statusBatch, StatusBatch.aktif);

      // Retur pelanggan tahap 2 & restock batch sama masih diizinkan.
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx.items.single.item.id,
            batchId: batch.batch.id,
            qtyDasar: 3,
          ),
        ],
        alasanRetur: 'Retur tahap 2 tetap lancar',
      );
      await stokRepo.catatStokMasuk(
        obatId: ob.obat.id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: batch.batch.nomorBatch,
        tanggalEdInput: batch.batch.tanggalEd,
        satuan: sat,
        qtyInput: 5,
        hargaBeliSatuanInput: 500,
      );

      // Tandai lot sebagai RECALL BPOM -> jual/restock ditolak, tetapi retur pelanggan ke karantina TETAP diterima!
      await stokRepo.ubahStatusLotBatch(
        obatId: ob.obat.id,
        batchId: batch.batch.id,
        statusBaru: StatusBatch.recall,
      );
      await expectLater(
        trxRepo.simpanPenjualan(
          items: <CartItemRequest>[
            CartItemRequest(obat: ob.obat, satuan: sat, qtyInput: 1),
          ],
          infoFarmasi: const InfoFarmasiInput(),
          metodeBayar: MetodeBayar.tunai,
          nominalDiterima: 1000,
        ),
        throwsA(isA<InsufficientStockException>()),
      );
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: trx.items.single.item.id,
            batchId: batch.batch.id,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Pasien mengembalikan obat lot recall',
      );
      final afterRecallRetur =
          (await stokRepo.listBatchSummaries(ob.obat.id)).single;
      expect(afterRecallRetur.batch.statusBatch, StatusBatch.recall);
      expect(afterRecallRetur.saldoKarantina, 4);

      // Tidak boleh set dimusnahkanLot selama masih ada saldo aktif/karantina > 0.
      await expectLater(
        stokRepo.ubahStatusLotBatch(
          obatId: ob.obat.id,
          batchId: batch.batch.id,
          statusBaru: StatusBatch.dimusnahkanLot,
        ),
        throwsA(isA<BatchStatusException>()),
      );
    });

    test('P1-19, P2-1, P2-2, P2-3, P2-6, P2-10, P2-11, P2-12, P3: BigInt HPP, void lintas hari, SO ED/live obat, pembulatan aman, & int64 min', () async {
      // P1-19: BigInt faktur besar tanpa overflow int64.
      final bigCalc = hitungFakturDanHpp(
        items: const <HppItemInput>[
          HppItemInput(
            qtyBeliInput: 10000,
            faktorKonversi: 10,
            hargaBeliSatuan: 1000000, // 10.000.000.000
          ),
          HppItemInput(
            qtyBeliInput: 10000,
            faktorKonversi: 10,
            hargaBeliSatuan: 1000000, // 10.000.000.000
          ),
        ],
        diskonFaktur: 3000000001,
      );
      expect(bigCalc.totalFaktur, 16999999999);
      expect(
        bigCalc.items.fold<int>(0, (s, i) => s + i.biayaBersihItem),
        bigCalc.totalFaktur,
      );
      expect(hitungPpnMasukan11Persen(100000000000000000), 11000000000000000);

      // P2-3: Pembulatan tunai tidak pernah membuat tagihan > 0 menjadi Rp 0; non-tunai tolak nominalDiterima > totalBayar.
      final smallBill = hitungRingkasanPembayaran(
        subtotalItems: const <int>[200],
        diskonNota: 0,
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 500,
        kelipatanPembulatanTunai: 500,
      );
      expect(smallBill.pembulatanNominal, 0);
      expect(smallBill.totalBayar, 200);
      expect(
        () => hitungRingkasanPembayaran(
          subtotalItems: const <int>[10000],
          diskonNota: 0,
          metodeBayar: MetodeBayar.qris,
          nominalDiterima: 15000,
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // P2-10 & P2-11: parseSuhuPersepuluh & copyWith explicit null.
      expect(
        () => parseSuhuPersepuluh('999999'),
        throwsA(isA<DomainValidationException>()),
      );
      final baseObat = (await seedObat(
        id: 'o-cpw',
        sku: 'OBT-CPW',
        nama: 'Obat CopyWith',
      ))
          .obat
          .copyWith(zatAktif: 'Zat A', lokasiRak: 'Rak 1');
      final clearedObat = baseObat.copyWith(zatAktif: null, lokasiRak: null);
      expect(clearedObat.zatAktif, isNull);
      expect(clearedObat.lokasiRak, isNull);

      // P2-1: Void lintas hari terlihat di getRingkasanHarian hari void.
      final day1 = DateTime(2026, 12, 5, 11, 0);
      final day2 = DateTime(2026, 12, 6, 11, 0);
      nowClock = day1;
      final trxDay1 = await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: baseObat,
            satuan: (await obatRepo.getObatWithSatuan(baseObat.id))!.satuanList.first,
            qtyInput: 5,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 5000,
        waktuTransaksiOverride: day1,
      );
      nowClock = day2;
      await trxRepo.batalkanTransaksi(
        transaksiId: trxDay1.transaksi.id,
        alasanBatal: 'Void besoknya',
        konfirmasiFisikBelumKeluar: true,
      );
      final ringDay2 = await trxRepo.getRingkasanHarian(tanggal: day2);
      expect(ringDay2.jumlahVoidLintasHari, 1);
      expect(ringDay2.totalVoidLintasHari, 5000);
      expect(ringDay2.totalVoidTunaiLintasHari, 5000);

      // P2-2 & P2-6: SO batch sudah ED mulai dengan qtyFisikLayak=0; updateItemHitung tolak layak>0; finalisasi cek obat live.
      final edOb = await seedObat(
        id: 'o-so-ed',
        sku: 'OBT-SOED',
        nama: 'Obat SO ED',
        tanggalEd: '2026-11-30',
        qtyAwal: 4,
      );
      final soDraft = await soRepo.mulaiSesiOpname(
        modeOpname: ModeOpname.parsialPilih,
        selectedObatIds: <String>[edOb.obat.id],
      );
      expect(soDraft.items.single.qtyFisikLayak, 0);
      expect(soDraft.items.single.qtyFisikRusakEd, 4);
      await expectLater(
        soRepo.updateItemHitung(
          stokOpnameId: soDraft.opname.id,
          itemId: soDraft.items.single.id,
          qtyFisikLayak: 1,
          qtyFisikRusakEd: 3,
        ),
        throwsA(isA<DomainValidationException>()),
      );
      // Arsipkan obat di tengah draft -> finalisasi wajib menolak!
      await obatRepo.arsipkanObat(edOb.obat.id);
      await expectLater(
        soRepo.finalisasiStokOpname(stokOpnameId: soDraft.opname.id),
        throwsA(isA<DomainValidationException>()),
      );

      // P2-12: Multi-batch FEFO partial return dengan largest-remainder terkelompok per item.
      const dummyTrx = Transaksi(
        id: 't-mb',
        nomorNota: 'TRX-MB',
        waktuTransaksi: '2026-12-06 10:00:00',
        statusTransaksi: StatusTransaksi.selesai,
        subtotal: 1004,
        diskonNota: 0,
        pajakNominal: 0,
        pembulatanNominal: 0,
        totalBayar: 1004,
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 1004,
        kembalian: 0,
        createdAt: '2026-12-06T10:00:00Z',
      );
      const itemMb = TransaksiItem(
        id: 'it-mb',
        transaksiId: 't-mb',
        obatId: 'o-mb',
        satuanId: 's-mb',
        namaObatSnapshot: 'Obat Multi Batch',
        golonganObatSnapshot: GolonganObat.bebas,
        jenisSpSnapshot: JenisSp.reguler,
        isOwaSnapshot: false,
        isLasaSnapshot: false,
        kondisiSuhuSnapshot: KondisiSuhu.suhuRuang,
        satuanNamaSnapshot: 'Tablet',
        faktorKonversi: 1,
        qtyInput: 5,
        qtyDasar: 5,
        hargaSatuan: 200,
        diskonItem: 0,
        subtotalItem: 1004,
      );
      const detailMb = TransaksiDetail(
        transaksi: dummyTrx,
        infoFarmasi: TransaksiInfoFarmasi(
          id: 'inf-mb',
          transaksiId: 't-mb',
          kategoriKepatuhan: KategoriKepatuhan.reguler,
          createdAt: '2026-12-06T10:00:00Z',
        ),
        items: <TransaksiItemDetail>[
          TransaksiItemDetail(
            item: itemMb,
            batches: <TransaksiItemBatch>[
              TransaksiItemBatch(
                id: 'tib-1',
                transaksiItemId: 'it-mb',
                batchId: 'b1',
                mutasiStokId: 'm1',
                nomorBatchSnapshot: 'B1',
                tanggalEdSnapshot: '2028-12-31',
                qtyDasar: 2,
              ),
              TransaksiItemBatch(
                id: 'tib-2',
                transaksiItemId: 'it-mb',
                batchId: 'b2',
                mutasiStokId: 'm2',
                nomorBatchSnapshot: 'B2',
                tanggalEdSnapshot: '2028-12-31',
                qtyDasar: 3,
              ),
            ],
            qtyDireturPerBatch: <String, int>{},
          ),
        ],
        returList: <ReturPenjualanDetail>[],
      );
      // Retur parsial 1 dari b1 + 1 dari b2 = 2/5 dari 1004 -> floor terkelompok (1004*2)~/5 = 401 (bukan 200+200=400).
      final retMb = hitungNilaiReturPenjualan(
        detail: detailMb,
        aggregatedQty: const <(String, String), int>{
          ('it-mb', 'b1'): 1,
          ('it-mb', 'b2'): 1,
        },
      );
      expect(retMb.totalNilaiRetur, 401);

      // P3: int64 min tidak crash di formatRupiah & terbilangIndonesia.
      const int64Min = -9223372036854775808;
      expect(formatRupiah(int64Min), contains('-Rp '));
      expect(terbilangIndonesia(int64Min), startsWith('minus '));
    });

    test('P1-24, P1-25, P2-14: Hardening statis AndroidManifest, build.gradle.kts, MainActivity.kt, & ci.yml', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));

      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('GradleException'));
      expect(gradle, contains('keystorePropertiesFile.exists() && !hasReleaseKeystore'));

      final kotlin = File(
        'android/app/src/main/kotlin/id/apotekpribadi/app/MainActivity.kt',
      ).readAsStringSync();
      expect(kotlin, contains('uppercase(Locale.ROOT)'));
      expect(kotlin, contains('catch (e: Exception)'));
      final flushIdx = kotlin.indexOf('out.flush()');
      final cancelIdx = kotlin.indexOf('timeoutTask.cancel(false)');
      expect(flushIdx, greaterThan(-1));
      expect(cancelIdx, greaterThan(flushIdx));

      final ci = File('.github/workflows/ci.yml').readAsStringSync();
      expect(ci, contains('permissions:'));
      expect(ci, contains('concurrency:'));
      expect(ci, contains('CN=Android Debug'));
      expect(ci, contains('CN=Apotek Pribadi'));
      expect(ci, contains('OU=Release'));
      expect(ci, contains('O=Dian'));
      expect(ci, contains('C=ID'));
      expect(ci, contains('IS_TRUSTED_SIGNING_CONTEXT'));
    });
  });
}
