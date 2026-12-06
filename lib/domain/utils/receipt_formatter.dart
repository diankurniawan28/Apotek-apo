import '../enums/kasir_enums.dart';
import '../models/pengaturan_apotek.dart';
import '../models/transaksi.dart';
import 'rupiah.dart';
import 'tanggal_ed_parser.dart';

String sanitizeReceiptAscii(String input) {
  return input
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u2014', '-')
      .replaceAll('\u2013', '-')
      .replaceAll('\u00B0', ' ')
      .replaceAll(RegExp(r'[^\x0A\x20-\x7E]'), '');
}

List<String> formatReceiptLines({
  required TransaksiDetail detail,
  required PengaturanApotek pengaturan,
}) {
  final width = pengaturan.lebarKarakterStruk;
  final lines = <String>[];
  final trx = detail.transaksi;
  final info = detail.infoFarmasi;

  String sep([String ch = '-']) => ch * width;
  String center(String text) {
    final clean = sanitizeReceiptAscii(text).trim();
    if (clean.length >= width) return clean.substring(0, width);
    final pad = (width - clean.length) ~/ 2;
    return '${' ' * pad}$clean';
  }

  List<String> wrapLine(String text) {
    final clean = sanitizeReceiptAscii(text).trim();
    if (clean.isEmpty) return const <String>[];
    if (clean.length <= width) return <String>[clean];
    final result = <String>[];
    final words = clean.split(RegExp(r'\s+'));
    var current = StringBuffer();
    for (final word in words) {
      if (word.length > width) {
        if (current.isNotEmpty) {
          result.add(current.toString());
          current = StringBuffer();
        }
        for (var i = 0; i < word.length; i += width) {
          final end = (i + width > word.length) ? word.length : i + width;
          result.add(word.substring(i, end));
        }
        continue;
      }
      if (current.isEmpty) {
        current.write(word);
      } else if (current.length + 1 + word.length <= width) {
        current.write(' $word');
      } else {
        result.add(current.toString());
        current = StringBuffer(word);
      }
    }
    if (current.isNotEmpty) {
      result.add(current.toString());
    }
    return result;
  }

  String lr(String left, String right) {
    final l = sanitizeReceiptAscii(left).trim();
    final r = sanitizeReceiptAscii(right).trim();
    if (l.length + r.length + 1 <= width) {
      return '$l${' ' * (width - l.length - r.length)}$r';
    }
    final maxLeft = width - r.length - 1;
    if (maxLeft <= 0) {
      return '${l.substring(0, width > l.length ? l.length : width)}\n${r.padLeft(width)}';
    }
    return '${l.substring(0, maxLeft)} $r';
  }

  // Header profil apotek
  lines.addAll(wrapLine(pengaturan.namaApotek).map(center));
  if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty) {
    for (final rawLine in pengaturan.alamatApotek!.split('\n')) {
      lines.addAll(wrapLine(rawLine).map(center));
    }
  }
  if ((pengaturan.teleponApotek ?? '').trim().isNotEmpty) {
    lines.add(center('Telp: ${pengaturan.teleponApotek!.trim()}'));
  }
  if ((pengaturan.nomorSia ?? '').trim().isNotEmpty) {
    lines.addAll(wrapLine('SIA: ${pengaturan.nomorSia!.trim()}').map(center));
  }
  if ((pengaturan.namaApoteker ?? '').trim().isNotEmpty) {
    lines.addAll(
      wrapLine('Apoteker: ${pengaturan.namaApoteker!.trim()}').map(center),
    );
  }
  if ((pengaturan.nomorSipa ?? '').trim().isNotEmpty) {
    lines.addAll(wrapLine('SIPA: ${pengaturan.nomorSipa!.trim()}').map(center));
  }
  lines.add(sep('='));

  // Banner pembatalan / status khusus
  if (trx.statusTransaksi == StatusTransaksi.dibatalkan) {
    lines.add(center('*** TRANSAKSI DIBATALKAN ***'));
    if ((trx.alasanBatal ?? '').trim().isNotEmpty) {
      lines.addAll(wrapLine('Alasan: ${trx.alasanBatal!.trim()}'));
    }
    lines.add(sep());
  } else if (trx.statusTransaksi == StatusTransaksi.returSebagian ||
      trx.statusTransaksi == StatusTransaksi.returPenuh) {
    lines.add(center('*** ${trx.statusTransaksi.label.toUpperCase()} ***'));
    lines.add(sep());
  }

  // Metadata transaksi & info farmasi ringkas
  lines.add(lr('Nota', trx.nomorNota));
  lines.add(lr('Waktu', trx.waktuTransaksi));
  lines.add(lr('Kasir', trx.namaKasir));
  if ((info.namaPasien ?? '').trim().isNotEmpty) {
    lines.addAll(wrapLine('Pasien: ${info.namaPasien!.trim()}'));
  }
  if ((info.noResep ?? '').trim().isNotEmpty ||
      (info.namaDokter ?? '').trim().isNotEmpty) {
    final resepPart = (info.noResep ?? '').trim();
    final dokterPart = (info.namaDokter ?? '').trim();
    if (resepPart.isNotEmpty) {
      lines.addAll(wrapLine('No. Resep: $resepPart'));
    }
    if (dokterPart.isNotEmpty) {
      lines.addAll(wrapLine('Dokter: $dokterPart'));
    }
  }
  lines.add(sep());

  // Daftar item
  for (final itemDetail in detail.items) {
    final item = itemDetail.item;
    final header = <String>[
      item.namaObatSnapshot,
      if ((item.kekuatanSnapshot ?? '').trim().isNotEmpty)
        item.kekuatanSnapshot!.trim(),
    ].join(' ');
    lines.addAll(wrapLine(header));

    final qtyPrice =
        '${item.qtyInput} ${item.satuanNamaSnapshot} x ${formatRupiah(item.hargaSatuan, withPrefix: false)}';
    final gross = item.qtyInput * item.hargaSatuan;
    lines.add(lr('  $qtyPrice', formatRupiah(gross, withPrefix: false)));

    if (item.diskonItem > 0) {
      lines.add(
        lr(
          '  Diskon item',
          '-${formatRupiah(item.diskonItem, withPrefix: false)}',
        ),
      );
      lines.add(
        lr(
          '  Netto item',
          formatRupiah(item.subtotalItem, withPrefix: false),
        ),
      );
    }

    if (pengaturan.tampilkanBatchEdStruk && itemDetail.batches.isNotEmpty) {
      for (final b in itemDetail.batches) {
        final edShort = formatTanggalId(b.tanggalEdSnapshot);
        lines.addAll(
          wrapLine(
            '  Batch ${b.nomorBatchSnapshot} ED $edShort (${b.qtyDasar})',
          ),
        );
      }
    }
  }
  lines.add(sep());

  // Ringkasan pembayaran
  lines.add(lr('Subtotal', formatRupiah(trx.subtotal)));
  if (trx.diskonNota > 0) {
    lines.add(lr('Diskon Nota', '-${formatRupiah(trx.diskonNota)}'));
  }
  if (pengaturan.modePkp && trx.pajakNominal > 0) {
    lines.add(lr('PPN', formatRupiah(trx.pajakNominal)));
  }
  if (trx.pembulatanNominal != 0) {
    final sign = trx.pembulatanNominal > 0 ? '+' : '-';
    lines.add(
      lr(
        'Pembulatan',
        '$sign${formatRupiah(trx.pembulatanNominal.abs())}',
      ),
    );
  }
  lines.add(lr('TOTAL BAYAR', formatRupiah(trx.totalBayar)));
  lines.add(lr('Bayar (${trx.metodeBayar.label})', formatRupiah(trx.nominalDiterima)));
  if (trx.metodeBayar == MetodeBayar.tunai) {
    lines.add(lr('Kembalian', formatRupiah(trx.kembalian)));
  } else if ((trx.referensiPembayaran ?? '').trim().isNotEmpty) {
    lines.addAll(wrapLine('Ref: ${trx.referensiPembayaran!.trim()}'));
  }
  lines.add(sep());

  // Footer
  for (final rawLine in pengaturan.footerStruk.split('\n')) {
    final wrapped = wrapLine(rawLine);
    if (wrapped.isEmpty) continue;
    lines.addAll(wrapped.map(center));
  }

  return lines;
}

String formatReceiptText({
  required TransaksiDetail detail,
  required PengaturanApotek pengaturan,
}) {
  return formatReceiptLines(detail: detail, pengaturan: pengaturan).join('\n');
}
