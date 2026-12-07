import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/services/receipt_pdf_layout.dart';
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
}
