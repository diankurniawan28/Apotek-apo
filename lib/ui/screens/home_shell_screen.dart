import 'package:material_ui/material_ui.dart';

import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/pembelian_repository.dart';
import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/stok_opname_repository.dart';
import '../../data/repositories/stok_repository.dart';
import '../../data/repositories/supplier_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../services/barcode_scanner_service.dart';
import '../../services/document_printer_service.dart';
import '../../services/thermal_printer_service.dart';
import 'beranda_screen.dart';
import 'kasir_screen.dart';
import 'pembelian/pembelian_hub_screen.dart';
import 'pengaturan_screen.dart';
import 'riwayat_screen.dart';

class HomeShellScreen extends StatefulWidget {
  const HomeShellScreen({
    super.key,
    required this.obatRepository,
    required this.stokRepository,
    required this.transaksiRepository,
    required this.pengaturanRepository,
    required this.supplierRepository,
    required this.pembelianRepository,
    required this.stokOpnameRepository,
    this.syncRepository,
    this.thermalPrinterService,
    this.documentPrinterService,
    this.barcodeScanner,
    this.clock,
    this.initialTabIndex = 0,
  });

  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final SupplierRepository supplierRepository;
  final PembelianRepository pembelianRepository;
  final StokOpnameRepository stokOpnameRepository;
  final SyncRepository? syncRepository;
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
  late final ThermalPrinterService _printerService;
  late final DocumentPrinterService _documentPrinterService;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialTabIndex.clamp(0, 4);
    _printerService =
        widget.thermalPrinterService ?? MethodChannelThermalPrinterService();
    _documentPrinterService =
        widget.documentPrinterService ?? MethodChannelDocumentPrinterService();
  }

  @override
  void dispose() {
    _refreshSignal.dispose();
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
            barcodeScanner: widget.barcodeScanner,
            clock: widget.clock,
            refreshSignal: _refreshSignal,
            onTransactionCompleted: _notifyDataMutated,
          ),
          BerandaScreen(
            obatRepository: widget.obatRepository,
            stokRepository: widget.stokRepository,
            stokOpnameRepository: widget.stokOpnameRepository,
            syncRepository: widget.syncRepository,
            documentPrinterService: _documentPrinterService,
            clock: widget.clock,
            barcodeScanner: widget.barcodeScanner,
            refreshSignal: _refreshSignal,
            onDataMutated: _notifyDataMutated,
          ),
          PembelianHubScreen(
            pembelianRepository: widget.pembelianRepository,
            supplierRepository: widget.supplierRepository,
            obatRepository: widget.obatRepository,
            pengaturanRepository: widget.pengaturanRepository,
            documentPrinterService: _documentPrinterService,
            clock: widget.clock,
            refreshSignal: _refreshSignal,
            onDataMutated: _notifyDataMutated,
          ),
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
            syncRepository: widget.syncRepository,
            refreshSignal: _refreshSignal,
            clock: widget.clock,
            onSaved: _notifyDataMutated,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          setState(() => _currentIndex = index);
        },
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale),
            label: 'Kasir',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Stok & Obat',
          ),
          NavigationDestination(
            icon: Icon(Icons.local_shipping_outlined),
            selectedIcon: Icon(Icons.local_shipping),
            label: 'Pembelian',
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
        ],
      ),
    );
  }
}
