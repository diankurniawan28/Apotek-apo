import '../domain/enums/kasir_enums.dart';
import '../domain/models/pengaturan_apotek.dart';
import '../domain/models/transaksi.dart';
import '../domain/utils/rupiah.dart';
import '../domain/utils/tanggal_ed_parser.dart';
import 'document_printer_service.dart';

class ReceiptPdfLayout {
  const ReceiptPdfLayout();

  int estimateNota80mmHeightMm(List<DocumentPrintLine> lines) {
    var estimatedRows = 0;
    for (final line in lines) {
      if (line.divider) {
        estimatedRows += 1;
        continue;
      }
      final parts = line.text.split('\n');
      for (final part in parts) {
        final len = part.length;
        estimatedRows += len <= 36 ? 1 : ((len - 1) ~/ 36) + 1;
      }
    }
    final heightMm = (estimatedRows * 5) + 32;
    if (heightMm < 120) return 120;
    if (heightMm > 1200) return 1200;
    return heightMm;
  }

  List<DocumentPrintLine> nota80mm({
    required TransaksiDetail detail,
    required PengaturanApotek pengaturan,
  }) {
    final trx = detail.transaksi;
    final lines = <DocumentPrintLine>[
      DocumentPrintLine(text: pengaturan.namaApotek, bold: true, sizeSp: 13, align: 'center'),
      if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: pengaturan.alamatApotek!.trim(), sizeSp: 9, align: 'center'),
      if ((pengaturan.teleponApotek ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Telp: ${pengaturan.teleponApotek!.trim()}', sizeSp: 9, align: 'center'),
      if ((pengaturan.nomorSia ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'SIA: ${pengaturan.nomorSia!.trim()}', sizeSp: 8, align: 'center'),
      if ((pengaturan.namaApoteker ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Apoteker: ${pengaturan.namaApoteker!.trim()}', sizeSp: 8, align: 'center'),
      if ((pengaturan.nomorSipa ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'SIPA: ${pengaturan.nomorSipa!.trim()}', sizeSp: 8, align: 'center'),
      const DocumentPrintLine(text: '', divider: true),
      DocumentPrintLine(text: 'Nota: ${trx.nomorNota}', sizeSp: 9),
      DocumentPrintLine(text: 'Waktu: ${trx.waktuTransaksi}', sizeSp: 9),
      DocumentPrintLine(text: 'Kasir: ${trx.namaKasir}', sizeSp: 9),
      if ((detail.infoFarmasi.namaPasien ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Pasien: ${detail.infoFarmasi.namaPasien!.trim()}', sizeSp: 9),
      ..._statusLines(detail),
      const DocumentPrintLine(text: '', divider: true),
    ];
    for (final itemDetail in detail.items) {
      final item = itemDetail.item;
      lines.add(DocumentPrintLine(
        text: '${item.namaObatSnapshot}${(item.kekuatanSnapshot ?? '').trim().isEmpty ? '' : ' ${item.kekuatanSnapshot!.trim()}'}',
        sizeSp: 9,
      ));
      final gross = item.qtyInput * item.hargaSatuan;
      lines.add(DocumentPrintLine(
        text: '${item.qtyInput} ${item.satuanNamaSnapshot} x ${formatRupiah(item.hargaSatuan, withPrefix: false)} = ${formatRupiah(gross, withPrefix: false)}',
        sizeSp: 9,
      ));
      if (item.diskonItem > 0) {
        lines.addAll(<DocumentPrintLine>[
          DocumentPrintLine(
            text: '  Diskon: -${formatRupiah(item.diskonItem, withPrefix: false)}',
            sizeSp: 9,
          ),
          DocumentPrintLine(
            text: '  Netto: ${formatRupiah(item.subtotalItem, withPrefix: false)}',
            sizeSp: 9,
          ),
        ]);
      }
      if (pengaturan.tampilkanBatchEdStruk) {
        for (final batch in itemDetail.batches) {
          lines.add(
            DocumentPrintLine(
              text: '  Batch ${batch.nomorBatchSnapshot} ED ${formatTanggalId(batch.tanggalEdSnapshot)} (${batch.qtyDasar})',
              sizeSp: 8,
            ),
          );
        }
      }
    }
    lines.addAll(_paymentLines(detail, pengaturan, compact: true));
    return lines;
  }

  List<DocumentPrintLine> a4({
    required TransaksiDetail detail,
    required PengaturanApotek pengaturan,
  }) {
    final trx = detail.transaksi;
    final lines = <DocumentPrintLine>[
      DocumentPrintLine(text: pengaturan.namaApotek, bold: true, sizeSp: 18, align: 'center'),
      if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: pengaturan.alamatApotek!.trim(), align: 'center'),
      if ((pengaturan.teleponApotek ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Telp: ${pengaturan.teleponApotek!.trim()}', align: 'center'),
      if ((pengaturan.nomorSia ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'SIA: ${pengaturan.nomorSia!.trim()}', align: 'center'),
      if ((pengaturan.namaApoteker ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Apoteker: ${pengaturan.namaApoteker!.trim()}', align: 'center'),
      if ((pengaturan.nomorSipa ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'SIPA: ${pengaturan.nomorSipa!.trim()}', align: 'center'),
      const DocumentPrintLine(text: '', divider: true),
      const DocumentPrintLine(text: 'NOTA PENJUALAN', bold: true, sizeSp: 16, align: 'center'),
      DocumentPrintLine(text: 'Nomor: ${trx.nomorNota}', bold: true),
      DocumentPrintLine(text: 'Waktu: ${trx.waktuTransaksi}'),
      DocumentPrintLine(text: 'Kasir: ${trx.namaKasir}'),
      if ((detail.infoFarmasi.namaPasien ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Pasien: ${detail.infoFarmasi.namaPasien!.trim()}'),
      ..._statusLines(detail),
      const DocumentPrintLine(text: '', divider: true),
      const DocumentPrintLine(text: 'RINCIAN ITEM', bold: true, sizeSp: 13),
    ];
    for (final itemDetail in detail.items) {
      final item = itemDetail.item;
      lines.add(DocumentPrintLine(
        text: '${item.namaObatSnapshot}${(item.kekuatanSnapshot ?? '').trim().isEmpty ? '' : ' ${item.kekuatanSnapshot!.trim()}'}',
        bold: true,
      ));
      final gross = item.qtyInput * item.hargaSatuan;
      lines.add(DocumentPrintLine(
        text: '${item.qtyInput} ${item.satuanNamaSnapshot} x ${formatRupiah(item.hargaSatuan)} = ${formatRupiah(gross)}',
      ));
      if (item.diskonItem > 0) {
        lines.addAll(<DocumentPrintLine>[
          DocumentPrintLine(text: 'Diskon item: -${formatRupiah(item.diskonItem)}'),
          DocumentPrintLine(text: 'Netto item: ${formatRupiah(item.subtotalItem)}'),
        ]);
      }
      if (pengaturan.tampilkanBatchEdStruk) {
        for (final batch in itemDetail.batches) {
          lines.add(
            DocumentPrintLine(
              text: 'Batch ${batch.nomorBatchSnapshot}, ED ${formatTanggalId(batch.tanggalEdSnapshot)}, qty ${batch.qtyDasar}',
            ),
          );
        }
      }
    }
    lines.addAll(_paymentLines(detail, pengaturan, compact: false));
    return lines;
  }

  List<DocumentPrintLine> _statusLines(TransaksiDetail detail) {
    final trx = detail.transaksi;
    if (trx.statusTransaksi == StatusTransaksi.dibatalkan) {
      return <DocumentPrintLine>[
        const DocumentPrintLine(text: '*** TRANSAKSI DIBATALKAN ***', bold: true, align: 'center'),
        if ((trx.alasanBatal ?? '').trim().isNotEmpty)
          DocumentPrintLine(text: 'Alasan: ${trx.alasanBatal!.trim()}'),
      ];
    }
    if (trx.statusTransaksi == StatusTransaksi.returSebagian ||
        trx.statusTransaksi == StatusTransaksi.returPenuh) {
      return <DocumentPrintLine>[
        DocumentPrintLine(text: '*** ${trx.statusTransaksi.label.toUpperCase()} ***', bold: true, align: 'center'),
      ];
    }
    return const <DocumentPrintLine>[];
  }

  List<DocumentPrintLine> _paymentLines(
    TransaksiDetail detail,
    PengaturanApotek pengaturan, {
    required bool compact,
  }) {
    final trx = detail.transaksi;
    final lines = <DocumentPrintLine>[
      const DocumentPrintLine(text: '', divider: true),
      DocumentPrintLine(text: 'Subtotal: ${formatRupiah(trx.subtotal)}'),
      if (trx.diskonNota > 0)
        DocumentPrintLine(text: 'Diskon Nota: -${formatRupiah(trx.diskonNota)}'),
      if (trx.pajakNominal > 0)
        DocumentPrintLine(text: 'PPN: ${formatRupiah(trx.pajakNominal)}'),
      if (trx.tuslahEmbalase > 0)
        DocumentPrintLine(
          text: 'Tuslah / Embalase: ${formatRupiah(trx.tuslahEmbalase)}',
        ),
      if (trx.pembulatanNominal != 0)
        DocumentPrintLine(
          text: 'Pembulatan: ${trx.pembulatanNominal > 0 ? '+' : '-'}${formatRupiah(trx.pembulatanNominal.abs())}',
        ),
      DocumentPrintLine(text: 'TOTAL BAYAR: ${formatRupiah(trx.totalBayar)}', bold: true, sizeSp: compact ? 10 : 15),
      DocumentPrintLine(text: 'Metode bayar: ${trx.metodeBayar.label}'),
      if (trx.metodeBayar == MetodeBayar.tempo) ...<DocumentPrintLine>[
        DocumentPrintLine(
          text: 'Status bayar: ${trx.statusBayarEfektif.label}',
          bold: true,
        ),
        if (trx.dibayarDpEfektif > 0)
          DocumentPrintLine(text: 'DP: ${formatRupiah(trx.dibayarDpEfektif)}'),
        DocumentPrintLine(
          text: 'Sisa piutang: ${formatRupiah(trx.sisaPiutangEfektif)}',
          bold: true,
        ),
        const DocumentPrintLine(
          text: 'Nota ini diterbitkan sebagai piutang pelanggan.',
          sizeSp: 9,
        ),
      ],
      if (trx.metodeBayar == MetodeBayar.tunai && compact) ...<DocumentPrintLine>[
        DocumentPrintLine(text: 'Diterima: ${formatRupiah(trx.nominalDiterima)}'),
        DocumentPrintLine(text: 'Kembalian: ${formatRupiah(trx.kembalian)}'),
      ],
      if (trx.metodeBayar == MetodeBayar.tunai && !compact)
        DocumentPrintLine(
          text:
              'Diterima: ${formatRupiah(trx.nominalDiterima)}  |  Kembalian: ${formatRupiah(trx.kembalian)}',
        ),
      if ((trx.referensiPembayaran ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Ref: ${trx.referensiPembayaran!.trim()}'),
    ];
    if (detail.returList.isNotEmpty ||
        trx.statusTransaksi == StatusTransaksi.returSebagian ||
        trx.statusTransaksi == StatusTransaksi.returPenuh) {
      final totalRetur = detail.returList.fold<int>(
        0,
        (sum, retur) => sum + retur.retur.totalNilaiRetur,
      );
      final nettoSetelahRetur = trx.totalBayar > totalRetur
          ? trx.totalBayar - totalRetur
          : 0;
      lines.addAll(<DocumentPrintLine>[
        const DocumentPrintLine(text: '', divider: true),
        DocumentPrintLine(text: 'Total Retur / Refund: -${formatRupiah(totalRetur)}'),
        DocumentPrintLine(text: 'Netto Setelah Retur: ${formatRupiah(nettoSetelahRetur)}', bold: true),
      ]);
    }
    lines.addAll(<DocumentPrintLine>[
      const DocumentPrintLine(text: '', divider: true),
      DocumentPrintLine(text: pengaturan.footerStruk, align: 'center'),
    ]);
    return lines;
  }
}
