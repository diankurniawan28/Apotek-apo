import 'dart:convert';
import 'dart:typed_data';

import '../models/keuangan.dart';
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
    final nameLinesCount = wrapReceiptLine(
      pengaturan.namaApotek,
      pengaturan.lebarKarakterStruk,
    ).length.clamp(0, lines.length);
    final builder = BytesBuilder(copy: false);
    builder.add(_cmdInit);
    builder.add(_cmdCharsetUsa);

    if (nameLinesCount > 0) {
      builder.add(_cmdAlignCenter);
      builder.add(_cmdBoldOn);
      builder.add(_cmdDoubleHeightOn);
      for (var i = 0; i < nameLinesCount; i++) {
        builder.add(ascii.encode('${lines[i].trim()}\n'));
      }
      builder.add(_cmdNormalSize);
      builder.add(_cmdBoldOff);
      builder.add(_cmdAlignLeft);
    }

    for (var i = nameLinesCount; i < lines.length; i++) {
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
    if (pengaturan.autoCutThermal) {
      builder.add(_cmdPartialCut);
    }
    return builder.toBytes();
  }

  /// Kuitansi pelunasan piutang (struk thermal). Kepala apotek ditebalkan
  /// seperti struk penjualan, sisanya dicetak biasa.
  static Uint8List encodeKuitansiPiutang({
    required PiutangDetail detail,
    required PiutangPembayaran pembayaran,
    required PengaturanApotek pengaturan,
  }) {
    final lines = formatKuitansiPiutangLines(
      detail: detail,
      pembayaran: pembayaran,
      pengaturan: pengaturan,
    );
    final nameLinesCount = wrapReceiptLine(
      pengaturan.namaApotek,
      pengaturan.lebarKarakterStruk,
    ).length.clamp(0, lines.length);
    final builder = BytesBuilder(copy: false);
    builder.add(_cmdInit);
    builder.add(_cmdCharsetUsa);

    if (nameLinesCount > 0) {
      builder.add(_cmdAlignCenter);
      builder.add(_cmdBoldOn);
      builder.add(_cmdDoubleHeightOn);
      for (var i = 0; i < nameLinesCount; i++) {
        builder.add(ascii.encode('${lines[i].trim()}\n'));
      }
      builder.add(_cmdNormalSize);
      builder.add(_cmdBoldOff);
      builder.add(_cmdAlignLeft);
    }

    for (var i = nameLinesCount; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('Jumlah') ||
          line.contains('KUITANSI PELUNASAN PIUTANG')) {
        builder.add(_cmdBoldOn);
        builder.add(ascii.encode('$line\n'));
        builder.add(_cmdBoldOff);
      } else {
        builder.add(ascii.encode('$line\n'));
      }
    }

    builder.add(<int>[0x0A, 0x0A, 0x0A, 0x0A]);
    if (pengaturan.autoCutThermal) {
      builder.add(_cmdPartialCut);
    }
    return builder.toBytes();
  }

  static Uint8List encodeTestPrint(PengaturanApotek pengaturan) {
    final width = pengaturan.lebarKarakterStruk;
    final sep = '=' * width;
    final wrappedName = wrapReceiptLine(pengaturan.namaApotek, width);
    final nameLines = wrappedName.isEmpty
        ? const <String>['Apotek Pribadi']
        : wrappedName;
    final bodyLines = <String>[
      if ((pengaturan.nomorSia ?? '').trim().isNotEmpty)
        ...wrapReceiptLine('SIA: ${pengaturan.nomorSia!.trim()}', width),
      sep,
      ...wrapReceiptLine('TES CETAK PRINTER THERMAL', width),
      ...wrapReceiptLine(
        'Lebar kertas: ${pengaturan.lebarKertasMm} mm ($width kolom)',
        width,
      ),
      ...wrapReceiptLine(
        'Printer: ${pengaturan.printerNama ?? '-'}',
        width,
      ),
      sep,
      ...wrapReceiptLine('Koneksi ESC/POS Bluetooth OK', width),
    ];

    final builder = BytesBuilder(copy: false);
    builder.add(_cmdInit);
    builder.add(_cmdCharsetUsa);
    builder.add(_cmdAlignCenter);
    builder.add(_cmdBoldOn);
    builder.add(_cmdDoubleHeightOn);
    for (final line in nameLines) {
      builder.add(ascii.encode('$line\n'));
    }
    builder.add(_cmdNormalSize);
    builder.add(_cmdBoldOff);
    for (final line in bodyLines) {
      builder.add(ascii.encode('$line\n'));
    }
    builder.add(_cmdAlignLeft);
    builder.add(<int>[0x0A, 0x0A, 0x0A, 0x0A]);
    if (pengaturan.autoCutThermal) {
      builder.add(_cmdPartialCut);
    }
    return builder.toBytes();
  }
}
