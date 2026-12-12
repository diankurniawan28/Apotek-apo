import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/akun_kas_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/models/akun_kas.dart';
import '../../../domain/models/pengguna.dart';
import '../../theme/app_theme.dart';

/// Master akun kas. Pengelolaan dibatasi APJ (ditekan lagi di repository).
class AkunKasScreen extends StatefulWidget {
  const AkunKasScreen({
    super.key,
    required this.akunKasRepository,
    this.penggunaRepository,
  });

  final AkunKasRepository akunKasRepository;
  final PenggunaRepository? penggunaRepository;

  @override
  State<AkunKasScreen> createState() => _AkunKasScreenState();
}

class _AkunKasScreenState extends State<AkunKasScreen> {
  bool _loading = true;
  String? _error;
  List<AkunKas> _items = const <AkunKas>[];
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
      final items = await widget.akunKasRepository.listAkunKas();
      if (!mounted) return;
      setState(() {
        _aktorId = apj.isEmpty ? null : apj.first.id;
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat akun kas: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openForm({AkunKas? existing}) async {
    final coa = await widget.akunKasRepository.listAkunCoaAset();
    final kode = existing?.kode ??
        await widget.akunKasRepository.generateNextKode();
    if (!mounted) return;
    final kodeC = TextEditingController(text: kode);
    final namaC = TextEditingController(text: existing?.nama ?? '');
    var jenis = existing?.jenis ?? JenisAkunKas.kasKecil;
    var akunId = existing?.akunId ?? (coa.isEmpty ? null : coa.first['id'] as String);
    var isDefault = existing?.isDefault ?? false;
    var submitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Tambah Akun Kas' : 'Ubah Akun Kas'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: kodeC,
                  decoration: const InputDecoration(labelText: 'Kode'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: namaC,
                  decoration: const InputDecoration(labelText: 'Nama akun kas'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<JenisAkunKas>(
                  initialValue: jenis,
                  decoration: const InputDecoration(labelText: 'Jenis'),
                  items: JenisAkunKas.values
                      .map(
                        (j) => DropdownMenuItem<JenisAkunKas>(
                          value: j,
                          child: Text(j.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: submitting ? null : (v) => setDlg(() => jenis = v!),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: akunId,
                  decoration: const InputDecoration(
                    labelText: 'Akun COA (aset)',
                  ),
                  items: coa
                      .map(
                        (a) => DropdownMenuItem<String>(
                          value: a['id'] as String,
                          child: Text('${a['kode']} · ${a['nama']}'),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: submitting
                      ? null
                      : (v) => setDlg(() => akunId = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Akun kas default (penerimaan tunai)'),
                  value: isDefault,
                  onChanged: submitting
                      ? null
                      : (v) => setDlg(() => isDefault = v),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: submitting || akunId == null
                  ? null
                  : () async {
                      setDlg(() => submitting = true);
                      try {
                        final nowIso = DateTime.now().toIso8601String();
                        await widget.akunKasRepository.saveAkunKas(
                          AkunKas(
                            id: existing?.id ?? '',
                            akunId: akunId!,
                            kode: kodeC.text,
                            nama: namaC.text,
                            jenis: jenis,
                            isDefault: isDefault,
                            isAktif: existing?.isAktif ?? true,
                            createdAt: existing?.createdAt ?? nowIso,
                            updatedAt: nowIso,
                          ),
                          aktorId: _aktorId,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('$e')),
                          );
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
        heroTag: 'fab_akun_kas',
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('Akun Kas'),
      ),
      body: _items.isEmpty
          ? const Center(child: Text('Belum ada akun kas.'))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final a = _items[i];
                return Card(
                  child: ListTile(
                    leading: Icon(
                      a.jenis == JenisAkunKas.rekeningBank
                          ? Icons.account_balance_outlined
                          : Icons.payments_outlined,
                      color: AppTheme.brandBlue,
                    ),
                    title: Text('${a.nama} (${a.kode})'),
                    subtitle: Text(
                      '${a.jenis.label} · Akun ${a.akunKode ?? '-'}'
                      '${a.isDefault ? ' · Default' : ''}'
                      '${a.isAktif ? '' : ' · Nonaktif'}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _openForm(existing: a),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
