import 'dart:io';

import 'package:path/path.dart' as p;

import 'document_printer_service.dart';
import 'receipt_pdf_layout.dart';
import 'register_npp_export_service.dart';
import 'windows_storage.dart';

class WindowsRegisterNppExporter implements RegisterNppExporter {
  WindowsRegisterNppExporter({WindowsExports? exports})
      : _exports = exports ?? WindowsExports();

  final WindowsExports _exports;

  @override
  Future<String?> saveCsv({
    required String fileName,
    required String csv,
  }) async {
    return _exports.save(fileName, 'csv', csv.codeUnits);
  }
}

class WindowsDocumentPrinterService implements DocumentPrinterService {
  WindowsDocumentPrinterService({WindowsExports? exports, ReceiptPdfLayout? layout})
      : _exports = exports ?? WindowsExports(),
        _layout = layout ?? const ReceiptPdfLayout();

  final WindowsExports _exports;
  final ReceiptPdfLayout _layout;

  @override
  Future<String> printDocument({
    required String jobName,
    required int pageWidthMm,
    required int pageHeightMm,
    required List<DocumentPrintLine> lines,
  }) async {
    if (jobName.trim().isEmpty ||
        pageWidthMm <= 0 ||
        pageHeightMm <= 0 ||
        lines.isEmpty) {
      throw const DocumentPrinterException(
        'Data dokumen cetak tidak lengkap.',
        code: 'INVALID_ARGUMENT',
      );
    }
    // Windows: tidak ada dialog cetak System Print, jadi dokumen disimpan
    // sebagai PDF di folder Ekspor agar bisa dibuka atau dicetak manual.
    final heightMm = pageHeightMm == 80
        ? _layout.estimateNota80mmHeightMm(lines)
        : pageHeightMm;
    final bytes = ReceiptPdf.build(
      jobName: jobName,
      pageWidthMm: pageWidthMm,
      pageHeightMm: heightMm,
      lines: lines,
    );
    final saved = await _exports.save(jobName, 'pdf', bytes);
    return 'disimpan: $saved';
  }
}
