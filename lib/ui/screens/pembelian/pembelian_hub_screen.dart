import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/analitik_pembelian_repository.dart';
import '../../../data/repositories/defecta_repository.dart';
import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/konsinyasi_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../data/repositories/sync_repository.dart';
import '../../../data/repositories/usul_belanja_repository.dart';
import '../../../domain/enums/farmasi_enums.dart';
import '../../../domain/enums/pembelian_enums.dart';
import '../../../domain/enums/sync_enums.dart';
import '../../../domain/models/pembelian.dart';
import '../../../domain/models/supplier.dart';
import '../../../domain/models/surat_pesanan.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../services/document_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'analitik_pembelian_screen.dart';
import 'defecta_screen.dart';
import 'konsinyasi_screen.dart';
import 'pembelian_detail_screen.dart';
import 'pembelian_form_screen.dart';
import 'supplier_form_screen.dart';
import 'surat_pesanan_detail_screen.dart';
import 'surat_pesanan_form_screen.dart';
import 'usul_belanja_screen.dart';

class PembelianHubScreen extends StatefulWidget {
  const PembelianHubScreen({
    super.key,
    required this.pembelianRepository,
    this.konsinyasiRepository,
    required this.supplierRepository,
    required this.obatRepository,
    required this.pengaturanRepository,
    this.defectaRepository,
    this.analitikPembelianRepository,
    this.usulBelanjaRepository,
    this.penggunaRepository,
    this.laporanAktif = true,
    this.syncRepository,
    this.documentPrinterService,
    this.clock,
    this.refreshSignal,
    this.onDataMutated,
  });

  final PembelianRepository pembelianRepository;
  final KonsinyasiRepository? konsinyasiRepository;
  final SupplierRepository supplierRepository;
  final ObatRepository obatRepository;
  final PengaturanRepository pengaturanRepository;
  final DefectaRepository? defectaRepository;
  final AnalitikPembelianRepository? analitikPembelianRepository;
  final UsulBelanjaRepository? usulBelanjaRepository;
  final PenggunaRepository? penggunaRepository;
  final bool laporanAktif;
  final SyncRepository? syncRepository;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;

  @override
  State<PembelianHubScreen> createState() => _PembelianHubScreenState();
}

class _PembelianHubScreenState extends State<PembelianHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  int _loadSeq = 0;

  bool _loading = true;
  bool _companionLocked = false;
  String? _error;

  StatusFaktur? _fakturStatusFilter;
  JenisSp? _spJenisFilter;
  StatusSp? _spStatusFilter;
  bool _includeArchivedSuppliers = false;

  List<PembelianSummary> _fakturList = <PembelianSummary>[];
  List<SuratPesananSummary> _spList = <SuratPesananSummary>[];
  List<Supplier> _supplierList = <Supplier>[];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
    widget.refreshSignal?.addListener(_onExternalRefresh);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant PembelianHubScreen oldWidget) {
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
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onExternalRefresh() {
    _loadData();
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), _loadData);
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = _searchCtrl.text;
      final fakturFuture = widget.pembelianRepository.listPembelian(
        statusFilter: _fakturStatusFilter,
        query: query,
      );
      final spFuture = widget.pembelianRepository.listSuratPesanan(
        jenisFilter: _spJenisFilter,
        statusFilter: _spStatusFilter,
        query: query,
      );
      final supFuture = widget.supplierRepository.listSuppliers(
        query: query,
        includeArchived: _includeArchivedSuppliers,
      );
      final fakturs = await fakturFuture;
      final sps = await spFuture;
      final sups = await supFuture;
      var companionLocked = false;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        final syncState = await syncRepo.getSyncState();
        companionLocked = syncState.deviceRole == DeviceRole.pendamping &&
            syncState.batasiTerkendaliUtama;
      }
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _fakturList = fakturs;
        _spList = sps;
        _supplierList = sups;
        _companionLocked = companionLocked;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = 'Gagal memuat modul pembelian: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openCreateFaktur() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PembelianFormScreen(
          pembelianRepository: widget.pembelianRepository,
          supplierRepository: widget.supplierRepository,
          obatRepository: widget.obatRepository,
          pengaturanRepository: widget.pengaturanRepository,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
    }
  }

  Future<void> _openCreateSp() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SuratPesananFormScreen(
          pembelianRepository: widget.pembelianRepository,
          supplierRepository: widget.supplierRepository,
          obatRepository: widget.obatRepository,
          pengaturanRepository: widget.pengaturanRepository,
          syncRepository: widget.syncRepository,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
    }
  }

  Future<void> _openSupplierForm([Supplier? existing]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SupplierFormScreen(
          supplierRepository: widget.supplierRepository,
          existing: existing,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
    }
  }

  void _openDefecta() {
    final repo = widget.defectaRepository;
    if (repo == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DefectaScreen(
          defectaRepository: repo,
          supplierRepository: widget.supplierRepository,
          pembelianRepository: widget.pembelianRepository,
          clock: widget.clock,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabIdx = _tabController.index;
    final fabLabel = tabIdx == 0
        ? 'Buat Faktur'
        : (tabIdx == 1 ? 'Buat SP' : 'Tambah Supplier');
    final fabAction = tabIdx == 0
        ? _openCreateFaktur
        : (tabIdx == 1 ? _openCreateSp : () => _openSupplierForm());

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pembelian PBF'),
        actions: <Widget>[
          if (widget.konsinyasiRepository != null && widget.penggunaRepository != null)
            IconButton(
              tooltip: 'Konsinyasi',
              onPressed: () async {
                await Navigator.of(context).push<void>(MaterialPageRoute(
                  builder: (_) => KonsinyasiScreen(
                    repository: widget.konsinyasiRepository!,
                    supplierRepository: widget.supplierRepository,
                    obatRepository: widget.obatRepository,
                    penggunaRepository: widget.penggunaRepository!,
                  ),
                ));
                if (!mounted) return;
                await _loadData();
                widget.onDataMutated?.call();
              },
              icon: const Icon(Icons.inventory_2_outlined),
            ),
          if (widget.defectaRepository != null)
            IconButton(
              tooltip: 'Defecta (daftar belanja)',
              onPressed: _openDefecta,
              icon: const Icon(Icons.playlist_add_check_outlined),
            ),
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const <Tab>[
            Tab(text: 'Faktur PBF'),
            Tab(text: 'Surat Pesanan'),
            Tab(text: 'Supplier'),
            Tab(text: 'Analitik'),
            Tab(text: 'Usul Belanja'),
          ],
        ),
      ),
      floatingActionButton: tabIdx <= 2
          ? FloatingActionButton.extended(
              heroTag: 'fab_pembelian_hub',
              onPressed: fabAction,
              icon: const Icon(Icons.add),
              label: Text(fabLabel),
            )
          : null,
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => _onSearchChanged(),
              decoration: InputDecoration(
                hintText: 'Cari nomor faktur, nomor SP, atau nama supplier',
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
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 10),
                            ElevatedButton(
                              onPressed: _loadData,
                              child: const Text('Coba Lagi'),
                            ),
                          ],
                        ),
                      )
                    : TabBarView(
                        controller: _tabController,
                        children: <Widget>[
                          _buildFakturTab(),
                          _buildSpTab(),
                          _buildSupplierTab(),
                          _buildAnalitikTab(),
                          _buildUsulBelanjaTab(),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildFakturTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        Wrap(
          spacing: 6,
          children: <Widget>[
            ChoiceChip(
              label: const Text('Semua'),
              selected: _fakturStatusFilter == null,
              onSelected: (_) {
                setState(() => _fakturStatusFilter = null);
                _loadData();
              },
            ),
            ...StatusFaktur.values.map(
              (st) => ChoiceChip(
                label: Text(st.label),
                selected: _fakturStatusFilter == st,
                onSelected: (_) {
                  setState(() => _fakturStatusFilter = st);
                  _loadData();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_fakturList.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Belum ada faktur pembelian. Tekan "Buat Faktur" untuk mencatat penerimaan PBF.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ..._fakturList.map((s) {
            final p = s.pembelian;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  onTap: () async {
                    final mutated = await Navigator.of(context).push<bool>(
                      MaterialPageRoute<bool>(
                        builder: (_) => PembelianDetailScreen(
                          pembelianId: p.id,
                          pembelianRepository: widget.pembelianRepository,
                          supplierRepository: widget.supplierRepository,
                          obatRepository: widget.obatRepository,
                          pengaturanRepository: widget.pengaturanRepository,
                          clock: widget.clock,
                        ),
                      ),
                    );
                    if (!mounted) return;
                    if (mutated == true) {
                      await _loadData();
                      widget.onDataMutated?.call();
                    }
                  },
                  title: Text(
                    '${p.nomorFaktur} (${p.nomorPenerimaan})',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${s.namaSupplier} | ${formatTanggalId(p.tanggalTerima)}\n${s.jumlahItem} item | ${formatRupiah(p.totalFaktur)}',
                  ),
                  trailing: StatusPill(
                    text: p.statusFaktur.label,
                    color: p.statusFaktur == StatusFaktur.diposting
                        ? const Color(0xFF1B7F3A)
                        : (p.statusFaktur == StatusFaktur.dibatalkan
                            ? AppTheme.dangerRed
                            : AppTheme.textSecondary),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildSpTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        if (_companionLocked) ...<Widget>[
          const InfoBannerBox(
            key: ValueKey<String>('sp_hub_companion_lock_banner'),
            isWarning: true,
            icon: Icons.lock_outline,
            text:
                'Kunci Perangkat Pendamping aktif: penerbitan/pengiriman SP Terkendali (Narkotika, Psikotropika, Prekursor, OOT) dibatasi hanya di Perangkat Utama. SP Reguler tetap dapat dibuat.',
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: <Widget>[
            ChoiceChip(
              label: const Text('Semua Jenis'),
              selected: _spJenisFilter == null,
              onSelected: (_) {
                setState(() => _spJenisFilter = null);
                _loadData();
              },
            ),
            ...JenisSp.values.map(
              (j) => ChoiceChip(
                label: Text(j.label),
                selected: _spJenisFilter == j,
                onSelected: (_) {
                  setState(() => _spJenisFilter = j);
                  _loadData();
                },
              ),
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
              selected: _spStatusFilter == null,
              onSelected: (_) {
                setState(() => _spStatusFilter = null);
                _loadData();
              },
            ),
            ...StatusSp.values.map(
              (st) => ChoiceChip(
                label: Text(st.label),
                selected: _spStatusFilter == st,
                onSelected: (_) {
                  setState(() => _spStatusFilter = st);
                  _loadData();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_spList.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Belum ada Surat Pesanan. Tekan "Buat SP" untuk menyusun pesanan ke PBF.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ..._spList.map((s) {
            final sp = s.suratPesanan;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  onTap: () async {
                    final mutated = await Navigator.of(context).push<bool>(
                      MaterialPageRoute<bool>(
                        builder: (_) => SuratPesananDetailScreen(
                          suratPesananId: sp.id,
                          pembelianRepository: widget.pembelianRepository,
                          supplierRepository: widget.supplierRepository,
                          obatRepository: widget.obatRepository,
                          pengaturanRepository: widget.pengaturanRepository,
                          syncRepository: widget.syncRepository,
                          documentPrinterService: widget.documentPrinterService,
                          clock: widget.clock,
                        ),
                      ),
                    );
                    if (!mounted) return;
                    if (mutated == true) {
                      await _loadData();
                      widget.onDataMutated?.call();
                    }
                  },
                  title: Text(
                    sp.nomorSp,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${s.namaSupplier} | SP ${sp.jenisSp.label}\nTerima: ${s.totalQtyDiterimaDasar}/${s.totalQtyPesanDasar} unit dasar',
                  ),
                  trailing: StatusPill(
                    text: sp.statusSp.label,
                    color: sp.statusSp == StatusSp.selesai
                        ? const Color(0xFF1B7F3A)
                        : (sp.statusSp == StatusSp.dibatalkan
                            ? AppTheme.dangerRed
                            : AppTheme.brandBlue),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildAnalitikTab() {
    if (!widget.laporanAktif || _tabController.index != 3) {
      return const SizedBox.shrink();
    }
    final repo = widget.analitikPembelianRepository;
    if (repo == null) {
      return const Center(child: Text('Modul analitik belum terhubung.'));
    }
    return AnalitikPembelianScreen(
      repository: repo,
      penggunaRepository: widget.penggunaRepository,
      clock: widget.clock,
    );
  }

  Widget _buildUsulBelanjaTab() {
    if (!widget.laporanAktif || _tabController.index != 4) {
      return const SizedBox.shrink();
    }
    final repo = widget.usulBelanjaRepository;
    if (repo == null) {
      return const Center(child: Text('Modul usul belanja belum terhubung.'));
    }
    return UsulBelanjaScreen(
      repository: repo,
      penggunaRepository: widget.penggunaRepository,
      clock: widget.clock,
    );
  }

  Widget _buildSupplierTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        FilterChip(
          label: const Text('Tampilkan Arsip'),
          selected: _includeArchivedSuppliers,
          onSelected: (v) {
            setState(() => _includeArchivedSuppliers = v);
            _loadData();
          },
        ),
        const SizedBox(height: 8),
        if (_supplierList.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Belum ada data supplier. Tekan "Tambah Supplier" untuk mendaftarkan PBF resmi.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          ..._supplierList.map((s) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  onTap: () => _openSupplierForm(s),
                  title: Text(
                    s.namaSupplier,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${s.kodeSupplier} | ${s.jenisPemasok.label}'
                    '${(s.noIzinPbf ?? '').isNotEmpty ? '\nIzin PBF: ${s.noIzinPbf}' : ''}',
                  ),
                  trailing: StatusPill(
                    text: s.isAktif ? 'Aktif' : 'Arsip',
                    color: s.isAktif
                        ? const Color(0xFF1B7F3A)
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }
}
