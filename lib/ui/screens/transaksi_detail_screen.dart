import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengaturan_apotek.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/esc_pos_encoder.dart';
import '../../domain/utils/receipt_formatter.dart';
import '../../domain/utils/retur_calculator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/document_printer_service.dart';
import '../../services/receipt_pdf_layout.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';

class TransaksiDetailScreen extends StatefulWidget {
  const TransaksiDetailScreen({
    super.key,
    required this.transaksiId,
    required this.transaksiRepository,
    required this.pengaturanRepository,
    required this.thermalPrinterService,
    this.documentPrinterService,
    this.clock,
  });

  final String transaksiId;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final ThermalPrinterService thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;

  @override
  State<TransaksiDetailScreen> createState() => _TransaksiDetailScreenState();
}

class _TransaksiDetailScreenState extends State<TransaksiDetailScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  TransaksiDetail? _detail;
  PengaturanApotek? _pengaturan;
  bool _mutated = false;

  bool _isPrinting = false;
  bool _isDocumentPrinting = false;
  int _documentWidth = 80;
  String? _documentError;
  String? _printBanner;
  bool _printFailed = false;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final detail = await widget.transaksiRepository.getTransaksiDetail(
        widget.transaksiId,
      );
      final pengaturan = await widget.pengaturanRepository.getPengaturan();
      if (!mounted) return;
      if (detail == null) {
        setState(() {
          _errorMessage = 'Data transaksi tidak ditemukan.';
          _isLoading = false;
        });
        return;
      }
      setState(() {
        _detail = detail;
        _pengaturan = pengaturan;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal memuat detail transaksi: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _cetakUlang() async {
    if (_isPrinting) return;
    final detail = _detail;
    final pengaturan = _pengaturan;
    if (detail == null || pengaturan == null) return;

    final mac = pengaturan.printerMacAddress;
    if (mac == null || mac.trim().isEmpty) {
      setState(() {
        _printFailed = true;
        _printBanner =
            'Printer Bluetooth belum dipilih. Atur terlebih dahulu di tab Pengaturan.';
      });
      return;
    }

    setState(() {
      _isPrinting = true;
      _printBanner = null;
      _printFailed = false;
    });
    try {
      final bytes = EscPosEncoder.encodeReceipt(
        detail: detail,
        pengaturan: pengaturan,
      );
      await widget.thermalPrinterService.printBytes(address: mac, bytes: bytes);
      if (!mounted) return;
      setState(() {
        _isPrinting = false;
        _printFailed = false;
        _printBanner =
            'Cetak ulang berhasil dikirim ke ${pengaturan.printerNama ?? mac}.';
      });
    } on PrinterException catch (e) {
      if (!mounted) return;
      setState(() {
        _isPrinting = false;
        _printFailed = true;
        _printBanner = 'Gagal cetak ulang: ${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isPrinting = false;
        _printFailed = true;
        _printBanner = 'Gagal cetak ulang: $e';
      });
    }
  }

  Future<void> _cetakDokumen() async {
    if (_isDocumentPrinting) return;
    final detail = _detail;
    final pengaturan = _pengaturan;
    if (detail == null || pengaturan == null) return;
    setState(() {
      _isDocumentPrinting = true;
      _documentError = null;
    });
    try {
      const layout = ReceiptPdfLayout();
      final lines = _documentWidth == 80
          ? layout.nota80mm(detail: detail, pengaturan: pengaturan)
          : layout.a4(detail: detail, pengaturan: pengaturan);
      final pageHeightMm = _documentWidth == 80
          ? layout.estimateNota80mmHeightMm(lines)
          : 297;
      final status = await (widget.documentPrinterService ??
              MethodChannelDocumentPrinterService())
          .printDocument(
        jobName: 'Nota ${detail.transaksi.nomorNota}',
        pageWidthMm: _documentWidth,
        pageHeightMm: pageHeightMm,
        lines: lines,
      );
      if (!mounted) return;
      setState(() {
        _printFailed = false;
        _printBanner = status == 'dialog_dibuka'
            ? 'Dialog cetak dibuka. Pilih printer dan konfirmasi cetak.'
            : 'Status cetak: $status';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _documentError = 'Gagal membuka dialog cetak: $e');
    } finally {
      if (mounted) setState(() => _isDocumentPrinting = false);
    }
  }

  Future<void> _openVoidDialog() async {
    final detail = _detail;
    if (detail == null) return;
    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _VoidTransaksiDialog(
        detail: detail,
        transaksiRepository: widget.transaksiRepository,
        todayIso: formatIsoDate(_now()),
      ),
    );
    if (!mounted) return;
    if (updated == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _openReturDialog() async {
    final detail = _detail;
    if (detail == null) return;
    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ReturPelangganDialog(
        detail: detail,
        transaksiRepository: widget.transaksiRepository,
      ),
    );
    if (!mounted) return;
    if (updated == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Color _statusColor(StatusTransaksi status) {
    switch (status) {
      case StatusTransaksi.selesai:
        return const Color(0xFF1B7F3A);
      case StatusTransaksi.returSebagian:
        return const Color(0xFFB45309);
      case StatusTransaksi.returPenuh:
        return const Color(0xFF9A3412);
      case StatusTransaksi.dibatalkan:
        return AppTheme.dangerRed;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_mutated);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_detail?.transaksi.nomorNota ?? 'Detail Transaksi'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_mutated),
          ),
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(
          semanticsLabel: 'Memuat detail transaksi',
        ),
      );
    }
    if (_errorMessage != null || _detail == null || _pengaturan == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.error_outline,
                size: 44,
                color: AppTheme.dangerRed,
              ),
              const SizedBox(height: 12),
              Text(
                _errorMessage ?? 'Data tidak tersedia',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh),
                label: const Text('Muat Ulang'),
              ),
            ],
          ),
        ),
      );
    }

    final detail = _detail!;
    final trx = detail.transaksi;
    final info = detail.infoFarmasi;
    final pengaturan = _pengaturan!;
    final adaRacikan = detail.items.any((d) => d.isRacikan);
    final canVoid =
        trx.statusTransaksi == StatusTransaksi.selesai && !detail.hasRetur &&
        !adaRacikan;
    final canRetur = (trx.statusTransaksi == StatusTransaksi.selesai ||
        trx.statusTransaksi == StatusTransaksi.returSebagian) &&
        detail.items.any((d) => d.batches.any((b) => d.sisaUntukBatch(b) > 0));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: <Widget>[
        _buildHeaderCard(detail, trx),
        const SizedBox(height: 12),
        _buildPrintSection(),
        if (adaRacikan)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('Nota ini tidak bisa dibatalkan karena bahan racikan sudah dipakai. '
                'Hanya obat biasa yang bisa diretur. Pisahkan racikan yang kembali untuk ditangani apoteker.'),
          ),
        if (canVoid || canRetur) ...<Widget>[
          const SizedBox(height: 12),
          _buildAdjustmentActions(canVoid: canVoid, canRetur: canRetur),
        ],
        const SizedBox(height: 14),
        _buildComplianceCard(info),
        const SizedBox(height: 14),
        _buildItemsCard(detail),
        if (detail.returList.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          _buildReturHistoryCard(detail, trx),
        ],
        const SizedBox(height: 16),
        const Text(
          'Pratinjau Struk',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: AppTheme.brandBlue,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceWhite,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderSubtle),
          ),
          child: SelectableText(
            formatReceiptText(detail: detail, pengaturan: pengaturan),
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.35,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeaderCard(TransaksiDetail detail, Transaksi trx) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        trx.nomorNota,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Waktu: ${trx.waktuTransaksi} | Kasir: ${trx.namaKasir}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(
                  text: trx.statusTransaksi.label,
                  color: _statusColor(trx.statusTransaksi),
                  filled: trx.statusTransaksi == StatusTransaksi.dibatalkan,
                ),
              ],
            ),
            if (detail.hasKonflikVoidVsRetur) ...<Widget>[
              const SizedBox(height: 12),
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.gpp_maybe_outlined,
                text:
                    'Konflik Void vs Retur, menunggu rekonsiliasi APJ. Pastikan status fisik obat dan refund diverifikasi melalui layar Rekonsiliasi Sync.',
              ),
            ],
            if (trx.statusTransaksi == StatusTransaksi.dibatalkan) ...<Widget>[
              const SizedBox(height: 12),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.cancel_outlined,
                text:
                    'Dibatalkan pada ${trx.dibatalkanPada ?? '-'} (${trx.dibatalkanOleh ?? '-'})\nAlasan: ${trx.alasanBatal ?? '-'}',
              ),
            ],
            const Divider(height: 22),
            _RowVal('Subtotal', formatRupiah(trx.subtotal)),
            if (trx.diskonNota > 0)
              _RowVal('Diskon Nota', '-${formatRupiah(trx.diskonNota)}'),
            if (trx.tuslahEmbalase > 0)
              _RowVal('Tuslah/Embalase', formatRupiah(trx.tuslahEmbalase)),
            if (trx.pembulatanNominal != 0)
              _RowVal(
                'Pembulatan Tunai',
                '${trx.pembulatanNominal > 0 ? '+' : '-'}${formatRupiah(trx.pembulatanNominal.abs())}',
              ),
            _RowVal(
              'Total Bayar (${trx.metodeBayar.label})',
              formatRupiah(trx.totalBayar),
              bold: true,
            ),
            if (trx.metodeBayar == MetodeBayar.tempo) ...<Widget>[
              _RowVal('Status Bayar', trx.statusBayarEfektif.label),
              _RowVal('Sisa Piutang', formatRupiah(trx.sisaPiutangEfektif)),
            ] else if (trx.metodeBayar == MetodeBayar.tunai) ...<Widget>[
              _RowVal('Diterima', formatRupiah(trx.nominalDiterima)),
              _RowVal('Kembalian', formatRupiah(trx.kembalian)),
            ] else if ((trx.referensiPembayaran ?? '').isNotEmpty)
              _RowVal('Referensi', trx.referensiPembayaran!),
          ],
        ),
      ),
    );
  }

  Widget _buildPrintSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              'Cetak Nota & Struk',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: AppTheme.brandBlue,
              ),
            ),
            if (_printBanner != null) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                text: _printBanner!,
                isWarning: _printFailed,
                icon: _printFailed
                    ? Icons.print_disabled_outlined
                    : Icons.print_outlined,
              ),
            ],
            if (_documentError != null) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                text: _documentError!,
                isWarning: true,
                icon: Icons.print_disabled_outlined,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _isDocumentPrinting ? null : _cetakDokumen,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Coba lagi'),
                ),
              ),
            ],
            const SizedBox(height: 10),
            ElevatedButton.icon(
              onPressed: _isPrinting ? null : _cetakUlang,
              icon: _isPrinting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : const Icon(Icons.print_outlined),
              label: const Text('Cetak Struk Bluetooth'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Format Dokumen Cetak',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                ChoiceChip(
                  avatar: const Icon(Icons.receipt_outlined, size: 18),
                  label: const Text('Nota 80 mm'),
                  selected: _documentWidth == 80,
                  onSelected: _isDocumentPrinting
                      ? null
                      : (_) => setState(() => _documentWidth = 80),
                ),
                ChoiceChip(
                  avatar: const Icon(Icons.description_outlined, size: 18),
                  label: const Text('A4'),
                  selected: _documentWidth == 210,
                  onSelected: _isDocumentPrinting
                      ? null
                      : (_) => setState(() => _documentWidth = 210),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _isDocumentPrinting ? null : _cetakDokumen,
              icon: _isDocumentPrinting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.description_outlined),
              label: Text(
                _isDocumentPrinting
                    ? 'Membuka dialog cetak...'
                    : 'Cetak Dokumen ${_documentWidth == 80 ? 'Nota 80 mm' : 'A4'}',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdjustmentActions({
    required bool canVoid,
    required bool canRetur,
  }) {
    final voidButton = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppTheme.dangerRed,
        side: const BorderSide(color: AppTheme.dangerRed),
      ),
      onPressed: _openVoidDialog,
      icon: const Icon(Icons.cancel_outlined),
      label: const Text('Void (Belum Keluar)'),
    );
    final returButton = OutlinedButton.icon(
      onPressed: _openReturDialog,
      icon: const Icon(Icons.assignment_return_outlined),
      label: const Text('Retur (Karantina)'),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              'Koreksi Transaksi',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1);
                final sideBySide =
                    canVoid && canRetur && constraints.maxWidth >= 380 && textScale <= 1.15;
                if (sideBySide) {
                  return Row(
                    children: <Widget>[
                      Expanded(child: voidButton),
                      const SizedBox(width: 10),
                      Expanded(child: returButton),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (canRetur) returButton,
                    if (canRetur && canVoid) const SizedBox(height: 8),
                    if (canVoid) voidButton,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComplianceCard(TransaksiInfoFarmasi info) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Informasi Kepatuhan Farmasi',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            _RowVal('Kategori', info.kategoriKepatuhan.label),
            if ((info.namaPasien ?? '').isNotEmpty)
              _RowVal('Pasien / Pembeli', info.namaPasien!),
            if ((info.pasienIdentitasRingkas ?? '').isNotEmpty)
              _RowVal('Identitas Pasien', info.pasienIdentitasRingkas!),
            if ((info.alamatPasien ?? '').isNotEmpty)
              _RowVal('Alamat', info.alamatPasien!),
            if ((info.noResep ?? '').isNotEmpty)
              _RowVal('No. Resep', info.noResep!),
            if ((info.tanggalResep ?? '').isNotEmpty)
              _RowVal('Tanggal Resep', info.tanggalResep!),
            if ((info.namaDokter ?? '').isNotEmpty)
              _RowVal('Dokter', info.namaDokter!),
            if ((info.sipDokter ?? '').isNotEmpty)
              _RowVal('SIP Dokter', info.sipDokter!),
            if ((info.dokterKontak ?? '').isNotEmpty)
              _RowVal('Kontak Dokter', info.dokterKontak!),
            if ((info.verifikasiIdentitas18 ?? '').isNotEmpty)
              _RowVal(
                'Verifikasi Identitas >=18 th',
                info.verifikasiIdentitas18!,
              ),
            if ((info.noIdentitasPembeli ?? '').isNotEmpty)
              _RowVal('No. Identitas', info.noIdentitasPembeli!),
            if ((info.catatanPenyerahan ?? '').isNotEmpty)
              _RowVal('Catatan KIE', info.catatanPenyerahan!),
          ],
        ),
      ),
    );
  }

  Widget _buildItemsCard(TransaksiDetail detail) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Item & Alokasi Batch FEFO',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 10),
            for (var index = 0; index < detail.items.length; index++) ...[
              if (index > 0) const Divider(height: 18),
              _buildItemRow(detail.items[index]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow(TransaksiItemDetail itemDetail) {
    final item = itemDetail.item;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Text(
                item.namaObatSnapshot,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatRupiah(item.subtotalItem),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          '${item.qtyInput} ${item.satuanNamaSnapshot} (${item.qtyDasar} unit dasar) x ${formatRupiah(item.hargaSatuan)}${item.diskonItem > 0 ? ' | Diskon -${formatRupiah(item.diskonItem)}' : ''}',
          style: const TextStyle(
            fontSize: 12.5,
            color: AppTheme.textSecondary,
          ),
        ),
        for (final b in itemDetail.batches)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '  Batch ${b.nomorBatchSnapshot} (ED ${b.tanggalEdSnapshot}): ${b.qtyDasar} terjual${(itemDetail.qtyDireturPerBatch[b.batchId] ?? 0) > 0 ? ', ${itemDetail.qtyDireturPerBatch[b.batchId]} diretur' : ''}',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildReturHistoryCard(TransaksiDetail detail, Transaksi trx) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Riwayat Retur Pelanggan (Karantina)',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: Color(0xFFB45309),
              ),
            ),
            const SizedBox(height: 10),
            for (var index = 0; index < detail.returList.length; index++) ...[
              if (index > 0) const Divider(height: 16),
              Builder(
                builder: (_) {
                  final r = detail.returList[index];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${r.retur.nomorRetur} | ${r.retur.waktuRetur}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Nilai retur: ${formatRupiah(r.retur.totalNilaiRetur)} (${(r.retur.metodeRefund ?? trx.metodeBayar).label}) | Alasan: ${r.retur.alasanRetur}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VoidTransaksiDialog extends StatefulWidget {
  const _VoidTransaksiDialog({
    required this.detail,
    required this.transaksiRepository,
    required this.todayIso,
  });

  final TransaksiDetail detail;
  final TransaksiRepository transaksiRepository;
  final String todayIso;

  @override
  State<_VoidTransaksiDialog> createState() => _VoidTransaksiDialogState();
}

class _VoidTransaksiDialogState extends State<_VoidTransaksiDialog> {
  final _alasanController = TextEditingController();
  bool _konfirmasiFisikBelumKeluar = false;
  bool _submitting = false;
  String? _error;
  TujuanRefundVoid _tujuanRefund = TujuanRefundVoid.kas;

  @override
  void dispose() {
    _alasanController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _error = null;
      _submitting = true;
    });
    var succeeded = false;
    try {
      await widget.transaksiRepository.batalkanTransaksi(
        transaksiId: widget.detail.transaksi.id,
        alasanBatal: _alasanController.text,
        konfirmasiFisikBelumKeluar: _konfirmasiFisikBelumKeluar,
        tujuanRefund: _tujuanRefund,
      );
      succeeded = true;
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on BatchStatusException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Gagal void transaksi: $e');
    } finally {
      if (!succeeded && mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trxDate = widget.detail.transaksi.waktuTransaksi.substring(0, 10);
    final isDifferentDay = trxDate != widget.todayIso;

    final dialog = AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: const Text('Void Transaksi (Belum Keluar)'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const InfoBannerBox(
              text:
                  'Void mengembalikan stok ke stok layak jual. Gunakan HANYA bila fisik obat belum keluar dari apotek.',
            ),
            if (isDifferentDay) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Perhatian: Transaksi dibuat pada $trxDate (berbeda dengan hari ini ${widget.todayIso}). Pastikan fisik obat benar-benar belum keluar.',
              ),
            ],
            if (widget.detail.hasNppOrOotItem) ...<Widget>[
              const SizedBox(height: 8),
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.gpp_maybe_outlined,
                text:
                    'Item NPP / OOT: Wajib menandai "BATAL" pada resep fisik dan menyimpan arsip resep.',
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.error_outline,
                text: _error!,
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _alasanController,
              enabled: !_submitting,
              maxLines: 2,
              scrollPadding: const EdgeInsets.only(bottom: 120),
              decoration: const InputDecoration(
                labelText: 'Alasan Pembatalan (Void) *',
                hintText: 'Misal: salah input item di konter',
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _konfirmasiFisikBelumKeluar,
              onChanged: _submitting
                  ? null
                  : (v) =>
                      setState(() => _konfirmasiFisikBelumKeluar = v ?? false),
              title: const Text(
                'Pastikan fisik obat belum keluar dari apotek *',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            if (widget.detail.transaksi.metodeBayar == MetodeBayar.tempo) ...<Widget>[
              const SizedBox(height: 6),
              DropdownButtonFormField<TujuanRefundVoid>(
                isExpanded: true,
                initialValue: _tujuanRefund,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Tujuan pengembalian pembayaran piutang',
                  helperText:
                      'Pembayaran piutang yang sudah masuk dikembalikan sesuai pilihan ini.',
                  helperMaxLines: 2,
                ),
                items: <DropdownMenuItem<TujuanRefundVoid>>[
                  for (final t in TujuanRefundVoid.values)
                    DropdownMenuItem<TujuanRefundVoid>(
                      value: t,
                      child: Text(t.label),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _tujuanRefund = v);
                },
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Tutup'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed),
          onPressed: _submitting ? null : _submit,
          child: const Text('Konfirmasi Void'),
        ),
      ],
    );
    return PopScope(canPop: !_submitting, child: dialog);
  }
}

class _ReturPelangganDialog extends StatefulWidget {
  const _ReturPelangganDialog({
    required this.detail,
    required this.transaksiRepository,
  });

  final TransaksiDetail detail;
  final TransaksiRepository transaksiRepository;

  @override
  State<_ReturPelangganDialog> createState() => _ReturPelangganDialogState();
}

class _ReturPelangganDialogState extends State<_ReturPelangganDialog> {
  final _alasanController = TextEditingController();
  final _catatanController = TextEditingController();
  final Map<String, TextEditingController> _qtyControllers =
      <String, TextEditingController>{};
  final List<_ReturRowTarget> _targets = <_ReturRowTarget>[];

  late MetodeBayar _metodeRefund;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _metodeRefund = widget.detail.transaksi.metodeBayar == MetodeBayar.tempo
        ? MetodeBayar.tunai
        : widget.detail.transaksi.metodeBayar;
    for (final itemDetail in widget.detail.items) {
      for (final batch in itemDetail.batches) {
        final sisa = itemDetail.sisaUntukBatch(batch);
        if (sisa <= 0) continue;
        final key = '${itemDetail.item.id}::${batch.batchId}';
        _qtyControllers[key] = TextEditingController(text: '0');
        _targets.add(
          _ReturRowTarget(
            key: key,
            itemDetail: itemDetail,
            batch: batch,
            maxQty: sisa,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _alasanController.dispose();
    _catatanController.dispose();
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  ({HasilKalkulasiRetur hasil, int totalQtyDipilih, bool hasInvalidInput})
      _previewKalkulasi() {
    final aggregatedQty = <(String, String), int>{};
    var totalQtyDipilih = 0;
    var hasInvalidInput = false;

    for (final t in _targets) {
      final raw = _qtyControllers[t.key]!.text.trim();
      final parsed = raw.isEmpty ? 0 : int.tryParse(raw);
      if (parsed == null || parsed < 0) {
        hasInvalidInput = true;
        continue;
      }
      if (parsed > t.maxQty) {
        hasInvalidInput = true;
      }
      final qty = parsed > t.maxQty ? t.maxQty : parsed;
      if (qty > 0) {
        final key = (t.itemDetail.item.id, t.batch.batchId);
        aggregatedQty[key] = (aggregatedQty[key] ?? 0) + qty;
        totalQtyDipilih += qty;
      }
    }

    final hasil = hitungNilaiReturPenjualan(
      detail: widget.detail,
      aggregatedQty: aggregatedQty,
    );
    return (
      hasil: hasil,
      totalQtyDipilih: totalQtyDipilih,
      hasInvalidInput: hasInvalidInput,
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _error = null;
    });

    final requests = <ReturItemRequest>[];
    for (final t in _targets) {
      final raw = _qtyControllers[t.key]!.text.trim();
      final qty = raw.isEmpty ? 0 : (int.tryParse(raw) ?? -1);
      if (qty < 0) {
        setState(() => _error = 'Qty retur harus bilangan bulat >= 0.');
        return;
      }
      if (qty > t.maxQty) {
        setState(
          () => _error =
              'Qty retur ${t.itemDetail.item.namaObatSnapshot} batch ${t.batch.nomorBatchSnapshot} melebihi sisa (${t.maxQty}).',
        );
        return;
      }
      if (qty > 0) {
        requests.add(
          ReturItemRequest(
            transaksiItemId: t.itemDetail.item.id,
            batchId: t.batch.batchId,
            qtyDasar: qty,
          ),
        );
      }
    }

    if (requests.isEmpty) {
      setState(() => _error = 'Isi jumlah retur (> 0) minimal pada satu batch.');
      return;
    }

    setState(() => _submitting = true);
    var succeeded = false;
    try {
      await widget.transaksiRepository.catatReturPenjualan(
        transaksiId: widget.detail.transaksi.id,
        items: requests,
        alasanRetur: _alasanController.text,
        metodeRefund: _metodeRefund,
        catatan: _catatanController.text,
      );
      succeeded = true;
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on BatchStatusException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Gagal mencatat retur: $e');
    } finally {
      if (!succeeded && mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trx = widget.detail.transaksi;
    final preview = _previewKalkulasi();
    final String? penyesuaianInfo;
    if (trx.diskonNota > 0 && trx.pembulatanNominal != 0) {
      penyesuaianInfo =
          'Estimasi refund sudah memperhitungkan diskon nota dan pembulatan tunai secara proporsional.';
    } else if (trx.diskonNota > 0) {
      penyesuaianInfo =
          'Estimasi refund sudah memperhitungkan diskon nota secara proporsional.';
    } else if (trx.pembulatanNominal != 0) {
      penyesuaianInfo =
          'Estimasi refund sudah memperhitungkan pembulatan tunai secara proporsional.';
    } else {
      penyesuaianInfo = null;
    }

    final dialog = AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: const Text('Retur Pelanggan (Karantina)'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const InfoBannerBox(
              text:
                  'Obat sudah keluar dari apotek. Qty retur masuk ke Stok Karantina (TIDAK menambah stok layak jual).',
            ),
            if (widget.detail.hasNppOrOotItem) ...<Widget>[
              const SizedBox(height: 8),
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.gpp_maybe_outlined,
                text:
                    'PERINGATAN KERAS NPP / OOT: Obat retur wajib disimpan di area karantina terkunci dan pemusnahannya wajib disaksikan Dinkes/BPOM (Permenkes 5/2023).',
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.error_outline,
                text: _error!,
              ),
            ],
            const SizedBox(height: 10),
            ..._targets.map((t) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            t.itemDetail.item.namaObatSnapshot,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Batch ${t.batch.nomorBatchSnapshot}'
                            '${t.batch.setoranSatuanDasar == null ? '' : ' · Titipan'}'
                            ' | Maks: ${t.maxQty} unit dasar',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 84,
                      child: TextField(
                        controller: _qtyControllers[t.key],
                        enabled: !_submitting,
                        keyboardType: TextInputType.number,
                        scrollPadding: const EdgeInsets.only(bottom: 120),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Qty',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.fieldFill,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Estimasi Nilai Refund',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatRupiah(preview.hasil.totalNilaiRetur),
                        key: const Key('retur_estimasi_refund_value'),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.brandBlue,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sisa batas refund nota: ${formatRupiah(preview.hasil.sisaCapTransaksiSebelum)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  if (penyesuaianInfo != null) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      penyesuaianInfo,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                  if (preview.hasInvalidInput) ...<Widget>[
                    const SizedBox(height: 4),
                    const Text(
                      'Periksa isian Qty (bilangan bulat dan tidak melebihi sisa).',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.dangerRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (preview.totalQtyDipilih > 0 &&
                preview.hasil.batasRefundTercapai) ...<Widget>[
              const SizedBox(height: 8),
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.info_outline,
                text:
                    'Nilai refund Rp 0 karena batas pembayaran bersih nota sudah tercapai. Stok retur tetap dicatat ke karantina.',
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _alasanController,
              enabled: !_submitting,
              maxLines: 2,
              scrollPadding: const EdgeInsets.only(bottom: 120),
              decoration: const InputDecoration(
                labelText: 'Alasan Retur *',
                hintText: 'Misal: pasien alergi / kemasan rusak',
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Metode Refund',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: MetodeBayar.metodeUangMasuk.map((m) {
                return ChoiceChip(
                  label: Text(m.label),
                  selected: _metodeRefund == m,
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() => _metodeRefund = m),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _catatanController,
              enabled: !_submitting,
              scrollPadding: const EdgeInsets.only(bottom: 120),
              decoration: const InputDecoration(
                labelText: 'Catatan (Opsional)',
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          child: const Text('Simpan Retur'),
        ),
      ],
    );
    return PopScope(
      canPop: !_submitting,
      child: dialog,
    );
  }
}

class _ReturRowTarget {
  const _ReturRowTarget({
    required this.key,
    required this.itemDetail,
    required this.batch,
    required this.maxQty,
  });

  final String key;
  final TransaksiItemDetail itemDetail;
  final TransaksiItemBatch batch;
  final int maxQty;
}

class _RowVal extends StatelessWidget {
  const _RowVal(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: AppTheme.textPrimary,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
