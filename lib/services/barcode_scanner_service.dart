import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../ui/screens/barcode_scanner_screen.dart';

typedef BarcodeScanLauncher = Future<String?> Function(
  BuildContext context, {
  String title,
});

Future<String?> openDefaultBarcodeScanner(
  BuildContext context, {
  String title = 'Pindai Barcode / QR Obat',
}) {
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    // Pemindai kamera hanya tersedia di Android; desktop tetap memakai
    // input manual dari layar Kasir atau form Obat.
    return Future<String?>.value(null);
  }
  return Navigator.of(context).push<String>(
    MaterialPageRoute<String>(
      builder: (_) => BarcodeScannerScreen(title: title),
    ),
  );
}
