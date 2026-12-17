import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/rak_repository.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/rak.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

/// Master rak penyimpanan obat. Pengelolaan dibatasi APJ (ditekan lagi di
/// repository).
class MasterRakScreen extends StatefulWidget {
  const MasterRakScreen({
    super.key,
    required this.rakRepository,
    this.penggunaRepository,
  });

  final RakRepository rakRepository;
  final PenggunaRepository? penggunaRepository;

  @override
  State<MasterRakScreen> createState() => _MasterRakScreenState();
}

class _MasterRakScreenState extends State<MasterRakScreen> {
  bool _loading = true;
  String? _error;
  List<Rak> _items = const <Rak>[];
  List<ObatPerluDirapikan> _perluDirapikan = const <ObatPerluDirapikan>[];
  String? _aktorId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pengguna = widget.penggunaRepository == null
          ? const <Pengguna>[]
          : (await widget.penggunaRepository!.listPengguna(hanyaAktif: true));
      final apj = pengguna.where((u) => u.peran.isApoteker).toList()
        ..sort((a, b) {
          final aApj = a.peran.dbValue == 'apj' ? 0 : 1;
          final bApj = b.peran.dbValue == 'apj' ? 0 : 1;
          return aApj.compareTo(bApj);
        });
      final items = await widget.rakRepository.listRak();
      final perlu = await widget.rakRepository.listObatPerluDirapikan();
      if (!mounted) return;
      setState(() {
        _aktorId = apj.isEmpty ? null : apj.first.id;
        _items = items;
        _perluDirapikan = perlu;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat rak: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openForm({Rak? existing}) async {
    final String kode;
    try {
      kode = existing?.kode ?? await widget.rakRepository.generateNextKode();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyiapkan kode rak: $e')),
      );
      return;
    }
    if (!mounted) return;
    final kodeC = TextEditingController(text: kode);
    final namaC = TextEditingController(text: existing?.nama ?? '');
    var zona = existing?.zonaSuhu;
    var lemariTerkunci = existing?.isLemariTerkunci ?? false;
    var submitting = false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          kodeC.dispose();
          namaC.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            scrollable: true,
            title: Text(existing == null ? 'Tambah Rak' : 'Ubah Rak'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: kodeC,
                  decoration: const InputDecoration(labelText: 'Kode rak'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: namaC,
                  decoration: const InputDecoration(labelText: 'Nama rak'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<ZonaSuhuRak?>(
                  initialValue: zona,
                  decoration: const InputDecoration(labelText: 'Zona suhu'),
                  items: <DropdownMenuItem<ZonaSuhuRak?>>[
                    const DropdownMenuItem<ZonaSuhuRak?>(
                      value: null,
                      child: Text('Tidak ditentukan'),
                    ),
                    ...ZonaSuhuRak.values.map(
                      (z) => DropdownMenuItem<ZonaSuhuRak?>(
                        value: z,
                        child: Text(z.label),
                      ),
                    ),
                  ],
                  onChanged: submitting ? null : (v) => setDlg(() => zona = v),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: lemariTerkunci,
                  title: const Text('Lemari terkunci'),
                  subtitle: const Text(
                    'Wajib untuk obat Narkotika/Psikotropika. Bila tidak aktif, '
                    'obat NPP di rak ini masuk daftar "perlu dirapikan".',
                  ),
                  contentPadding: EdgeInsets.zero,
                  onChanged: submitting
                      ? null
                      : (v) => setDlg(() => lemariTerkunci = v ?? true),
                ),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed:
                    submitting ? null : () => Navigator.of(ctx).pop(false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: submitting
                    ? null
                    : () async {
                        setDlg(() => submitting = true);
                        try {
                          final nowIso = DateTime.now().toIso8601String();
                          await widget.rakRepository.saveRak(
                            Rak(
                              id: existing?.id ?? '',
                              kode: kodeC.text,
                              nama: namaC.text,
                              zonaSuhu: zona,
                              isLemariTerkunci: lemariTerkunci,
                              isAktif: existing?.isAktif ?? true,
                              createdAt: existing?.createdAt ?? nowIso,
                              updatedAt: nowIso,
                            ),
                            aktorId: _aktorId,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx)
                                .showSnackBar(SnackBar(content: Text('$e')));
                            setDlg(() => submitting = false);
                          }
                        }
                      },
                child: const Text('Simpan'),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Master Rak')),
      floatingActionButton: _loading ||
              _error != null ||
              (_items.isEmpty && _perluDirapikan.isEmpty)
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_master_rak',
              onPressed: () => _openForm(),
              icon: const Icon(Icons.add),
              label: const Text('Tambah Rak'),
            ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.error_outline,
                size: 44,
                color: AppTheme.dangerRed,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty && _perluDirapikan.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.shelves,
                size: 46,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(height: 12),
              const Text(
                'Belum ada rak terdaftar.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Tambahkan rak untuk menandai lokasi penyimpanan dan lemari '
                'terkunci obat NPP.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () => _openForm(),
                icon: const Icon(Icons.add),
                label: const Text('Tambah Rak'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: <Widget>[
        if (_perluDirapikan.isNotEmpty) ...<Widget>[
          Card(
            color: const Color(0xFFFFF4E5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Obat perlu dirapikan (NPP di rak bukan lemari terkunci)',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB45309),
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final item in _perluDirapikan)
                    Text(
                      '• ${item.obat.namaObat}: ${item.alasan}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Belum ada rak terdaftar.'),
          )
        else
          for (var i = 0; i < _items.length; i++) ...<Widget>[
            _buildRakCard(_items[i]),
            if (i < _items.length - 1) const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildRakCard(Rak r) {
    return Card(
      child: ListTile(
        leading: Icon(
          r.isLemariTerkunci ? Icons.lock : Icons.shelves,
          color: AppTheme.brandBlue,
        ),
        title: Text('${r.nama} (${r.kode})'),
        subtitle: Text(
          '${r.zonaSuhu?.label ?? 'Zona tidak ditentukan'}'
          '${r.isLemariTerkunci ? ' · Lemari terkunci' : ''}'
          '${r.isAktif ? '' : ' · Nonaktif'}',
        ),
        trailing: IconButton(
          tooltip: 'Ubah rak',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => _openForm(existing: r),
        ),
      ),
    );
  }
}
