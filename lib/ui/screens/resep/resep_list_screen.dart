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
  final void Function(String resepId)? onSerahkanKeKasir;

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
  Pengguna? _activeShiftUser;

  DateTime _now() => (widget.clock ?? DateTime.now)();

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
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _loadData);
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
      Pengguna? shiftUser;
      final shiftRepo = widget.shiftRepository;
      if (shiftRepo != null) {
        final shift = await shiftRepo.getShiftAktif();
        if (shift != null) {
          shiftUser =
              await widget.penggunaRepository.getPenggunaById(shift.penggunaId);
        }
      }
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = list;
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

  Future<void> _pickTanggalFilter() async {
    final now = _now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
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
      floatingActionButton: isKasirOnly
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_resep_baru',
              onPressed: _openCreateResep,
              icon: const Icon(Icons.add),
              label: const Text('Resep Baru'),
            ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: <Widget>[
            if (isKasirOnly) ...<Widget>[
              const InfoBannerBox(
                key: ValueKey<String>('resep_kasir_blocked_banner'),
                isWarning: true,
                icon: Icons.lock_outline,
                text:
                    'Shift aktif dipegang peran Kasir non-kefarmasian. Entri dan skrining resep hanya dapat dilakukan oleh Tenaga Kefarmasian / Apoteker ber-SIPA.',
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _searchCtrl,
              onChanged: (_) => _onSearchChanged(),
              decoration: InputDecoration(
                hintText: 'Cari nomor resep, nama pasien, atau dokter',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Bersihkan pencarian',
                        onPressed: () {
                          _searchCtrl.clear();
                          _loadData();
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: <Widget>[
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_outlined, size: 16),
                  label: Text(
                    _tanggalFilter != null
                        ? 'Tgl: ${formatTanggalId(_tanggalFilter!)}'
                        : 'Filter Tanggal',
                  ),
                  onPressed: _pickTanggalFilter,
                ),
                if (_tanggalFilter != null)
                  ActionChip(
                    avatar: const Icon(Icons.close, size: 16),
                    label: const Text('Reset Tanggal'),
                    onPressed: () {
                      setState(() => _tanggalFilter = null);
                      _loadData();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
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
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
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
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: <Widget>[
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        onPressed: _loadData,
                        child: const Text('Coba Lagi'),
                      ),
                    ],
                  ),
                ),
              )
            else if (_items.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'Belum ada resep yang cocok. Tekan "Resep Baru" untuk menerima resep dokter, menykrining 3 aspek, meracik, mencetak etiket, lalu menyerahkan ke Kasir.',
                    style: TextStyle(color: AppTheme.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              ..._items.map((r) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openDetail(r.id),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    r.nomorResep,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                StatusPill(
                                  text: r.status.label,
                                  color: _statusColor(r.status),
                                  filled: r.status == StatusResep.dibatalkan,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Pasien: ${r.namaPasien} | Dokter: ${r.namaDokter}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Tgl Resep: ${formatTanggalId(r.tanggalResep)} | ${r.jenisResep.label} | Arsip #${r.nomorUrutGolongan}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: <Widget>[
                                StatusPill(
                                  text: r.golonganArsip.label,
                                  color: _golonganColor(r.golonganArsip),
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
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
