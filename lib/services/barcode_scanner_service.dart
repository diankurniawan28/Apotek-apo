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
  if (!Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST')) {
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Masukkan kode barcode'),
        content: TextField(
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Barcode / SKU / string GS1',
            helperText: 'Ketik atau pindai dengan pemindai USB, lalu tekan Enter.',
            helperMaxLines: 2,
          ),
          onSubmitted: (value) {
            final code = value.trim();
            if (code.isNotEmpty) Navigator.of(context).pop(code);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
        ],
      ),
    );
  }
  return Navigator.of(context).push<String>(
    MaterialPageRoute<String>(
      builder: (_) => BarcodeScannerScreen(title: title),
    ),
  );
}
