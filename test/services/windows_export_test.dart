import 'dart:convert';
import 'dart:io';

import 'package:apotek_app/services/document_printer_service.dart';
import 'package:apotek_app/services/windows_document_printer_service.dart';
import 'package:apotek_app/services/windows_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late WindowsExports exports;
  late WindowsDocumentPrinterService printer;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('apotek-windows-export-');
    exports = WindowsExports(directory: Directory(p.join(temp.path, 'Ekspor')));
    printer = WindowsDocumentPrinterService(exports: exports);
  });

  tearDown(() => temp.delete(recursive: true));

  test('CSV preserves UTF-8 data and a single BOM', () async {
    final exporter = WindowsRegisterNppExporter(exports: exports);
    const csv = 'Kode;Nama\r\n1;Générique 中文\r\n';
    for (final content in [csv, '\uFEFF$csv']) {
      final path = await exporter.saveCsv(
        fileName: 'register.csv',
        csv: content,
      );
      expect(p.dirname(path), p.join(temp.path, 'Ekspor'));
      expect(p.basename(path), startsWith('register-'));
      expect(p.extension(path), '.csv');
      expect(await File(path).readAsBytes(), utf8.encode('\uFEFF$csv'));
    }
  });

  test('WindowsExports sanitizes basenames and keeps earlier files', () async {
    const name = 'laporan: a<b>|c?*/\\';
    final first = await exports.save(name, 'csv', [1]);
    final second = await exports.save(name, 'csv', [2]);
    expect(first, isNot(second));
    expect(p.basename(first), isNot(matches(RegExp(r'[<>:"/\\|?*]'))));
    expect(await File(first).readAsBytes(), [1]);
    expect(await File(second).readAsBytes(), [2]);
  });

  test('PDF saves all rows across pages with the saved-path status', () async {
    final status = await printer.printDocument(
      jobName: 'Nota panjang',
      pageWidthMm: 80,
      pageHeightMm: 120,
      lines: [for (var i = 0; i < 120; i++) DocumentPrintLine(text: 'Item$i')],
    );
    final pdf = await _readPdf(status);
    expect(
      RegExp(r'/Type\s*/Page\b').allMatches(pdf),
      hasLength(greaterThan(1)),
    );
    final text = _decodedStreams(pdf);
    for (var i = 0; i < 120; i++) {
      expect(text, contains('(Item$i)'));
    }
  });

  test('PDF paginates a single wrapped line without dropping text', () async {
    final status = await printer.printDocument(
      jobName: 'Nota satu baris',
      pageWidthMm: 80,
      pageHeightMm: 60,
      lines: [
        DocumentPrintLine(text: List.generate(120, (i) => 'Code$i').join(' ')),
      ],
    );
    final pdf = await _readPdf(status);
    expect(
      RegExp(r'/Type\s*/Page\b').allMatches(pdf),
      hasLength(greaterThan(1)),
    );
    final text = _decodedStreams(pdf);
    for (var i = 0; i < 120; i++) {
      expect('(Code$i)'.allMatches(text), hasLength(1));
    }
  });

  test('PDF preserves left, center and right alignment and bold', () async {
    final status = await printer.printDocument(
      jobName: 'Nota rapi',
      pageWidthMm: 80,
      pageHeightMm: 120,
      lines: const [
        DocumentPrintLine(text: 'LEFT'),
        DocumentPrintLine(text: 'CNTR', align: 'center', bold: true),
        DocumentPrintLine(text: 'RGHT', align: 'right'),
        DocumentPrintLine.divider(),
      ],
    );
    final pdf = await _readPdf(status);
    expect(pdf, contains('/Courier-Bold'));
    final stream = _decodedStreams(pdf);
    final left = _textX(stream, 'LEFT');
    final center = _textX(stream, 'CNTR');
    final right = _textX(stream, 'RGHT');
    expect(center, greaterThan(left));
    expect(right, greaterThan(center));
    expect(center - left, closeTo(right - center, 0.1));
  });

  test('rejects invalid input without creating an export', () async {
    await expectLater(
      printer.printDocument(
        jobName: ' ',
        pageWidthMm: 80,
        pageHeightMm: 120,
        lines: const [DocumentPrintLine(text: 'x')],
      ),
      throwsA(
        isA<DocumentPrinterException>().having(
          (e) => e.code,
          'code',
          'INVALID_ARGUMENT',
        ),
      ),
    );
    expect(await temp.list().toList(), isEmpty);
  });
}

Future<String> _readPdf(String status) async {
  const prefix = 'disimpan: ';
  expect(status, startsWith(prefix));
  final path = status.substring(prefix.length);
  expect(p.extension(path), '.pdf');
  final pdf = latin1.decode(await File(path).readAsBytes());
  expect(pdf, startsWith('%PDF-'));
  expect(pdf.trimRight(), endsWith('%%EOF'));
  return pdf;
}

String _decodedStreams(String pdf) =>
    RegExp(r'\bstream\r?\n(.*?)\r?\nendstream\b', dotAll: true)
        .allMatches(pdf)
        .map((match) {
          try {
            return latin1.decode(zlib.decode(match[1]!.codeUnits));
          } on FormatException {
            // Some streams are images, xref or raw data, not zlib.
            return '';
          }
        })
        .where((text) => text.isNotEmpty)
        .join('\n');

double _textX(String stream, String word) {
  const number = r'[+-]?(?:\d+(?:\.\d*)?|\.\d+)';
  final literal = r'\(' + RegExp.escape(word) + r'\)';
  // The pdf package currently wraps the text operand in a TJ array.
  final matches = RegExp(
    '($number)\\s+$number\\s+(?:Td|Tm)\\s*'
    '(?:\\[\\s*$literal\\s*\\]\\s*TJ|$literal\\s*Tj)\\b',
  ).allMatches(stream);
  expect(matches, hasLength(1), reason: 'Expected one positioned $word');
  return double.parse(matches.single.group(1)!);
}
