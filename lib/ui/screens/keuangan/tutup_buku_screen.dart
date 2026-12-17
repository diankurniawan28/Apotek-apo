import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/tutup_buku_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/pengguna.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'keuangan_widgets.dart';

/// Layar Tutup Buku (Fase 5): daftar periode dan status, minta tutup,
/// konfirmasi perangkat, dan penutupan. Hanya APJ yang dapat meminta dan
/// menutup; Apoteker Pendamping hanya dapat mengonfirmasi (RBAC brief
/// Bagian 10).
class TutupBukuScreen extends StatefulWidget {
  const TutupBukuScreen({
    super.key,
    required this.tutupBukuRepository,
    this.penggunaRepository,
    this.clock,
    this.onDataMutated,
  });

  final TutupBukuRepository tutupBukuRepository;
  final PenggunaRepository? penggunaRepository;
  final DateTime Function()? clock;
  final VoidCallback? onDataMutated;

  @override
  State<TutupBukuScreen> createState() => _TutupBukuScreenState();
}

class _TutupBukuScreenState extends State<TutupBukuScreen> {
  bool _loading = true;
  String? _error;
  List<PeriodeInfo> _periodeList = const <PeriodeInfo>[];
  Map<String, List<SyaratTutup>> _syaratByPeriode = const {};
  List<Pengguna> _apotekerList = const <Pengguna>[];
  String? _aktorId;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  Pengguna? get _aktor {
    for (final u in _apotekerList) {
      if (u.id == _aktorId) return u;
    }
    return null;
  }

  bool get _aktorApj => _aktor?.peran == PeranPengguna.apj;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final periodeList = await widget.tutupBukuRepository.listPeriode();
      final syarat = <String, List<SyaratTutup>>{};
      for (final p in periodeList) {
        if (p.status == 'menunggu_konfirmasi') {
          syarat[p.id] =
              await widget.tutupBukuRepository.pratinjauSyarat(periodeId: p.id);
        }
      }
      final penggunaRepo = widget.penggunaRepository;
      final apoteker = penggunaRepo == null
          ? const <Pengguna>[]
          : (await penggunaRepo.listPengguna(hanyaAktif: true))
              .where((u) => u.peran.isApoteker)
              .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _periodeList = periodeList;
        _syaratByPeriode = syarat;
        _apotekerList = apoteker;
        _aktorId ??= apoteker.isEmpty ? null : apoteker.first.id;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat periode: $e';
        _loading = false;
      });
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _jalankan(Future<void> Function() aksi, String sukses) async {
    try {
      await aksi();
      _showSnack(sukses);
      widget.onDataMutated?.call();
      await _muat();
    } catch (e) {
      _showSnack('$e');
    }
  }

  Future<void> _mintaTutup(PeriodeInfo periode) async {
    final aktorId = _aktorId;
    if (aktorId == null) {
      _showSnack('Pilih pengguna apoteker terlebih dahulu.');
      return;
    }
    if (!_aktorApj) {
      _showSnack('Hanya APJ yang dapat meminta tutup periode.');
      return;
    }
    await _jalankan(
      () => widget.tutupBukuRepository.mintatTutup(
        periodeId: periode.id,
        aktorId: aktorId,
        aktorPeran: _aktor!.peran,
      ),
      'Permintaan tutup periode ${periode.kode} dikirim; menunggu '
      'konfirmasi perangkat.',
    );
  }

  Future<void> _konfirmasi(PeriodeInfo periode, bool setuju) async {
    final aktorId = _aktorId;
    if (aktorId == null) {
      _showSnack('Pilih pengguna apoteker terlebih dahulu.');
      return;
    }
    await _jalankan(
      () => widget.tutupBukuRepository.konfirmasiTutup(
        periodeId: periode.id,
        setuju: setuju,
        aktorId: aktorId,
        aktorPeran: _aktor!.peran,
      ),
      setuju
          ? 'Konfirmasi setuju tercatat untuk perangkat ini.'
          : 'Konfirmasi tolak tercatat; permintaan tutup dibatalkan.',
    );
  }

  Future<void> _tutupPeriode(PeriodeInfo periode) async {
    final aktorId = _aktorId;
    if (aktorId == null) {
      _showSnack('Pilih pengguna apoteker terlebih dahulu.');
      return;
    }
    if (!_aktorApj) {
      _showSnack('Hanya APJ yang dapat menutup periode.');
      return;
    }
    await _jalankan(
      () => widget.tutupBukuRepository.tutupPeriode(
        periodeId: periode.id,
        aktorId: aktorId,
        aktorPeran: _aktor!.peran,
      ),
      'Periode ${periode.kode} ditutup. Jurnal baru pada periode ini '
      'ditolak; koreksi lewat periode terbuka.',
    );
  }

  Future<void> _bukaPeriodeDialog() async {
    if (!_aktorApj) {
      _showSnack('Hanya APJ yang dapat membuka periode.');
      return;
    }
    final now = _now();
    final defaultKode =
        '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final kodeCtrl = TextEditingController(text: defaultKode);
    final kode = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          kodeCtrl.dispose();
        },
        child: AlertDialog(
          scrollable: true,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          title: const Text('Buka periode baru'),
          content: TextField(
            controller: kodeCtrl,
            decoration: const InputDecoration(
              labelText: 'Kode periode (YYYY-MM)',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, kodeCtrl.text.trim()),
              child: const Text('Buka'),
            ),
          ],
        ),
      ),
    );
    if (kode == null || kode.isEmpty) return;
    final aktorId = _aktorId;
    if (aktorId == null) return;
    await _jalankan(
      () => widget.tutupBukuRepository.bukaPeriode(
        kode: kode,
        aktorId: aktorId,
        aktorPeran: _aktor!.peran,
      ),
      'Periode $kode dibuka.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              'Memuat periode akuntansi...',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return ListView(
        padding: keuanganPadding,
        children: <Widget>[
          StatusKeuangan(pesan: _error!, galat: true, onRetry: _muat),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _muat,
      child: ListView(
        key: const ValueKey('tutup-buku-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: keuanganPadding,
        children: <Widget>[
          PanelKeuangan(
            children: <Widget>[
              const Text(
                'Bertindak sebagai',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 4),
              DropdownButtonFormField<String>(
                initialValue: _aktorId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Apoteker'),
                hint: const Text('Pilih apoteker'),
                items: <DropdownMenuItem<String>>[
                  for (final p in _apotekerList)
                    DropdownMenuItem<String>(
                      value: p.id,
                      child: Text(
                        '${p.nama} (${p.peran.label})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _aktorId = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _aktorApj ? _bukaPeriodeDialog : null,
                  icon: const Icon(Icons.add_circle_outline),
                  label: const Text('Buka periode baru'),
                ),
              ),
              if (!_aktorApj)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Hanya APJ yang dapat meminta tutup dan membuka periode. '
                    'Apoteker Pendamping hanya mengonfirmasi.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_periodeList.isEmpty)
            const StatusKeuangan(
              pesan: 'Belum ada periode akuntansi. Periode dibuat otomatis '
                  'saat jurnal pertama di bulan itu atau dibuka oleh APJ.',
            )
          else
            for (final periode in _periodeList) _kartuPeriode(context, periode),
        ],
      ),
    );
  }

  Widget _kartuPeriode(BuildContext context, PeriodeInfo periode) {
    final warna = switch (periode.status) {
      'terbuka' => Theme.of(context).colorScheme.primary,
      'menunggu_konfirmasi' => Theme.of(context).colorScheme.tertiary,
      _ => Theme.of(context).colorScheme.outline,
    };
    final labelStatus = switch (periode.status) {
      'terbuka' => 'Terbuka',
      'menunggu_konfirmasi' => 'Menunggu konfirmasi',
      _ => 'Ditutup',
    };
    final syarat = _syaratByPeriode[periode.id];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Periode ${periode.kode}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Chip(
              label: Text(labelStatus),
              backgroundColor: warna.withValues(alpha: 0.15),
            ),
            Text(
              '${periode.tanggalAwal} s.d. ${periode.tanggalAkhir}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (periode.status == 'ditutup')
              Text(
                'Ditutup ${periode.ditutupPada ?? '-'} oleh '
                '${periode.ditutupOleh ?? '-'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (periode.konfirmasi.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              for (final k in periode.konfirmasi)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    switch (k.status) {
                      'setuju' => Icons.check_circle,
                      'tolak' => Icons.cancel,
                      _ => Icons.pending,
                    },
                    size: 20,
                  ),
                  title: Text('Perangkat ${k.deviceId}'),
                  subtitle: Text(
                    k.status == 'menunggu'
                        ? 'Menunggu konfirmasi'
                        : '${k.status}, outbox '
                            '${k.outboxKosong ? 'kosong' : 'masih ada'}',
                  ),
                ),
            ],
            if (syarat != null) ...<Widget>[
              const SizedBox(height: 8),
              for (final s in syarat)
                Row(
                  children: <Widget>[
                    Icon(
                      s.terpenuhi ? Icons.check : Icons.close,
                      size: 16,
                      color: s.terpenuhi
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        s.detail == null ? s.nama : '${s.nama} (${s.detail})',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
            ],
            const SizedBox(height: 8),
            if (periode.status == 'terbuka')
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: _aktorId == null
                      ? null
                      : () => _mintaTutup(periode),
                  child: const Text('Minta Tutup'),
                ),
              ),
            if (periode.status == 'menunggu_konfirmasi') ...<Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: _aktorId == null
                        ? null
                        : () => _konfirmasi(periode, false),
                    child: const Text('Tolak'),
                  ),
                  FilledButton.tonal(
                    onPressed: _aktorId == null
                        ? null
                        : () => _konfirmasi(periode, true),
                    child: const Text('Setuju'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: _aktorId == null || !periode.semuaPerangkatSetuju
                      ? null
                      : () => _tutupPeriode(periode),
                  child: const Text('Tutup Periode'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
