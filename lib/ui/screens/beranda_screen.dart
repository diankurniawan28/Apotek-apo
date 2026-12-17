import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/pengguna_repository.dart';
import '../../data/repositories/rak_repository.dart';
import '../../data/repositories/register_npp_repository.dart';
import '../../data/repositories/stok_opname_repository.dart';
import '../../data/repositories/stok_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/seed/dummy_data_seeder.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/pharmacy_barcode_parser.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/barcode_scanner_service.dart';
import '../../services/document_printer_service.dart';
import '../../services/register_npp_export_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import 'obat_detail_screen.dart';
import 'obat_form_screen.dart';
import 'opname/stok_opname_list_screen.dart';
import 'register_npp_screen.dart';
import 'stok/master_rak_screen.dart';
import 'sync_reconciliation_screen.dart';

class BerandaScreen extends StatefulWidget {
  const BerandaScreen({
    super.key,
    required this.obatRepository,
    required this.stokRepository,
    this.stokOpnameRepository,
    this.rakRepository,
    this.syncRepository,
    this.penggunaRepository,
    this.registerNppRepository,
    this.registerNppExporter,
    this.documentPrinterService,
    this.clock,
    this.barcodeScanner,
    this.refreshSignal,
    this.onDataMutated,
    this.showAppBar = true,
  });

  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final StokOpnameRepository? stokOpnameRepository;
  final RakRepository? rakRepository;
  final SyncRepository? syncRepository;
  final PenggunaRepository? penggunaRepository;
  final RegisterNppRepository? registerNppRepository;
  final RegisterNppExporter? registerNppExporter;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;
  final BarcodeScanLauncher? barcodeScanner;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;
  final bool showAppBar;

  @override
  State<BerandaScreen> createState() => _BerandaScreenState();
}

class _BerandaScreenState extends State<BerandaScreen> {
  final TextEditingController _searchController = TextEditingController();

  bool _isLoading = true;
  bool _isSeeding = false;
  String? _errorMessage;
  BerandaLoadResult? _data;

  AlertFilter? _activeAlertFilter;
  GolonganObat? _selectedGolongan;
  JenisSp? _selectedJenisSp;
  bool _includeArchived = false;
  int _loadRequestSeq = 0;
  Timer? _searchDebounce;
  int _openSyncConflicts = 0;
  int _openCriticalSyncConflicts = 0;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onExternalRefresh);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant BerandaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_onExternalRefresh);
      widget.refreshSignal?.addListener(_onExternalRefresh);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    widget.refreshSignal?.removeListener(_onExternalRefresh);
    _searchController.dispose();
    super.dispose();
  }

  void _onExternalRefresh() {
    _loadData();
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 200), _loadData);
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final reqSeq = ++_loadRequestSeq;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final result = await widget.obatRepository.listObatSummaries(
        hariIni: _now(),
        query: _searchController.text,
        golongan: _selectedGolongan,
        jenisSp: _selectedJenisSp,
        includeArchived: _includeArchived,
        alertFilter: _activeAlertFilter,
      );
      var openConflicts = 0;
      var criticalConflicts = 0;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        openConflicts = await syncRepo.countOpenConflicts();
        criticalConflicts = await syncRepo.countOpenConflicts(
          criticalOnly: true,
        );
      }
      if (!mounted || reqSeq != _loadRequestSeq) return;
      setState(() {
        _data = result;
        _openSyncConflicts = openConflicts;
        _openCriticalSyncConflicts = criticalConflicts;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || reqSeq != _loadRequestSeq) return;
      setState(() {
        _errorMessage = 'Gagal memuat data obat: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _muatContohDummy() async {
    if (_isSeeding) return;
    setState(() => _isSeeding = true);
    try {
      final seeder = DummyDataSeeder(
        obatRepository: widget.obatRepository,
        stokRepository: widget.stokRepository,
        clock: widget.clock,
      );
      final inserted = await seeder.seedSampleCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            inserted > 0
                ? '$inserted contoh obat dummy berhasil dimuat.'
                : 'Semua contoh obat dummy sudah ada.',
          ),
        ),
      );
      await _loadData();
      widget.onDataMutated?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat data dummy: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSeeding = false);
      }
    }
  }

  Future<void> _openStokOpname() async {
    final repo = widget.stokOpnameRepository;
    if (repo == null) return;
    final mutated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => StokOpnameListScreen(
          stokOpnameRepository: repo,
          obatRepository: widget.obatRepository,
          syncRepository: widget.syncRepository,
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

  Future<void> _openMasterRak() async {
    final repo = widget.rakRepository;
    if (repo == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MasterRakScreen(
          rakRepository: repo,
          penggunaRepository: widget.penggunaRepository,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
  }

  Future<void> _openRegisterNpp() async {
    final repo = widget.registerNppRepository;
    final penggunaRepo = widget.penggunaRepository;
    if (repo == null || penggunaRepo == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RegisterNppScreen(
          registerNppRepository: repo,
          penggunaRepository: penggunaRepo,
          registerNppExporter: widget.registerNppExporter,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
    widget.onDataMutated?.call();
  }

  Future<void> _openTambahObat() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ObatFormScreen(
          obatRepository: widget.obatRepository,
          rakRepository: widget.rakRepository,
          clock: widget.clock,
          barcodeScanner: widget.barcodeScanner,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
    }
  }

  Future<void> _openDetailObat(ObatSummary summary) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ObatDetailScreen(
          obatId: summary.obat.id,
          obatRepository: widget.obatRepository,
          stokRepository: widget.stokRepository,
          rakRepository: widget.rakRepository,
          clock: widget.clock,
          barcodeScanner: widget.barcodeScanner,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
    widget.onDataMutated?.call();
  }

  Future<void> _scanCariObat() async {
    final launcher = widget.barcodeScanner ?? openDefaultBarcodeScanner;
    final rawCode = await launcher(context, title: 'Scan Barcode / QR Obat');
    if (!mounted || rawCode == null || rawCode.trim().isEmpty) return;

    final lookup = await widget.obatRepository.findObatByScannedBarcode(
      rawCode,
      hariIni: _now(),
      includeArchived: true,
    );
    if (!mounted) return;
    if (lookup != null) {
      setState(() {
        _activeAlertFilter = null;
        _selectedGolongan = null;
        _selectedJenisSp = null;
        _searchController.text = lookup.obatSummary.obat.kodeSku;
        if (!lookup.obatSummary.obat.isAktif) {
          _includeArchived = true;
        }
      });
      await _loadData();
      return;
    }

    final parsed = parsePharmacyBarcode(rawCode);
    final fallbackQuery = parsed.barcodeCandidates.isNotEmpty
        ? parsed.barcodeCandidates.first
        : (parsed.nieBpom ?? parsed.raw);
    setState(() {
      _searchController.text = fallbackQuery;
    });
    await _loadData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Kode "$fallbackQuery" tidak ditemukan di master obat.'),
      ),
    );
  }

  void _toggleAlertFilter(AlertFilter? filter) {
    setState(() {
      _activeAlertFilter = _activeAlertFilter == filter ? null : filter;
    });
    _loadData();
  }

  void _clearAllFilters() {
    setState(() {
      _searchController.clear();
      _activeAlertFilter = null;
      _selectedGolongan = null;
      _selectedJenisSp = null;
      _includeArchived = false;
    });
    _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final ringkasan = _data?.ringkasan;
    final items = _data?.items ?? const <ObatSummary>[];
    final hasAnyFilter = _searchController.text.trim().isNotEmpty ||
        _activeAlertFilter != null ||
        _selectedGolongan != null ||
        _selectedJenisSp != null ||
        _includeArchived;

    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(
              title: const Text('Stok & Obat'),
              actions: <Widget>[
                IconButton(
                  tooltip: 'Muat Contoh Data Dummy',
                  onPressed: _isSeeding ? null : _muatContohDummy,
                  icon: _isSeeding
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : const Icon(Icons.playlist_add_check_circle_outlined),
                ),
                IconButton(
                  tooltip: 'Muat Ulang',
                  onPressed: _loadData,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            )
          : null,
      body: _buildBody(ringkasan, items, hasAnyFilter),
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

  Widget _buildSyncConflictBanner() {
    final isCritical = _openCriticalSyncConflicts > 0;
    final bgColor =
        isCritical ? const Color(0xFFFEF2F2) : const Color(0xFFFFFBEB);
    final borderColor =
        isCritical ? AppTheme.dangerRed : const Color(0xFFD97706);
    final fgColor =
        isCritical ? AppTheme.dangerRed : const Color(0xFF92400E);
    return Container(
      key: const ValueKey<String>('beranda_sync_conflict_banner'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                isCritical
                    ? Icons.gpp_maybe_rounded
                    : Icons.warning_amber_rounded,
                color: fgColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCritical
                      ? 'Konflik Sync Kritis Obat Terkendali'
                      : 'Konflik Sync Terbuka Perlu Rekonsiliasi',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: fgColor,
                    fontSize: 13.5,
                  ),
                ),
              ),
              StatusPill(
                text: '$_openSyncConflicts',
                color: borderColor,
                filled: true,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            isCritical
                ? 'Ada $_openCriticalSyncConflicts konflik obat terkendali (total $_openSyncConflicts konflik terbuka). Batch terdampak ditahan dan data pelaporan SIPNAP/BPOM belum dapat difinalisasi sebelum rekonsiliasi APJ selesai.'
                : 'Ada $_openSyncConflicts konflik sync terbuka. Batch terdampak ditahan dari FEFO sampai Berita Acara Rekonsiliasi selesai.',
            style: TextStyle(color: fgColor, fontSize: 12.5, height: 1.35),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: _openSyncReconciliation,
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: const Text('Buka Rekonsiliasi'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BerandaRingkasan? ringkasan,
    List<ObatSummary> items,
    bool hasAnyFilter,
  ) {
    if (_isLoading && _data == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && _data == null) {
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
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _loadData,
                child: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              key: const ValueKey<String>('beranda_tambah_obat_btn'),
              onPressed: _openTambahObat,
              icon: const Icon(Icons.add),
              label: const Text('Tambah Obat'),
            ),
          ),
          const SizedBox(height: 12),
          if (_openSyncConflicts > 0) _buildSyncConflictBanner(),
          if (_errorMessage != null) ...<Widget>[
            Card(
              child: ListTile(
                leading: const Icon(
                  Icons.error_outline,
                  color: AppTheme.dangerRed,
                ),
                title: Text(_errorMessage!),
                trailing: TextButton(
                  onPressed: _loadData,
                  child: const Text('Coba Lagi'),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (widget.stokOpnameRepository != null ||
              widget.rakRepository != null ||
              (widget.registerNppRepository != null &&
                  widget.penggunaRepository != null)) ...<Widget>[
            Semantics(
              header: true,
              child: const Text(
                'Akses Cepat',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (widget.stokOpnameRepository != null)
                  OutlinedButton.icon(
                    onPressed: _openStokOpname,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('Stok Opname'),
                  ),
                if (widget.rakRepository != null)
                  OutlinedButton.icon(
                    onPressed: _openMasterRak,
                    icon: const Icon(Icons.shelves),
                    label: const Text('Master Rak'),
                  ),
                if (widget.registerNppRepository != null &&
                    widget.penggunaRepository != null)
                  OutlinedButton.icon(
                    onPressed: _openRegisterNpp,
                    icon: const Icon(Icons.menu_book_outlined),
                    label: const Text('Register NPP'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (ringkasan != null) _buildRingkasanGrid(ringkasan),
          const SizedBox(height: 14),
          _buildSearchAndFilters(ringkasan, hasAnyFilter),
          const SizedBox(height: 14),
          if (items.isEmpty)
            _buildEmptyState(hasAnyFilter)
          else
            ...items.map(_buildObatCard),
        ],
      ),
    );
  }

  Widget _buildRingkasanGrid(BerandaRingkasan ringkasan) {
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _SummaryCard(
                key: const ValueKey<String>('summary_card_total'),
                title: 'Total Obat Aktif',
                count: ringkasan.totalObatAktif,
                accentColor: AppTheme.brandBlue,
                selected: _activeAlertFilter == null,
                onTap: () => _toggleAlertFilter(null),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryCard(
                key: const ValueKey<String>('summary_card_stok_menipis'),
                title: 'Stok Menipis',
                count: ringkasan.jumlahStokMenipis,
                accentColor: const Color(0xFFB45309),
                selected: _activeAlertFilter == AlertFilter.stokMenipis,
                onTap: () => _toggleAlertFilter(AlertFilter.stokMenipis),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _SummaryCard(
                key: const ValueKey<String>('summary_card_ed_kritis'),
                title: 'ED Kritis / Lewat',
                count: ringkasan.jumlahEdKritisAtauLewat,
                accentColor: AppTheme.dangerRed,
                selected: _activeAlertFilter == AlertFilter.edKritisAtauLewat,
                onTap: () => _toggleAlertFilter(AlertFilter.edKritisAtauLewat),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SummaryCard(
                key: const ValueKey<String>('summary_card_waspada_ed'),
                title: 'Waspada ED',
                count: ringkasan.jumlahWaspadaEd,
                accentColor: const Color(0xFFD97706),
                selected: _activeAlertFilter == AlertFilter.waspadaEd,
                onTap: () => _toggleAlertFilter(AlertFilter.waspadaEd),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSearchAndFilters(
    BerandaRingkasan? ringkasan,
    bool hasAnyFilter,
  ) {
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
                labelText: 'Cari obat',
                hintText: 'Nama, zat aktif, SKU, atau barcode',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        tooltip: 'Hapus pencarian',
                        onPressed: () {
                          _searchDebounce?.cancel();
                          _searchController.clear();
                          _loadData();
                        },
                        icon: const Icon(Icons.close),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            Tooltip(
              message: 'Scan Barcode',
              excludeFromSemantics: true,
              child: OutlinedButton.icon(
                onPressed: _scanCariObat,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scan Barcode'),
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth < 360 ||
                    MediaQuery.textScalerOf(context).scale(1) > 1.15;
                final golonganField = DropdownButtonFormField<GolonganObat?>(
                  key: ValueKey<GolonganObat?>(_selectedGolongan),
                  initialValue: _selectedGolongan,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Golongan',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  items: <DropdownMenuItem<GolonganObat?>>[
                    const DropdownMenuItem<GolonganObat?>(
                      value: null,
                      child: Text('Semua Golongan'),
                    ),
                    ...GolonganObat.values.map(
                      (g) => DropdownMenuItem<GolonganObat?>(
                        value: g,
                        child: Text(g.shortLabel),
                      ),
                    ),
                  ],
                  onChanged: (val) {
                    setState(() => _selectedGolongan = val);
                    _loadData();
                  },
                );
                final spField = DropdownButtonFormField<JenisSp?>(
                  key: ValueKey<JenisSp?>(_selectedJenisSp),
                  initialValue: _selectedJenisSp,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Jenis SP',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  items: <DropdownMenuItem<JenisSp?>>[
                    const DropdownMenuItem<JenisSp?>(
                      value: null,
                      child: Text('Semua SP'),
                    ),
                    ...JenisSp.values.map(
                      (sp) => DropdownMenuItem<JenisSp?>(
                        value: sp,
                        child: Text(sp.label),
                      ),
                    ),
                  ],
                  onChanged: (val) {
                    setState(() => _selectedJenisSp = val);
                    _loadData();
                  },
                );
                if (narrow) {
                  return Column(
                    children: <Widget>[
                      golonganField,
                      const SizedBox(height: 10),
                      spField,
                    ],
                  );
                }
                return Row(
                  children: <Widget>[
                    Expanded(child: golonganField),
                    const SizedBox(width: 10),
                    Expanded(child: spField),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                FilterChip(
                  label: Text(
                    'Pra-Retur PBF (${ringkasan?.jumlahPraReturPbf ?? 0})',
                  ),
                  selected: _activeAlertFilter == AlertFilter.praReturPbf,
                  onSelected: (_) => _toggleAlertFilter(AlertFilter.praReturPbf),
                ),
                FilterChip(
                  label: const Text('Tampilkan Arsip'),
                  selected: _includeArchived,
                  onSelected: (val) {
                    setState(() => _includeArchived = val);
                    _loadData();
                  },
                ),
                if (hasAnyFilter)
                  ActionChip(
                    avatar: const Icon(Icons.filter_alt_off, size: 16),
                    label: const Text('Reset Filter'),
                    onPressed: _clearAllFilters,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool hasAnyFilter) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: <Widget>[
            Icon(
              hasAnyFilter ? Icons.search_off : Icons.medication_outlined,
              size: 46,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(height: 12),
            Text(
              hasAnyFilter
                  ? 'Tidak ada obat yang cocok dengan filter.'
                  : 'Belum ada data obat di apotek.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasAnyFilter
                  ? 'Coba ubah kata kunci pencarian atau reset filter aktif.'
                  : 'Tambah obat baru atau muat contoh data dummy untuk langsung mencoba stok dan FEFO.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            if (hasAnyFilter)
              OutlinedButton(
                onPressed: _clearAllFilters,
                child: const Text('Reset Filter'),
              )
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  ElevatedButton.icon(
                    onPressed: _openTambahObat,
                    icon: const Icon(Icons.add),
                    label: const Text('Tambah Obat'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isSeeding ? null : _muatContohDummy,
                    icon: const Icon(Icons.dataset_outlined),
                    label: const Text('Muat Contoh Data Dummy'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildObatCard(ObatSummary summary) {
    final obat = summary.obat;
    final today = _now();
    final sisaHari = summary.edTerdekatIso != null
        ? hitungSisaHariEd(summary.edTerdekatIso!, today)
        : null;
    final sediaanKekuatan = <String>[
      if ((obat.bentukSediaan ?? '').isNotEmpty) obat.bentukSediaan!,
      if ((obat.kekuatan ?? '').isNotEmpty) obat.kekuatan!,
    ].join(' ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openDetailObat(summary),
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
                            obat.namaObat,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            <String>[
                              obat.kodeSku,
                              if ((obat.zatAktif ?? '').isNotEmpty)
                                obat.zatAktif!,
                              if (sediaanKekuatan.isNotEmpty) sediaanKekuatan,
                            ].join(' | '),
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
                        Text(
                          formatRupiah(obat.hargaJualDasar),
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                            fontFeatures: <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        Text(
                          '/${obat.satuanDasar}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    GolonganBadge(golongan: obat.golonganObat),
                    if (obat.jenisSp != JenisSp.reguler)
                      StatusPill(
                        text: 'SP ${obat.jenisSp.label}',
                        color: const Color(0xFF1E40AF),
                      ),
                    if (obat.isOwa)
                      const StatusPill(
                        text: 'OWA',
                        color: Color(0xFF0F766E),
                      ),
                    if (obat.isLasa)
                      const StatusPill(
                        text: 'LASA',
                        color: Color(0xFFB45309),
                      ),
                    if (obat.lemariKhususNpp)
                      const StatusPill(
                        text: 'Lemari NPP',
                        color: Color(0xFF6A1B9A),
                      ),
                    if (obat.kondisiSuhu != KondisiSuhu.suhuRuang)
                      StatusPill(
                        text: obat.kondisiSuhu.shortLabel,
                        color: const Color(0xFF0369A1),
                      ),
                    if (!obat.statusDijual)
                      const StatusPill(
                        text: 'Tidak Dijual',
                        color: Color(0xFF9A3412),
                      ),
                    if (!obat.isAktif)
                      const StatusPill(
                        text: 'Diarsipkan',
                        color: Color(0xFF475569),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: AppTheme.borderSubtle),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      'Layak jual: ${summary.totalStokLayakJual} ${obat.satuanDasar}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: summary.isStokMenipis
                            ? AppTheme.dangerRed
                            : AppTheme.textPrimary,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    if (summary.isStokMenipis)
                      const StatusPill(
                        text: 'Stok Menipis',
                        color: AppTheme.dangerRed,
                      ),
                    if (summary.totalStokEdAktif > 0)
                      StatusPill(
                        text: 'ED Aktif: ${summary.totalStokEdAktif}',
                        color: AppTheme.criticalDarkRed,
                        filled: true,
                      ),
                    if (summary.totalStokKarantina > 0)
                      StatusPill(
                        text: 'Karantina: ${summary.totalStokKarantina}',
                        color: const Color(0xFF64748B),
                      ),
                    if (summary.edTerdekatIso != null &&
                        summary.statusEdTerdekat != null) ...<Widget>[
                      Text(
                        'ED ${formatTanggalId(summary.edTerdekatIso!)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      StatusEdBadge(
                        status: summary.statusEdTerdekat!,
                        sisaHari: sisaHari,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    super.key,
    required this.title,
    required this.count,
    required this.accentColor,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final int count;
  final Color accentColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? accentColor.withValues(alpha: 0.1) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 76),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? accentColor : AppTheme.borderSubtle,
                width: selected ? 1.8 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: accentColor,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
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
