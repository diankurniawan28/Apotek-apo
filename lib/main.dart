import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/db/app_database.dart';
import 'data/repositories/obat_repository.dart';
import 'data/repositories/stok_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final appDb = await AppDatabase.openDefault();
  final obatRepository = ObatRepository(appDb);
  final stokRepository = StokRepository(appDb);
  runApp(
    ApotekApp(
      obatRepository: obatRepository,
      stokRepository: stokRepository,
    ),
  );
}
