import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/absensi_repository.dart';
import '../../../data/repositories/jadwal_shift_repository.dart';
import '../../../data/repositories/member_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/shift_repository.dart';
import '../../../data/repositories/target_penjualan_repository.dart';
import '../../../services/document_printer_service.dart';
import '../../../services/register_npp_export_service.dart';
import '../shift/shift_hub_screen.dart';
import 'absensi_screen.dart';
import 'jadwal_shift_screen.dart';
import 'member_screen.dart';
import 'target_penjualan_screen.dart';

/// Hub SDM: shift kasir, absensi, jadwal kerja, target, dan member poin.
class SdmHubScreen extends StatefulWidget {
  const SdmHubScreen({
    super.key,
    required this.shiftRepository,
    required this.penggunaRepository,
    required this.pengaturanRepository,
    required this.documentPrinterService,
    required this.absensiRepository,
    required this.jadwalShiftRepository,
    required this.targetPenjualanRepository,
    required this.memberRepository,
    this.exporter,
    this.clock,
    this.refreshSignal,
    this.onDataMutated,
  });

  final ShiftRepository shiftRepository;
  final PenggunaRepository penggunaRepository;
  final PengaturanRepository pengaturanRepository;
  final DocumentPrinterService documentPrinterService;
  final AbsensiRepository absensiRepository;
  final JadwalShiftRepository jadwalShiftRepository;
  final TargetPenjualanRepository targetPenjualanRepository;
  final MemberRepository memberRepository;
  final RegisterNppExporter? exporter;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;

  @override
  State<SdmHubScreen> createState() => _SdmHubScreenState();
}

class _SdmHubScreenState extends State<SdmHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const <Widget>[
              Tab(text: 'Shift'),
              Tab(text: 'Absensi'),
              Tab(text: 'Jadwal'),
              Tab(text: 'Target'),
              Tab(text: 'Member'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: <Widget>[
              ShiftHubScreen(
                shiftRepository: widget.shiftRepository,
                penggunaRepository: widget.penggunaRepository,
                pengaturanRepository: widget.pengaturanRepository,
                documentPrinterService: widget.documentPrinterService,
                clock: widget.clock,
                refreshSignal: widget.refreshSignal,
                onDataMutated: widget.onDataMutated,
              ),
              AbsensiScreen(
                absensiRepository: widget.absensiRepository,
                penggunaRepository: widget.penggunaRepository,
                exporter: widget.exporter,
                clock: widget.clock,
                onDataMutated: widget.onDataMutated,
              ),
              JadwalShiftScreen(
                jadwalRepository: widget.jadwalShiftRepository,
                penggunaRepository: widget.penggunaRepository,
                clock: widget.clock,
                onDataMutated: widget.onDataMutated,
              ),
              TargetPenjualanScreen(
                targetRepository: widget.targetPenjualanRepository,
                penggunaRepository: widget.penggunaRepository,
                clock: widget.clock,
                onDataMutated: widget.onDataMutated,
              ),
              MemberScreen(
                memberRepository: widget.memberRepository,
                penggunaRepository: widget.penggunaRepository,
                clock: widget.clock,
                onDataMutated: widget.onDataMutated,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
