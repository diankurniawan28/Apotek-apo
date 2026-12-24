import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'app.dart';
import 'data/db/app_database.dart';
import 'data/repositories/analitik_pembelian_repository.dart';
import 'data/repositories/kpi_repository.dart';
import 'data/repositories/keuangan_repository.dart';
import 'data/repositories/absensi_repository.dart';
import 'data/repositories/akuntansi_repository.dart';
import 'data/repositories/akun_kas_repository.dart';
import 'data/repositories/buku_kas_repository.dart';
import 'data/repositories/defecta_repository.dart';
import 'data/repositories/jadwal_shift_repository.dart';
import 'data/repositories/jurnal_repository.dart';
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
import 'data/repositories/auto_sync_coordinator.dart';
import 'data/repositories/target_penjualan_repository.dart';
import 'data/repositories/transaksi_repository.dart';
import 'data/repositories/usul_belanja_repository.dart';
import 'services/register_npp_export_service.dart';
import 'services/thermal_printer_service.dart';
import 'services/windows_document_printer_service.dart';
import 'services/windows_storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await windowsProfileDirectory().create(recursive: true);
  }
  final appDb = Platform.isWindows
      ? await AppDatabase.openAtPath(
          p.join(windowsProfileDirectory().path, AppDatabase.defaultDbFileName),
          ruangPerangkat: Directory(p.join(windowsProfileDirectory().parent.path, 'ApotekIzinResep')),
        )
      : await AppDatabase.openDefault();
  if (Platform.isWindows) {
    Future<void>? closing;
    AppLifecycleListener(onExitRequested: () async {
      await (closing ??= appDb.close());
      return AppExitResponse.exit;
    });
  }
  final obatRepository = ObatRepository(appDb);
  final stokRepository = StokRepository(appDb);
  final pengaturanRepository = PengaturanRepository(appDb);
  final transaksiRepository = TransaksiRepository(
    appDb,
    pengaturanRepository: pengaturanRepository,
  );
  final supplierRepository = SupplierRepository(appDb);
  final pembelianRepository = PembelianRepository(appDb);
  final stokOpnameRepository = StokOpnameRepository(
    appDb,
    pengaturanRepository: pengaturanRepository,
  );
  final syncRepository = SyncRepository(
    appDb,
    jurnalRepository: JurnalRepository(appDb),
  );
  final autoSyncCoordinator = AutoSyncCoordinator(
    syncRepository: syncRepository,
    transaksiRepository: transaksiRepository,
  );
  autoSyncCoordinator.start();
  final penggunaRepository = PenggunaRepository(appDb);
  final shiftRepository = ShiftRepository(
    appDb,
    penggunaRepository: penggunaRepository,
  );
  final resepRepository = ResepRepository(appDb);
  final keuanganRepository = KeuanganRepository(appDb);
  final akuntansiRepository = AkuntansiRepository(appDb);
  final akunKasRepository = AkunKasRepository(appDb);
  final bukuKasRepository = BukuKasRepository(appDb);
  final rakRepository = RakRepository(appDb);
  final absensiRepository = AbsensiRepository(appDb);
  final jadwalShiftRepository = JadwalShiftRepository(appDb);
  final targetPenjualanRepository = TargetPenjualanRepository(appDb);
  final memberRepository = MemberRepository(appDb);
  final defectaRepository = DefectaRepository(appDb);
  final laporanRepository = LaporanRepository(appDb);
  final analitikPembelianRepository = AnalitikPembelianRepository(appDb);
  final usulBelanjaRepository = UsulBelanjaRepository(appDb);
  final kpiRepository = KpiRepository(appDb);
  final tutupBukuRepository = TutupBukuRepository(appDb);
  final registerNppRepository = RegisterNppRepository(appDb);
  final thermalPrinterService = MethodChannelThermalPrinterService();
  final registerNppExporter = Platform.isWindows
      ? WindowsRegisterNppExporter()
      : MethodChannelRegisterNppExporter();
  runApp(
    ApotekApp(
      obatRepository: obatRepository,
      stokRepository: stokRepository,
      transaksiRepository: transaksiRepository,
      pengaturanRepository: pengaturanRepository,
      supplierRepository: supplierRepository,
      pembelianRepository: pembelianRepository,
      konsinyasiRepository: KonsinyasiRepository(appDb),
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
      documentPrinterService:
          Platform.isWindows ? WindowsDocumentPrinterService() : null,
    ),
  );
}
