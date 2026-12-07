import 'package:material_ui/material_ui.dart';

import 'data/repositories/obat_repository.dart';
import 'data/repositories/pembelian_repository.dart';
import 'data/repositories/pengaturan_repository.dart';
import 'data/repositories/stok_opname_repository.dart';
import 'data/repositories/stok_repository.dart';
import 'data/repositories/supplier_repository.dart';
import 'data/repositories/sync_repository.dart';
import 'data/repositories/transaksi_repository.dart';
import 'services/barcode_scanner_service.dart';
import 'services/document_printer_service.dart';
import 'services/thermal_printer_service.dart';
import 'ui/screens/home_shell_screen.dart';
import 'ui/theme/app_theme.dart';

class ApotekApp extends StatelessWidget {
  const ApotekApp({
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
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Apotek Pribadi',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildLightTheme(),
      home: HomeShellScreen(
        obatRepository: obatRepository,
        stokRepository: stokRepository,
        transaksiRepository: transaksiRepository,
        pengaturanRepository: pengaturanRepository,
        supplierRepository: supplierRepository,
        pembelianRepository: pembelianRepository,
        stokOpnameRepository: stokOpnameRepository,
        syncRepository: syncRepository,
        thermalPrinterService: thermalPrinterService,
        documentPrinterService: documentPrinterService,
        barcodeScanner: barcodeScanner,
        clock: clock,
        initialTabIndex: initialTabIndex,
      ),
    );
  }
}
