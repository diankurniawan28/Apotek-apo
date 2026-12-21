import '../../domain/models/resep.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/absensi_repository.dart';
import '../../data/repositories/analitik_pembelian_repository.dart';
import '../../data/repositories/akuntansi_repository.dart';
import '../../data/repositories/akun_kas_repository.dart';
import '../../data/repositories/buku_kas_repository.dart';
import '../../data/repositories/defecta_repository.dart';
import '../../data/repositories/jadwal_shift_repository.dart';
import '../../data/repositories/kpi_repository.dart';
import '../../data/repositories/laporan_repository.dart';
import '../../data/repositories/member_repository.dart';
import '../../data/repositories/rak_repository.dart';
import '../../data/repositories/tutup_buku_repository.dart';
import '../../data/repositories/keuangan_repository.dart';
import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/konsinyasi_repository.dart';
import '../../data/repositories/pembelian_repository.dart';
import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/pengguna_repository.dart';
import '../../data/repositories/register_npp_repository.dart';
import '../../data/repositories/resep_repository.dart';
import '../../data/repositories/shift_repository.dart';
import '../../data/repositories/stok_opname_repository.dart';
import '../../data/repositories/stok_repository.dart';
import '../../data/repositories/supplier_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/repositories/target_penjualan_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../data/repositories/usul_belanja_repository.dart';
import '../../services/barcode_scanner_service.dart';
import '../../services/document_printer_service.dart';
import '../../services/register_npp_export_service.dart';
import '../../services/thermal_printer_service.dart';
import 'beranda_operasional_screen.dart';
import 'beranda_screen.dart';
import 'kasir_screen.dart';
import 'keuangan/keuangan_hub_screen.dart';
import 'pembelian/pembelian_hub_screen.dart';
import 'pengaturan_screen.dart';
import 'resep/resep_list_screen.dart';
import 'riwayat_screen.dart';
import 'sdm/sdm_hub_screen.dart';
import 'sync_screen.dart';

class HomeShellScreen extends StatefulWidget {
  const HomeShellScreen({
    super.key,
    required this.obatRepository,
    required this.stokRepository,
    required this.transaksiRepository,
    required this.pengaturanRepository,
    required this.supplierRepository,
    required this.pembelianRepository,
    this.konsinyasiRepository,
    required this.stokOpnameRepository,
    this.penggunaRepository,
    this.shiftRepository,
    this.resepRepository,
    this.keuanganRepository,
    this.akuntansiRepository,
    this.akunKasRepository,
    this.bukuKasRepository,
    this.absensiRepository,
    this.jadwalShiftRepository,
    this.targetPenjualanRepository,
    this.memberRepository,
    this.rakRepository,
    this.defectaRepository,
    this.laporanRepository,
    this.analitikPembelianRepository,
    this.usulBelanjaRepository,
    this.kpiRepository,
    this.tutupBukuRepository,
    this.syncRepository,
    this.registerNppRepository,
    this.registerNppExporter,
    this.thermalPrinterService,
    this.documentPrinterService,
    this.barcodeScanner,
    this.clock,
    this.initialTabIndex = 2,
  });

  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final SupplierRepository supplierRepository;
  final PembelianRepository pembelianRepository;
  final KonsinyasiRepository? konsinyasiRepository;
  final StokOpnameRepository stokOpnameRepository;
  final PenggunaRepository? penggunaRepository;
  final ShiftRepository? shiftRepository;
  final ResepRepository? resepRepository;
  final KeuanganRepository? keuanganRepository;
  final AkuntansiRepository? akuntansiRepository;
  final AkunKasRepository? akunKasRepository;
  final BukuKasRepository? bukuKasRepository;
  final AbsensiRepository? absensiRepository;
  final JadwalShiftRepository? jadwalShiftRepository;
  final TargetPenjualanRepository? targetPenjualanRepository;
  final MemberRepository? memberRepository;
  final RakRepository? rakRepository;
  final DefectaRepository? defectaRepository;
  final LaporanRepository? laporanRepository;
  final AnalitikPembelianRepository? analitikPembelianRepository;
  final UsulBelanjaRepository? usulBelanjaRepository;
  final KpiRepository? kpiRepository;
  final TutupBukuRepository? tutupBukuRepository;
  final SyncRepository? syncRepository;
  final RegisterNppRepository? registerNppRepository;
  final RegisterNppExporter? registerNppExporter;
  final ThermalPrinterService? thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;
  final BarcodeScanLauncher? barcodeScanner;
  final DateTime Function()? clock;
  final int initialTabIndex;

  @override
  State<HomeShellScreen> createState() => _HomeShellScreenState();
}

class _HomeShellScreenState extends State<HomeShellScreen> {
  late int _currentIndex;
  final ValueNotifier<int> _refreshSignal = ValueNotifier<int>(0);
  final ValueNotifier<ResepDetail?> _pendingResepId = ValueNotifier<ResepDetail?>(null);
  late final ThermalPrinterService _printerService;
  late final DocumentPrinterService _documentPrinterService;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialTabIndex.clamp(0, 7);
    _printerService =
        widget.thermalPrinterService ?? MethodChannelThermalPrinterService();
    _documentPrinterService =
        widget.documentPrinterService ?? MethodChannelDocumentPrinterService();
  }

  @override
  void dispose() {
    _refreshSignal.dispose();
    _pendingResepId.dispose();
    super.dispose();
  }

  void _notifyDataMutated() {
    _refreshSignal.value++;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: <Widget>[
          KasirScreen(
            obatRepository: widget.obatRepository,
            stokRepository: widget.stokRepository,
            transaksiRepository: widget.transaksiRepository,
            pengaturanRepository: widget.pengaturanRepository,
            thermalPrinterService: _printerService,
            documentPrinterService: _documentPrinterService,
            syncRepository: widget.syncRepository,
            penggunaRepository: widget.penggunaRepository,
            shiftRepository: widget.shiftRepository,
            resepRepository: widget.resepRepository,
            pendingResepIdNotifier: _pendingResepId,
            barcodeScanner: widget.barcodeScanner,
            clock: widget.clock,
            refreshSignal: _refreshSignal,
            onTransactionCompleted: _notifyDataMutated,
          ),
          _buildResepTab(),
          BerandaOperasionalScreen(
            shiftRepository: widget.shiftRepository,
            syncRepository: widget.syncRepository,
            refreshSignal: _refreshSignal,
            onKasir: () => _pilihTab(0),
            onStok: _bukaStok,
            onShift: widget.shiftRepository == null ? null : () => _pilihTab(5),
            onSync: widget.syncRepository == null ? null : _bukaSync,
          ),
          PembelianHubScreen(
            pembelianRepository: widget.pembelianRepository,
            konsinyasiRepository: widget.konsinyasiRepository,
            supplierRepository: widget.supplierRepository,
            obatRepository: widget.obatRepository,
            pengaturanRepository: widget.pengaturanRepository,
            defectaRepository: widget.defectaRepository,
            analitikPembelianRepository: widget.analitikPembelianRepository,
            usulBelanjaRepository: widget.usulBelanjaRepository,
            laporanAktif: _currentIndex == 3,
            penggunaRepository: widget.penggunaRepository,
            documentPrinterService: _documentPrinterService,
            clock: widget.clock,
            refreshSignal: _refreshSignal,
            onDataMutated: _notifyDataMutated,
          ),
          _buildKeuanganTab(),
          _buildSdmTab(),
          RiwayatScreen(
            transaksiRepository: widget.transaksiRepository,
            pengaturanRepository: widget.pengaturanRepository,
            syncRepository: widget.syncRepository,
            thermalPrinterService: _printerService,
            documentPrinterService: _documentPrinterService,
            clock: widget.clock,
            refreshSignal: _refreshSignal,
            onDataMutated: _notifyDataMutated,
          ),
          PengaturanScreen(
            pengaturanRepository: widget.pengaturanRepository,
            thermalPrinterService: _printerService,
            laporanRepository: widget.laporanRepository,
            syncRepository: widget.syncRepository,
            refreshSignal: _refreshSignal,
            clock: widget.clock,
            onSaved: _notifyDataMutated,
          ),
        ],
      ),
      bottomNavigationBar: LayoutBuilder(
        builder: (context, constraints) {
          final muatPenuh = _muatDelapanMenu(
            context,
            constraints.maxWidth,
          );
          if (muatPenuh) {
            return NavigationBar(
              selectedIndex: _currentIndex,
              onDestinationSelected: _pilihTab,
              destinations: _destinasi,
            );
          }
          final pilihan = _tabRingkas.indexOf(_currentIndex);
          return NavigationBar(
            selectedIndex: pilihan >= 0 ? pilihan : _tabRingkas.length,
            onDestinationSelected: (index) {
              if (index < _tabRingkas.length) {
                _pilihTab(_tabRingkas[index]);
              } else {
                _bukaMenuLain();
              }
            },
            destinations: [
              for (final index in _tabRingkas) _destinasi[index],
              const NavigationDestination(
                icon: Icon(Icons.apps_outlined),
                label: 'Lainnya',
              ),
            ],
          );
        },
      ),
    );
  }

  static const _tabRingkas = [2, 0, 6];
  static const _destinasi = <NavigationDestination>[
    NavigationDestination(
      icon: Icon(Icons.point_of_sale_outlined),
      selectedIcon: Icon(Icons.point_of_sale),
      label: 'Kasir',
    ),
    NavigationDestination(
      icon: Icon(Icons.medication_outlined),
      selectedIcon: Icon(Icons.medication),
      label: 'Resep',
    ),
    NavigationDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home),
      label: 'Beranda',
    ),
    NavigationDestination(
      icon: Icon(Icons.local_shipping_outlined),
      selectedIcon: Icon(Icons.local_shipping),
      label: 'Pembelian',
    ),
    NavigationDestination(
      icon: Icon(Icons.account_balance_wallet_outlined),
      selectedIcon: Icon(Icons.account_balance_wallet),
      label: 'Keuangan',
    ),
    NavigationDestination(
      icon: Icon(Icons.badge_outlined),
      selectedIcon: Icon(Icons.badge),
      label: 'SDM',
    ),
    NavigationDestination(
      icon: Icon(Icons.receipt_long_outlined),
      selectedIcon: Icon(Icons.receipt_long),
      label: 'Riwayat',
    ),
    NavigationDestination(
      icon: Icon(Icons.settings_outlined),
      selectedIcon: Icon(Icons.settings),
      label: 'Pengaturan',
    ),
  ];

  void _pilihTab(int index) => setState(() => _currentIndex = index);

  /// `NavigationBar` membagi lebar rata per tujuan, sehingga label terpotong
  /// saat lebar per tujuan lebih kecil dari teks label pada skala teks aktif.
  /// Ambang dihitung dari lebar label terpanjang, bukan asumsi 48 dp.
  bool _muatDelapanMenu(BuildContext context, double lebar) {
    final temaNavigation = NavigationBarTheme.of(context);
    final tema = Theme.of(context);
    final gayaDasar = tema.useMaterial3
        ? tema.textTheme.labelMedium
        : tema.textTheme.labelSmall;
    final skala = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final arah = Directionality.of(context);
    var terlebar = 0.0;
    for (final tujuan in _destinasi) {
      for (final state in [<WidgetState>{}, <WidgetState>{WidgetState.selected}]) {
        final gaya = temaNavigation.labelTextStyle?.resolve(state) ?? gayaDasar;
        final pengukur = TextPainter(
          text: TextSpan(text: tujuan.label, style: gaya),
          textScaler: skala,
          textDirection: arah,
          maxLines: 1,
        )..layout();
        if (pengukur.width > terlebar) terlebar = pengukur.width;
        pengukur.dispose();
      }
    }
    final paddingLabel =
        temaNavigation.labelPadding?.resolve(arah).horizontal ?? 0.0;
    const ruangMinimum = 48.0;
    const ruangSamping = 12.0;
    final lebarTujuan = terlebar + paddingLabel + ruangSamping;
    return lebar / _destinasi.length >=
        (lebarTujuan < ruangMinimum ? ruangMinimum : lebarTujuan);
  }

  Future<void> _bukaMenuLain() async {
    final index = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (var index = 0; index < _destinasi.length; index++)
              if (!_tabRingkas.contains(index))
                ListTile(
                  leading: _destinasi[index].icon,
                  title: Text(_destinasi[index].label),
                  selected: index == _currentIndex,
                  onTap: () => Navigator.pop(context, index),
                ),
          ],
        ),
      ),
    );
    if (mounted && index != null) _pilihTab(index);
  }

  void _bukaStok() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => BerandaScreen(
          obatRepository: widget.obatRepository,
          stokRepository: widget.stokRepository,
          stokOpnameRepository: widget.stokOpnameRepository,
          rakRepository: widget.rakRepository,
          syncRepository: widget.syncRepository,
          penggunaRepository: widget.penggunaRepository,
          registerNppRepository: widget.registerNppRepository,
          registerNppExporter: widget.registerNppExporter,
          documentPrinterService: _documentPrinterService,
          clock: widget.clock,
          barcodeScanner: widget.barcodeScanner,
          refreshSignal: _refreshSignal,
          onDataMutated: _notifyDataMutated,
        ),
      ),
    );
  }

  Future<void> _bukaSync() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SyncScreen(
          syncRepository: widget.syncRepository!,
          onDataSynced: _notifyDataMutated,
        ),
      ),
    );
    if (mounted) _notifyDataMutated();
  }

  Widget _buildResepTab() {
    final resepRepo = widget.resepRepository;
    final penggunaRepo = widget.penggunaRepository;
    if (resepRepo == null || penggunaRepo == null) {
      return const _ModulBelumSiap(
        title: 'Resep & Racikan',
        message: 'Modul resep belum terhubung pada sesi ini.',
      );
    }
    return ResepListScreen(
      resepRepository: resepRepo,
      obatRepository: widget.obatRepository,
      stokRepository: widget.stokRepository,
      penggunaRepository: penggunaRepo,
      pengaturanRepository: widget.pengaturanRepository,
      shiftRepository: widget.shiftRepository,
      thermalPrinterService: _printerService,
      documentPrinterService: _documentPrinterService,
      clock: widget.clock,
      refreshSignal: _refreshSignal,
      onDataMutated: _notifyDataMutated,
      onSerahkanKeKasir: (resepId) {
        _pendingResepId.value = resepId;
        setState(() => _currentIndex = 0);
      },
    );
  }

  Widget _buildKeuanganTab() {
    final repo = widget.keuanganRepository;
    if (repo == null) {
      return const _ModulBelumSiap(
        title: 'Keuangan',
        message: 'Modul keuangan belum terhubung pada sesi ini.',
      );
    }
    return KeuanganHubScreen(
      laporanAktif: _currentIndex == 4,
      keuanganRepository: repo,
      akuntansiRepository: widget.akuntansiRepository,
      akunKasRepository: widget.akunKasRepository,
      bukuKasRepository: widget.bukuKasRepository,
      syncRepository: widget.syncRepository,
      laporanRepository: widget.laporanRepository,
      kpiRepository: widget.kpiRepository,
      tutupBukuRepository: widget.tutupBukuRepository,
      transaksiRepository: widget.transaksiRepository,
      pengaturanRepository: widget.pengaturanRepository,
      shiftRepository: widget.shiftRepository,
      penggunaRepository: widget.penggunaRepository,
      thermalPrinterService: _printerService,
      csvExporter: widget.registerNppExporter,
      clock: widget.clock,
      refreshSignal: _refreshSignal,
      onDataMutated: _notifyDataMutated,
    );
  }

  Widget _buildSdmTab() {
    final shiftRepo = widget.shiftRepository;
    final penggunaRepo = widget.penggunaRepository;
    final absensiRepo = widget.absensiRepository;
    final jadwalRepo = widget.jadwalShiftRepository;
    final targetRepo = widget.targetPenjualanRepository;
    final memberRepo = widget.memberRepository;
    if (shiftRepo == null ||
        penggunaRepo == null ||
        absensiRepo == null ||
        jadwalRepo == null ||
        targetRepo == null ||
        memberRepo == null) {
      return const _ModulBelumSiap(
        title: 'SDM',
        message: 'Modul SDM belum terhubung pada sesi ini.',
      );
    }
    return SdmHubScreen(
      shiftRepository: shiftRepo,
      penggunaRepository: penggunaRepo,
      pengaturanRepository: widget.pengaturanRepository,
      documentPrinterService: _documentPrinterService,
      absensiRepository: absensiRepo,
      jadwalShiftRepository: jadwalRepo,
      targetPenjualanRepository: targetRepo,
      memberRepository: memberRepo,
      exporter: widget.registerNppExporter,
      clock: widget.clock,
      refreshSignal: _refreshSignal,
      onDataMutated: _notifyDataMutated,
    );
  }
}

class _ModulBelumSiap extends StatelessWidget {
  const _ModulBelumSiap({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}
