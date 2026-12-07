import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/services/receipt_pdf_layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const detail = TransaksiDetail(
    transaksi: Transaksi(
      id: 'trx',
      nomorNota: 'TRX-001',
      waktuTransaksi: '2026-12-07 10:00:00',
      subtotal: 12500,
      totalBayar: 12500,
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 15000,
      kembalian: 2500,
      createdAt: '2026-12-07T10:00:00',
    ),
    infoFarmasi: TransaksiInfoFarmasi(
      id: 'info',
      transaksiId: 'trx',
      kategoriKepatuhan: KategoriKepatuhan.reguler,
      createdAt: '2026-12-07T10:00:00',
    ),
    items: <TransaksiItemDetail>[],
    returList: <ReturPenjualanDetail>[],
  );
  const config = PengaturanApotek(
    namaApotek: 'Apotek Uji',
    footerStruk: 'Terima kasih',
    updatedAt: '2026-12-07',
  );

  test('layout nota 80 mm berisi total Rupiah dan baris tengah', () {
    final lines = const ReceiptPdfLayout().nota80mm(detail: detail, pengaturan: config);
    expect(lines.any((line) => line.text.contains('TOTAL BAYAR: Rp 12.500')), isTrue);
    expect(lines.any((line) => line.align == 'center'), isTrue);
  });

  test('layout A4 memakai nominal Rupiah integer tanpa double', () {
    final lines = const ReceiptPdfLayout().a4(detail: detail, pengaturan: config);
    final texts = lines.map((line) => line.text).toList();
    expect(texts, contains('Subtotal: Rp 12.500'));
    expect(texts, contains('Diterima: Rp 15.000  |  Kembalian: Rp 2.500'));
  });

  test('fake dokumen printer mencatat job dan memodelkan kegagalan', () async {
    final fake = FakeDocumentPrinterService();
    final lines = <DocumentPrintLine>[const DocumentPrintLine(text: 'Nota')];
    expect(
      await fake.printDocument(jobName: 'Nota Uji', pageWidthMm: 80, pageHeightMm: 600, lines: lines),
      'dialog_dibuka',
    );
    expect(fake.jobs.single.pageWidthMm, 80);
    expect(fake.jobs.single.lines.single.text, 'Nota');
    fake.shouldFail = true;
    await expectLater(
      fake.printDocument(jobName: 'Nota Uji', pageWidthMm: 80, pageHeightMm: 600, lines: lines),
      throwsA(isA<DocumentPrinterException>()),
    );
  });

  test('layout nota 80 mm dan A4 merender diskon item, batch/ED, dan estimasi tinggi dinamis', () {
    const richDetail = TransaksiDetail(
      transaksi: Transaksi(
        id: 'trx-rich',
        nomorNota: 'TRX-002',
        waktuTransaksi: '2026-12-07 11:00:00',
        statusTransaksi: StatusTransaksi.returSebagian,
        subtotal: 20000,
        diskonNota: 1000,
        totalBayar: 19000,
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
        kembalian: 1000,
        createdAt: '2026-12-07T11:00:00',
      ),
      infoFarmasi: TransaksiInfoFarmasi(
        id: 'info-rich',
        transaksiId: 'trx-rich',
        kategoriKepatuhan: KategoriKepatuhan.reguler,
        namaPasien: 'Budi Uji',
        createdAt: '2026-12-07T11:00:00',
      ),
      items: <TransaksiItemDetail>[
        TransaksiItemDetail(
          item: TransaksiItem(
            id: 'ti-1',
            transaksiId: 'trx-rich',
            obatId: 'o-1',
            satuanId: 's-1',
            namaObatSnapshot: 'Paracetamol',
            kekuatanSnapshot: '500 mg',
            golonganObatSnapshot: GolonganObat.bebas,
            jenisSpSnapshot: JenisSp.reguler,
            isOwaSnapshot: false,
            isLasaSnapshot: false,
            kondisiSuhuSnapshot: KondisiSuhu.suhuRuang,
            satuanNamaSnapshot: 'Strip',
            faktorKonversi: 10,
            qtyInput: 2,
            qtyDasar: 20,
            hargaSatuan: 11000,
            diskonItem: 2000,
            subtotalItem: 20000,
          ),
          batches: <TransaksiItemBatch>[
            TransaksiItemBatch(
              id: 'tib-1',
              transaksiItemId: 'ti-1',
              batchId: 'b-1',
              mutasiStokId: 'm-1',
              nomorBatchSnapshot: 'B-PCT-01',
              tanggalEdSnapshot: '2028-12-31',
              qtyDasar: 20,
            ),
          ],
          qtyDireturPerBatch: <String, int>{},
        ),
      ],
      returList: <ReturPenjualanDetail>[
        ReturPenjualanDetail(
          retur: ReturPenjualan(
            id: 'ret-1',
            nomorRetur: 'RET-001',
            transaksiId: 'trx-rich',
            waktuRetur: '2026-12-07 11:30:00',
            alasanRetur: 'Kemasan penyok',
            totalNilaiRetur: 9500,
            metodeRefund: MetodeBayar.tunai,
            createdAt: '2026-12-07T11:30:00',
          ),
          items: <ReturPenjualanItem>[],
        ),
      ],
    );
    const configWithBatch = PengaturanApotek(
      namaApotek: 'Apotek Uji',
      tampilkanBatchEdStruk: true,
      footerStruk: 'Terima kasih',
      updatedAt: '2026-12-07',
    );
    const layout = ReceiptPdfLayout();

    final lines80 = layout.nota80mm(detail: richDetail, pengaturan: configWithBatch);
    expect(lines80.any((l) => l.text.contains('Diskon: -2.000')), isTrue);
    expect(lines80.any((l) => l.text.contains('Batch B-PCT-01')), isTrue);
    expect(lines80.any((l) => l.text.contains('Netto Setelah Retur: Rp 9.500')), isTrue);

    final estimatedHeight = layout.estimateNota80mmHeightMm(lines80);
    expect(estimatedHeight, greaterThanOrEqualTo(120));
    expect(estimatedHeight, lessThanOrEqualTo(1200));

    final linesA4 = layout.a4(detail: richDetail, pengaturan: configWithBatch);
    expect(linesA4.any((l) => l.text.contains('Diskon item: -Rp 2.000')), isTrue);
    expect(linesA4.any((l) => l.text.contains('Batch B-PCT-01')), isTrue);
    expect(
      linesA4.any((l) => l.text == 'Diterima: Rp 20.000  |  Kembalian: Rp 1.000'),
      isTrue,
    );
  });

  test('MethodChannelDocumentPrinterService memvalidasi argumen dan meneruskan payload ke channel', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('id.apotekpribadi.app/print_document');
    final recorded = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      recorded.add(call);
      return 'dialog_dibuka';
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final service = MethodChannelDocumentPrinterService(channel: channel);
    await expectLater(
      service.printDocument(
        jobName: '',
        pageWidthMm: 80,
        pageHeightMm: 180,
        lines: const <DocumentPrintLine>[DocumentPrintLine(text: 'Nota')],
      ),
      throwsA(isA<DocumentPrinterException>()),
    );

    final status = await service.printDocument(
      jobName: 'Nota TRX-001',
      pageWidthMm: 210,
      pageHeightMm: 297,
      lines: const <DocumentPrintLine>[
        DocumentPrintLine(text: 'Apotek Uji', bold: true, align: 'center'),
        DocumentPrintLine(text: '', divider: true),
      ],
    );
    expect(status, 'dialog_dibuka');
    expect(recorded, hasLength(1));
    expect(recorded.single.method, 'printDocument');
    final args = (recorded.single.arguments as Map<Object?, Object?>);
    expect(args['pageWidthMm'], 210);
    expect(args['pageHeightMm'], 297);
  });
}
