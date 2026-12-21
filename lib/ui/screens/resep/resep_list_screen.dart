import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/resep_repository.dart';
import '../../../data/repositories/shift_repository.dart';
import '../../../data/repositories/stok_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/resep.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../services/document_printer_service.dart';
import '../../../services/thermal_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'resep_detail_screen.dart';
import 'resep_form_screen.dart';

class ResepListScreen extends StatefulWidget {
  const ResepListScreen({
    super.key,
    required this.resepRepository,
    required this.obatRepository,
    required this.stokRepository,
    required this.penggunaRepository,
    required this.pengaturanRepository,
    this.shiftRepository,
    this.thermalPrinterService,
    this.documentPrinterService,
    this.clock,
    this.refreshSignal,
    this.onDataMutated,
    this.onSerahkanKeKasir,
  });

  final ResepRepository resepRepository;
  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final PenggunaRepository penggunaRepository;
  final PengaturanRepository pengaturanRepository;
  final ShiftRepository? shiftRepository;
  final ThermalPrinterService? thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;
  final void Function(ResepDetail detail)? onSerahkanKeKasir;

  @override
  State<ResepListScreen> createState() => _ResepListScreenState();
}

class _ResepListScreenState extends State<ResepListScreen> {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  int _loadSeq = 0;

  bool _loading = true;
  String? _error;
  StatusResep? _statusFilter;
  GolonganArsipResep? _golonganFilter;
  String? _tanggalFilter;

  List<Resep> _items = const <Resep>[];
  Map<String, int> _senama = const {};
  final _estimatedTotals = <String, Future<int?>>{};
  Pengguna? _activeShiftUser;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  bool get _hasActiveFilters =>
      _searchCtrl.text.trim().isNotEmpty ||
      _statusFilter != null ||
      _golonganFilter != null ||
      _tanggalFilter != null;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onExternalRefresh);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant ResepListScreen oldWidget) {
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
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onExternalRefresh() {
    _loadData();
  }

  void _onSearchChanged() {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _loadData);
  }

  void _resetAllFilters() {
    _debounce?.cancel();
    _searchCtrl.clear();
    setState(() {
      _statusFilter = null;
      _golonganFilter = null;
      _tanggalFilter = null;
    });
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.resepRepository.listResep(
        statusFilter: _statusFilter,
        golonganFilter: _golonganFilter,
        query: _searchCtrl.text,
        tanggalFilter: _tanggalFilter,
      );
      final senama = await widget.resepRepository.jumlahSenamaPerResep();
      Pengguna? shiftUser;
      final shiftRepo = widget.shiftRepository;
      if (shiftRepo != null) {
        final shift = await shiftRepo.getShiftAktif();
        if (shift != null) {
          shiftUser = await widget.penggunaRepository.getPenggunaById(
            shift.penggunaId,
          );
        }
      }
      if (!mounted || seq != _loadSeq) return;
      _estimatedTotals.clear();
      setState(() {
        _items = list;
        _senama = senama;
        _activeShiftUser = shiftUser;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = 'Gagal memuat daftar resep: $e';
        _loading = false;
      });
    }
  }

  /// Estimasi total harga jual item resep + tuslah. Hanya untuk ringkasan
  /// daftar; nilai final tetap dihitung ulang oleh Kasir.
  Future<int?> _estimatedTotal(Resep resep) {
    return _estimatedTotals.putIfAbsent(resep.id, () async {
      try {
        final detail = await widget.resepRepository.getResepDetail(resep.id);
        if (detail == null || detail.items.isEmpty) return null;
        var total = detail.resep.tuslahEmbalase;
        for (final itemDetail in detail.items) {
          final obatWithSatuan = await widget.obatRepository.getObatWithSatuan(
            itemDetail.item.obatId,
          );
          if (obatWithSatuan == null) return null;
          final matchingUnits = obatWithSatuan.satuanList.where(
            (s) => s.id == itemDetail.item.satuanId,
          );
          if (matchingUnits.isEmpty) return null;
          total += itemDetail.item.qtyInput * matchingUnits.first.hargaJual;
        }
        return total;
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _pickTanggalFilter() async {
    final now = _now();
    final initialDate = _tanggalFilter != null
        ? (DateTime.tryParse(_tanggalFilter!) ?? now)
        : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate.isAfter(now) ? now : initialDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked == null || !mounted) return;
    setState(() => _tanggalFilter = formatIsoDate(picked));
    await _loadData();
  }

  Future<void> _openCreateResep() async {
    if (_activeShiftUser?.peran == PeranPengguna.kasir) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Akses ditolak: peran Kasir non-kefarmasian tidak berwenang mencatat atau menykrining resep. Minta APJ, Apoteker Pendamping, atau TTK/TVF.',
          ),
        ),
      );
      return;
    }
    final createdId = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => ResepFormScreen(
          resepRepository: widget.resepRepository,
          obatRepository: widget.obatRepository,
          penggunaRepository: widget.penggunaRepository,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (createdId != null && createdId.isNotEmpty) {
      await _loadData();
      widget.onDataMutated?.call();
      if (!mounted) return;
      await _openDetail(createdId);
    }
  }

  Future<void> _openDetail(String resepId) async {
    final mutated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ResepDetailScreen(
          resepId: resepId,
          resepRepository: widget.resepRepository,
          obatRepository: widget.obatRepository,
          stokRepository: widget.stokRepository,
          penggunaRepository: widget.penggunaRepository,
          pengaturanRepository: widget.pengaturanRepository,
          shiftRepository: widget.shiftRepository,
          thermalPrinterService: widget.thermalPrinterService,
          documentPrinterService: widget.documentPrinterService,
          clock: widget.clock,
          onSerahkanKeKasir: widget.onSerahkanKeKasir,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
    if (mutated == true) {
      widget.onDataMutated?.call();
    }
  }

  Color _statusColor(StatusResep status) {
    switch (status) {
      case StatusResep.draft:
        return AppTheme.textSecondary;
      case StatusResep.terskrin:
        return AppTheme.brandBlue;
      case StatusResep.ditangguhkan:
        return const Color(0xFFB45309);
      case StatusResep.diserahkan:
        return const Color(0xFF1B7F3A);
      case StatusResep.dibatalkan:
        return AppTheme.dangerRed;
    }
  }

  Color _golonganColor(GolonganArsipResep gol) {
    switch (gol) {
      case GolonganArsipResep.narkotika:
        return AppTheme.criticalDarkRed;
      case GolonganArsipResep.psikotropika:
        return const Color(0xFF6A1B9A);
      case GolonganArsipResep.prekursor:
        return const Color(0xFFB45309);
      case GolonganArsipResep.reguler:
        return const Color(0xFF1E40AF);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isKasirOnly = _activeShiftUser?.peran == PeranPengguna.kasir;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Resep & Racikan'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: <Widget>[
            if (!isKasirOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey<String>('resep_baru_btn'),
                    onPressed: _openCreateResep,
                    icon: const Icon(Icons.add),
                    label: const Text('Resep Baru'),
                  ),
                ),
              ),
            _buildSearchAndFilterPanel(),
            if (_loading && _items.isNotEmpty) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            ..._buildResults(isKasirOnly: isKasirOnly).map(
              (child) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildResults({required bool isKasirOnly}) => <Widget>[
    if (isKasirOnly) ...<Widget>[
      const InfoBannerBox(
        key: ValueKey<String>('resep_kasir_blocked_banner'),
        isWarning: true,
        icon: Icons.lock_outline,
        text:
            'Shift aktif dipegang peran Kasir non-kefarmasian. Entri dan skrining resep hanya dapat dilakukan oleh Tenaga Kefarmasian / Apoteker ber-SIPA.',
      ),
      const SizedBox(height: 12),
    ],
    if (_loading && _items.isEmpty)
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              CircularProgressIndicator(semanticsLabel: 'Memuat daftar resep'),
              SizedBox(height: 12),
              Text(
                'Memuat daftar resep...',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      )
    else if (_error != null)
      _buildErrorCard()
    else if (_items.isEmpty)
      _buildEmptyCard(isKasirOnly: isKasirOnly)
    else ...<Widget>[
      _buildResultSummaryRow(),
      const SizedBox(height: 8),
      ..._items.map(_buildResepCard),
    ],
  ];

  Widget _buildSearchAndFilterPanel() {
    return Material(
      color: AppTheme.surfaceWhite,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                controller: _searchCtrl,
                onChanged: (_) => _onSearchChanged(),
                onSubmitted: (_) {
                  _debounce?.cancel();
                  _loadData();
                },
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Cari resep',
                  hintText: 'Nomor resep, nama pasien, atau dokter',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Bersihkan pencarian',
                          onPressed: () {
                            _debounce?.cancel();
                            _searchCtrl.clear();
                            setState(() {});
                            _loadData();
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: _pickTanggalFilter,
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(
                      _tanggalFilter != null
                          ? 'Tgl: ${formatTanggalId(_tanggalFilter!)}'
                          : 'Filter Tanggal',
                    ),
                  ),
                  if (_tanggalFilter != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        setState(() => _tanggalFilter = null);
                        _loadData();
                      },
                      icon: const Icon(Icons.close, size: 18),
                      label: const Text('Reset Tanggal'),
                    ),
                  if (_hasActiveFilters)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: _resetAllFilters,
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                      label: const Text('Reset Semua'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Status resep',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  ChoiceChip(
                    label: const Text('Semua Status'),
                    selected: _statusFilter == null,
                    onSelected: (_) {
                      setState(() => _statusFilter = null);
                      _loadData();
                    },
                  ),
                  for (final st in StatusResep.values)
                    ChoiceChip(
                      label: Text(st.label),
                      selected: _statusFilter == st,
                      onSelected: (_) {
                        setState(() => _statusFilter = st);
                        _loadData();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Golongan arsip',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  ChoiceChip(
                    label: const Text('Semua Arsip'),
                    selected: _golonganFilter == null,
                    onSelected: (_) {
                      setState(() => _golonganFilter = null);
                      _loadData();
                    },
                  ),
                  for (final g in GolonganArsipResep.values)
                    ChoiceChip(
                      label: Text(g.label),
                      selected: _golonganFilter == g,
                      onSelected: (_) {
                        setState(() => _golonganFilter = g);
                        _loadData();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultSummaryRow() {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            '${_items.length} resep ditampilkan',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: <Widget>[
            const Icon(
              Icons.error_outline,
              size: 36,
              color: AppTheme.dangerRed,
            ),
            const SizedBox(height: 10),
            Text(
              _error!,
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

  Widget _buildEmptyCard({required bool isKasirOnly}) {
    final hasFilters = _hasActiveFilters;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: <Widget>[
            Icon(
              hasFilters
                  ? Icons.search_off_outlined
                  : Icons.description_outlined,
              size: 36,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(height: 10),
            Text(
              hasFilters
                  ? 'Tidak ada resep yang cocok dengan filter aktif.'
                  : 'Belum ada resep yang tercatat. Tekan "Resep Baru" untuk menerima resep dokter, menykrining 3 aspek, meracik, mencetak etiket, lalu menyerahkan ke Kasir.',
              style: const TextStyle(color: AppTheme.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            if (hasFilters)
              OutlinedButton.icon(
                onPressed: _resetAllFilters,
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Bersihkan Filter'),
              )
            else if (!isKasirOnly)
              ElevatedButton.icon(
                onPressed: _openCreateResep,
                icon: const Icon(Icons.add),
                label: const Text('Buat Resep Baru'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildResepCard(Resep r) {
    final totalTuslahLabel = r.tuslahEmbalase > 0
        ? 'Tuslah ${formatRupiah(r.tuslahEmbalase)}'
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        key: ValueKey<String>('resep_card_${r.id}'),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openDetail(r.id),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (_senama[r.id] case final int jumlah)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: StatusPill(
                      text: '$jumlah resep senama',
                      color: Colors.deepOrange.shade900,
                      filled: true,
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            r.nomorResep,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15.5,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${formatTanggalId(r.tanggalResep)} · Arsip #${r.nomorUrutGolongan}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      text: r.status.label,
                      color: _statusColor(r.status),
                      filled:
                          r.status == StatusResep.dibatalkan ||
                          r.status == StatusResep.terskrin,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  r.namaPasien,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Dokter: ${r.namaDokter} · ${r.jenisResep.label}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    StatusPill(
                      text: r.golonganArsip.label,
                      color: _golonganColor(r.golonganArsip),
                    ),
                    if (totalTuslahLabel != null)
                      StatusPill(
                        text: totalTuslahLabel,
                        color: AppTheme.submitTeal,
                      ),
                    if (r.jumlahIterDokter > 0)
                      StatusPill(
                        text: 'Iter ${r.jumlahIterDokter}x',
                        color: const Color(0xFF0F766E),
                      ),
                    if (r.adaKetidaksesuaian)
                      const StatusPill(
                        text: 'Ada Ketidaksesuaian',
                        color: Color(0xFFB45309),
                      ),
                  ],
                ),
                const Divider(height: 18),
                _buildTotalRow(r),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTotalRow(Resep r) {
    return FutureBuilder<int?>(
      future: _estimatedTotal(r),
      builder: (context, snapshot) {
        final done = snapshot.connectionState == ConnectionState.done;
        final total = snapshot.data;
        return Row(
          children: <Widget>[
            const Icon(
              Icons.receipt_long_outlined,
              size: 17,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Estimasi total',
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              !done
                  ? 'Menghitung...'
                  : total == null
                  ? 'Belum ada harga'
                  : formatRupiah(total),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: total == null
                    ? AppTheme.textSecondary
                    : AppTheme.textPrimary,
              ),
            ),
          ],
        );
      },
    );
  }
}
