import 'package:material_ui/material_ui.dart';

import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/pengaturan_apotek.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/esc_pos_encoder.dart';
import '../../domain/utils/receipt_formatter.dart';
import '../../domain/utils/rupiah.dart';
import '../../services/document_printer_service.dart';
import '../../services/receipt_pdf_layout.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';

class TransaksiSuksesScreen extends StatefulWidget {
  const TransaksiSuksesScreen({
    super.key,
    required this.detail,
    required this.pengaturan,
    required this.thermalPrinterService,
    this.documentPrinterService,
  });

  final TransaksiDetail detail;
  final PengaturanApotek pengaturan;
  final ThermalPrinterService thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;

  @override
  State<TransaksiSuksesScreen> createState() => _TransaksiSuksesScreenState();
}

class _TransaksiSuksesScreenState extends State<TransaksiSuksesScreen> {
  bool _isPrinting = false;
  bool _printedOnce = false;
  bool _isDocumentPrinting = false;
  int _documentWidth = 80;
  String? _documentError;
  String? _printStatusMessage;
  bool _printFailed = false;

  Future<void> _cetakDokumen() async {
    if (_isDocumentPrinting) return;
    setState(() {
      _isDocumentPrinting = true;
      _documentError = null;
    });
    try {
      const layout = ReceiptPdfLayout();
      final lines = _documentWidth == 80
          ? layout.nota80mm(detail: widget.detail, pengaturan: widget.pengaturan)
          : layout.a4(detail: widget.detail, pengaturan: widget.pengaturan);
      final pageHeightMm = _documentWidth == 80
          ? layout.estimateNota80mmHeightMm(lines)
          : 297;
      final status = await (widget.documentPrinterService ??
              MethodChannelDocumentPrinterService())
          .printDocument(
        jobName: 'Nota ${widget.detail.transaksi.nomorNota}',
        pageWidthMm: _documentWidth,
        pageHeightMm: pageHeightMm,
        lines: lines,
      );
      if (!mounted) return;
      setState(() {
        _printFailed = false;
        _printStatusMessage = status == 'dialog_dibuka'
            ? 'Dialog cetak dibuka. Pilih printer dan konfirmasi cetak.'
            : 'Status cetak: $status';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _documentError = 'Gagal membuka dialog cetak: $e. Transaksi tetap tersimpan.');
    } finally {
      if (mounted) setState(() => _isDocumentPrinting = false);
    }
  }

  Future<void> _cetakStruk() async {
    if (_isPrinting) return;
    final mac = widget.pengaturan.printerMacAddress;
    if (mac == null || mac.trim().isEmpty) {
      setState(() {
        _printFailed = true;
        _printStatusMessage =
            'Printer Bluetooth belum dipilih di tab Pengaturan. Transaksi tetap tersimpan aman.';
      });
      return;
    }

    setState(() {
      _isPrinting = true;
      _printStatusMessage = null;
      _printFailed = false;
    });
    try {
      final bytes = EscPosEncoder.encodeReceipt(
        detail: widget.detail,
        pengaturan: widget.pengaturan,
      );
      await widget.thermalPrinterService.printBytes(
        address: mac,
        bytes: bytes,
      );
      if (!mounted) return;
      setState(() {
        _isPrinting = false;
        _printedOnce = true;
        _printFailed = false;
        _printStatusMessage =
            'Struk berhasil dikirim ke ${widget.pengaturan.printerNama ?? mac}.';
      });
    } on PrinterException catch (e) {
      if (!mounted) return;
      setState(() {
        _isPrinting = false;
        _printFailed = true;
        _printStatusMessage =
            'Gagal cetak (${e.message}). Transaksi tetap tersimpan aman.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isPrinting = false;
        _printFailed = true;
        _printStatusMessage =
            'Gagal cetak ($e). Transaksi tetap tersimpan aman.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final trx = widget.detail.transaksi;
    final receiptText = formatReceiptText(
      detail: widget.detail,
      pengaturan: widget.pengaturan,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Transaksi Selesai')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: <Widget>[
                  const Icon(
                    Icons.check_circle,
                    size: 52,
                    color: Color(0xFF1B7F3A),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    trx.nomorNota,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Total Bayar: ${formatRupiah(trx.totalBayar)} (${trx.metodeBayar.label})',
                    style: const TextStyle(fontSize: 14.5),
                  ),
                  if (trx.metodeBayar == MetodeBayar.tunai)
                    Text(
                      'Kembalian: ${formatRupiah(trx.kembalian)}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.submitTeal,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_printStatusMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            InfoBannerBox(
              text: _printStatusMessage!,
              isWarning: _printFailed,
              icon: _printFailed
                  ? Icons.print_disabled_outlined
                  : Icons.print_outlined,
            ),
          ],
          if (_documentError != null) ...<Widget>[
            const SizedBox(height: 8),
            InfoBannerBox(text: _documentError!, isWarning: true, icon: Icons.print_disabled_outlined),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _isDocumentPrinting ? null : _cetakDokumen, child: const Text('Coba lagi')),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              ChoiceChip(
                avatar: const Icon(Icons.receipt_outlined, size: 16),
                label: const Text('Nota 80 mm'),
                selected: _documentWidth == 80,
                onSelected: _isDocumentPrinting
                    ? null
                    : (_) => setState(() => _documentWidth = 80),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.description_outlined, size: 16),
                label: const Text('A4'),
                selected: _documentWidth == 210,
                onSelected: _isDocumentPrinting
                    ? null
                    : (_) => setState(() => _documentWidth = 210),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isDocumentPrinting ? null : _cetakDokumen,
              icon: _isDocumentPrinting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print_outlined),
              label: Text(_isDocumentPrinting ? 'Membuka dialog cetak...' : 'Cetak Dokumen ${_documentWidth == 80 ? 'Nota 80 mm' : 'A4'}'),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isPrinting ? null : _cetakStruk,
                  icon: _isPrinting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : const Icon(Icons.print_outlined),
                  label: Text(
                    _printedOnce || _printFailed
                        ? 'Cetak Ulang'
                        : 'Cetak Struk Bluetooth',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.add_shopping_cart),
                  label: const Text('Transaksi Baru'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Pratinjau Struk Thermal',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.brandBlue,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: SelectableText(
              receiptText,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.35,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
