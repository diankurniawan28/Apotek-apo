import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/buku_kas_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/models/akun_kas.dart';
import '../../../domain/models/buku_kas.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/buku_kas_csv.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../services/register_npp_export_service.dart';
import '../../theme/app_theme.dart';

/// Buku kas per akun kas. Saldo di layar dan di CSV berasal dari satu sumber
/// (BukuKasRekap) sehingga angkanya identik.
class BukuKasScreen extends StatefulWidget {
  const BukuKasScreen({
    super.key,
    required this.bukuKasRepository,
    this.penggunaRepository,
    this.csvExporter,
    this.clock,
  });

  final BukuKasRepository bukuKasRepository;
  final PenggunaRepository? penggunaRepository;
  final RegisterNppExporter? csvExporter;
  final DateTime Function()? clock;

  @override
  State<BukuKasScreen> createState() => _BukuKasScreenState();
}

class _BukuKasScreenState extends State<BukuKasScreen> {
  bool _loading = true;
  String? _error;
  List<AkunKas> _akunKas = const <AkunKas>[];
  String? _akunKasId;
  String? _aktorId;
  BukuKasRekap? _rekap;
  BukuKasShiftRekap? _rekapShift;
  bool _shiftMode = false;

  late final TextEditingController _awalC;
  late final TextEditingController _akhirC;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    final now = _now();
    _awalC = TextEditingController(
      text: _fmt(DateTime(now.year, now.month, 1)),
    );
    _akhirC = TextEditingController(text: _fmt(now));
    _init();
  }

  @override
  void dispose() {
    _awalC.dispose();
    _akhirC.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final akun = await widget.bukuKasRepository.listAkunKas();
      final pengguna = widget.penggunaRepository == null
          ? const <Pengguna>[]
          : (await widget.penggunaRepository!.listPengguna(hanyaAktif: true));
      final apoteker = pengguna.where((u) => u.peran.isApoteker).toList();
      if (!mounted) return;
      setState(() {
        _akunKas = akun;
        _aktorId = apoteker.isEmpty ? null : apoteker.first.id;
        _akunKasId = akun.isEmpty
            ? null
            : (akun.firstWhere(
                (a) => a.isDefault,
                orElse: () => akun.first,
              )).id;
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat buku kas: $e';
        _loading = false;
      });
    }
  }

  Future<void> _load() async {
    final id = _akunKasId;
    if (id == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _rekap = null;
        _rekapShift = null;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rekap = await widget.bukuKasRepository.bukuKas(
        akunKasId: id,
        tanggalAwal: _awalC.text.trim(),
        tanggalAkhir: _akhirC.text.trim(),
        aktorId: _aktorId,
      );
      final rekapShift = await widget.bukuKasRepository.bukuKasShift(
        akunKasId: id,
        tanggalAwal: _awalC.text.trim(),
        tanggalAkhir: _akhirC.text.trim(),
        aktorId: _aktorId,
      );
      if (!mounted) return;
      setState(() {
        _rekap = rekap;
        _rekapShift = rekapShift;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _export() async {
    if (_shiftMode) {
      final rekap = _rekapShift;
      if (rekap == null) return;
      await _simpanCsv(
        buildBukuKasShiftCsv(rekap),
        'serah-terima-shift-${rekap.akunKas.kode}-${rekap.tanggalAwal}-${rekap.tanggalAkhir}.csv',
      );
      return;
    }
    final rekap = _rekap;
    if (rekap == null) return;
    await _simpanCsv(
      buildBukuKasCsv(rekap),
      'buku-kas-${rekap.akunKas.kode}-${rekap.tanggalAwal}-${rekap.tanggalAkhir}.csv',
    );
  }

  Future<void> _simpanCsv(String csv, String fileName) async {
    try {
      final exporter =
          widget.csvExporter ?? MethodChannelRegisterNppExporter();
      final saved = await exporter.saveCsv(fileName: fileName, csv: csv);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved == null ? 'Ekspor dibatalkan.' : 'CSV disimpan: $saved',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal ekspor: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Column(
            children: <Widget>[
              DropdownButtonFormField<String>(
                initialValue: _akunKasId,
                decoration: const InputDecoration(labelText: 'Akun kas'),
                items: _akunKas
                    .map(
                      (a) => DropdownMenuItem<String>(
                        value: a.id,
                        child: Text('${a.nama} · ${a.akunKode ?? '-'}'),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (v) {
                  setState(() => _akunKasId = v);
                  _load();
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _awalC,
                      decoration: const InputDecoration(
                        labelText: 'Dari (YYYY-MM-DD)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _akhirC,
                      decoration: const InputDecoration(
                        labelText: 'Sampai (YYYY-MM-DD)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Tampilkan'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (_shiftMode ? _rekapShift : _rekap) == null
                          ? null
                          : _export,
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Ekspor CSV'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const <ButtonSegment<bool>>[
                  ButtonSegment<bool>(
                    value: false,
                    label: Text('Buku Kas'),
                    icon: Icon(Icons.menu_book_outlined),
                  ),
                  ButtonSegment<bool>(
                    value: true,
                    label: Text('Serah Terima Shift'),
                    icon: Icon(Icons.swap_horiz),
                  ),
                ],
                selected: <bool>{_shiftMode},
                onSelectionChanged: (v) =>
                    setState(() => _shiftMode = v.first),
              ),
            ],
          ),
        ),
        if (_loading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (_error != null)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            ),
          )
        else if ((_shiftMode ? _rekapShift : _rekap) == null)
          const Expanded(
            child: Center(child: Text('Pilih akun kas terlebih dahulu.')),
          )
        else if (_shiftMode)
          Expanded(child: _buildShift(_rekapShift!))
        else
          Expanded(child: _buildRekap(_rekap!)),
      ],
    );
  }

  Widget _buildRekap(BukuKasRekap rekap) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _TotalTile(
                  label: 'Saldo awal',
                  value: formatRupiah(rekap.saldoAwal),
                ),
              ),
              Expanded(
                child: _TotalTile(
                  label: 'Masuk',
                  value: formatRupiah(rekap.totalDebit),
                ),
              ),
              Expanded(
                child: _TotalTile(
                  label: 'Keluar',
                  value: formatRupiah(rekap.totalKredit),
                ),
              ),
              Expanded(
                child: _TotalTile(
                  label: 'Saldo akhir',
                  value: formatRupiah(rekap.saldoAkhir),
                  bold: true,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 20),
        Expanded(
          child: rekap.baris.isEmpty
              ? const Center(child: Text('Tidak ada mutasi pada rentang ini.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: rekap.baris.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, i) {
                    final b = rekap.baris[i];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    b.isTanggalKasFallback
                                        ? '${b.tanggal} (tanggal jurnal, data lama)'
                                        : '${b.tanggal} · ${b.nomorJurnal}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  formatRupiah(b.saldo),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.brandBlue,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tanggal Jurnal: ${b.tanggalJurnal}'
                              '${b.shiftId == null ? '' : ' · Shift ${b.shiftId}'}'
                              '${b.namaPetugas == null ? '' : ' · ${b.namaPetugas}'}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            if (b.nomorBuktiSumber != null)
                              Text(
                                'Bukti sumber: ${b.nomorBuktiSumber}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            const SizedBox(height: 4),
                            Text(
                              b.keterangan ?? b.tipeSumber ?? '-',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: <Widget>[
                                Text(
                                  b.debit > 0
                                      ? 'Masuk ${formatRupiah(b.debit)}'
                                      : '',
                                  style: const TextStyle(
                                    color: AppTheme.submitTeal,
                                    fontSize: 12.5,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  b.kredit > 0
                                      ? 'Keluar ${formatRupiah(b.kredit)}'
                                      : '',
                                  style: const TextStyle(
                                    color: AppTheme.dangerRed,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildShift(BukuKasShiftRekap rekap) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _TotalTile(
                  label: 'Masuk',
                  value: formatRupiah(rekap.totalMasuk),
                ),
              ),
              Expanded(
                child: _TotalTile(
                  label: 'Keluar',
                  value: formatRupiah(rekap.totalKeluar),
                ),
              ),
              Expanded(
                child: _TotalTile(
                  label: 'Saldo akhir',
                  value: formatRupiah(rekap.saldoAkhir),
                  bold: true,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 20),
        Expanded(
          child: rekap.baris.isEmpty
              ? const Center(child: Text('Tidak ada shift pada rentang ini.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: rekap.baris.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, i) {
                    final b = rekap.baris[i];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    b.isLuarShift
                                        ? 'LUAR SHIFT'
                                        : '${b.nomorShift} · ${b.namaPetugas ?? '-'}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  formatRupiah(b.saldoAkhir),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.brandBlue,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Awal ${formatRupiah(b.saldoAwal)} · '
                              'Masuk ${formatRupiah(b.totalMasuk)} · '
                              'Keluar ${formatRupiah(b.totalKeluar)}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            Text(
                              'Kas fisik ${b.kasFisik == null ? '-' : formatRupiah(b.kasFisik!)}'
                              ' · Selisih ${b.selisihKas == null ? '-' : formatRupiah(b.selisihKas!)}'
                              ' · Penutup ${b.namaPenutup ?? '-'}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({
    required this.label,
    required this.value,
    this.bold = false,
  });

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
