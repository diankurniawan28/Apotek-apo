import 'package:flutter/services.dart';

class DocumentPrintLine {
  const DocumentPrintLine({
    required this.text,
    this.bold = false,
    this.sizeSp = 11,
    this.align = 'left',
    this.divider = false,
  });

  const DocumentPrintLine.divider()
      : text = '',
        bold = false,
        sizeSp = 11,
        align = 'left',
        divider = true;

  final String text;
  final bool bold;
  final int sizeSp;
  final String align;
  final bool divider;

  Map<String, Object?> toMap() => <String, Object?>{
        'text': text,
        'bold': bold,
        'sizeSp': sizeSp,
        'align': align,
        if (divider) 'divider': true,
      };
}

abstract class DocumentPrinterService {
  Future<String> printDocument({
    required String jobName,
    required int pageWidthMm,
    required int pageHeightMm,
    required List<DocumentPrintLine> lines,
  });
}

class DocumentPrinterException implements Exception {
  const DocumentPrinterException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

class MethodChannelDocumentPrinterService implements DocumentPrinterService {
  MethodChannelDocumentPrinterService({MethodChannel? channel})
      : _channel = channel ??
            const MethodChannel('id.apotekpribadi.app/print_document');

  final MethodChannel _channel;

  @override
  Future<String> printDocument({
    required String jobName,
    required int pageWidthMm,
    required int pageHeightMm,
    required List<DocumentPrintLine> lines,
  }) async {
    if (jobName.trim().isEmpty || pageWidthMm <= 0 || pageHeightMm <= 0 || lines.isEmpty) {
      throw const DocumentPrinterException('Data dokumen cetak tidak lengkap.', code: 'INVALID_ARGUMENT');
    }
    try {
      final status = await _channel.invokeMethod<String>(
        'printDocument',
        <String, Object?>{
          'jobName': jobName.trim(),
          'pageWidthMm': pageWidthMm,
          'pageHeightMm': pageHeightMm,
          'lines': lines.map((line) => line.toMap()).toList(),
        },
      );
      return status ?? 'dialog_dibuka';
    } on PlatformException catch (e) {
      throw DocumentPrinterException(
        e.message ?? 'Gagal membuka dialog cetak dokumen.',
        code: e.code,
      );
    } on MissingPluginException {
      throw const DocumentPrinterException(
        'Cetak dokumen hanya tersedia di Android.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
  }
}

class FakeDocumentPrinterService implements DocumentPrinterService {
  FakeDocumentPrinterService({this.shouldFail = false, this.failMessage = 'Dialog cetak gagal dibuka.'});

  bool shouldFail;
  String failMessage;
  final List<({String jobName, int pageWidthMm, int pageHeightMm, List<DocumentPrintLine> lines})> jobs =
      <({String jobName, int pageWidthMm, int pageHeightMm, List<DocumentPrintLine> lines})>[];

  @override
  Future<String> printDocument({
    required String jobName,
    required int pageWidthMm,
    required int pageHeightMm,
    required List<DocumentPrintLine> lines,
  }) async {
    if (shouldFail) throw DocumentPrinterException(failMessage, code: 'PRINT_FAILED');
    jobs.add((jobName: jobName, pageWidthMm: pageWidthMm, pageHeightMm: pageHeightMm, lines: List.unmodifiable(lines)));
    return 'dialog_dibuka';
  }
}
