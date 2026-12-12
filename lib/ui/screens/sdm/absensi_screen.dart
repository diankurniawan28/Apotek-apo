import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/absensi_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/absensi.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/shift_slots.dart';
import '../../../services/register_npp_export_service.dart';
import '../../widgets/farmasi_badges.dart';

class AbsensiScreen extends StatefulWidget {
  const AbsensiScreen({
    super.key,
    required this.absensiRepository,
    required this.penggunaRepository,
    this.exporter,
    this.clock,
    this.onDataMutated,
  });

  final AbsensiRepository absensiRepository;
  final PenggunaRepository penggunaRepository;
  final RegisterNppExporter? exporter;
  final DateTime Function()? clock;
  final VoidCallback? onDataMutated;

  @override
  State<AbsensiScreen> createState() => _AbsensiScreenState();
}

class _AbsensiScreenState extends State<AbsensiScreen> {
  bool _loading = true;
  String? _error;
  List<Pengguna> _users = const <Pengguna>[];
  List<Absensi> _rows = const <Absensi>[];
  List<RekapAbsensi> _rekap = const <RekapAbsensi>[];
  String? _aktorId;
  String _shiftId = 'pagi';
  late DateTime _bulan;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final now = _now();
    _bulan = DateTime(now.year, now.month);
    _shiftId = shiftSlotSaatIni(now);
    _load();
  }

  String get _bulanTeks =>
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
      final rows = await widget.absensiRepository.listAbsensi(bulan: _bulanTeks);
      final rekap = await widget.absensiRepository.rekapBulanan(_bulanTeks);
      if (!mounted) return;
      setState(() {
        _users = aktif;
        _rows = rows;
        _rekap = rekap;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat absensi: $e';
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
    final id = _aktorId;
    if (id == null) return null;
    for (final u in _users) {
      if (u.id == id) return u;
    }
    return null;
  }

  String _nama(String id) {
    for (final u in _users) {
      if (u.id == id) return u.nama;
    }
    return id;
  }

  String _tgl(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  String _jam(String? raw) {
    if (raw == null || raw.isEmpty) return '-';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _absenMasuk() async {
    final aktor = _aktor;
    if (aktor == null) {
      _snack('Pilih petugas terlebih dahulu.');
      return;
    }
    try {
      await widget.absensiRepository.catatMasuk(
        petugasId: aktor.id,
        tanggal: _tgl(_now()),
        shiftId: _shiftId,
        aktorId: aktor.id,
      );
      _snack('Absen masuk ${aktor.nama} tercatat.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal mencatat absen masuk: $e');
    }
  }

  Future<void> _absenPulang() async {
    final aktor = _aktor;
    if (aktor == null) {
      _snack('Pilih petugas terlebih dahulu.');
      return;
    }
    try {
      await widget.absensiRepository.catatPulang(
        petugasId: aktor.id,
        tanggal: _tgl(_now()),
        shiftId: _shiftId,
        aktorId: aktor.id,
      );
      _snack('Absen pulang ${aktor.nama} tercatat.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal mencatat absen pulang: $e');
    }
  }

  Future<void> _koreksi(Absensi row) async {
    final aktor = _aktor;
    if (aktor == null || aktor.peran != PeranPengguna.apj) {
      _snack('Koreksi absensi hanya boleh dilakukan APJ.');
      return;
    }
    final alasanCtrl = TextEditingController();
    final masukCtrl = TextEditingController(text: row.jamMasuk ?? '');
    final pulangCtrl = TextEditingController(text: row.jamPulang ?? '');
    final hasil = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Koreksi absensi ${_nama(row.petugasId)}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: masukCtrl,
                decoration: const InputDecoration(
                  labelText: 'Jam masuk (ISO, kosongkan bila tidak diubah)',
                ),
              ),
              TextField(
                controller: pulangCtrl,
                decoration: const InputDecoration(
                  labelText: 'Jam pulang (ISO)',
                ),
              ),
              TextField(
                controller: alasanCtrl,
                decoration: const InputDecoration(
                  labelText: 'Alasan koreksi *',
                ),
              ),
            ],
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
    try {
      await widget.absensiRepository.koreksiAbsensi(
        absensiId: row.id,
        aktorId: aktor.id,
        alasan: alasanCtrl.text,
        jamMasuk: masukCtrl.text.trim().isEmpty ? null : masukCtrl.text.trim(),
        jamPulang:
            pulangCtrl.text.trim().isEmpty ? null : pulangCtrl.text.trim(),
      );
      _snack('Koreksi absensi tersimpan.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal mengoreksi absensi: $e');
    } finally {
      alasanCtrl.dispose();
      masukCtrl.dispose();
      pulangCtrl.dispose();
    }
  }

  Future<void> _eksporCsv() async {
    try {
      final csv = await widget.absensiRepository.eksporCsvBulanan(_bulanTeks);
      final exporter =
          widget.exporter ?? MethodChannelRegisterNppExporter();
      final saved = await exporter.saveCsv(
        fileName: 'absensi-$_bulanTeks.csv',
        csv: csv,
      );
      _snack(saved == null ? 'Ekspor dibatalkan.' : 'CSV disimpan: $saved');
    } catch (e) {
      _snack('Gagal mengekspor CSV: $e');
    }
  }

  void _geserBulan(int delta) {
    setState(() {
      _bulan = DateTime(_bulan.year, _bulan.month + delta);
    });
    _load();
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          _header(),
          const SizedBox(height: 12),
          _formAbsen(),
          const SizedBox(height: 16),
          const Text(
            'Daftar absensi bulan ini',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (_rows.isEmpty)
            const InfoBannerBox(
              text: 'Belum ada absensi pada bulan ini.',
            )
          else
            ..._rows.map(_barisAbsensi),
          const SizedBox(height: 20),
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Rekap bulanan',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _eksporCsv,
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Ekspor CSV'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_rekap.isEmpty)
            const InfoBannerBox(text: 'Belum ada data untuk direkap.')
          else
            ..._rekap.map(
              (r) => Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  title: Text(r.namaPetugas),
                  subtitle: Text(
                    '${r.jumlahHari} hari · ${r.totalMenit ~/ 60} jam '
                    '${r.totalMenit % 60} menit · terlambat '
                    '${r.jumlahTerlambatMasuk}x',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _header() {
    return Row(
      children: <Widget>[
        IconButton(
          onPressed: () => _geserBulan(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Text(
            'Absensi $_bulanTeks',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          onPressed: () => _geserBulan(1),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _formAbsen() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            DropdownButtonFormField<String>(
              initialValue: _aktorId,
              decoration: const InputDecoration(labelText: 'Petugas'),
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
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _shiftId,
              decoration: const InputDecoration(labelText: 'Shift'),
              items: kShiftSlots
                  .map(
                    (s) => DropdownMenuItem<String>(
                      value: s.id,
                      child: Text(s.label),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() => _shiftId = v ?? _shiftId),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _absenMasuk,
                    icon: const Icon(Icons.login, size: 18),
                    label: const Text('Masuk'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _absenPulang,
                    icon: const Icon(Icons.logout, size: 18),
                    label: const Text('Pulang'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _barisAbsensi(Absensi row) {
    final bisaKoreksi = _aktor?.peran == PeranPengguna.apj;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        title: Text('${_nama(row.petugasId)} · ${shiftSlotLabel(row.shiftId)}'),
        subtitle: Text(
          '${row.tanggal} · masuk ${_jam(row.jamMasuk)} · '
          'pulang ${_jam(row.jamPulang)}'
          '${row.koreksiOleh == null ? '' : ' · dikoreksi ${_nama(row.koreksiOleh!)}'}',
        ),
        trailing: bisaKoreksi
            ? IconButton(
                tooltip: 'Koreksi',
                onPressed: () => _koreksi(row),
                icon: const Icon(Icons.edit_outlined, size: 18),
              )
            : null,
      ),
    );
  }
}
