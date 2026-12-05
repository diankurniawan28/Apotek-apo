import 'package:material_ui/material_ui.dart';

import 'data/repositories/obat_repository.dart';
import 'data/repositories/stok_repository.dart';
import 'ui/screens/beranda_screen.dart';
import 'ui/theme/app_theme.dart';

class ApotekApp extends StatelessWidget {
  const ApotekApp({
    super.key,
    required this.obatRepository,
    required this.stokRepository,
    this.clock,
  });

  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Apotek Pribadi',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildLightTheme(),
      home: BerandaScreen(
        obatRepository: obatRepository,
        stokRepository: stokRepository,
        clock: clock,
      ),
    );
  }
}
