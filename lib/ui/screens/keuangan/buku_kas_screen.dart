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
import 'keuangan_widgets.dart';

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
    final rekap = _shiftMode ? _rekapShift : _rekap;
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        key: const ValueKey('buku-kas-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: <Widget>[
          SliverPadding(
            padding: keuanganPadding,
            sliver: SliverToBoxAdapter(child: _filterPanel()),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text(
                      'Menyusun buku kas...',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            )
          else if (_error != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverToBoxAdapter(
                child: StatusKeuangan(
                  pesan: _error!,
                  galat: true,
                  onRetry: _akunKasId == null ? _init : _load,
                ),
              ),
            )
          else if (rekap == null)
            const SliverPadding(
              padding: keuanganPadding,
              sliver: SliverToBoxAdapter(
                child: StatusKeuangan(
                  pesan: 'Pilih akun kas terlebih dahulu untuk menampilkan '
                      'mutasi.',
                ),
              ),
            )
          else if (_shiftMode)
            ..._sliverShift(_rekapShift!)
          else
            ..._sliverRekap(_rekap!),
        ],
      ),
    );
  }

  Widget _filterPanel() => PanelKeuangan(
        judul: 'Filter buku kas',
        children: <Widget>[
          DropdownButtonFormField<String>(
            initialValue: _akunKasId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Akun kas'),
            items: _akunKas
                .map(
                  (a) => DropdownMenuItem<String>(
                    value: a.id,
                    child: Text(
                      '${a.nama} · ${a.akunKode ?? '-'}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(growable: false),
            onChanged: (v) {
              setState(() => _akunKasId = v);
              _load();
            },
          ),
          const SizedBox(height: 8),
          PasanganKolomKeuangan(
            kiri: TextField(
              controller: _awalC,
              decoration: const InputDecoration(
                labelText: 'Dari (YYYY-MM-DD)',
              ),
            ),
            kanan: TextField(
              controller: _akhirC,
              decoration: const InputDecoration(
                labelText: 'Sampai (YYYY-MM-DD)',
              ),
            ),
          ),
          const SizedBox(height: 8),
          PasanganKolomKeuangan(
            kiri: OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Tampilkan'),
            ),
            kanan: FilledButton.icon(
              onPressed: _loading ||
                      _error != null ||
                      (_shiftMode ? _rekapShift : _rekap) == null
                  ? null
                  : _export,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Ekspor CSV'),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              ChoiceChip(
                label: const Text('Buku Kas'),
                selected: !_shiftMode,
                onSelected: (_) => setState(() => _shiftMode = false),
              ),
              ChoiceChip(
                label: const Text('Serah Terima Shift'),
                selected: _shiftMode,
                onSelected: (_) => setState(() => _shiftMode = true),
              ),
            ],
          ),
        ],
      );

  List<Widget> _sliverRekap(BukuKasRekap rekap) {
    return <Widget>[
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        sliver: SliverToBoxAdapter(
          child: PanelKeuangan(
            judul: 'Ringkasan ${rekap.akunKas.nama}',
            children: <Widget>[
              BarisNilaiKeuangan(
                label: 'Saldo awal',
                nilai: formatRupiah(rekap.saldoAwal),
              ),
              BarisNilaiKeuangan(
                label: 'Masuk',
                nilai: formatRupiah(rekap.totalDebit),
              ),
              BarisNilaiKeuangan(
                label: 'Keluar',
                nilai: formatRupiah(rekap.totalKredit),
              ),
              const Divider(height: 12),
              BarisNilaiKeuangan(
                label: 'Saldo akhir',
                nilai: formatRupiah(rekap.saldoAkhir),
                utama: true,
              ),
            ],
          ),
        ),
      ),
      if (rekap.baris.isEmpty)
        const SliverPadding(
          padding: keuanganPadding,
          sliver: SliverToBoxAdapter(
            child: StatusKeuangan(
              pesan: 'Tidak ada mutasi pada rentang ini.',
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          sliver: SliverList.separated(
            itemCount: rekap.baris.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _kartuMutasi(rekap.baris[i]),
          ),
        ),
    ];
  }

  Widget _kartuMutasi(BukuKasBaris b) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    b.isTanggalKasFallback
                        ? '${b.tanggal} (tanggal jurnal)'
                        : '${b.tanggal} · ${b.nomorJurnal}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    formatRupiah(b.saldo),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppTheme.brandBlueDark,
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
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (b.nomorBuktiSumber != null)
                Text(
                  'Bukti sumber: ${b.nomorBuktiSumber}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                b.keterangan ?? b.tipeSumber ?? '-',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: <Widget>[
                  if (b.debit > 0)
                    Text(
                      'Masuk ${formatRupiah(b.debit)}',
                      style: const TextStyle(
                        color: AppTheme.submitTeal,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (b.kredit > 0)
                    Text(
                      'Keluar ${formatRupiah(b.kredit)}',
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );

  List<Widget> _sliverShift(BukuKasShiftRekap rekap) {
    return <Widget>[
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        sliver: SliverToBoxAdapter(
          child: PanelKeuangan(
            judul: 'Serah terima shift',
            children: <Widget>[
              BarisNilaiKeuangan(
                label: 'Masuk',
                nilai: formatRupiah(rekap.totalMasuk),
              ),
              BarisNilaiKeuangan(
                label: 'Keluar',
                nilai: formatRupiah(rekap.totalKeluar),
              ),
              const Divider(height: 12),
              BarisNilaiKeuangan(
                label: 'Saldo akhir',
                nilai: formatRupiah(rekap.saldoAkhir),
                utama: true,
              ),
            ],
          ),
        ),
      ),
      if (rekap.baris.isEmpty)
        const SliverPadding(
          padding: keuanganPadding,
          sliver: SliverToBoxAdapter(
            child: StatusKeuangan(pesan: 'Tidak ada shift pada rentang ini.'),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          sliver: SliverList.separated(
            itemCount: rekap.baris.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _kartuShift(rekap.baris[i]),
          ),
        ),
    ];
  }

  Widget _kartuShift(BukuKasShiftBaris b) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    b.isLuarShift
                        ? 'LUAR SHIFT'
                        : '${b.nomorShift} · ${b.namaPetugas ?? '-'}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    formatRupiah(b.saldoAkhir),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppTheme.brandBlueDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Awal ${formatRupiah(b.saldoAwal)} · '
                'Masuk ${formatRupiah(b.totalMasuk)} · '
                'Keluar ${formatRupiah(b.totalKeluar)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                'Kas fisik ${b.kasFisik == null ? '-' : formatRupiah(b.kasFisik!)}'
                ' · Selisih ${b.selisihKas == null ? '-' : formatRupiah(b.selisihKas!)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                'Penutup ${b.namaPenutup ?? '-'}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
}
