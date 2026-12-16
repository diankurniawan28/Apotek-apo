import 'package:material_ui/material_ui.dart';

import 'data/repositories/analitik_pembelian_repository.dart';
import 'data/repositories/kpi_repository.dart';
import 'data/repositories/keuangan_repository.dart';
import 'data/repositories/absensi_repository.dart';
import 'data/repositories/akuntansi_repository.dart';
import 'data/repositories/akun_kas_repository.dart';
import 'data/repositories/buku_kas_repository.dart';
import 'data/repositories/defecta_repository.dart';
import 'data/repositories/jadwal_shift_repository.dart';
import 'data/repositories/laporan_repository.dart';
import 'data/repositories/member_repository.dart';
import 'data/repositories/rak_repository.dart';
import 'data/repositories/tutup_buku_repository.dart';
import 'data/repositories/obat_repository.dart';
import 'data/repositories/konsinyasi_repository.dart';
import 'data/repositories/pembelian_repository.dart';
import 'data/repositories/pengaturan_repository.dart';
import 'data/repositories/pengguna_repository.dart';
import 'data/repositories/register_npp_repository.dart';
import 'data/repositories/resep_repository.dart';
import 'data/repositories/shift_repository.dart';
import 'data/repositories/stok_opname_repository.dart';
import 'data/repositories/stok_repository.dart';
import 'data/repositories/supplier_repository.dart';
import 'data/repositories/sync_repository.dart';
import 'data/repositories/target_penjualan_repository.dart';
import 'data/repositories/transaksi_repository.dart';
import 'data/repositories/usul_belanja_repository.dart';
import 'services/barcode_scanner_service.dart';
import 'services/document_printer_service.dart';
import 'services/register_npp_export_service.dart';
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
        konsinyasiRepository: konsinyasiRepository,
        stokOpnameRepository: stokOpnameRepository,
        penggunaRepository: penggunaRepository,
        shiftRepository: shiftRepository,
        resepRepository: resepRepository,
        keuanganRepository: keuanganRepository,
        akuntansiRepository: akuntansiRepository,
        akunKasRepository: akunKasRepository,
        bukuKasRepository: bukuKasRepository,
        absensiRepository: absensiRepository,
        jadwalShiftRepository: jadwalShiftRepository,
        targetPenjualanRepository: targetPenjualanRepository,
        memberRepository: memberRepository,
        rakRepository: rakRepository,
        defectaRepository: defectaRepository,
        laporanRepository: laporanRepository,
        analitikPembelianRepository: analitikPembelianRepository,
        usulBelanjaRepository: usulBelanjaRepository,
        kpiRepository: kpiRepository,
        tutupBukuRepository: tutupBukuRepository,
        syncRepository: syncRepository,
        registerNppRepository: registerNppRepository,
        registerNppExporter: registerNppExporter,
        thermalPrinterService: thermalPrinterService,
        documentPrinterService: documentPrinterService,
        barcodeScanner: barcodeScanner,
        clock: clock,
        initialTabIndex: initialTabIndex,
      ),
    );
  }
}
