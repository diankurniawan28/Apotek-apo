import '../enums/kasir_enums.dart';
import '../models/keuangan.dart';
import '../models/pengaturan_apotek.dart';
import '../models/transaksi.dart';
import 'rupiah.dart';
import 'tanggal_ed_parser.dart';

String sanitizeReceiptAscii(String input) {
  return input
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[\u00B5\u03BC][gG]\b'), 'mcg')
      .replaceAll('\u00B5', 'u')
      .replaceAll('\u03BC', 'u')
      .replaceAll('\u00BD', '1/2')
      .replaceAll('\u00BC', '1/4')
      .replaceAll('\u00BE', '3/4')
      .replaceAll('\u00B1', '+/-')
      .replaceAll('\u00D7', 'x')
      .replaceAllMapped(RegExp(r'\s*\u00B0\s*([CF])'), (m) => ' ${m.group(1)}')
      .replaceAll('\u00B0', ' deg')
      .replaceAll('\u2014', '-')
      .replaceAll('\u2013', '-')
      .replaceAll(RegExp(r'[^\x0A\x20-\x7E]'), '');
}

List<String> wrapReceiptLine(String text, int width) {
  final effectiveWidth = width < 1 ? 1 : width;
  final cleanAll = sanitizeReceiptAscii(text);
  if (cleanAll.trim().isEmpty) return const <String>[];
  final result = <String>[];
  for (final rawSegment in cleanAll.split('\n')) {
    final clean = rawSegment.trim();
    if (clean.isEmpty) continue;
    if (clean.length <= effectiveWidth) {
      result.add(clean);
      continue;
    }
    final words = clean.split(RegExp(r'\s+'));
    var current = StringBuffer();
    for (final word in words) {
      if (word.length > effectiveWidth) {
        if (current.isNotEmpty) {
          result.add(current.toString());
          current = StringBuffer();
        }
        for (var i = 0; i < word.length; i += effectiveWidth) {
          final end = (i + effectiveWidth > word.length)
              ? word.length
              : i + effectiveWidth;
          result.add(word.substring(i, end));
        }
        continue;
      }
      if (current.isEmpty) {
        current.write(word);
      } else if (current.length + 1 + word.length <= effectiveWidth) {
        current.write(' $word');
      } else {
        result.add(current.toString());
        current = StringBuffer(word);
      }
    }
    if (current.isNotEmpty) {
      result.add(current.toString());
    }
  }
  return result;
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
  String centerLine(String text) {
    final clean = sanitizeReceiptAscii(text).trim();
    if (clean.length >= width) return clean;
    final pad = (width - clean.length) ~/ 2;
    return '${' ' * pad}$clean';
  }

  List<String> wrapLine(String text) => wrapReceiptLine(text, width);

  List<String> wrapIndented(String text, String indent) {
    final safeIndent = indent.length < width ? indent : '';
    final innerWidth = width - safeIndent.length;
    final wrapped = wrapReceiptLine(text, innerWidth);
    if (wrapped.isEmpty) return const <String>[];
    return wrapped.map((line) => '$safeIndent$line').toList();
  }

  List<String> centerWrapped(String text) =>
      wrapLine(text).map(centerLine).toList();

  List<String> lr(String left, String right) {
    final sanitizedLeft = sanitizeReceiptAscii(left);
    final leadingMatch = RegExp(r'^(\s*)').firstMatch(sanitizedLeft);
    final indent = leadingMatch?.group(1) ?? '';
    final trimmedLeft = sanitizedLeft.trim();
    final l = '$indent$trimmedLeft';
    final r = sanitizeReceiptAscii(right).trim();

    if (l.length + r.length + 1 <= width) {
      return <String>['$l${' ' * (width - l.length - r.length)}$r'];
    }

    final wrappedLeft = wrapIndented(trimmedLeft, indent);
    if (wrappedLeft.isEmpty) {
      return <String>[r.length >= width ? r : r.padLeft(width)];
    }

    final lastLeft = wrappedLeft.last;
    if (lastLeft.length + r.length + 1 <= width) {
      final paddedLast =
          '$lastLeft${' ' * (width - lastLeft.length - r.length)}$r';
      return <String>[
        ...wrappedLeft.sublist(0, wrappedLeft.length - 1),
        paddedLast,
      ];
    }
    return <String>[
      ...wrappedLeft,
      r.length >= width ? r : r.padLeft(width),
    ];
  }

  // Header profil apotek
  lines.addAll(centerWrapped(pengaturan.namaApotek));
  if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped(pengaturan.alamatApotek!));
  }
  if ((pengaturan.teleponApotek ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped('Telp: ${pengaturan.teleponApotek!.trim()}'));
  }
  if ((pengaturan.nomorSia ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped('SIA: ${pengaturan.nomorSia!.trim()}'));
  }
  if ((pengaturan.namaApoteker ?? '').trim().isNotEmpty) {
    lines.addAll(
      centerWrapped('Apoteker: ${pengaturan.namaApoteker!.trim()}'),
    );
  }
  if ((pengaturan.nomorSipa ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped('SIPA: ${pengaturan.nomorSipa!.trim()}'));
  }
  lines.add(sep('='));

  // Banner pembatalan / status khusus
  if (trx.statusTransaksi == StatusTransaksi.dibatalkan) {
    lines.addAll(centerWrapped('*** TRANSAKSI DIBATALKAN ***'));
    if ((trx.alasanBatal ?? '').trim().isNotEmpty) {
      lines.addAll(wrapLine('Alasan: ${trx.alasanBatal!.trim()}'));
    }
    lines.add(sep());
  } else if (trx.statusTransaksi == StatusTransaksi.returSebagian ||
      trx.statusTransaksi == StatusTransaksi.returPenuh) {
    lines.addAll(
      centerWrapped('*** ${trx.statusTransaksi.label.toUpperCase()} ***'),
    );
    lines.add(sep());
  }

  // Metadata transaksi & info farmasi ringkas
  lines.addAll(lr('Nota', trx.nomorNota));
  lines.addAll(lr('Waktu', trx.waktuTransaksi));
  lines.addAll(lr('Kasir', trx.namaKasir));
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
      if (itemDetail.isRacikan) 'Racikan',
      item.namaObatSnapshot,
      if ((item.kekuatanSnapshot ?? '').trim().isNotEmpty)
        item.kekuatanSnapshot!.trim(),
    ].join(' ');
    lines.addAll(wrapLine(header));

    final qtyPrice =
        '${item.qtyInput} ${item.satuanNamaSnapshot} x ${formatRupiah(item.hargaSatuan, withPrefix: false)}';
    final gross = item.qtyInput * item.hargaSatuan;
    lines.addAll(lr('  $qtyPrice', formatRupiah(gross, withPrefix: false)));

    if (item.diskonItem > 0) {
      lines.addAll(
        lr(
          '  Diskon item',
          '-${formatRupiah(item.diskonItem, withPrefix: false)}',
        ),
      );
      lines.addAll(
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
          wrapIndented(
            'Batch ${b.nomorBatchSnapshot} ED $edShort (${b.qtyDasar})',
            '  ',
          ),
        );
      }
    }
  }
  lines.add(sep());

  // Ringkasan pembayaran
  lines.addAll(lr('Subtotal', formatRupiah(trx.subtotal)));
  if (trx.diskonNota > 0) {
    lines.addAll(lr('Diskon Nota', '-${formatRupiah(trx.diskonNota)}'));
  }
  if (trx.pajakNominal > 0) {
    lines.addAll(lr('PPN', formatRupiah(trx.pajakNominal)));
  }
  if (trx.tuslahEmbalase > 0) {
    lines.addAll(lr('Tuslah/Embalase', formatRupiah(trx.tuslahEmbalase)));
  }
  if (trx.pembulatanNominal != 0) {
    final sign = trx.pembulatanNominal > 0 ? '+' : '-';
    lines.addAll(
      lr(
        'Pembulatan',
        '$sign${formatRupiah(trx.pembulatanNominal.abs())}',
      ),
    );
  }
  lines.addAll(lr('TOTAL BAYAR', formatRupiah(trx.totalBayar)));
  if (trx.metodeBayar == MetodeBayar.tempo) {
    // Tempo bukan uang diterima: nota menandai status piutang dan sisanya.
    lines.addAll(lr('Status bayar', trx.statusBayarEfektif.label));
    if (trx.dibayarDpEfektif > 0) {
      lines.addAll(lr('DP', formatRupiah(trx.dibayarDpEfektif)));
    }
    lines.addAll(lr('Sisa piutang', formatRupiah(trx.sisaPiutangEfektif)));
    lines.addAll(
      wrapLine('Nota ini diterbitkan sebagai piutang pelanggan.'),
    );
  } else {
    lines.addAll(
      lr('Bayar (${trx.metodeBayar.label})', formatRupiah(trx.nominalDiterima)),
    );
    if (trx.metodeBayar == MetodeBayar.tunai) {
      lines.addAll(lr('Kembalian', formatRupiah(trx.kembalian)));
    } else if ((trx.referensiPembayaran ?? '').trim().isNotEmpty) {
      lines.addAll(wrapLine('Ref: ${trx.referensiPembayaran!.trim()}'));
    }
  }

  if (detail.returList.isNotEmpty ||
      trx.statusTransaksi == StatusTransaksi.returSebagian ||
      trx.statusTransaksi == StatusTransaksi.returPenuh) {
    final totalRetur = detail.returList.fold<int>(
      0,
      (sum, r) => sum + r.retur.totalNilaiRetur,
    );
    final nettoSetelahRetur =
        trx.totalBayar > totalRetur ? trx.totalBayar - totalRetur : 0;
    lines.add(sep());
    lines.addAll(
      lr('Total Retur / Refund', '-${formatRupiah(totalRetur)}'),
    );
    lines.addAll(
      lr('Netto Setelah Retur', formatRupiah(nettoSetelahRetur)),
    );
  }
  lines.add(sep());

  // Footer
  lines.addAll(centerWrapped(pengaturan.footerStruk));

  return lines;
}

String formatReceiptText({
  required TransaksiDetail detail,
  required PengaturanApotek pengaturan,
}) {
  return formatReceiptLines(detail: detail, pengaturan: pengaturan).join('\n');
}

/// Kuitansi pelunasan piutang: bukti terima uang saat pembayaran/cicilan,
/// terpisah dari nota penjualan Tempo yang diterbitkan saat penyerahan.
List<String> formatKuitansiPiutangLines({
  required PiutangDetail detail,
  required PiutangPembayaran pembayaran,
  required PengaturanApotek pengaturan,
}) {
  final width = pengaturan.lebarKarakterStruk;
  final piutang = detail.piutang;
  final lines = <String>[];

  String sep([String ch = '-']) => ch * width;
  String centerLine(String text) {
    final clean = sanitizeReceiptAscii(text).trim();
    if (clean.length >= width) return clean;
    final pad = (width - clean.length) ~/ 2;
    return '${' ' * pad}$clean';
  }

  List<String> wrapLine(String text) => wrapReceiptLine(text, width);
  List<String> centerWrapped(String text) =>
      wrapLine(text).map(centerLine).toList();
  List<String> lr(String left, String right) {
    final l = sanitizeReceiptAscii(left).trim();
    final r = sanitizeReceiptAscii(right).trim();
    if (l.length + r.length + 1 <= width) {
      return <String>['$l${' ' * (width - l.length - r.length)}$r'];
    }
    return <String>[l, r.length >= width ? r : r.padLeft(width)];
  }

  lines.addAll(centerWrapped(pengaturan.namaApotek));
  if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped(pengaturan.alamatApotek!));
  }
  if ((pengaturan.teleponApotek ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped('Telp: ${pengaturan.teleponApotek!.trim()}'));
  }
  if ((pengaturan.nomorSia ?? '').trim().isNotEmpty) {
    lines.addAll(centerWrapped('SIA: ${pengaturan.nomorSia!.trim()}'));
  }
  lines.add(sep('='));
  lines.addAll(centerWrapped('KUITANSI PELUNASAN PIUTANG'));
  lines.add(sep('='));

  lines.addAll(lr('Nomor piutang', piutang.nomorPiutang));
  lines.addAll(lr('Nota penjualan', detail.nomorNota));
  lines.addAll(lr('Tanggal bayar', pembayaran.tanggal));
  lines.addAll(wrapLine('Debitur: ${piutang.namaDebitur.trim()}'));
  final diterimaOleh = pembayaran.diterimaOleh;
  if (diterimaOleh != null) {
    lines.addAll(lr('Diterima oleh', diterimaOleh.label));
  }
  lines.add(sep());

  lines.addAll(lr('Jumlah', formatRupiah(pembayaran.nominal)));
  lines.addAll(lr('Metode', pembayaran.metode.label));
  if ((pembayaran.nomorReferensi ?? '').trim().isNotEmpty) {
    lines.addAll(lr('Referensi', pembayaran.nomorReferensi!.trim()));
  }
  lines.addAll(lr('Total dibayar', formatRupiah(detail.totalDibayar)));
  lines.addAll(lr('Sisa piutang', formatRupiah(piutang.sisaPiutang)));
  lines.addAll(lr('Status piutang', piutang.status.label));
  lines.add(sep());

  lines.addAll(centerWrapped(pengaturan.footerStruk));
  return lines;
}

