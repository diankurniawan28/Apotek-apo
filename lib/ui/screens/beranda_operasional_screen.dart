import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/shift_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../domain/enums/sync_enums.dart';
import '../../domain/models/shift_kasir.dart';
import '../theme/app_theme.dart';

class BerandaOperasionalScreen extends StatefulWidget {
  const BerandaOperasionalScreen({
    super.key,
    required this.shiftRepository,
    required this.syncRepository,
    required this.refreshSignal,
    required this.onKasir,
    required this.onStok,
    this.onShift,
    this.onSync,
  });

  final ShiftRepository? shiftRepository;
  final SyncRepository? syncRepository;
  final ValueListenable<int> refreshSignal;
  final VoidCallback onKasir;
  final VoidCallback onStok;
  final VoidCallback? onShift;
  final VoidCallback? onSync;

  @override
  State<BerandaOperasionalScreen> createState() =>
      _BerandaOperasionalScreenState();
}

class _BerandaOperasionalScreenState extends State<BerandaOperasionalScreen> {
  late Future<ShiftKasir?> _shift;
  late Future<String> _sync;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal.addListener(_muatUlang);
    _mulaiMuat();
  }

  @override
  void didUpdateWidget(covariant BerandaOperasionalScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshSignal != oldWidget.refreshSignal) {
      oldWidget.refreshSignal.removeListener(_muatUlang);
      widget.refreshSignal.addListener(_muatUlang);
    }
    if (widget.shiftRepository != oldWidget.shiftRepository ||
        widget.syncRepository != oldWidget.syncRepository) {
      _mulaiMuat();
    }
  }

  @override
  void dispose() {
    widget.refreshSignal.removeListener(_muatUlang);
    super.dispose();
  }

  void _muatUlang() => setState(_mulaiMuat);

  void _mulaiMuat() {
    _shift = widget.shiftRepository?.getShiftAktif() ?? Future.value();
    _sync = _bacaSinkronisasi();
  }

  Future<String> _bacaSinkronisasi() async {
    final repo = widget.syncRepository;
    if (repo == null) return 'Mode lokal';
    final state = await repo.getSyncState();
    if (!state.isPaired) return 'Perangkat belum dipasangkan';
    final tertunda = await repo.countPendingOutbox();
    final status = switch (state.lastSyncStatus) {
      SyncStatus.belumPernah => 'Belum pernah sinkron',
      SyncStatus.sukses => 'Sinkronisasi terakhir berhasil',
      SyncStatus.peringatanKonflik => 'Ada konflik yang perlu diperiksa',
      SyncStatus.gagal => 'Sinkronisasi terakhir gagal',
    };
    return tertunda == 0 ? status : '$status\n$tertunda kiriman menunggu';
  }

  @override
  Widget build(BuildContext context) {
    final teks = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Apotek Pribadi')),
      body: RefreshIndicator(
        onRefresh: () async {
          _muatUlang();
          await Future.wait<void>([
            _shift.then<void>((_) {}, onError: (Object _) {}),
            _sync.then<void>((_) {}, onError: (Object _) {}),
          ]);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Text('Beranda', style: teks.headlineSmall),
            const SizedBox(height: 16),
            DecoratedBox(
              decoration: BoxDecoration(
                color: AppTheme.brandBlueDark,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    FutureBuilder<ShiftKasir?>(
                      future: _shift,
                      builder: (context, snapshot) {
                        final shift = snapshot.data;
                        return _StatusOperasional(
                          icon: Icons.schedule_outlined,
                          label: 'Shift kasir',
                          status: snapshot.connectionState != ConnectionState.done
                              ? 'Memuat status shift'
                              : snapshot.hasError
                                  ? 'Status shift tidak tersedia'
                                  : shift == null
                                      ? 'Belum ada shift aktif'
                                      : '${shift.nomorShift} aktif',
                          aksi: snapshot.hasError ? _muatUlang : widget.onShift,
                          labelAksi: snapshot.hasError ? 'Coba lagi' : 'Buka pengelola shift',
                        );
                      },
                    ),
                    const Divider(color: Color(0xFF7194CE), height: 20),
                    FutureBuilder<String>(
                      future: _sync,
                      builder: (context, snapshot) => _StatusOperasional(
                        icon: Icons.sync,
                        label: 'Sinkronisasi',
                        status: snapshot.connectionState != ConnectionState.done
                            ? 'Memuat status sinkronisasi'
                            : snapshot.data ?? 'Status sinkronisasi tidak tersedia',
                        aksi: snapshot.hasError ? _muatUlang : widget.onSync,
                        labelAksi: snapshot.hasError ? 'Coba lagi' : 'Buka sinkronisasi',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                backgroundColor: AppTheme.submitTeal,
              ),
              onPressed: widget.onKasir,
              icon: const Icon(Icons.point_of_sale_outlined),
              label: const Text('Buka Kasir'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: widget.onStok,
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Lihat stok'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusOperasional extends StatelessWidget {
  const _StatusOperasional({
    required this.icon,
    required this.label,
    required this.status,
    required this.aksi,
    required this.labelAksi,
  });

  final IconData icon;
  final String label;
  final String status;
  final VoidCallback? aksi;
  final String labelAksi;

  @override
  Widget build(BuildContext context) {
    final teks = Theme.of(context).textTheme;
    return Row(
      children: [
        Icon(icon, color: const Color(0xFFDCE7FB)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: teks.labelLarge?.copyWith(color: const Color(0xFFDCE7FB))),
              const SizedBox(height: 4),
              Text(status, style: teks.bodyLarge?.copyWith(color: Colors.white)),
            ],
          ),
        ),
        if (aksi != null)
          IconButton(
            color: Colors.white,
            tooltip: labelAksi,
            onPressed: aksi,
            icon: Icon(labelAksi == 'Coba lagi' ? Icons.refresh : Icons.arrow_forward),
          ),
      ],
    );
  }
}
