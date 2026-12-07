import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/pharmacy_barcode_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  group('Parser Barcode 1D, 2D GS1, dan 2D QR BPOM', () {
    test('parsePharmacyBarcode membaca GS1 ber-kurung, FNC1 mentah, ED DD=00 kabisat, dan aturan leading digit GTIN-14', () {
      // 1. Format ber-kurung dengan DD=00 tahun kabisat (2028-02 -> 2028-02-29).
      final gs1Paren = parsePharmacyBarcode(
        '(01)08991234567890(17)280200(10)B-2026(21)SER-99',
      );
      expect(gs1Paren.kind, BarcodeKind.gs1DataMatrixOr128);
      expect(gs1Paren.gtin14, '08991234567890');
      expect(
        gs1Paren.barcodeCandidates,
        <String>['08991234567890', '8991234567890'],
      );
      expect(gs1Paren.expiryDateIso, '2028-02-29');
      expect(gs1Paren.batchNumber, 'B-2026');
      expect(gs1Paren.serialNumber, 'SER-99');

      // 2. Format mentah dengan ]d2, FNC1 \x1D, dan DD=00 non-kabisat (2027-02 -> 2027-02-28).
      final gs1Raw = parsePharmacyBarcode(
        ']d201089999990000171727020010LOT77\x1D21SN123',
      );
      expect(gs1Raw.kind, BarcodeKind.gs1DataMatrixOr128);
      expect(gs1Raw.gtin14, '08999999000017');
      expect(
        gs1Raw.barcodeCandidates,
        <String>['08999999000017', '8999999000017'],
      );
      expect(gs1Raw.expiryDateIso, '2027-02-28');
      expect(gs1Raw.batchNumber, 'LOT77');
      expect(gs1Raw.serialNumber, 'SN123');

      // 3. GS1-128 dengan ]C1 dan leading digit '1' TIDAK boleh di-strip ke EAN-13.
      final gtinLeadingOne = parsePharmacyBarcode(
        ']C101189912345678971727061510LOT1',
      );
      expect(gtinLeadingOne.kind, BarcodeKind.gs1DataMatrixOr128);
      expect(gtinLeadingOne.gtin14, '18991234567897');
      expect(gtinLeadingOne.barcodeCandidates, <String>['18991234567897']);
      expect(gtinLeadingOne.expiryDateIso, '2027-06-15');
      expect(gtinLeadingOne.batchNumber, 'LOT1');

      // 4. QR BPOM AI (90) normalisasi spasi & tanda hubung.
      final qrBpomParen = parsePharmacyBarcode('(90)DBL 123-456-01 A1');
      expect(qrBpomParen.kind, BarcodeKind.bpomQr);
      expect(qrBpomParen.nieBpom, 'DBL12345601A1');
      expect(qrBpomParen.isQrBpomWithNie, isTrue);

      final qrBpomRaw = parsePharmacyBarcode(']Q390DKL-987654-32A1\x1D10B9');
      expect(qrBpomRaw.kind, BarcodeKind.bpomQr);
      expect(qrBpomRaw.nieBpom, 'DKL98765432A1');
      expect(qrBpomRaw.batchNumber, 'B9');
      expect(qrBpomRaw.isQrBpomWithNie, isTrue);

      // 5. Barcode 1D biasa termasuk EAN-13 berawalan 90 tidak salah dideteksi sebagai AI (90),
      // dan menghasilkan kandidat dua arah EAN-13 <-> GTIN-14 berawalan 0.
      final plainEan = parsePharmacyBarcode('9000123456789');
      expect(plainEan.kind, BarcodeKind.plain1dOrSku);
      expect(
        plainEan.barcodeCandidates,
        <String>['9000123456789', '09000123456789'],
      );
      expect(plainEan.nieBpom, isNull);
      expect(plainEan.isQrBpomWithNie, isFalse);

      // 6. Barcode 1D GTIN-14 berawalan 0 juga menghasilkan kandidat EAN-13,
      // sedangkan awalan != 0 tidak di-strip.
      final plainGtinZero = parsePharmacyBarcode('08991234567890');
      expect(plainGtinZero.kind, BarcodeKind.plain1dOrSku);
      expect(
        plainGtinZero.barcodeCandidates,
        <String>['08991234567890', '8991234567890'],
      );
      final plainGtinOne = parsePharmacyBarcode('18991234567897');
      expect(plainGtinOne.barcodeCandidates, <String>['18991234567897']);
    });

    test('ObatRepository.findObatByScannedBarcode menyelesaikan exact GTIN-14, EAN-13 leading 0, QR BPOM, dan fallback SKU', () async {
      final appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(appDb.close);
      final obatRepo = ObatRepository(appDb);

      const obat = Obat(
        id: 'o-scan-1',
        kodeSku: 'OBT-0077',
        namaObat: 'Cetirizine 10 mg',
        golonganObat: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1000,
        nieBpom: 'DTL-11223344 01A1',
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      await obatRepo.saveObat(
        obat: obat,
        satuanList: const <SatuanObat>[
          SatuanObat(
            id: 's-scan-1',
            obatId: 'o-scan-1',
            namaSatuan: 'Tablet',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 1000,
            barcode: '8991234567890',
            isSatuanJualDefault: true,
          ),
          SatuanObat(
            id: 's-scan-2',
            obatId: 'o-scan-1',
            namaSatuan: 'Box',
            faktorKeDasar: 100,
            hargaJual: 90000,
            barcode: '18991234567897',
          ),
        ],
      );

      // GTIN-14 berawalan 0 -> fallback ke EAN-13 '8991234567890'.
      final resEan13 = await obatRepo.findObatByScannedBarcode(
        '(01)08991234567890(17)280200(10)B-SCAN',
      );
      expect(resEan13, isNotNull);
      expect(resEan13!.matchedSatuan!.id, 's-scan-1');
      expect(resEan13.parsed.batchNumber, 'B-SCAN');

      // GTIN-14 berawalan 1 -> cocok exact '18991234567897' (box), TIDAK cocok bila '1' diganti tidak ada.
      final resGtin1 = await obatRepo.findObatByScannedBarcode(
        '(01)18991234567897(17)280200(10)B-BOX',
      );
      expect(resGtin1, isNotNull);
      expect(resGtin1!.matchedSatuan!.id, 's-scan-2');

      final resLeadingTwoMiss = await obatRepo.findObatByScannedBarcode(
        '(01)28991234567890(17)280200(10)B-MISS',
      );
      expect(resLeadingTwoMiss, isNull);

      // QR BPOM AI (90) normalisasi spasi/tanda hubung -> multi satuan (matchedSatuan == null).
      final resBpom = await obatRepo.findObatByScannedBarcode(
        '(90)DTL1122334401A1',
      );
      expect(resBpom, isNotNull);
      expect(resBpom!.matchedViaNieBpom, isTrue);
      expect(resBpom.obatSummary.obat.id, 'o-scan-1');
      expect(resBpom.matchedSatuan, isNull);

      // Fallback SKU.
      final resSku = await obatRepo.findObatByScannedBarcode('obt-0077');
      expect(resSku, isNotNull);
      expect(resSku!.obatSummary.obat.id, 'o-scan-1');
      expect(resSku.matchedSatuan!.id, 's-scan-1');

      // Dua arah GTIN-14 <-> EAN-13: simpan GTIN-14 berawalan 0 di master, scan EAN-13 13 digit.
      const obatGtin = Obat(
        id: 'o-scan-gtin',
        kodeSku: 'OBT-0078',
        namaObat: 'Vitamin C 500 mg',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Strip',
        hargaJualDasar: 5000,
        createdAt: '2026-12-06T00:00:00Z',
        updatedAt: '2026-12-06T00:00:00Z',
      );
      await obatRepo.saveObat(
        obat: obatGtin,
        satuanList: const <SatuanObat>[
          SatuanObat(
            id: 's-scan-gtin-1',
            obatId: 'o-scan-gtin',
            namaSatuan: 'Strip',
            faktorKeDasar: 1,
            isSatuanDasar: true,
            hargaJual: 5000,
            barcode: '08995555444433',
            isSatuanJualDefault: true,
          ),
        ],
      );

      final resReverseEan13 =
          await obatRepo.findObatByScannedBarcode('8995555444433');
      expect(resReverseEan13, isNotNull);
      expect(resReverseEan13!.obatSummary.obat.id, 'o-scan-gtin');
      expect(resReverseEan13.matchedSatuan!.id, 's-scan-gtin-1');

      // Pencarian katalog dengan EAN-13 menemukan master ber-GTIN-14 dan sebaliknya.
      final searchByEan13 = await obatRepo.listObatSummaries(
        query: '8995555444433',
      );
      expect(
        searchByEan13.items.map((e) => e.obat.id),
        contains('o-scan-gtin'),
      );
      final searchByGtin14 = await obatRepo.listObatSummaries(
        query: '08991234567890',
      );
      expect(
        searchByGtin14.items.map((e) => e.obat.id),
        contains('o-scan-1'),
      );
    });
  });
}
