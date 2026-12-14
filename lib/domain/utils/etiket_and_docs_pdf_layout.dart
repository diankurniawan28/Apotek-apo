import 'dart:convert';
import 'dart:typed_data';

import '../../services/document_printer_service.dart';
import '../enums/fase4_enums.dart';
import '../models/pengaturan_apotek.dart';
import '../models/resep.dart';
import '../models/shift_kasir.dart';
import 'receipt_formatter.dart';
import 'rupiah.dart';

class EtiketAndDocsPdfLayout {
  static const List<int> _cmdInit = <int>[0x1B, 0x40];
  static const List<int> _cmdAlignLeft = <int>[0x1B, 0x61, 0x00];
  static const List<int> _cmdPartialCut = <int>[0x1D, 0x56, 0x42, 0x00];

  /// Menyusun baris teks etiket (untuk pratinjau UI, cetak PDF 80mm, & thermal Bluetooth).
  static List<DocumentPrintLine> etiketPdfLines({
    required EtiketData etiket,
    required PengaturanApotek pengaturan,
  }) {
    final lines = <DocumentPrintLine>[
      DocumentPrintLine(
        text: pengaturan.namaApotek.toUpperCase(),
        bold: true,
        sizeSp: 11,
        align: 'center',
      ),
      if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: pengaturan.alamatApotek!.trim(),
          sizeSp: 8,
          align: 'center',
        ),
      if ((pengaturan.namaApoteker ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text:
              'APJ: ${pengaturan.namaApoteker!.trim()}${(pengaturan.nomorSipa ?? '').trim().isNotEmpty ? ' | SIPA: ${pengaturan.nomorSipa!.trim()}' : ''}',
          sizeSp: 8,
          align: 'center',
        ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: etiket.warnaEtiket == WarnaEtiket.biru
            ? '[ETIKET BIRU - OBAT LUAR / SUNTIK]'
            : '[ETIKET PUTIH - OBAT DALAM]',
        bold: true,
        sizeSp: 9,
        align: 'center',
      ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: 'No. Resep : ${etiket.nomorResep}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Tgl Racik : ${etiket.tanggalRacik}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Pasien    : ${etiket.namaPasien}',
        bold: true,
        sizeSp: 10,
      ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: etiket.jumlahLabel != null && etiket.jumlahLabel!.trim().isNotEmpty
            ? '${etiket.namaSediaan} (${etiket.jumlahLabel!.trim()})'
            : etiket.namaSediaan,
        bold: true,
        sizeSp: 10,
      ),
      DocumentPrintLine(
        text: 'Aturan Pakai: ${etiket.aturanPakai}',
        bold: true,
        sizeSp: 10,
      ),
      if (etiket.kocokDahulu)
        const DocumentPrintLine(
          text: '*** KOCOK DAHULU SEBELUM DIPAKAI ***',
          bold: true,
          sizeSp: 9,
          align: 'center',
        ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: 'BUD: ${etiket.budTanggal} (${etiket.budHari} hari)',
        bold: true,
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Cara Simpan: ${etiket.caraSimpan}',
        sizeSp: 9,
      ),
      if (etiket.edukasiHabiskan)
        const DocumentPrintLine(
          text: 'Edukasi: Habiskan sesuai anjuran dokter.',
          sizeSp: 8,
        ),
      const DocumentPrintLine.divider(),
      const DocumentPrintLine(
        text: 'Semoga lekas sembuh.',
        sizeSp: 8,
        align: 'center',
      ),
    ];
    return lines;
  }

  /// Mengonversi etiket ke byte ESC/POS untuk printer thermal Bluetooth 58mm/80mm.
  static Uint8List encodeEtiketEscPos({
    required EtiketData etiket,
    required PengaturanApotek pengaturan,
  }) {
    final width = pengaturan.lebarKarakterStruk;
    final sep = '-' * width;
    final pdfLines = etiketPdfLines(etiket: etiket, pengaturan: pengaturan);
    final out = <int>[..._cmdInit, ..._cmdAlignLeft];
    for (final line in pdfLines) {
      if (line.divider) {
        out.addAll(ascii.encode('$sep\n'));
        continue;
      }
      for (final wrapped in wrapReceiptLine(line.text, width)) {
        out.addAll(ascii.encode('$wrapped\n'));
      }
    }
    out.addAll(ascii.encode('\n\n\n'));
    if (pengaturan.autoCutThermal) {
      out.addAll(_cmdPartialCut);
    }
    return Uint8List.fromList(out);
  }

  /// Menyusun Salinan Resep / Iter resmi (A4) yang ditandatangani Apoteker.
  static List<DocumentPrintLine> salinanResepA4Lines({
    required ResepDetail detail,
    required SalinanResep salinan,
    required PengaturanApotek pengaturan,
    required String namaApotekerPembuat,
    String? sipaApotekerPembuat,
  }) {
    final r = detail.resep;
    final lines = <DocumentPrintLine>[
      DocumentPrintLine(
        text: pengaturan.namaApotek.toUpperCase(),
        bold: true,
        sizeSp: 14,
        align: 'center',
      ),
      if ((pengaturan.alamatApotek ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: pengaturan.alamatApotek!.trim(),
          sizeSp: 10,
          align: 'center',
        ),
      DocumentPrintLine(
        text:
            'SIA: ${(pengaturan.nomorSia ?? '-').trim()} | Telp: ${(pengaturan.teleponApotek ?? '-').trim()}',
        sizeSp: 9,
        align: 'center',
      ),
      DocumentPrintLine(
        text:
            'Apoteker: $namaApotekerPembuat | SIPA: ${(sipaApotekerPembuat ?? pengaturan.nomorSipa ?? '-').trim()}',
        sizeSp: 9,
        align: 'center',
      ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: salinan.jenis == JenisSalinanResep.iter
            ? 'SALINAN RESEP (APOGRAPH) - ITER KE-${salinan.iterKe}/${r.jumlahIterDokter}'
            : 'SALINAN RESEP (APOGRAPH)',
        bold: true,
        sizeSp: 12,
        align: 'center',
      ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: 'No. Salinan : ${salinan.nomorSalinan}',
        bold: true,
        sizeSp: 10,
      ),
      DocumentPrintLine(
        text: 'Tgl Salinan : ${salinan.waktuDibuat}',
        sizeSp: 10,
      ),
      DocumentPrintLine(
        text: 'No. Resep   : ${r.nomorResep} (Tgl Resep: ${r.tanggalResep})',
        sizeSp: 10,
      ),
      DocumentPrintLine(
        text:
            'Dokter      : ${r.namaDokter}${(r.sipDokter ?? '').trim().isNotEmpty ? ' (SIP: ${r.sipDokter!.trim()})' : ''}',
        sizeSp: 10,
      ),
      DocumentPrintLine(
        text:
            'Pasien      : ${r.namaPasien}${r.usiaTahun != null ? ' (${r.usiaTahun} thn)' : ''}',
        sizeSp: 10,
      ),
      if ((r.alamatPasien ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: 'Alamat      : ${r.alamatPasien!.trim()}',
          sizeSp: 9,
        ),
      const DocumentPrintLine.divider(),
      const DocumentPrintLine(
        text: 'R/ Daftar Obat:',
        bold: true,
        sizeSp: 10,
      ),
    ];

    for (var i = 0; i < detail.items.length; i++) {
      final itemDetail = detail.items[i];
      final item = itemDetail.item;
      lines.add(
        DocumentPrintLine(
          text:
              '${i + 1}. ${itemDetail.namaObat} - ${item.qtyInput} ${itemDetail.namaSatuan}${item.isRacikan ? ' [Racikan]' : ''}',
          bold: true,
          sizeSp: 10,
        ),
      );
      final signa = item.signa ?? item.aturanPakai ?? '-';
      lines.add(
        DocumentPrintLine(
          text: '   S: $signa',
          sizeSp: 9,
        ),
      );
      if (itemDetail.racikan != null) {
        final rac = itemDetail.racikan!;
        lines.add(
          DocumentPrintLine(
            text:
                '   Racikan: ${rac.bentuk.label} ${rac.jumlahSediaan} ${rac.satuanSediaan} | BUD: ${rac.budTanggal}',
            sizeSp: 9,
          ),
        );
      }
      lines.add(
        DocumentPrintLine(
          text: '   Status Penyerahan: ${salinan.statusPenyerahan.dbValue}',
          bold: true,
          sizeSp: 9,
          align: 'right',
        ),
      );
    }

    if ((salinan.catatan ?? '').trim().isNotEmpty) {
      lines.add(const DocumentPrintLine.divider());
      lines.add(
        DocumentPrintLine(
          text: 'Catatan: ${salinan.catatan!.trim()}',
          sizeSp: 9,
        ),
      );
    }

    lines.addAll(<DocumentPrintLine>[
      const DocumentPrintLine.divider(),
      const DocumentPrintLine(
        text: 'PCC (Pro Copy Conform) - Sesuai Resep Asli',
        bold: true,
        sizeSp: 9,
        align: 'right',
      ),
      DocumentPrintLine(
        text: 'Apoteker Penanggung Jawab: $namaApotekerPembuat',
        sizeSp: 9,
        align: 'right',
      ),
      DocumentPrintLine(
        text: 'SIPA: ${(sipaApotekerPembuat ?? pengaturan.nomorSipa ?? '-').trim()}',
        sizeSp: 9,
        align: 'right',
      ),
    ]);
    return lines;
  }

  /// Menyusun Berita Acara Tutup Shift (80mm / A4 PDF).
  static List<DocumentPrintLine> beritaAcaraShiftLines({
    required ShiftRingkasan ringkasan,
    required PengaturanApotek pengaturan,
    String? namaApjPenutup,
    Iterable<SengketaReturTunaiTransisi> sengketaRetur = const [],
  }) {
    final s = ringkasan.shift;
    final kasFisik = s.kasFisik;
    final selisihKas = s.selisihKas;
    // Retur setelah penutupan tidak mengubah angka berita acara.
    final ekspektasiKas = kasFisik != null && selisihKas != null
        ? formatRupiah(kasFisik - selisihKas)
        : '-';
    final lines = <DocumentPrintLine>[
      DocumentPrintLine(
        text: pengaturan.namaApotek.toUpperCase(),
        bold: true,
        sizeSp: 11,
        align: 'center',
      ),
      const DocumentPrintLine(
        text: 'BERITA ACARA TUTUP SHIFT KASIR',
        bold: true,
        sizeSp: 10,
        align: 'center',
      ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(text: 'No. Shift  : ${s.nomorShift}', sizeSp: 9),
      DocumentPrintLine(
        text: 'Petugas    : ${ringkasan.namaKasir} (${ringkasan.peranKasir.label})',
        sizeSp: 9,
      ),
      if ((ringkasan.namaApotekerJaga ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: 'Apoteker   : ${ringkasan.namaApotekerJaga!.trim()}',
          sizeSp: 9,
        ),
      DocumentPrintLine(text: 'Waktu Buka : ${s.waktuBuka}', sizeSp: 9),
      DocumentPrintLine(
        text: 'Waktu Tutup: ${s.waktuTutup ?? '-'}',
        sizeSp: 9,
      ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: 'Modal Awal        : ${formatRupiah(s.modalAwal)}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Penjualan Tunai   : ${formatRupiah(s.totalTunai)}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Penjualan Non-Tunai: ${formatRupiah(s.totalNonTunai)}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Pelunasan Piutang : ${formatRupiah(s.totalPelunasanPiutang)}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Total Retur       : ${formatRupiah(s.totalRetur)}',
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Total Void        : ${formatRupiah(s.totalVoid)}',
        sizeSp: 9,
      ),
      if (ringkasan.totalSetoranKonsinyasiTunai > 0)
        DocumentPrintLine(
          text: 'Setoran titipan dari laci: '
              '${formatRupiah(ringkasan.totalSetoranKonsinyasiTunai)}',
          sizeSp: 9,
        ),
      const DocumentPrintLine.divider(),
      DocumentPrintLine(
        text: 'Ekspektasi Kas    : $ekspektasiKas',
        bold: true,
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Kas Fisik         : ${s.kasFisik != null ? formatRupiah(s.kasFisik!) : '-'}',
        bold: true,
        sizeSp: 9,
      ),
      DocumentPrintLine(
        text: 'Selisih Kas       : ${s.selisihKas != null ? formatRupiah(s.selisihKas!) : '-'}',
        bold: true,
        sizeSp: 10,
      ),
      if ((s.catatan ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: 'Catatan: ${s.catatan!.trim()}',
          sizeSp: 9,
        ),
      if ((namaApjPenutup ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: 'Otorisasi APJ: ${namaApjPenutup!.trim()}',
          bold: true,
          sizeSp: 9,
        ),
      const DocumentPrintLine.divider(),
      for (final sengketa in sengketaRetur)
        DocumentPrintLine(
          text: '${sengketa.perluKeputusan ? 'Sengketa retur setelah sinkronisasi' : 'Sengketa retur telah ditinjau'}: '
              '${sengketa.nomorRetur} (${formatRupiah(sengketa.nominal)}). '
              'Lihat bukti di menu Shift.',
          sizeSp: 9,
        ),
    ];
    return lines;
  }

  static Uint8List encodeBeritaAcaraShiftEscPos({
    required ShiftRingkasan ringkasan,
    required PengaturanApotek pengaturan,
    String? namaApjPenutup,
  }) {
    final width = pengaturan.lebarKarakterStruk;
    final sep = '-' * width;
    final pdfLines = beritaAcaraShiftLines(
      ringkasan: ringkasan,
      pengaturan: pengaturan,
      namaApjPenutup: namaApjPenutup,
    );
    final out = <int>[..._cmdInit, ..._cmdAlignLeft];
    for (final line in pdfLines) {
      if (line.divider) {
        out.addAll(ascii.encode('$sep\n'));
        continue;
      }
      for (final wrapped in wrapReceiptLine(line.text, width)) {
        out.addAll(ascii.encode('$wrapped\n'));
      }
    }
    out.addAll(ascii.encode('\n\n\n'));
    if (pengaturan.autoCutThermal) {
      out.addAll(_cmdPartialCut);
    }
    return Uint8List.fromList(out);
  }
}
