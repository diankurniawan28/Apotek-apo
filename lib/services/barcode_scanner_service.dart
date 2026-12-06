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
  return Navigator.of(context).push<String>(
    MaterialPageRoute<String>(
      builder: (_) => BarcodeScannerScreen(title: title),
    ),
  );
}
