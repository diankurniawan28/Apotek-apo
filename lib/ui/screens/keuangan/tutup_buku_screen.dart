import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/tutup_buku_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/pengguna.dart';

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
    final controller = TextEditingController(text: defaultKode);
    final kode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Buka periode baru'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Kode periode (YYYY-MM)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Buka'),
          ),
        ],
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
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _muat, child: const Text('Coba lagi')),
          ],
        ),
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(
            children: <Widget>[
              const Text('Bertindak sebagai:'),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButton<String>(
                  value: _aktorId,
                  isExpanded: true,
                  hint: const Text('Pilih apoteker'),
                  items: <DropdownMenuItem<String>>[
                    for (final p in _apotekerList)
                      DropdownMenuItem<String>(
                        value: p.id,
                        child: Text('${p.nama} (${p.peran.label})'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _aktorId = v),
                ),
              ),
              IconButton(
                tooltip: 'Buka periode baru',
                onPressed: _apotekerList.isEmpty ? null : _bukaPeriodeDialog,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
        ),
        Expanded(
          child: _periodeList.isEmpty
              ? const _KosongPesan(
                  pesan:
                      'Belum ada periode akuntansi. Periode dibuat otomatis '
                      'saat jurnal pertama di bulan itu, atau buka manual '
                      'dengan tombol +.')
              : RefreshIndicator(
                  onRefresh: _muat,
                  child: ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _periodeList.length,
                    itemBuilder: (ctx, i) =>
                        _kartuPeriode(context, _periodeList[i]),
                  ),
                ),
        ),
      ],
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
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Periode ${periode.kode}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  label: Text(labelStatus),
                  backgroundColor: warna.withValues(alpha: 0.15),
                ),
              ],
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
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: _aktorId == null
                        ? null
                        : () => _konfirmasi(periode, false),
                    child: const Text('Tolak'),
                  ),
                  const SizedBox(width: 8),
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

class _KosongPesan extends StatelessWidget {
  const _KosongPesan({required this.pesan});

  final String pesan;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(pesan, textAlign: TextAlign.center),
      ),
    );
  }
}
