import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/esc_pos_encoder.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/document_printer_service.dart';
import '../../services/receipt_pdf_layout.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import 'sync_reconciliation_screen.dart';
import 'transaksi_detail_screen.dart';

class RiwayatScreen extends StatefulWidget {
  const RiwayatScreen({
    super.key,
    required this.transaksiRepository,
    required this.pengaturanRepository,
    required this.thermalPrinterService,
    this.documentPrinterService,
    this.syncRepository,
    this.clock,
    this.refreshSignal,
    this.onDataMutated,
  });

  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final ThermalPrinterService thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;
  final SyncRepository? syncRepository;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;

  @override
  State<RiwayatScreen> createState() => _RiwayatScreenState();
}

class _RiwayatScreenState extends State<RiwayatScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _loadSeq = 0;

  bool _isLoading = true;
  String? _errorMessage;
  RingkasanHarian? _ringkasan;
  List<TransaksiSummary> _items = const <TransaksiSummary>[];

  StatusTransaksi? _statusFilter;
  DateTime? _selectedDate;
  late String _autoTodayIso;
  int _openCriticalConflicts = 0;
  String? _printingId;
  String? _lastPrintTrxId;
  String? _printMessage;
  bool _printWarning = false;
  Future<void> Function()? _retryLastPrint;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final now = _now();
    _selectedDate = now;
    _autoTodayIso = formatIsoDate(now);
    widget.refreshSignal?.addListener(_onExternalRefresh);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant RiwayatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_onExternalRefresh);
      widget.refreshSignal?.addListener(_onExternalRefresh);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.refreshSignal?.removeListener(_onExternalRefresh);
    _searchController.dispose();
    super.dispose();
  }

  void _onExternalRefresh() {
    _loadData();
  }

  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _loadData);
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    final now = _now();
    final todayIso = formatIsoDate(now);
    if (_selectedDate != null &&
        formatIsoDate(_selectedDate!) == _autoTodayIso &&
        todayIso != _autoTodayIso) {
      _selectedDate = now;
    }
    _autoTodayIso = todayIso;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final dateTarget = _selectedDate ?? _now();
      final ringkasan = await widget.transaksiRepository.getRingkasanHarian(
        tanggal: dateTarget,
      );
      final list = await widget.transaksiRepository.listTransaksiSummaries(
        query: _searchController.text,
        statusFilter: _statusFilter,
        tanggalIso: _selectedDate != null ? formatIsoDate(_selectedDate!) : null,
      );
      var criticalConflicts = 0;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        criticalConflicts = await syncRepo.countOpenConflicts(
          criticalOnly: true,
        );
      }
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _ringkasan = ringkasan;
        _items = list;
        _openCriticalConflicts = criticalConflicts;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _errorMessage = 'Gagal memuat riwayat transaksi: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? _now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _selectedDate = picked);
    _loadData();
  }

  Future<void> _openDetail(TransaksiSummary summary) async {
    final mutated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => TransaksiDetailScreen(
          transaksiId: summary.transaksi.id,
          transaksiRepository: widget.transaksiRepository,
          pengaturanRepository: widget.pengaturanRepository,
          thermalPrinterService: widget.thermalPrinterService,
          documentPrinterService: widget.documentPrinterService,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
    if (mutated == true) {
      widget.onDataMutated?.call();
    }
  }

  Future<void> _printFromHistory(TransaksiSummary summary, int width) async {
    if (_printingId != null) return;
    final id = summary.transaksi.id;
    setState(() {
      _printingId = id;
      _lastPrintTrxId = id;
      _printMessage = null;
      _printWarning = false;
      _retryLastPrint = () => _printFromHistory(summary, width);
    });
    try {
      final detail = await widget.transaksiRepository.getTransaksiDetail(id);
      final config = await widget.pengaturanRepository.getPengaturan();
      if (detail == null) throw StateError('Data transaksi tidak ditemukan.');
      final service = widget.documentPrinterService ??
          MethodChannelDocumentPrinterService();
      const layout = ReceiptPdfLayout();
      final lines = width == 80
          ? layout.nota80mm(detail: detail, pengaturan: config)
          : layout.a4(detail: detail, pengaturan: config);
      final pageHeightMm =
          width == 80 ? layout.estimateNota80mmHeightMm(lines) : 297;
      final status = await service.printDocument(
        jobName: 'Nota ${summary.transaksi.nomorNota}',
        pageWidthMm: width,
        pageHeightMm: pageHeightMm,
        lines: lines,
      );
      if (!mounted) return;
      setState(() {
        _printWarning = false;
        _printMessage = status == 'dialog_dibuka'
            ? 'Dialog cetak dibuka. Pilih printer dan konfirmasi cetak.'
            : 'Status cetak: $status';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _printWarning = true;
        _printMessage = 'Gagal membuka dialog cetak: $e. Transaksi tetap tersimpan.';
      });
    } finally {
      if (mounted) setState(() => _printingId = null);
    }
  }

  Future<void> _printBluetoothFromHistory(TransaksiSummary summary) async {
    if (_printingId != null) return;
    final id = summary.transaksi.id;
    setState(() {
      _printingId = id;
      _lastPrintTrxId = id;
      _printMessage = null;
      _printWarning = false;
      _retryLastPrint = () => _printBluetoothFromHistory(summary);
    });
    try {
      final detail = await widget.transaksiRepository.getTransaksiDetail(id);
      final config = await widget.pengaturanRepository.getPengaturan();
      if (detail == null) throw StateError('Data transaksi tidak ditemukan.');
      final mac = (config.printerMacAddress ?? '').trim();
      if (mac.isEmpty) {
        throw StateError('Printer Bluetooth belum dipilih di Pengaturan.');
      }
      await widget.thermalPrinterService.printBytes(
        address: mac,
        bytes: EscPosEncoder.encodeReceipt(detail: detail, pengaturan: config),
      );
      if (!mounted) return;
      setState(() {
        _printWarning = false;
        _printMessage = 'Struk berhasil dikirim ke ${config.printerNama ?? mac}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _printWarning = true;
        _printMessage = 'Gagal cetak struk: $e. Transaksi tetap tersimpan.';
      });
    } finally {
      if (mounted) setState(() => _printingId = null);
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat Transaksi'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Future<void> _openSyncReconciliation() async {
    final syncRepo = widget.syncRepository;
    if (syncRepo == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SyncReconciliationScreen(
          syncRepository: syncRepo,
          onReconciled: () {
            widget.onDataMutated?.call();
          },
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
    widget.onDataMutated?.call();
  }

  Widget _buildCriticalConflictReportBanner() {
    return Container(
      key: const ValueKey<String>('riwayat_critical_sync_banner'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.dangerRed, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(
                Icons.gpp_maybe_rounded,
                color: AppTheme.dangerRed,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Peringatan Akurasi Laporan SIPNAP/BPOM ($_openCriticalConflicts konflik kritis)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.dangerRed,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Data pelaporan SIPNAP/BPOM belum dapat difinalisasi sebelum seluruh konflik obat terkendali direkonsiliasi oleh APJ. Akses baca riwayat transaksi tetap terbuka.',
            style: TextStyle(
              color: AppTheme.dangerRed,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.dangerRed,
                side: const BorderSide(color: AppTheme.dangerRed),
              ),
              onPressed: _openSyncReconciliation,
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: const Text('Buka Rekonsiliasi APJ'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading && _ringkasan == null) {
      return const Center(
        child: CircularProgressIndicator(
          semanticsLabel: 'Memuat riwayat transaksi',
        ),
      );
    }
    if (_errorMessage != null && _ringkasan == null) {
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
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }

    final ringkasan = _ringkasan;
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: <Widget>[
          if (_openCriticalConflicts > 0) _buildCriticalConflictReportBanner(),
          if (ringkasan != null) _buildDailySummaryCard(ringkasan),
          const SizedBox(height: 12),
          _buildFilters(),
          const SizedBox(height: 14),
          _buildResultHeader(),
          const SizedBox(height: 8),
          if (_errorMessage != null) ...<Widget>[
            InfoBannerBox(
              text: _errorMessage!,
              isWarning: true,
              icon: Icons.error_outline,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _loadData,
                child: const Text('Coba Lagi'),
              ),
            ),
          ],
          if (_isLoading) const LinearProgressIndicator(minHeight: 2),
          if (_isLoading) const SizedBox(height: 8),
          if (_items.isEmpty)
            _buildEmptyState()
          else
            ..._items.map(_buildTransaksiCard),
        ],
      ),
    );
  }

  Widget _buildResultHeader() {
    final jumlah = _items.length;
    final labelTanggal = _selectedDate != null
        ? formatTanggalId(formatIsoDate(_selectedDate!))
        : 'semua tanggal';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        const Expanded(
          child: Text(
            'Daftar Nota',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '$jumlah nota, $labelTanggal',
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: <Widget>[
            const Icon(
              Icons.receipt_long_outlined,
              size: 44,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(height: 10),
            const Text(
              'Belum ada transaksi yang cocok.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15.5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _selectedDate != null
                  ? 'Tidak ada nota pada ${formatTanggalId(formatIsoDate(_selectedDate!))}.'
                  : 'Belum ada transaksi tersimpan.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      _selectedDate = null;
                      _statusFilter = null;
                      _searchController.clear();
                    });
                    _loadData();
                  },
                  icon: const Icon(Icons.filter_alt_off_outlined),
                  label: const Text('Hapus Filter'),
                ),
                ElevatedButton.icon(
                  onPressed: _loadData,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Muat Ulang'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailySummaryCard(RingkasanHarian r) {
    final labelTanggal = _selectedDate != null
        ? formatTanggalId(formatIsoDate(_selectedDate!))
        : 'Hari Ini (${formatTanggalId(formatIsoDate(_now()))})';
    final returSubtext = r.jumlahReturLintasHari > 0
        ? '${r.jumlahRetur} retur (${r.jumlahReturLintasHari} lintas hari)'
        : '${r.jumlahRetur} retur';
    final refundTunai = r.totalRefundTunai > 0
        ? ' (refund -${formatRupiah(r.totalRefundTunai)})'
        : '';
    final refundNonTunai = r.totalRefundNonTunai > 0
        ? ' (refund -${formatRupiah(r.totalRefundNonTunai)})'
        : '';

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.brandBlueDark,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(
                Icons.summarize_outlined,
                color: Color(0xFFDCE7FB),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ringkasan Tutup Kas - $labelTanggal',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFDCE7FB),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Omzet Bersih',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFFDCE7FB),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatRupiah(r.totalOmzetBersih),
              maxLines: 1,
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                color: r.totalOmzetBersih < 0
                    ? const Color(0xFFFFC9C9)
                    : Colors.white,
                fontFeatures: const <FontFeature>[
                  FontFeature.tabularFigures(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(color: Color(0xFF7194CE), height: 1),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columnWidth = (constraints.maxWidth - 10) / 2;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  SizedBox(
                    width: columnWidth,
                    child: _SummaryStat(
                      label: 'Omzet Kotor',
                      value: formatRupiah(r.totalOmzetKotor),
                    ),
                  ),
                  SizedBox(
                    width: columnWidth,
                    child: _SummaryStat(
                      label: '(-) Retur/Refund Hari Ini',
                      value: '-${formatRupiah(r.totalReturHariIni)}',
                    ),
                  ),
                  SizedBox(
                    width: columnWidth,
                    child: _SummaryStat(
                      label: 'Nota Aktif / Void',
                      value:
                          '${r.jumlahTransaksiSelesai} / ${r.jumlahDibatalkan}',
                    ),
                  ),
                  SizedBox(
                    width: columnWidth,
                    child: _SummaryStat(
                      label: 'Retur Hari Ini',
                      value: returSubtext,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          _SummaryLine(
            label: 'Tunai Bersih',
            value: '${formatRupiah(r.totalTunai)}$refundTunai',
          ),
          const SizedBox(height: 4),
          _SummaryLine(
            label: 'Non-Tunai Bersih',
            value: '${formatRupiah(r.totalNonTunai)}$refundNonTunai',
          ),
          if (r.jumlahVoidLintasHari > 0) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF4A1D1D),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE6A5A5)),
              ),
              child: Text(
                'Pembatalan (void) lintas hari hari ini: ${r.jumlahVoidLintasHari} nota (${formatRupiah(r.totalVoidLintasHari)}; Tunai ${formatRupiah(r.totalVoidTunaiLintasHari)}, Non-Tunai ${formatRupiah(r.totalVoidNonTunaiLintasHari)}), di luar omzet bersih hari ini.',
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFFFD7D7),
                ),
              ),
            ),
          ],
          if (r.jumlahKonflikVoidVsRetur > 0) ...<Widget>[
            const SizedBox(height: 10),
            InfoBannerBox(
              isWarning: true,
              icon: Icons.gpp_maybe_outlined,
              text:
                  'Terdapat ${r.jumlahKonflikVoidVsRetur} nota dengan Konflik Void vs Retur, menunggu rekonsiliasi APJ. Nilai retur pada nota batal tidak dikurangkan ganda dari omzet hari ini.',
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final statusAktif = _statusFilter;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: _searchController,
              onChanged: (_) => _onSearchChanged(),
              decoration: InputDecoration(
                labelText: 'Cari transaksi',
                hintText: 'Cari nomor nota, pasien, atau kasir',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Hapus pencarian',
                        onPressed: () {
                          _searchController.clear();
                          _loadData();
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Tanggal',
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
                FilterChip(
                  avatar: const Icon(Icons.event_available_outlined, size: 18),
                  label: Text(
                    _selectedDate != null
                        ? formatTanggalId(formatIsoDate(_selectedDate!))
                        : 'Semua Tanggal',
                  ),
                  selected: _selectedDate != null,
                  onSelected: (_) {
                    if (_selectedDate != null) {
                      setState(() => _selectedDate = null);
                    } else {
                      setState(() => _selectedDate = _now());
                    }
                    _loadData();
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_outlined, size: 18),
                  label: const Text('Pilih Tanggal'),
                  onPressed: _pickDate,
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Status',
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
                  label: const Text('Semua Status'),
                  selected: statusAktif == null,
                  onSelected: (_) {
                    setState(() => _statusFilter = null);
                    _loadData();
                  },
                ),
                for (final status in StatusTransaksi.values)
                  ChoiceChip(
                    label: Text(status.label),
                    selected: statusAktif == status,
                    onSelected: (_) {
                      setState(() => _statusFilter = status);
                      _loadData();
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransaksiCard(TransaksiSummary s) {
    final trx = s.transaksi;
    final statusColor = _statusColor(trx.statusTransaksi);
    final isVoid = trx.statusTransaksi == StatusTransaksi.dibatalkan;
    final namaPasien = (s.namaPasien ?? '').trim();

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openDetail(s),
          child: Padding(
            padding: const EdgeInsets.all(14),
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
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            trx.waktuTransaksi,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatRupiah(trx.totalBayar),
                            maxLines: 1,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                              color: AppTheme.textPrimary,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        StatusPill(
                          text: trx.statusTransaksi.label,
                          color: statusColor,
                          filled: isVoid,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    _MetaText(
                      icon: Icons.payments_outlined,
                      text: trx.metodeBayar.label,
                    ),
                    _MetaText(
                      icon: Icons.inventory_2_outlined,
                      text:
                          '${s.jumlahJenisItem} item (${s.totalQtyDasar} unit dasar)',
                    ),
                    if (namaPasien.isNotEmpty)
                      _MetaText(
                        icon: Icons.person_outline,
                        text: 'Pasien: $namaPasien',
                      ),
                  ],
                ),
                if (s.hasKonflikVoidVsRetur) ...[
                  const SizedBox(height: 8),
                  const StatusPill(
                    text: 'Konflik Void vs Retur, menunggu rekonsiliasi APJ',
                    color: AppTheme.dangerRed,
                    filled: true,
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    StatusPill(
                      text: s.kategoriKepatuhan.label,
                      color: const Color(0xFF1E40AF),
                    ),
                    if (s.hasLasa)
                      const StatusPill(
                        text: 'LASA',
                        color: Color(0xFFB45309),
                      ),
                    if (s.hasColdChain)
                      const StatusPill(
                        text: 'Rantai Dingin',
                        color: Color(0xFF0369A1),
                      ),
                  ],
                ),
                if (_printMessage != null && _lastPrintTrxId == trx.id) ...<Widget>[
                  const SizedBox(height: 8),
                  InfoBannerBox(
                    text: _printMessage!,
                    isWarning: _printWarning,
                    icon: _printWarning
                        ? Icons.print_disabled_outlined
                        : Icons.print_outlined,
                  ),
                  if (_printWarning && _retryLastPrint != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed:
                            _printingId == null ? _retryLastPrint : null,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Coba lagi'),
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openDetail(s),
                        icon: const Icon(Icons.receipt_long_outlined, size: 18),
                        label: const Text('Lihat Detail'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _printingId != null
                            ? null
                            : () => _printBluetoothFromHistory(s),
                        icon: const Icon(Icons.bluetooth, size: 18),
                        label: const Text('Struk Bluetooth'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: _printingId != null
                          ? null
                          : () => _printFromHistory(s, 80),
                      icon: const Icon(Icons.receipt_outlined, size: 18),
                      label: const Text('Cetak Dokumen Nota 80 mm'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _printingId != null
                          ? null
                          : () => _printFromHistory(s, 210),
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('Cetak Dokumen A4'),
                    ),
                  ],
                ),
                if (_printingId == trx.id)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(
                      semanticsLabel: 'Mengirim cetak',
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryStat extends StatelessWidget {
  const _SummaryStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF1B4A8F),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF3F6FB5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: Color(0xFFDCE7FB),
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  const _SummaryLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 118,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFFDCE7FB),
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 15, color: AppTheme.textSecondary),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(
            fontSize: 12.5,
            color: AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }
}
