import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pembelian_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/supplier_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/enums/pembelian_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/pembelian.dart';
import 'package:apotek_app/domain/models/supplier.dart';
import 'package:apotek_app/domain/models/surat_pesanan.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pembelian_rules.dart';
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
  final today = DateTime(2026, 12, 6, 10, 0);

  setUp(() async {
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    obatRepo = ObatRepository(appDb, clock: () => today);
    stokRepo = StokRepository(appDb, clock: () => today);
    supplierRepo = SupplierRepository(appDb, clock: () => today);
    pembelianRepo = PembelianRepository(appDb, clock: () => today);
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
    required GolonganObat golongan,
    required JenisSp jenisSp,
    KondisiSuhu kondisiSuhu = KondisiSuhu.suhuRuang,
    int faktorBox = 10,
  }) async {
    final obat = Obat(
      id: id,
      kodeSku: sku,
      namaObat: nama,
      golonganObat: golongan,
      jenisSp: jenisSp,
      wajibResep: golongan.defaultWajibResep,
      lemariKhususNpp: golongan.isNpp,
      kondisiSuhu: kondisiSuhu,
      satuanDasar: 'Tablet',
      hargaJualDasar: 1500,
      hargaBeliReferensi: 900,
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
        hargaJual: 1500,
        isSatuanJualDefault: true,
      ),
      SatuanObat(
        id: '$id-sbox',
        obatId: id,
        namaSatuan: 'Box',
        faktorKeDasar: faktorBox,
        hargaJual: 14000,
        isSatuanBeliDefault: true,
      ),
    ];
    await obatRepo.saveObat(obat: obat, satuanList: satuanList);
    return (await obatRepo.getObatWithSatuan(id))!;
  }

  group('Modul Pembelian Supplier (PBF) & Surat Pesanan', () {
    test('Pembatasan sumber pengadaan supplier (hard-block Non-PBF/Alkes utk obat & non-PBF Narkotika utk narkotika + peringatan izin PBF)', () async {
      final supNonPbf = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-nonpbf',
          kodeSupplier: 'SUP-0001',
          namaSupplier: 'Toko Grosir Umum',
          jenisPemasok: JenisPemasok.nonPbfLainnya,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final supAlkes = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-alkes',
          kodeSupplier: 'SUP-0002',
          namaSupplier: 'PT Distributor Alkes',
          jenisPemasok: JenisPemasok.distributorAlkes,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final supPbfTanpaIzin = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-pbf',
          kodeSupplier: 'SUP-0003',
          namaSupplier: 'PBF Resmi Contoh',
          jenisPemasok: JenisPemasok.pbfResmi,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final supPbfNarkotika = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-nar',
          kodeSupplier: 'SUP-0004',
          namaSupplier: 'PBF Khusus Narkotika',
          jenisPemasok: JenisPemasok.pbfNarkotika,
          noIzinPbf: 'PBF-NAR-01',
          noIzinKhususNarkotika: 'KHUSUS-NAR-01',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );

      final bebas = await createObat(
        id: 'o-bebas',
        sku: 'OBT-0001',
        nama: 'Paracetamol',
        golongan: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
      );
      final keras = await createObat(
        id: 'o-keras',
        sku: 'OBT-0002',
        nama: 'Amoxicillin',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
      );
      final oot = await createObat(
        id: 'o-oot',
        sku: 'OBT-0003',
        nama: 'Tramadol',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.oot,
      );
      final prekursor = await createObat(
        id: 'o-pre',
        sku: 'OBT-0004',
        nama: 'Pseudoefedrin',
        golongan: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.prekursor,
      );
      final psiko = await createObat(
        id: 'o-psi',
        sku: 'OBT-0005',
        nama: 'Diazepam',
        golongan: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
      );
      final narko = await createObat(
        id: 'o-nar',
        sku: 'OBT-0006',
        nama: 'Kodein Uji',
        golongan: GolonganObat.narkotika,
        jenisSp: JenisSp.narkotika,
      );
      final alkes = await createObat(
        id: 'o-alkes',
        sku: 'OBT-0007',
        nama: 'Spuit 3 mL',
        golongan: GolonganObat.alkesBmhp,
        jenisSp: JenisSp.reguler,
      );

      // Non-PBF & Distributor Alkes ditolak untuk semua golongan obat.
      for (final sup in <Supplier>[supNonPbf, supAlkes]) {
        for (final med in <ObatWithSatuan>[bebas, keras, oot, prekursor, psiko, narko]) {
          await expectLater(
            pembelianRepo.saveDraftPembelian(
              nomorFaktur: 'FAK-ERR-${sup.id}-${med.obat.id}',
              supplierId: sup.id,
              tanggalFakturInput: '2026-12-06',
              tanggalTerimaInput: '2026-12-06',
              items: <PembelianItemInput>[
                PembelianItemInput(
                  obat: med.obat,
                  satuan: med.satuanList.first,
                  nomorBatch: 'B-1',
                  tanggalEdInput: '12/2028',
                  qtyBeliInput: 1,
                  hargaBeliSatuan: 1000,
                ),
              ],
            ),
            throwsA(isA<DomainValidationException>()),
          );
        }
      }

      // Alkes boleh diterima dari Distributor Alkes / Non-PBF.
      final alkesOk = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-ALKES-01',
        supplierId: supAlkes.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: alkes.obat,
            satuan: alkes.satuanList.first,
            nomorBatch: 'B-ALK-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 10,
            hargaBeliSatuan: 2000,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(alkesOk.pembelian.id);

      // PBF Resmi ditolak untuk Narkotika; wajib PBF Narkotika.
      await expectLater(
        pembelianRepo.saveDraftSuratPesanan(
          nomorSp: 'SP-NAR-ERR',
          jenisSp: JenisSp.narkotika,
          supplierId: supPbfTanpaIzin.id,
          tanggalSpInput: '2026-12-06',
          items: <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: narko.obat,
              satuan: narko.satuanList.first,
              qtyPesanInput: 1,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // Peringatan no_izin_pbf kosong terdeteksi pada PBF tanpa izin.
      final warnings = cekPeringatanSupplierPbf(
        supplier: supPbfTanpaIzin,
        obatList: <Obat>[bebas.obat],
      );
      expect(warnings, isNotEmpty);

      // SP Narkotika >1 item ditolak, =1 item ke pbfNarkotika sukses.
      await expectLater(
        pembelianRepo.saveDraftSuratPesanan(
          nomorSp: 'SP-NAR-2ITEM',
          jenisSp: JenisSp.narkotika,
          supplierId: supPbfNarkotika.id,
          tanggalSpInput: '2026-12-06',
          items: <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: narko.obat,
              satuan: narko.satuanList.first,
              qtyPesanInput: 2,
            ),
            SuratPesananItemInput(
              obat: narko.obat,
              satuan: narko.satuanList.last,
              qtyPesanInput: 1,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });

    test('SP pemisahan jenis_sp, wajib APJ+SIPA, terima parsial 2 faktur, jalur cepat SP Reguler, & blokir NPP tanpa SP', () async {
      final pbf = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-main',
          kodeSupplier: 'SUP-0010',
          namaSupplier: 'PBF Utama',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-10',
          terminHariDefault: 30,
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final reguler = await createObat(
        id: 'o-reg',
        sku: 'OBT-0010',
        nama: 'Cefadroxil 500 mg',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
      );
      final oot = await createObat(
        id: 'o-oot-sp',
        sku: 'OBT-0011',
        nama: 'Triheksifenidil',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.oot,
      );

      // Campur jenis_sp ditolak pada SP OOT.
      await expectLater(
        pembelianRepo.saveDraftSuratPesanan(
          nomorSp: 'SP-OOT-MIX',
          jenisSp: JenisSp.oot,
          supplierId: pbf.id,
          tanggalSpInput: '2026-12-06',
          items: <SuratPesananItemInput>[
            SuratPesananItemInput(
              obat: reguler.obat,
              satuan: reguler.satuanList.first,
              qtyPesanInput: 5,
            ),
          ],
        ),
        throwsA(isA<DomainValidationException>()),
      );

      // SP OOT wajib APJ + SIPA sebelum dikirim.
      final spOotDraft = await pembelianRepo.saveDraftSuratPesanan(
        nomorSp: 'SP-OOT-20261206-0001',
        jenisSp: JenisSp.oot,
        supplierId: pbf.id,
        tanggalSpInput: '2026-12-06',
        items: <SuratPesananItemInput>[
          SuratPesananItemInput(
            obat: oot.obat,
            satuan: oot.satuanList.last, // Box (10 tab)
            qtyPesanInput: 5, // 50 tablet
          ),
        ],
      );
      await expectLater(
        pembelianRepo.kirimSuratPesanan(spOotDraft.suratPesanan.id),
        throwsA(isA<DomainValidationException>()),
      );
      final spOotSent = await pembelianRepo.kirimSuratPesanan(
        spOotDraft.suratPesanan.id,
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-001',
      );
      expect(spOotSent.suratPesanan.statusSp, StatusSp.dikirim);

      // Penerimaan OOT tanpa SP ditolak.
      final pbTanpaSp = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-NO-SP',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: oot.obat,
            satuan: oot.satuanList.last,
            nomorBatch: 'B-OOT-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 9000,
          ),
        ],
      );
      await expectLater(
        pembelianRepo.postingPembelian(pbTanpaSp.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );

      // Terima parsial SP OOT lewat 2 faktur (2 Box -> parsial, 3 Box -> selesai).
      final pb1 = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-OOT-01',
        supplierId: pbf.id,
        suratPesananId: spOotSent.suratPesanan.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        metodePembayaran: MetodePembayaranPembelian.tempo,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            suratPesananItemId: spOotSent.items.first.id,
            obat: oot.obat,
            satuan: oot.satuanList.last,
            nomorBatch: 'B-OOT-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 9000,
          ),
        ],
      );
      expect(pb1.pembelian.tanggalJatuhTempo, '2027-01-05'); // +30 hari termin
      expect(pb1.pembelian.statusPembayaran, StatusPembayaranPembelian.belumLunas);
      await pembelianRepo.postingPembelian(pb1.pembelian.id);

      final spMid = (await pembelianRepo.getSuratPesananDetail(
        spOotSent.suratPesanan.id,
      ))!;
      expect(spMid.suratPesanan.statusSp, StatusSp.parsial);
      expect(spMid.items.first.qtyDiterimaDasar, 20);

      final pb2 = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-OOT-02',
        supplierId: pbf.id,
        suratPesananId: spOotSent.suratPesanan.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            suratPesananItemId: spOotSent.items.first.id,
            obat: oot.obat,
            satuan: oot.satuanList.last,
            nomorBatch: 'B-OOT-2',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 3,
            hargaBeliSatuan: 9000,
          ),
        ],
      );
      await pembelianRepo.postingPembelian(pb2.pembelian.id);

      final spDone = (await pembelianRepo.getSuratPesananDetail(
        spOotSent.suratPesanan.id,
      ))!;
      expect(spDone.suratPesanan.statusSp, StatusSp.selesai);
      expect(spDone.items.first.qtyDiterimaDasar, 50);

      // Jalur cepat SP Reguler auto-arsip saat posting tanpa SP awal.
      final pbReg = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-REG-AUTO',
        supplierId: pbf.id,
        nomorSpReferensi: 'SP-REG-FISIK-99',
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: reguler.obat,
            satuan: reguler.satuanList.last,
            nomorBatch: 'B-REG-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
          ),
        ],
      );
      final postedReg = await pembelianRepo.postingPembelian(pbReg.pembelian.id);
      expect(postedReg.pembelian.suratPesananId, isNotNull);
      final autoSp = (await pembelianRepo.getSuratPesananDetail(
        postedReg.pembelian.suratPesananId!,
      ))!;
      expect(autoSp.suratPesanan.isAutoDariFaktur, isTrue);
      expect(autoSp.suratPesanan.statusSp, StatusSp.selesai);
      expect(autoSp.suratPesanan.nomorSp, 'SP-REG-FISIK-99');
    });

    test('Validasi ED (<= tanggal terima ditolak, <=180 hr wajib konfirmasi), Cold Chain (VVM C/D ditolak, suhu wajib), HPP+bonus update harga beli, & reversal faktur', () async {
      final pbf = await supplierRepo.saveSupplier(
        const Supplier(
          id: 'sup-ccp',
          kodeSupplier: 'SUP-0020',
          namaSupplier: 'PBF Cold Chain',
          jenisPemasok: JenisPemasok.pbfResmi,
          noIzinPbf: 'PBF-CCP-01',
          createdAt: '2026-12-06T00:00:00Z',
          updatedAt: '2026-12-06T00:00:00Z',
        ),
      );
      final insulin = await createObat(
        id: 'o-ins',
        sku: 'OBT-0020',
        nama: 'Insulin Dingin',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        kondisiSuhu: KondisiSuhu.dinginKulkas,
        faktorBox: 10,
      );

      // 1. Item sudah ED (<= tanggal_terima) ditolak saat posting.
      final pbEd = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-ED-01',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaCSepuluh: 45,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: insulin.obat,
            satuan: insulin.satuanList.first,
            nomorBatch: 'B-ED-01',
            tanggalEdInput: '2026-12-06',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
          ),
        ],
      );
      await expectLater(
        pembelianRepo.postingPembelian(pbEd.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );

      // 2. ED dekat (<= 180 hari) wajib konfirmasi_ed_dekat = true.
      final pbEdDekat = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-ED-DEKAT',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaCSepuluh: 45,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: insulin.obat,
            satuan: insulin.satuanList.first,
            nomorBatch: 'B-DEKAT',
            tanggalEdInput: '2027-03-01',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
            konfirmasiEdDekat: false,
          ),
        ],
      );
      await expectLater(
        pembelianRepo.postingPembelian(pbEdDekat.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );

      // 3. CCP tanpa suhu/coolbox ditolak; VVM C/D hard-block.
      final pbNoCcp = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-NO-CCP',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: insulin.obat,
            satuan: insulin.satuanList.first,
            nomorBatch: 'B-CCP-1',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
          ),
        ],
      );
      await expectLater(
        pembelianRepo.postingPembelian(pbNoCcp.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );

      final pbVvmC = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-VVM-C',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaCSepuluh: 50,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        statusVvm: StatusVvm.c,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: insulin.obat,
            satuan: insulin.satuanList.first,
            nomorBatch: 'B-CCP-C',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 2,
            hargaBeliSatuan: 10000,
          ),
        ],
      );
      await expectLater(
        pembelianRepo.postingPembelian(pbVvmC.pembelian.id),
        throwsA(isA<DomainValidationException>()),
      );

      // 4. Posting faktur CCP valid dengan bonus & diskon faktur -> update harga_beli_referensi.
      final pbValid = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-CCP-OK',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaCSepuluh: 48,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        statusVvm: StatusVvm.a,
        diskonFaktur: 2000,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: insulin.obat,
            satuan: insulin.satuanList.last, // Box 10
            nomorBatch: 'B-CCP-OK',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 1,
            qtyBonusInput: 1, // Total 2 Box = 20 tablet
            hargaBeliSatuan: 22000,
            diskonItem: 2000,
            ppnMasukanItem: 2200,
          ),
        ],
      );
      // Netto item = (22.000 - 2.000 + 2.200) - 2.000 = 20.200; HPP / 20 unit = 1.010
      expect(pbValid.items.first.hppSatuanDasar, 1010);

      final postedValid = await pembelianRepo.postingPembelian(pbValid.pembelian.id);
      expect(postedValid.pembelian.statusFaktur, StatusFaktur.diposting);
      final updatedObat = (await obatRepo.getObatSummary(insulin.obat.id))!;
      expect(updatedObat.totalStokLayakJual, 20);
      expect(updatedObat.obat.hargaBeliReferensi, 1010);

      // Reversal saat belum ada mutasi keluar berhasil & pulihkan stok ke 0 + batalkan auto SP.
      final reversed = await pembelianRepo.batalkanPembelian(
        pembelianId: postedValid.pembelian.id,
        alasanBatal: 'Salah harga faktur',
      );
      expect(reversed.pembelian.statusFaktur, StatusFaktur.dibatalkan);
      expect(
        (await obatRepo.getObatSummary(insulin.obat.id))!.totalStokLayakJual,
        0,
      );

      // Buat faktur ulang -> jual 1 unit -> reversal HARUS ditolak (hard-block).
      final pb2 = await pembelianRepo.saveDraftPembelian(
        nomorFaktur: 'FAK-CCP-OK-2',
        supplierId: pbf.id,
        tanggalFakturInput: '2026-12-06',
        tanggalTerimaInput: '2026-12-06',
        suhuTerimaCSepuluh: 48,
        kondisiCoolboxIcepack: KondisiCoolbox.baik,
        statusVvm: StatusVvm.a,
        verifikasiFisikSesuai: true,
        items: <PembelianItemInput>[
          PembelianItemInput(
            obat: insulin.obat,
            satuan: insulin.satuanList.first,
            nomorBatch: 'B-CCP-SOLD',
            tanggalEdInput: '12/2028',
            qtyBeliInput: 5,
            hargaBeliSatuan: 1200,
          ),
        ],
      );
      final posted2 = await pembelianRepo.postingPembelian(pb2.pembelian.id);

      await trxRepo.simpanPenjualan(
        items: <CartItemRequest>[
          CartItemRequest(
            obat: updatedObat.obat,
            satuan: insulin.satuanList.first,
            qtyInput: 1,
          ),
        ],
        infoFarmasi: const InfoFarmasiInput(
          namaPasien: 'Pasien Uji',
          verifikasiResepAsli: true,
        ),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 2000,
      );

      final elig = await pembelianRepo.canBatalkanPembelian(posted2.pembelian.id);
      expect(elig.allowed, isFalse);
      await expectLater(
        pembelianRepo.batalkanPembelian(
          pembelianId: posted2.pembelian.id,
          alasanBatal: 'Coba batal setelah terjual',
        ),
        throwsA(isA<DomainValidationException>()),
      );
      expect((await stokRepo.listMutasiStok(insulin.obat.id)).isNotEmpty, isTrue);
    });
  });
}
