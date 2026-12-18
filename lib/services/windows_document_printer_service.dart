import 'dart:convert';
import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'document_printer_service.dart';
import 'receipt_pdf_layout.dart';
import 'register_npp_export_service.dart';
import 'windows_storage.dart';

class WindowsRegisterNppExporter implements RegisterNppExporter {
  WindowsRegisterNppExporter({WindowsExports? exports})
    : _exports = exports ?? WindowsExports();

  final WindowsExports _exports;

  @override
  Future<String> saveCsv({required String fileName, required String csv}) {
    final content = csv.startsWith('\uFEFF') ? csv : '\uFEFF$csv';
    return _exports.save(fileName, 'csv', utf8.encode(content));
  }
}

class WindowsDocumentPrinterService implements DocumentPrinterService {
  WindowsDocumentPrinterService({
    WindowsExports? exports,
    ReceiptPdfLayout? layout,
  }) : _exports = exports ?? WindowsExports(),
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
    final title = jobName.trim();
    if (title.isEmpty ||
        pageWidthMm <= 0 ||
        pageHeightMm <= 0 ||
        lines.isEmpty) {
      throw const DocumentPrinterException(
        'Data dokumen cetak tidak lengkap.',
        code: 'INVALID_ARGUMENT',
      );
    }

    final heightMm = pageWidthMm == 80 && pageHeightMm == 80
        ? _layout.estimateNota80mmHeightMm(lines)
        : pageHeightMm;
    final format = PdfPageFormat(
      pageWidthMm * PdfPageFormat.mm,
      heightMm * PdfPageFormat.mm,
    );
    final compact = pageWidthMm <= 120;
    final margin = math.min(
      (compact ? 4 : 10) * PdfPageFormat.mm,
      math.min(format.width, format.height) / 4,
    );
    final contentHeight = format.height - 2 * margin;
    final pdf = pw.Document(
      title: title,
      theme: compact
          ? pw.ThemeData.withFont(
              base: pw.Font.courier(),
              bold: pw.Font.courierBold(),
            )
          : null,
    );
    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: pw.EdgeInsets.all(margin),
        maxPages: 200,
        build: (_) => [
          for (final line in lines) _buildLine(line, contentHeight),
        ],
      ),
    );

    final saved = await _exports.save(title, 'pdf', await pdf.save());
    return 'disimpan: $saved';
  }

  pw.Widget _buildLine(DocumentPrintLine line, double contentHeight) {
    if (line.divider) {
      return pw.Divider(height: math.min(8, contentHeight), thickness: 0.6);
    }
    final fontSize = math.min(
      math.max(6.0, line.sizeSp.toDouble()),
      contentHeight / 2,
    );
    if (line.text.trim().isEmpty) return pw.SizedBox(height: fontSize);

    return _FullWidthText(
      line.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
      style: pw.TextStyle(
        fontSize: fontSize,
        fontWeight: line.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        lineSpacing: 2,
      ),
      textAlign: switch (line.align) {
        'center' => pw.TextAlign.center,
        'right' => pw.TextAlign.right,
        _ => pw.TextAlign.left,
      },
    );
  }
}

// Give text the full printable width without wrapping it in a widget that
// prevents MultiPage from splitting it across pages.
class _FullWidthText extends pw.Text {
  _FullWidthText(super.text, {required super.style, required super.textAlign})
    : super(overflow: pw.TextOverflow.span);

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) {
    super.layout(
      context,
      constraints.copyWith(minWidth: constraints.maxWidth),
      parentUsesSize: parentUsesSize,
    );
  }
}
