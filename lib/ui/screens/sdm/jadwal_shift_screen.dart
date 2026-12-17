import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/jadwal_shift_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/jadwal_kerja.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/shift_slots.dart';
import '../../widgets/farmasi_badges.dart';

class JadwalShiftScreen extends StatefulWidget {
  const JadwalShiftScreen({
    super.key,
    required this.jadwalRepository,
    required this.penggunaRepository,
    this.clock,
    this.onDataMutated,
  });

  final JadwalShiftRepository jadwalRepository;
  final PenggunaRepository penggunaRepository;
  final DateTime Function()? clock;
  final VoidCallback? onDataMutated;

  @override
  State<JadwalShiftScreen> createState() => _JadwalShiftScreenState();
}

class _JadwalShiftScreenState extends State<JadwalShiftScreen> {
  bool _loading = true;
  String? _error;
  List<Pengguna> _users = const <Pengguna>[];
  List<JadwalShift> _jadwal = const <JadwalShift>[];
  List<JadwalVsAbsensi> _laporan = const <JadwalVsAbsensi>[];
  String? _aktorId;
  bool _tampilLaporan = false;
  late DateTime _weekStart;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _weekStart = _awalMinggu(_now());
    _load();
  }

  DateTime _awalMinggu(DateTime d) {
    final tanggal = DateTime(d.year, d.month, d.day);
    return tanggal.subtract(Duration(days: tanggal.weekday - 1));
  }

  String _tgl(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  String get _awal => _tgl(_weekStart);
  String get _akhir => _tgl(_weekStart.add(const Duration(days: 6)));

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await widget.penggunaRepository.listPengguna();
      final aktif = users.where((u) => u.isAktif).toList(growable: false);
      _aktorId ??= _pilihAktorDefault(aktif);
      final jadwal = await widget.jadwalRepository.listJadwal(
        tanggalAwal: _awal,
        tanggalAkhir: _akhir,
      );
      final laporan = await widget.jadwalRepository.laporanJadwalVsAbsensi(
        tanggalAwal: _awal,
        tanggalAkhir: _akhir,
      );
      if (!mounted) return;
      setState(() {
        _users = aktif;
        _jadwal = jadwal;
        _laporan = laporan;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat jadwal: $e';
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

  String _nama(String id) {
    for (final u in _users) {
      if (u.id == id) return u.nama;
    }
    return id;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _geserMinggu(int delta) {
    setState(() {
      _weekStart = _weekStart.add(Duration(days: 7 * delta));
    });
    _load();
  }

  Future<void> _tambahJadwal() async {
    final aktor = _aktor;
    if (aktor == null) {
      _snack('Pilih petugas terlebih dahulu.');
      return;
    }
    var tanggal = _weekStart;
    var shiftId = 'pagi';
    String? petugasId = _users.isEmpty ? null : _users.first.id;
    final hasil = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          scrollable: true,
          title: const Text('Tambah jadwal'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Tanggal'),
                subtitle: Text(_tgl(tanggal)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: tanggal,
                    firstDate: _weekStart,
                    lastDate: _weekStart.add(const Duration(days: 6)),
                  );
                  if (picked != null) setDlg(() => tanggal = picked);
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: shiftId,
                decoration: const InputDecoration(labelText: 'Shift'),
                items: kShiftSlots
                    .map(
                      (s) => DropdownMenuItem<String>(
                        value: s.id,
                        child: Text(s.label),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setDlg(() => shiftId = v ?? shiftId),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: petugasId,
                decoration: const InputDecoration(labelText: 'Petugas'),
                items: _users
                    .map(
                      (u) => DropdownMenuItem<String>(
                        value: u.id,
                        child: Text('${u.nama} · ${u.peran.label}'),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setDlg(() => petugasId = v),
              ),
            ],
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
      ),
    );
    final petugasDipilih = petugasId;
    if (hasil != true || petugasDipilih == null) return;
    try {
      await widget.jadwalRepository.simpanJadwal(
        tanggal: _tgl(tanggal),
        shiftId: shiftId,
        petugasId: petugasDipilih,
        aktorId: aktor.id,
      );
      _snack('Jadwal draf tersimpan.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal menyimpan jadwal: $e');
    }
  }

  Future<void> _setujui(JadwalShift row) async {
    final aktor = _aktor;
    if (aktor == null) return;
    try {
      await widget.jadwalRepository.setujuiJadwal(
        jadwalId: row.id,
        aktorId: aktor.id,
      );
      _snack('Jadwal disetujui final.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal menyetujui jadwal: $e');
    }
  }

  Future<void> _revisi(JadwalShift row) async {
    final aktor = _aktor;
    if (aktor == null) return;
    final alasanCtrl = TextEditingController();
    var shiftId = row.shiftId;
    String petugasId = row.petugasId;
    final hasil = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          scrollable: true,
          title: Text('Revisi jadwal ${_nama(row.petugasId)}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              DropdownButtonFormField<String>(
                initialValue: shiftId,
                decoration: const InputDecoration(labelText: 'Shift'),
                items: kShiftSlots
                    .map(
                      (s) => DropdownMenuItem<String>(
                        value: s.id,
                        child: Text(s.label),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setDlg(() => shiftId = v ?? shiftId),
              ),
              DropdownButtonFormField<String>(
                initialValue: petugasId,
                decoration: const InputDecoration(labelText: 'Petugas'),
                items: _users
                    .map(
                      (u) => DropdownMenuItem<String>(
                        value: u.id,
                        child: Text(u.nama),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setDlg(() => petugasId = v ?? petugasId),
              ),
              TextField(
                controller: alasanCtrl,
                decoration: const InputDecoration(
                  labelText: 'Alasan revisi *',
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Revisi'),
            ),
          ],
        ),
      ),
    );
    if (hasil != true) return;
    try {
      await widget.jadwalRepository.revisiJadwal(
        jadwalId: row.id,
        aktorId: aktor.id,
        shiftId: shiftId,
        petugasId: petugasId,
        catatan: alasanCtrl.text,
      );
      _snack('Revisi tersimpan sebagai riwayat.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal merevisi jadwal: $e');
    } finally {
      alasanCtrl.dispose();
    }
  }

  Future<void> _salinMingguLalu() async {
    final aktor = _aktor;
    if (aktor == null) return;
    try {
      final jumlah = await widget.jadwalRepository.salinMingguLalu(
        tanggalAwal: _awal,
        aktorId: aktor.id,
      );
      _snack('$jumlah jadwal disalin dari minggu lalu.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal menyalin jadwal: $e');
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Row(
            children: <Widget>[
              IconButton(
                onPressed: () => _geserMinggu(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  '$_awal s/d $_akhir',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => _geserMinggu(1),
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
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: _tambahJadwal,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Tambah'),
              ),
              OutlinedButton.icon(
                onPressed: _salinMingguLalu,
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: const Text('Salin minggu lalu'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Jadwal minggu ini',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: () =>
                    setState(() => _tampilLaporan = !_tampilLaporan),
                child: Text(_tampilLaporan ? 'Lihat jadwal' : 'Laporan absensi'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (_tampilLaporan)
            _bagianLaporan()
          else if (_jadwal.isEmpty)
            const InfoBannerBox(text: 'Belum ada jadwal pada minggu ini.')
          else
            ..._jadwal.map((row) => _barisJadwal(row, aktor)),
        ],
      ),
    );
  }

  Widget _barisJadwal(JadwalShift row, Pengguna? aktor) {
    final finalJadwal = row.status == StatusJadwalShift.finalJadwal;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        title: Text(
          '${row.tanggal} · ${shiftSlotLabel(row.shiftId)} · '
          '${_nama(row.petugasId)}',
        ),
        subtitle: Text(
          finalJadwal
              ? 'Final${row.disetujuiOleh == null ? '' : ' · disetujui ${_nama(row.disetujuiOleh!)}'}'
              : 'Draf',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!finalJadwal &&
                aktor != null &&
                aktor.peran == PeranPengguna.apj)
              IconButton(
                tooltip: 'Setujui final',
                onPressed: () => _setujui(row),
                icon: const Icon(Icons.verified_outlined, size: 18),
              ),
            if (finalJadwal &&
                aktor != null &&
                aktor.peran.isApoteker)
              IconButton(
                tooltip: 'Revisi berjejak',
                onPressed: () => _revisi(row),
                icon: const Icon(Icons.history_edu_outlined, size: 18),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bagianLaporan() {
    if (_laporan.isEmpty) {
      return const InfoBannerBox(text: 'Belum ada jadwal untuk dibandingkan.');
    }
    final tidakMasuk = _laporan.where((r) => !r.adaAbsensiMasuk).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InfoBannerBox(
          isWarning: tidakMasuk.isNotEmpty,
          text: '${_laporan.length} jadwal, ${tidakMasuk.length} belum ada '
              'absensi masuk.',
        ),
        const SizedBox(height: 8),
        ..._laporan.map(
          (r) => ListTile(
            dense: true,
            leading: Icon(
              r.adaAbsensiMasuk
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              color: r.adaAbsensiMasuk ? Colors.green : Colors.orange,
            ),
            title: Text(
              '${r.jadwal.tanggal} · ${shiftSlotLabel(r.jadwal.shiftId)} · '
              '${r.namaPetugas}',
            ),
            subtitle: Text(
              r.adaAbsensiMasuk
                  ? 'Masuk ${r.jamMasuk ?? '-'}'
                  : 'Tidak masuk / belum absen',
            ),
          ),
        ),
      ],
    );
  }
}
