import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/target_penjualan_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/target_penjualan.dart';
import '../../../domain/utils/rupiah.dart';
import '../../widgets/farmasi_badges.dart';

class TargetPenjualanScreen extends StatefulWidget {
  const TargetPenjualanScreen({
    super.key,
    required this.targetRepository,
    required this.penggunaRepository,
    this.clock,
    this.onDataMutated,
  });

  final TargetPenjualanRepository targetRepository;
  final PenggunaRepository penggunaRepository;
  final DateTime Function()? clock;
  final VoidCallback? onDataMutated;

  @override
  State<TargetPenjualanScreen> createState() => _TargetPenjualanScreenState();
}

class _TargetPenjualanScreenState extends State<TargetPenjualanScreen> {
  bool _loading = true;
  String? _error;
  List<Pengguna> _users = const <Pengguna>[];
  List<RealisasiTarget> _targets = const <RealisasiTarget>[];
  int _totalToko = 0;
  String? _aktorId;
  late DateTime _bulan;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final now = _now();
    _bulan = DateTime(now.year, now.month);
    _load();
  }

  String get _periode =>
      '${_bulan.year}-${_bulan.month.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await widget.penggunaRepository.listPengguna();
      final aktif = users.where((u) => u.isAktif).toList(growable: false);
      _aktorId ??= _pilihAktorDefault(aktif);
      final targets = await widget.targetRepository.listRealisasi(_periode);
      final total = await widget.targetRepository.totalRealisasiToko(_periode);
      if (!mounted) return;
      setState(() {
        _users = aktif;
        _targets = targets;
        _totalToko = total;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat target: $e';
        _loading = false;
      });
    }
  }

  String? _pilihAktorDefault(List<Pengguna> aktif) {
    for (final u in aktif) {
      if (u.peran == PeranPengguna.apj) return u.id;
    }
    return aktif.isEmpty ? null : aktif.first.id;
  }

  Pengguna? get _aktor {
    for (final u in _users) {
      if (u.id == _aktorId) return u;
    }
    return _users.isEmpty ? null : _users.first;
  }

  String _nama(String? id) {
    if (id == null) return 'Toko';
    for (final u in _users) {
      if (u.id == id) return u.nama;
    }
    return id;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _geserBulan(int delta) {
    setState(() => _bulan = DateTime(_bulan.year, _bulan.month + delta));
    _load();
  }

  Future<void> _ubahTarget({
    required SasaranTargetPenjualan sasaran,
    String? petugasId,
    int nominalAwal = 0,
  }) async {
    final aktor = _aktor;
    if (aktor == null) return;
    if (aktor.peran != PeranPengguna.apj) {
      _snack('Hanya APJ yang dapat mengubah target.');
      return;
    }
    final ctrl = TextEditingController(text: nominalAwal.toString());
    final hasil = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Target ${_nama(petugasId)} · $_periode'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Nominal target (Rupiah)',
            helperText: 'Isi 0 untuk menghapus target.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (hasil != true) return;
    final nominal = int.tryParse(ctrl.text.trim());
    if (nominal == null || nominal < 0) {
      _snack('Nominal target harus angka >= 0.');
      return;
    }
    try {
      await widget.targetRepository.setTarget(
        periode: _periode,
        sasaran: sasaran,
        aktorId: aktor.id,
        nominal: nominal,
        petugasId: petugasId,
      );
      _snack('Target tersimpan.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal menyimpan target: $e');
    } finally {
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: InfoBannerBox(isWarning: true, text: _error!),
        ),
      );
    }
    final aktor = _aktor;
    final bolehUbah = aktor?.peran == PeranPengguna.apj;
    final targetToko = _targets
        .where((t) => t.target.sasaran == SasaranTargetPenjualan.toko)
        .toList(growable: false);
    final targetPetugas = _targets
        .where((t) => t.target.sasaran == SasaranTargetPenjualan.petugas)
        .toList(growable: false);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Row(
            children: <Widget>[
              IconButton(
                onPressed: () => _geserBulan(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  'Target $_periode',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => _geserBulan(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          DropdownButtonFormField<String>(
            initialValue: _aktorId,
            decoration: const InputDecoration(labelText: 'Petugas login'),
            items: _users
                .map(
                  (u) => DropdownMenuItem<String>(
                    value: u.id,
                    child: Text('${u.nama} · ${u.peran.label}'),
                  ),
                )
                .toList(),
            onChanged: (v) => setState(() => _aktorId = v),
          ),
          const SizedBox(height: 12),
          InfoBannerBox(
            text: 'Realisasi toko bulan ini: ${formatRupiah(_totalToko)}. '
                'Angka dihitung langsung dari transaksi, bukan disimpan.',
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Target toko',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (bolehUbah)
                TextButton(
                  onPressed: () => _ubahTarget(
                    sasaran: SasaranTargetPenjualan.toko,
                    nominalAwal: targetToko.isEmpty
                        ? 0
                        : targetToko.first.target.nominal,
                  ),
                  child: const Text('Atur'),
                ),
            ],
          ),
          if (targetToko.isEmpty)
            const InfoBannerBox(text: 'Belum ada target toko bulan ini.')
          else
            _kartuTarget(targetToko.first),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Target per petugas',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (bolehUbah)
                TextButton(
                  onPressed: () => _pilihPetugasTarget(targetPetugas),
                  child: const Text('Tambah'),
                ),
            ],
          ),
          if (targetPetugas.isEmpty)
            const InfoBannerBox(
              text: 'Belum ada target petugas. Tekan Tambah untuk mengatur.',
            )
          else
            ...targetPetugas.map(_kartuTarget),
        ],
      ),
    );
  }

  Future<void> _pilihPetugasTarget(List<RealisasiTarget> sudahAda) async {
    final terpakai = sudahAda.map((t) => t.target.petugasId).toSet();
    final pilihan = _users.where((u) => !terpakai.contains(u.id)).toList();
    if (pilihan.isEmpty) {
      _snack('Semua petugas sudah punya target bulan ini.');
      return;
    }
    final petugas = await showDialog<Pengguna>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Pilih petugas'),
        children: pilihan
            .map(
              (u) => SimpleDialogOption(
                onPressed: () => Navigator.of(ctx).pop(u),
                child: Text('${u.nama} · ${u.peran.label}'),
              ),
            )
            .toList(),
      ),
    );
    if (petugas == null) return;
    await _ubahTarget(
      sasaran: SasaranTargetPenjualan.petugas,
      petugasId: petugas.id,
    );
  }

  Widget _kartuTarget(RealisasiTarget r) {
    final persen = (r.persenBasisPoin / 100).clamp(0, 999).toDouble();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _nama(r.target.petugasId),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(r.persenTeks),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: (persen / 100).clamp(0.0, 1.0),
              minHeight: 8,
              borderRadius: BorderRadius.circular(6),
            ),
            const SizedBox(height: 6),
            Text(
              'Realisasi ${formatRupiah(r.realisasi)} dari '
              '${formatRupiah(r.target.nominal)} · sisa ${formatRupiah(r.sisa)}',
              style: const TextStyle(fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}
