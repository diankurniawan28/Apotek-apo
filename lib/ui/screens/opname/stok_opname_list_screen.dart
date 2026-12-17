import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/stok_opname_repository.dart';
import '../../../data/repositories/sync_repository.dart';
import '../../../domain/enums/opname_enums.dart';
import '../../../domain/enums/sync_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/stok_opname.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../services/document_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'stok_opname_detail_screen.dart';
import 'stok_opname_form_screen.dart';

class StokOpnameListScreen extends StatefulWidget {
  const StokOpnameListScreen({
    super.key,
    required this.stokOpnameRepository,
    required this.obatRepository,
    this.syncRepository,
    this.documentPrinterService,
    this.clock,
  });

  final StokOpnameRepository stokOpnameRepository;
  final ObatRepository obatRepository;
  final SyncRepository? syncRepository;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;

  @override
  State<StokOpnameListScreen> createState() => _StokOpnameListScreenState();
}

class _StokOpnameListScreenState extends State<StokOpnameListScreen> {
  bool _loading = true;
  String? _error;
  List<StokOpnameSummary> _items = <StokOpnameSummary>[];
  int _heldOrNegativeBatchCount = 0;
  bool _companionLocked = false;
  bool _mutated = false;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.stokOpnameRepository.listStokOpname();
      final heldCount =
          await widget.stokOpnameRepository.countHeldOrNegativeBatches();
      var companionLocked = false;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        final syncState = await syncRepo.getSyncState();
        companionLocked = syncState.deviceRole == DeviceRole.pendamping &&
            syncState.batasiTerkendaliUtama;
      }
      if (!mounted) return;
      setState(() {
        _items = list;
        _heldOrNegativeBatchCount = heldCount;
        _companionLocked = companionLocked;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat daftar Stok Opname: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openMulaiOpnameDialog() async {
    if (_companionLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Stok Opname dikunci di Perangkat Pendamping agar tidak menimbulkan draft lokal yang tidak dapat difinalisasi. Jalankan Stok Opname di Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
          ),
        ),
      );
      return;
    }
    var selectedMode = ModeOpname.parsialNpp;
    var sertakanSaldoNol = false;
    final rakList = await widget.stokOpnameRepository.listLokasiRakAktif();
    final obatRes = await widget.obatRepository.listObatSummaries(
      hariIni: _now(),
    );
    if (!mounted) return;

    String? selectedRak = rakList.isNotEmpty ? rakList.first : null;
    final selectedObatIds = <String>{};
    final obatSearchCtrl = TextEditingController();
    String? dlgErr;
    var isSubmitting = false;

    final created = await showDialog<StokOpnameDetail>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: obatSearchCtrl.dispose,
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => PopScope<Object?>(
            canPop: !isSubmitting,
            child: AlertDialog(
          title: const Text('Mulai Sesi Stok Opname'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (_heldOrNegativeBatchCount > 0) ...<Widget>[
                  InfoBannerBox(
                    isWarning: true,
                    icon: Icons.warning_amber_rounded,
                    text:
                        'Ada $_heldOrNegativeBatchCount batch bertanda tahan sync atau bersaldo negatif. Batch tersebut dikecualikan dari draft SO sampai direkonsiliasi di menu Sinkronisasi.',
                  ),
                  const SizedBox(height: 8),
                ],
                if (dlgErr != null) ...<Widget>[
                  InfoBannerBox(isWarning: true, text: dlgErr!),
                  const SizedBox(height: 8),
                ],
                DropdownButtonFormField<ModeOpname>(
                  key: ValueKey<ModeOpname>(selectedMode),
                  initialValue: selectedMode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Mode Opname *'),
                  items: ModeOpname.values
                      .map(
                        (m) => DropdownMenuItem<ModeOpname>(
                          value: m,
                          child: Text(m.label),
                        ),
                      )
                      .toList(),
                  onChanged: (m) {
                    if (m != null) setDlgState(() => selectedMode = m);
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  selectedMode.description,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
                if (selectedMode == ModeOpname.parsialRak) ...<Widget>[
                  const SizedBox(height: 10),
                  if (rakList.isEmpty)
                    const InfoBannerBox(
                      isWarning: true,
                      text:
                          'Belum ada lokasi rak yang terisi di Master Obat.',
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: ValueKey<String?>(selectedRak),
                      initialValue: selectedRak,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Pilih Lokasi Rak *',
                      ),
                      items: rakList
                          .map(
                            (r) => DropdownMenuItem<String>(
                              value: r,
                              child: Text(r),
                            ),
                          )
                          .toList(),
                      onChanged: (r) => setDlgState(() => selectedRak = r),
                    ),
                ],
                if (selectedMode == ModeOpname.parsialPilih) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    'Pilih Obat (${selectedObatIds.length} dipilih):',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: obatSearchCtrl,
                    onChanged: (_) => setDlgState(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Cari nama / SKU / zat aktif...',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Builder(
                    builder: (_) {
                      final q = obatSearchCtrl.text.trim().toLowerCase();
                      final filtered = obatRes.items.where((s) {
                        if (q.isEmpty) return true;
                        return s.obat.namaObat.toLowerCase().contains(q) ||
                            s.obat.kodeSku.toLowerCase().contains(q) ||
                            (s.obat.zatAktif ?? '').toLowerCase().contains(q);
                      }).toList();
                      if (filtered.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Obat tidak ditemukan.',
                            style: TextStyle(color: AppTheme.textSecondary),
                          ),
                        );
                      }
                      return ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: filtered.map((s) {
                              final checked =
                                  selectedObatIds.contains(s.obat.id);
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: checked,
                                onChanged: (v) {
                                  setDlgState(() {
                                    if (v == true) {
                                      selectedObatIds.add(s.obat.id);
                                    } else {
                                      selectedObatIds.remove(s.obat.id);
                                    }
                                  });
                                },
                                title: Text(s.obat.namaObat),
                                subtitle: Text(
                                  s.obat.kodeSku,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      );
                    },
                  ),
                ],
                if (selectedMode != ModeOpname.cekKarantina) ...<Widget>[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: sertakanSaldoNol,
                    onChanged: (v) =>
                        setDlgState(() => sertakanSaldoNol = v ?? false),
                    title: const Text(
                      'Sertakan batch aktif dengan saldo 0',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      setDlgState(() {
                        isSubmitting = true;
                        dlgErr = null;
                      });
                      try {
                        final d =
                            await widget.stokOpnameRepository.mulaiSesiOpname(
                          modeOpname: selectedMode,
                          lokasiRak: selectedRak,
                          selectedObatIds: selectedObatIds.toList(),
                          sertakanSaldoNol: sertakanSaldoNol,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(d);
                      } on DomainValidationException catch (e) {
                        if (ctx.mounted) {
                          setDlgState(() {
                            isSubmitting = false;
                            dlgErr = e.message;
                          });
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setDlgState(() {
                            isSubmitting = false;
                            dlgErr = 'Gagal memulai opname: $e';
                          });
                        }
                      }
                    },
              child: Text(isSubmitting ? 'Memulai...' : 'Mulai Sesi'),
            ),
            ],
          ),
          ),
        ),
      ),
    );

    if (created != null && mounted) {
      _mutated = true;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => StokOpnameFormScreen(
            stokOpnameId: created.opname.id,
            stokOpnameRepository: widget.stokOpnameRepository,
            obatRepository: widget.obatRepository,
            syncRepository: widget.syncRepository,
            documentPrinterService: widget.documentPrinterService,
            clock: widget.clock,
          ),
        ),
      );
      if (!mounted) return;
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_mutated);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Stok Opname & Karantina'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_mutated),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: 'Muat Ulang',
              onPressed: _loadData,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        floatingActionButton: _companionLocked ||
                _loading ||
                _error != null ||
                _items.isEmpty
            ? null
            : FloatingActionButton.extended(
                heroTag: 'fab_stok_opname_mulai',
                onPressed: _openMulaiOpnameDialog,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Mulai Opname'),
              ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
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
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 16),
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

    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: <Widget>[
            if (_companionLocked) ...<Widget>[
              const InfoBannerBox(
                key: ValueKey<String>('so_companion_lock_banner'),
                isWarning: true,
                icon: Icons.lock_outline,
                text:
                    'Kunci Perangkat Pendamping aktif: pembuatan dan finalisasi Stok Opname diblokir di perangkat ini untuk mencegah hitung SO draft lokal yang tidak dapat disinkronkan. Jalankan Stok Opname di Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
              ),
              const SizedBox(height: 12),
            ],
            if (_heldOrNegativeBatchCount > 0) ...<Widget>[
              InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Ada $_heldOrNegativeBatchCount batch bertanda tahan sync atau bersaldo negatif. Batch tersebut dikecualikan dari draft Stok Opname sampai direkonsiliasi oleh APJ di menu Sinkronisasi.',
              ),
              const SizedBox(height: 16),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Column(
                children: <Widget>[
                  Icon(
                    Icons.fact_check_outlined,
                    size: 46,
                    color: AppTheme.textSecondary,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Belum ada sesi Stok Opname.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Tekan "Mulai Opname" untuk SO Bulanan NPP, OOT/Prekursor, '
                    'SO Penuh, Per Rak, Pilih Obat, atau Cek Karantina.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (!_companionLocked)
              Center(
                child: ElevatedButton.icon(
                  onPressed: _openMulaiOpnameDialog,
                  icon: const Icon(Icons.playlist_add_check),
                  label: const Text('Mulai Opname'),
                ),
              ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: <Widget>[
          if (_companionLocked) ...<Widget>[
            const InfoBannerBox(
              key: ValueKey<String>('so_companion_lock_banner'),
              isWarning: true,
              icon: Icons.lock_outline,
              text:
                  'Kunci Perangkat Pendamping aktif: pembuatan dan finalisasi Stok Opname diblokir di perangkat ini untuk mencegah hitung SO draft lokal yang tidak dapat disinkronkan. Jalankan Stok Opname di Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
            ),
            const SizedBox(height: 12),
          ],
          if (_heldOrNegativeBatchCount > 0) ...<Widget>[
            InfoBannerBox(
              isWarning: true,
              icon: Icons.warning_amber_rounded,
              text:
                  'Ada $_heldOrNegativeBatchCount batch bertanda tahan sync atau bersaldo negatif. Batch tersebut dikecualikan dari draft Stok Opname sampai direkonsiliasi oleh APJ di menu Sinkronisasi.',
            ),
            const SizedBox(height: 12),
          ],
          ..._items.map((s) {
            final o = s.opname;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  onTap: () async {
                    if (o.statusOpname == StatusOpname.draft) {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => StokOpnameFormScreen(
                            stokOpnameId: o.id,
                            stokOpnameRepository: widget.stokOpnameRepository,
                            obatRepository: widget.obatRepository,
                            syncRepository: widget.syncRepository,
                            documentPrinterService:
                                widget.documentPrinterService,
                            clock: widget.clock,
                          ),
                        ),
                      );
                      _mutated = true;
                    } else {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => StokOpnameDetailScreen(
                            stokOpnameId: o.id,
                            stokOpnameRepository: widget.stokOpnameRepository,
                            documentPrinterService:
                                widget.documentPrinterService,
                          ),
                        ),
                      );
                    }
                    if (!mounted) return;
                    await _loadData();
                  },
                  title: Text(
                    o.nomorBa,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${o.cakupanLabel}\n${formatTanggalId(o.tanggalMulai)} | ${s.jumlahBaris} batch | ${o.totalItemSelisih} selisih',
                  ),
                  trailing: StatusPill(
                    text: o.statusOpname.label,
                    color: o.statusOpname == StatusOpname.finalized
                        ? const Color(0xFF1B7F3A)
                        : (o.statusOpname == StatusOpname.dibatalkan
                            ? AppTheme.dangerRed
                            : AppTheme.brandBlue),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
