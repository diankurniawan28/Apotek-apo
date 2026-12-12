import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/rak_repository.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/rak.dart';
import '../../theme/app_theme.dart';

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
      if (!mounted) return;
      setState(() {
        _aktorId = apj.isEmpty ? null : apj.first.id;
        _items = items;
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
    final kode = existing?.kode ?? await widget.rakRepository.generateNextKode();
    if (!mounted) return;
    final kodeC = TextEditingController(text: kode);
    final namaC = TextEditingController(text: existing?.nama ?? '');
    var zona = existing?.zonaSuhu;
    var submitting = false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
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
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(false),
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
    );
    kodeC.dispose();
    namaC.dispose();
    if (saved == true) _load();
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
            ElevatedButton(onPressed: _load, child: const Text('Coba Lagi')),
          ],
        ),
      );
    }
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_master_rak',
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('Rak'),
      ),
      body: _items.isEmpty
          ? const Center(child: Text('Belum ada rak terdaftar.'))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final r = _items[i];
                return Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.shelves,
                      color: AppTheme.brandBlue,
                    ),
                    title: Text('${r.nama} (${r.kode})'),
                    subtitle: Text(
                      '${r.zonaSuhu?.label ?? 'Zona tidak ditentukan'}'
                      '${r.isAktif ? '' : ' · Nonaktif'}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _openForm(existing: r),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
