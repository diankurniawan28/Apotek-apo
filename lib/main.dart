import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/db/app_database.dart';
import 'data/repositories/obat_repository.dart';
import 'data/repositories/pembelian_repository.dart';
import 'data/repositories/pengaturan_repository.dart';
import 'data/repositories/stok_opname_repository.dart';
import 'data/repositories/stok_repository.dart';
import 'data/repositories/supplier_repository.dart';
import 'data/repositories/sync_repository.dart';
import 'data/repositories/transaksi_repository.dart';
import 'services/thermal_printer_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final appDb = await AppDatabase.openDefault();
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
  final syncRepository = SyncRepository(appDb);
  final thermalPrinterService = MethodChannelThermalPrinterService();
  runApp(
    ApotekApp(
      obatRepository: obatRepository,
      stokRepository: stokRepository,
      transaksiRepository: transaksiRepository,
      pengaturanRepository: pengaturanRepository,
      supplierRepository: supplierRepository,
      pembelianRepository: pembelianRepository,
      stokOpnameRepository: stokOpnameRepository,
      syncRepository: syncRepository,
      thermalPrinterService: thermalPrinterService,
    ),
  );
}
