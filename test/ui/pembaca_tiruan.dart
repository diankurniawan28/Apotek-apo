import 'dart:typed_data';
import 'package:apotek_app/services/privasi_foto.dart';
import 'package:flutter_test/flutter_test.dart';

void tiruPembaca(WidgetTester tester, {Object? Function(Uint8List)? baca}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanalPrivasi, (call) async {
    if (baca != null) return baca(call.arguments as Uint8List);
    return [{'teks': 'Produk sintetis', 'nilai': 0.99}];
  });
}
