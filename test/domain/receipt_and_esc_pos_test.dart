import 'dart:convert';

import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/keuangan.dart';
import 'package:apotek_app/domain/models/pengaturan_apotek.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/esc_pos_encoder.dart';
import 'package:apotek_app/domain/utils/receipt_formatter.dart';
import 'package:apotek_app/services/receipt_pdf_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TransaksiDetail buildSampleDetail({
    StatusTransaksi status = StatusTransaksi.selesai,
    String? alasanBatal,
    int pajakNominal = 0,
    int pembulatanNominal = 0,
  }) {
    final trx = Transaksi(
      id: 'trx-1',
      nomorNota: 'TRX-20261206-0001',
      waktuTransaksi: '2026-12-06 10:15:00',
      statusTransaksi: status,
      subtotal: 19500,
      diskonNota: 500,
      pajakNominal: pajakNominal,
      pembulatanNominal: pembulatanNominal,
      totalBayar: 19000 + pajakNominal + pembulatanNominal,
      metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 20000,
      kembalian: 1000 - pajakNominal - pembulatanNominal,
      namaKasir: 'Dian',
      alasanBatal: alasanBatal,
      createdAt: '2026-12-06T10:15:00Z',
    );
    const info = TransaksiInfoFarmasi(
      id: 'info-1',
      transaksiId: 'trx-1',
      kategoriKepatuhan: KategoriKepatuhan.owa,
      namaPasien: 'Pasien Uji',
      konfirmasiEdukasiOwa: true,
      createdAt: '2026-12-06T10:15:00Z',
    );
    const item = TransaksiItem(
      id: 'ti-1',
      transaksiId: 'trx-1',
      obatId: 'o-1',
      satuanId: 's-1',
      namaObatSnapshot: 'Asam Mefenamat 500 mg',
      kekuatanSnapshot: '500 mg',
      golonganObatSnapshot: GolonganObat.keras,
      jenisSpSnapshot: JenisSp.reguler,
      isOwaSnapshot: true,
      isLasaSnapshot: false,
      kondisiSuhuSnapshot: KondisiSuhu.suhuRuang,
      satuanNamaSnapshot: 'Strip',
      faktorKonversi: 10,
      qtyInput: 2,
      qtyDasar: 20,
      hargaSatuan: 10000,
      diskonItem: 500,
      subtotalItem: 19500,
    );
    const batch = TransaksiItemBatch(
      id: 'tib-1',
      transaksiItemId: 'ti-1',
      batchId: 'b-1',
      mutasiStokId: 'm-1',
      nomorBatchSnapshot: 'B-MEF-01',
      tanggalEdSnapshot: '2027-09-30',
      qtyDasar: 20,
    );
    return TransaksiDetail(
      transaksi: trx,
      infoFarmasi: info,
      items: const <TransaksiItemDetail>[
        TransaksiItemDetail(
          item: item,
          batches: <TransaksiItemBatch>[batch],
          qtyDireturPerBatch: <String, int>{},
        ),
      ],
      returList: const <ReturPenjualanDetail>[],
    );
  }

  group('Formatter Struk Thermal & Encoder ESC/POS', () {
    test('58mm (32 kolom) dan 80mm (48 kolom), Non-PKP tanpa PPN, toggle Batch/ED, dan banner VOID', () {
      const cfg58 = PengaturanApotek(
        namaApotek: 'Apotek Pribadi Dian',
        alamatApotek: 'Jl. Kesehatan No. 10',
        teleponApotek: '08123456789',
        nomorSia: 'SIA-01/2026',
        namaApoteker: 'apt. Dian',
        nomorSipa: 'SIPA-02/2026',
        footerStruk: 'Terima kasih\nSemoga lekas sembuh.',
        lebarKertasMm: 58,
        tampilkanBatchEdStruk: false,
        modePkp: false,
        updatedAt: '2026-12-06T00:00:00Z',
      );
      final detail = buildSampleDetail();

      final lines58 = formatReceiptLines(detail: detail, pengaturan: cfg58);
      for (final line in lines58) {
        expect(line.length, lessThanOrEqualTo(32));
        expect(RegExp(r'^[\x20-\x7E]+$').hasMatch(line), isTrue);
      }
      final text58 = lines58.join('\n');
      expect(text58, contains('SIA: SIA-01/2026'));
      expect(text58, contains('Apoteker: apt. Dian'));
      expect(text58, contains('SIPA: SIPA-02/2026'));
      expect(text58, isNot(contains('PPN')));
      expect(text58, isNot(contains('B-MEF-01')));
      expect(text58, isNot(contains('*** TRANSAKSI DIBATALKAN ***')));

      // Toggle Batch/ED ON + 80mm.
      final cfg80BatchOn = cfg58.copyWith(
        lebarKertasMm: 80,
        tampilkanBatchEdStruk: true,
      );
      final lines80 =
          formatReceiptLines(detail: detail, pengaturan: cfg80BatchOn);
      for (final line in lines80) {
        expect(line.length, lessThanOrEqualTo(48));
      }
      expect(lines80.join('\n'), contains('B-MEF-01'));

      // Banner void saat dibatalkan.
      final voidedDetail = buildSampleDetail(
        status: StatusTransaksi.dibatalkan,
        alasanBatal: 'Salah input konter',
      );
      final voidText =
          formatReceiptText(detail: voidedDetail, pengaturan: cfg58);
      expect(voidText, contains('*** TRANSAKSI DIBATALKAN ***'));
      expect(voidText, contains('Salah input konter'));
    });

    test('EscPosEncoder menghasilkan perintah ESC/POS valid untuk struk dan tes cetak', () {
      final cfg = PengaturanApotek.defaultConfig(
        updatedAt: '2026-12-06T00:00:00Z',
      ).copyWith(printerNama: 'RPP02N');
      final bytes = EscPosEncoder.encodeReceipt(
        detail: buildSampleDetail(
          status: StatusTransaksi.dibatalkan,
          alasanBatal: 'Batal',
        ),
        pengaturan: cfg,
      );

      // Diawali ESC @ (0x1B, 0x40) dan diakhiri partial cut GS V 66 0 (0x1D, 0x56, 0x42, 0x00).
      expect(bytes.sublist(0, 2), <int>[0x1B, 0x40]);
      expect(bytes.sublist(bytes.length - 4), <int>[0x1D, 0x56, 0x42, 0x00]);
      final asciiBody = ascii.decode(bytes, allowInvalid: true);
      expect(asciiBody, contains('TRX-20261206-0001'));
      expect(asciiBody, contains('*** TRANSAKSI DIBATALKAN ***'));

      final testBytes = EscPosEncoder.encodeTestPrint(cfg);
      expect(testBytes.sublist(0, 2), <int>[0x1B, 0x40]);
      expect(
        ascii.decode(testBytes, allowInvalid: true),
        contains('TES CETAK PRINTER THERMAL'),
      );
    });

    test('Pembungkus header panjang (>32 kolom 58mm & >48 kolom 80mm) menjaga semua kata tanpa terpotong hilang', () {
      const longCfg58 = PengaturanApotek(
        namaApotek: 'Apotek Sumber Sehat Sejahtera Mandiri Utama',
        alamatApotek: 'Jl. Jenderal Sudirman Kavling Nomor 123 Kelurahan Harapan Jaya',
        teleponApotek: '0812-3456-7890 / 021-88997766 ext. 102',
        nomorSia: 'SIA-440/12345/DINKES-PROV/XII/2026',
        namaApoteker: 'apt. Dian Kurniawan Farmasi Klinis, S.Farm.',
        nomorSipa: 'SIPA-503/9876/APOTEKER/XII/2026',
        footerStruk: 'Terima kasih banyak sudah berbelanja di apotek kami hari ini!',
        lebarKertasMm: 58,
        tampilkanBatchEdStruk: false,
        modePkp: false,
        updatedAt: '2026-12-06T00:00:00Z',
      );

      final detail = buildSampleDetail();
      final lines58 = formatReceiptLines(detail: detail, pengaturan: longCfg58);
      for (final line in lines58) {
        expect(line.length, lessThanOrEqualTo(32));
      }
      final full58 = lines58.join(' ').replaceAll(RegExp(r'\s+'), ' ');
      final compact58 = lines58.map((l) => l.trim()).join();
      expect(full58, contains('Mandiri Utama'));
      expect(full58, contains('Harapan Jaya'));
      expect(full58, contains('021-88997766 ext. 102'));
      expect(compact58, contains('DINKES-PROV/XII/2026'));
      expect(full58, contains('apotek kami hari ini!'));

      final encodedReceipt = ascii.decode(
        EscPosEncoder.encodeReceipt(detail: detail, pengaturan: longCfg58),
        allowInvalid: true,
      );
      expect(encodedReceipt, contains('Apotek Sumber Sehat Sejahtera'));
      expect(encodedReceipt, contains('Mandiri Utama'));

      final longCfg80 = longCfg58.copyWith(
        lebarKertasMm: 80,
        namaApotek:
            'Apotek Keluarga Besar Nusantara Sehat Sentosa Jaya Abadi Sejahtera',
        printerNama: 'Printer Thermal Bluetooth 80mm Koneksi SPP Mobile POS Seri Terbaru',
      );
      final lines80 = formatReceiptLines(detail: detail, pengaturan: longCfg80);
      for (final line in lines80) {
        expect(line.length, lessThanOrEqualTo(48));
      }
      expect(lines80.join(' '), contains('Abadi Sejahtera'));

      final testPrintAscii = ascii.decode(
        EscPosEncoder.encodeTestPrint(longCfg80),
        allowInvalid: true,
      );
      expect(testPrintAscii, contains('Abadi Sejahtera'));
      expect(testPrintAscii, contains('Seri Terbaru'));
    });
  });

  group('Nota Tempo & kuitansi pelunasan piutang', () {
    const cfg = PengaturanApotek(
      namaApotek: 'Apotek Pribadi Dian',
      alamatApotek: 'Jl. Kesehatan No. 10',
      teleponApotek: '08123456789',
      footerStruk: 'Terima kasih',
      lebarKertasMm: 58,
      tampilkanBatchEdStruk: false,
      modePkp: false,
      updatedAt: '2026-12-06T00:00:00Z',
    );

    TransaksiDetail buildTempoDetail() {
      final trx = Transaksi(
        id: 'trx-tempo-1',
        nomorNota: 'TRX-20261206-0002',
        waktuTransaksi: '2026-12-06 11:00:00',
        subtotal: 20000,
        totalBayar: 20000,
        metodeBayar: MetodeBayar.tempo,
        nominalDiterima: 20000,
        kembalian: 0,
        statusBayar: StatusBayar.belumLunas,
        totalTagihan: 20000,
        dibayarDp: 5000,
        sisaPiutang: 15000,
        namaKasir: 'Dian',
        createdAt: '2026-12-06T11:00:00Z',
      );
      const info = TransaksiInfoFarmasi(
        id: 'info-tempo-1',
        transaksiId: 'trx-tempo-1',
        kategoriKepatuhan: KategoriKepatuhan.reguler,
        namaPasien: 'Pasien Tempo',
        createdAt: '2026-12-06T11:00:00Z',
      );
      return TransaksiDetail(
        transaksi: trx,
        infoFarmasi: info,
        items: const <TransaksiItemDetail>[],
        returList: const <ReturPenjualanDetail>[],
      );
    }

    test('Struk dan PDF Tempo menampilkan status piutang, DP, dan sisa', () {
      final detail = buildTempoDetail();
      final text = formatReceiptText(detail: detail, pengaturan: cfg);
      expect(text, contains('Status bayar'));
      expect(text, contains('Belum Lunas'));
      expect(text, contains('DP'));
      expect(text, contains('Rp 5.000'));
      expect(text, contains('Sisa piutang'));
      expect(text, contains('Rp 15.000'));
      expect(text, contains('piutang pelanggan'));
      expect(text, isNot(contains('Bayar (Tempo)')));
      expect(text, isNot(contains('Kembalian')));

      final pdfText = const ReceiptPdfLayout()
          .nota80mm(detail: detail, pengaturan: cfg)
          .map((l) => l.text)
          .join('\n');
      expect(pdfText, contains('Status bayar: Belum Lunas'));
      expect(pdfText, contains('DP: Rp 5.000'));
      expect(pdfText, contains('Sisa piutang: Rp 15.000'));
    });

    test('Kuitansi pelunasan memuat jumlah, metode, sisa, dan penerima', () {
      const piutang = Piutang(
        id: 'ptg-1',
        nomorPiutang: 'PTG-A-20261206-0001',
        transaksiId: 'trx-tempo-1',
        namaDebitur: 'Budi Tempo',
        noHpDebitur: '081234567890',
        alamatDebitur: 'Jl. Tempo No. 1',
        totalPiutang: 20000,
        sisaPiutang: 15000,
        tanggalPiutang: '2026-12-06',
        jatuhTempo: '2026-12-31',
        apotekerId: 'u-apj',
        dibuatOleh: PeranPengguna.apj,
        createdAt: '2026-12-06T11:00:00Z',
        updatedAt: '2026-12-06T11:00:00Z',
      );
      final detail = PiutangDetail(
        piutang: piutang,
        nomorNota: 'TRX-20261206-0002',
        totalDibayar: 5000,
        riwayat: const <PiutangPembayaran>[],
      );
      const pembayaran = PiutangPembayaran(
        id: 'pay-1',
        piutangId: 'ptg-1',
        tanggal: '2026-12-06',
        nominal: 5000,
        metode: MetodeBayar.tunai,
        nomorReferensi: 'KW-1',
        kasirId: 'u-kasir',
        diterimaOleh: PeranPengguna.kasir,
        shiftId: 'sh-1',
        createdAt: '2026-12-06T12:00:00Z',
      );

      final lines = formatKuitansiPiutangLines(
        detail: detail,
        pembayaran: pembayaran,
        pengaturan: cfg,
      );
      final text = lines.join('\n');
      expect(text, contains('KUITANSI PELUNASAN PIUTANG'));
      expect(text, contains('PTG-A-20261206-0001'));
      expect(text, contains('Budi Tempo'));
      expect(text, contains('Jumlah'));
      expect(text, contains('Rp 5.000'));
      expect(text, contains('Tunai'));
      expect(text, contains('KW-1'));
      expect(text, contains('Kasir'));
      expect(text, contains('Total dibayar'));
      expect(text, contains('Sisa piutang'));
      expect(text, contains('Rp 15.000'));
      expect(text, contains('Aktif'));
      for (final line in lines) {
        expect(line.length, lessThanOrEqualTo(32));
        expect(RegExp(r'^[\x20-\x7E]+$').hasMatch(line), isTrue);
      }

      final encoded = ascii.decode(
        EscPosEncoder.encodeKuitansiPiutang(
          detail: detail,
          pembayaran: pembayaran,
          pengaturan: cfg,
        ),
        allowInvalid: true,
      );
      expect(encoded, contains('KUITANSI PELUNASAN PIUTANG'));
      expect(encoded, contains('Rp 5.000'));
    });
  });
}
