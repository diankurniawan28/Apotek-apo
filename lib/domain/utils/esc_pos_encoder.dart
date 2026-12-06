import 'dart:convert';
import 'dart:typed_data';

import '../models/pengaturan_apotek.dart';
import '../models/transaksi.dart';
import 'receipt_formatter.dart';

class EscPosEncoder {
  static const List<int> _cmdInit = <int>[0x1B, 0x40];
  static const List<int> _cmdCharsetUsa = <int>[0x1B, 0x74, 0x00];
  static const List<int> _cmdAlignLeft = <int>[0x1B, 0x61, 0x00];
  static const List<int> _cmdAlignCenter = <int>[0x1B, 0x61, 0x01];
  static const List<int> _cmdBoldOn = <int>[0x1B, 0x45, 0x01];
  static const List<int> _cmdBoldOff = <int>[0x1B, 0x45, 0x00];
  static const List<int> _cmdDoubleHeightOn = <int>[0x1D, 0x21, 0x01];
  static const List<int> _cmdNormalSize = <int>[0x1D, 0x21, 0x00];
  static const List<int> _cmdPartialCut = <int>[0x1D, 0x56, 0x42, 0x00];

  static Uint8List encodeReceipt({
    required TransaksiDetail detail,
    required PengaturanApotek pengaturan,
  }) {
    final lines = formatReceiptLines(detail: detail, pengaturan: pengaturan);
    final builder = BytesBuilder(copy: false);
    builder.add(_cmdInit);
    builder.add(_cmdCharsetUsa);

    if (lines.isNotEmpty) {
      builder.add(_cmdAlignCenter);
      builder.add(_cmdBoldOn);
      builder.add(_cmdDoubleHeightOn);
      builder.add(ascii.encode('${lines.first.trim()}\n'));
      builder.add(_cmdNormalSize);
      builder.add(_cmdBoldOff);
      builder.add(_cmdAlignLeft);
    }

    for (var i = 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('TOTAL BAYAR') ||
          line.contains('*** TRANSAKSI DIBATALKAN ***')) {
        builder.add(_cmdBoldOn);
        builder.add(ascii.encode('$line\n'));
        builder.add(_cmdBoldOff);
      } else {
        builder.add(ascii.encode('$line\n'));
      }
    }

    builder.add(<int>[0x0A, 0x0A, 0x0A, 0x0A]);
    builder.add(_cmdPartialCut);
    return builder.toBytes();
  }

  static Uint8List encodeTestPrint(PengaturanApotek pengaturan) {
    final width = pengaturan.lebarKarakterStruk;
    final sep = '=' * width;
    final lines = <String>[
      sanitizeReceiptAscii(pengaturan.namaApotek),
      if ((pengaturan.nomorSia ?? '').trim().isNotEmpty)
        'SIA: ${sanitizeReceiptAscii(pengaturan.nomorSia!.trim())}',
      sep,
      'TES CETAK PRINTER THERMAL',
      'Lebar kertas: ${pengaturan.lebarKertasMm} mm ($width kolom)',
      'Printer: ${sanitizeReceiptAscii(pengaturan.printerNama ?? '-')}',
      sep,
      'Koneksi ESC/POS Bluetooth OK',
    ];

    final builder = BytesBuilder(copy: false);
    builder.add(_cmdInit);
    builder.add(_cmdCharsetUsa);
    builder.add(_cmdAlignCenter);
    builder.add(_cmdBoldOn);
    builder.add(_cmdDoubleHeightOn);
    builder.add(ascii.encode('${lines.first}\n'));
    builder.add(_cmdNormalSize);
    builder.add(_cmdBoldOff);
    for (var i = 1; i < lines.length; i++) {
      builder.add(ascii.encode('${lines[i]}\n'));
    }
    builder.add(_cmdAlignLeft);
    builder.add(<int>[0x0A, 0x0A, 0x0A, 0x0A]);
    builder.add(_cmdPartialCut);
    return builder.toBytes();
  }
}
