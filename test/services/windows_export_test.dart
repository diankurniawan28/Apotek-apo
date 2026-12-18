import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../lib/services/windows_document_printer_service.dart';
import '../lib/services/windows_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WindowsExports', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek-windows-export');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('menyimpan CSV UTF-8 ke folder Ekspor profil', () async {
      final exports = WindowsExports(
        directory: Directory('${tempDir.path}${Platform.pathSeparator}Ekspor'),
      );
      final saved = await exports.save(
        'register-npp',
        'csv',
        'kode;nama\nOBAT001;Paracetamol\n'.codeUnits,
      );
      final file = File(saved);
      expect(await file.exists(), isTrue);
      expect(saved, contains('Ekspor'));
      expect(saved, endsWith('.csv'));
      expect(await file.readAsString(), 'kode;nama\nOBAT001;Paracetamol\n');
    });

    test('membersihkan karakter terlarang Windows pada nama berkas', () async {
      final exports = WindowsExports(directory: tempDir);
      final saved = await exports.save(
        'laporan: a<b>|c?',
        'csv',
        'x'.codeUnits,
      );
      expect(File(saved).existsSync(), isTrue);
      expect(saved, isNot(contains(':')));
      expect(saved, isNot(contains('<')));
    });
  });

  group('WindowsDocumentPrinterService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('apotek-windows-pdf');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('menyimpan PDF valid dan mengembalikan lokasi berkas', () async {
      final service = WindowsDocumentPrinterService(
        exports: WindowsExports(directory: tempDir),
      );
      final status = await service.printDocument(
        jobName: 'Nota Uji',
        pageWidthMm: 80,
        pageHeightMm: 120,
        lines: const <DocumentPrintLine>[
          DocumentPrintLine(text: 'Apotek Pribadi', bold: true),
          DocumentPrintLine.divider(),
          DocumentPrintLine(text: 'Paracetamol 1x5000'),
        ],
      );
      expect(status, startsWith('disimpan: '));
      final path = status.substring('disimpan: '.length);
      final file = File(path);
      expect(await file.exists(), isTrue);
      final bytes = await file.readAsBytes();
      expect(bytes.length, greaterThan(500));
      expect(bytes.sublist(0, 5), '%PDF-'.codeUnits);
      final doc = pw.Document();
      // PDF yang valid dapat dimuat ulang tanpa exception.
      doc.load(await file.readAsBytes());
      expect(doc.info.title, isNotNull);
    });

    test('menolak argumen tidak lengkap seperti di Android', () async {
      final service = WindowsDocumentPrinterService(
        exports: WindowsExports(directory: tempDir),
      );
      await expectLater(
        service.printDocument(
          jobName: ' ',
          pageWidthMm: 80,
          pageHeightMm: 120,
          lines: const <DocumentPrintLine>[DocumentPrintLine(text: 'x')],
        ),
        throwsA(isA<DocumentPrinterException>()),
      );
    });
  });

  test('PdfPageFormat mm konsisten dengan ukuran halaman dokumen', () {
    expect(PdfPageFormat.a4.width, closeTo(210 * PdfPageFormat.mm, 0.01));
  });
}
