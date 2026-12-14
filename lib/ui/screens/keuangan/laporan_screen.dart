import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/laporan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/models/laporan.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/laporan_csv.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../services/register_npp_export_service.dart';
import '../../widgets/farmasi_badges.dart';

/// Layar Laporan Fase 5: Laba Rugi (akrual), Arus Kas (basis kas), dan
/// Neraca (posisi), dengan drilldown ke jurnal sumber, ekspor CSV, label
/// Parsial, dan diagnostik subledger. RBAC: hanya APJ dan Apoteker
/// Pendamping yang dapat melihat dan mengekspor (brief Bagian 10).
class LaporanScreen extends StatefulWidget {
  const LaporanScreen({
    super.key,
    required this.laporanRepository,
    this.penggunaRepository,
    this.csvExporter,
    this.clock,
  });

  final LaporanRepository laporanRepository;
  final PenggunaRepository? penggunaRepository;
  final RegisterNppExporter? csvExporter;
  final DateTime Function()? clock;

  @override
  State<LaporanScreen> createState() => _LaporanScreenState();
}

class _LaporanScreenState extends State<LaporanScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final TextEditingController _tanggalAwalC;
  late final TextEditingController _tanggalAkhirC;
  late final TextEditingController _tanggalNeracaC;

  bool _loading = true;
  String? _error;
  String? _aktorId;
  LabelLaporan? _label;
  LaporanLabaRugi? _labaRugi;
  LaporanArusKas? _arusKas;
  LaporanNeraca? _neraca;
  DiagnostikSubledger? _diagnostik;

  // Arus kas: 0 = tunai, 1 = non-tunai, 2 = total.
  int _kasView = 2;

  /// Ambang materialitas dari pengaturan (persen), dimuat bersama laporan.
  int _ambangPersen = 2;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  RegisterNppExporter get _exporter =>
      widget.csvExporter ?? MethodChannelRegisterNppExporter();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    final now = _now();
    String two(int n) => n.toString().padLeft(2, '0');
    _tanggalAwalC = TextEditingController(
      text: '${now.year}-${two(now.month)}-01',
    );
    _tanggalAkhirC = TextEditingController(
      text: '${now.year}-${two(now.month)}-${two(_jumlahHari(now))}',
    );
    _tanggalNeracaC = TextEditingController(
      text: '${now.year}-${two(now.month)}-${two(now.day)}',
    );
    _muat();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _tanggalAwalC.dispose();
    _tanggalAkhirC.dispose();
    _tanggalNeracaC.dispose();
    super.dispose();
  }

  int _jumlahHari(DateTime dt) {
    final nextMonth = dt.month == 12
        ? DateTime(dt.year + 1, 1, 1)
        : DateTime(dt.year, dt.month + 1, 1);
    return nextMonth.difference(DateTime(dt.year, dt.month, 1)).inDays;
  }

  Future<void> _muat() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final penggunaRepo = widget.penggunaRepository;
      final apoteker = penggunaRepo == null
          ? const <Pengguna>[]
          : (await penggunaRepo.listPengguna(hanyaAktif: true))
              .where((u) => u.peran.isApoteker)
              .toList(growable: false);
      // RBAC baca laporan (kriteria 21) ditekan di lapisan data: repository
      // menolak bila pemanggil bukan APJ/Apoteker Pendamping.
      if (mounted) {
        setState(() {
          _aktorId ??= apoteker.isEmpty ? null : apoteker.first.id;
        });
      }
      final aktorId = _aktorId;
      final awal = _tanggalAwalC.text.trim();
      final akhir = _tanggalAkhirC.text.trim();
      final tanggalNeraca = _tanggalNeracaC.text.trim();
      final labaRugi = await widget.laporanRepository.labaRugi(
        tanggalAwal: awal,
        tanggalAkhir: akhir,
        aktorId: aktorId,
      );
      final arusKas = await widget.laporanRepository.arusKas(
        tanggalAwal: awal,
        tanggalAkhir: akhir,
        aktorId: aktorId,
      );
      final neraca = await widget.laporanRepository.neraca(
        tanggal: tanggalNeraca,
        aktorId: aktorId,
      );
      final ambang =
          await widget.laporanRepository.bacaAmbangMaterialitasPersen();
      final diagnostik = await widget.laporanRepository.diagnostikSubledger(
        tanggal: tanggalNeraca,
        ambangPersen: ambang,
        aktorId: aktorId,
      );
      final label = await widget.laporanRepository.labelLaporan(
        tanggalAkhir: akhir,
        ambangPersen: ambang,
        aktorId: aktorId,
      );
      if (!mounted) return;
      setState(() {
        _labaRugi = labaRugi;
        _arusKas = arusKas;
        _neraca = neraca;
        _diagnostik = diagnostik;
        _label = label;
        _ambangPersen = ambang;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat laporan: $e';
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

  Future<void> _ekspor(String fileName, String csv) async {
    if (_aktorId == null) {
      _showSnack('Pilih pengguna apoteker terlebih dahulu.');
      return;
    }
    if (_label?.parsial ?? false) {
      _showSnack(
        'Laporan berlabel Parsial: ${_label!.alasan.join('; ')}. '
        'Ekspor tetap bisa dilakukan sebagai draf, bukan laporan final.',
      );
    }
    try {
      final saved = await _exporter.saveCsv(fileName: fileName, csv: csv);
      _showSnack(saved == null ? 'Ekspor dibatalkan.' : 'CSV tersimpan: $saved');
    } catch (e) {
      _showSnack('Gagal mengekspor CSV: $e');
    }
  }

  Future<void> _drilldown(BarisLabaRugi baris) async {
    final barisJurnal = await widget.laporanRepository.drilldownJurnal(
      akunKode: baris.akunKode,
      tanggalAwal: _tanggalAwalC.text.trim(),
      tanggalAkhir: _tanggalAkhirC.text.trim(),
      aktorId: _aktorId,
    );
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Text('${baris.label} - ${formatRupiah(baris.nilai)}',
                style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (barisJurnal.isEmpty)
              const Text('Belum ada jurnal pada rentang ini.')
            else
              for (final j in barisJurnal)
                ListTile(
                  dense: true,
                  title: Text(
                    '${j.tanggal} ${j.nomorJurnal} - ${j.tipeSumber}',
                  ),
                  subtitle: Text(
                    '${j.kodeAkun} ${j.namaAkun}'
                    '${j.memo == null ? '' : ' | ${j.memo}'}'
                    '${j.noBukti == null ? '' : ' | Bukti: ${j.noBukti}'}',
                  ),
                  trailing: Text(
                    j.debit > 0
                        ? 'D ${formatRupiah(j.debit)}'
                        : 'K ${formatRupiah(j.kredit)}',
                  ),
                ),
          ],
        ),
      ),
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
    final label = _label;
    final parsial = label?.parsial ?? false;

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _tanggalAwalC,
                      decoration: const InputDecoration(
                        labelText: 'Dari (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _tanggalAkhirC,
                      decoration: const InputDecoration(
                        labelText: 'Sampai (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Muat laporan',
                    onPressed: _muat,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Icon(
                    parsial ? Icons.info_outline : Icons.verified_outlined,
                    size: 18,
                    color: parsial
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      parsial
                          ? 'Parsial: ${label!.alasan.join('; ')}'
                          : 'Final: semua data lengkap dan dalam ambang '
                              'materialitas ($_ambangPersen%)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        TabBar(
          controller: _tabController,
          tabs: const <Tab>[
            Tab(text: 'Laba Rugi'),
            Tab(text: 'Arus Kas'),
            Tab(text: 'Neraca'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: <Widget>[
              _buildLabaRugiTab(),
              _buildArusKasTab(),
              _buildNeracaTab(),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Laba Rugi
  // ---------------------------------------------------------------------------

  Widget _buildLabaRugiTab() {
    final laporan = _labaRugi;
    if (laporan == null || laporan.baris.isEmpty) {
      return const _KosongPesan(
        pesan:
            'Belum ada jurnal pada rentang ini. Isi saldo awal atau catat '
            'transaksi terlebih dahulu.',
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: () => _ekspor(
                'laba_rugi_${laporan.tanggalAwal}_${laporan.tanggalAkhir}.csv',
                buildLabaRugiCsv(laporan),
              ),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Ekspor CSV'),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: laporan.baris.length,
            itemBuilder: (ctx, i) {
              final b = laporan.baris[i];
              return ListTile(
                dense: true,
                title: Text(
                  b.label,
                  style: b.penanda
                      ? const TextStyle(fontWeight: FontWeight.w700)
                      : null,
                ),
                trailing: Text(
                  formatRupiah(b.nilai),
                  style: b.penanda
                      ? const TextStyle(fontWeight: FontWeight.w700)
                      : null,
                ),
                onTap: b.akunKode.isEmpty ? null : () => _drilldown(b),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Arus Kas
  // ---------------------------------------------------------------------------

  Widget _buildArusKasTab() {
    final laporan = _arusKas;
    if (laporan == null) {
      return const _KosongPesan(
        pesan: 'Belum ada arus kas pada rentang ini.',
      );
    }
    final tampilkanKas = _kasView != 1;
    final tampilkanBank = _kasView != 0;
    final saldoAwal = (tampilkanKas ? laporan.saldoAwalKas : 0) +
        (tampilkanBank ? laporan.saldoAwalBank : 0);
    final saldoAkhir = (tampilkanKas ? laporan.saldoAkhirKas : 0) +
        (tampilkanBank ? laporan.saldoAkhirBank : 0);
    final barisTampil = laporan.baris
        .map(
          (b) => BarisArusKas(
            kategori: b.kategori,
            masuk: b.masuk,
            kas: tampilkanKas ? b.kas : 0,
            bank: tampilkanBank ? b.bank : 0,
          ),
        )
        .where((b) => b.total != 0)
        .toList(growable: false);

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              SegmentedButton<int>(
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(value: 0, label: Text('Tunai')),
                  ButtonSegment<int>(value: 1, label: Text('Non-tunai')),
                  ButtonSegment<int>(value: 2, label: Text('Total')),
                ],
                selected: {_kasView},
                onSelectionChanged: (v) =>
                    setState(() => _kasView = v.first),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => _ekspor(
                  'arus_kas_${laporan.tanggalAwal}_${laporan.tanggalAkhir}.csv',
                  buildArusKasCsv(laporan),
                ),
                icon: const Icon(Icons.download, size: 18),
                label: const Text('Ekspor CSV'),
              ),
            ],
          ),
        ),
        if (tampilkanBank && laporan.setoranBankDitahan > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: InfoBannerBox(
              isWarning: true,
              text: 'Menunggu rekonsiliasi. Setoran konsinyasi '
                  '${formatRupiah(laporan.setoranBankDitahan)} masih ditahan '
                  'di luar pengeluaran dan saldo bank periode ini.',
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _KartuNilai(
                  label: 'Saldo awal',
                  nilai: formatRupiah(saldoAwal),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KartuNilai(
                  label: 'Saldo akhir',
                  nilai: formatRupiah(saldoAkhir),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: barisTampil.isEmpty
              ? const _KosongPesan(
                  pesan:
                      'Belum ada arus kas pada rentang ini. Arus kas terbentuk '
                      'dari jurnal yang menyentuh kas atau bank.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: barisTampil.length,
                  itemBuilder: (ctx, i) {
                    final b = barisTampil[i];
                    final nama = switch (b.kategori) {
                      'operasi' => 'Operasi',
                      'investasi' => 'Investasi',
                      _ => 'Pendanaan',
                    };
                    return ListTile(
                      dense: true,
                      title: Text(
                        '${b.masuk ? 'Arus masuk' : 'Arus keluar'} $nama',
                      ),
                      trailing: Text(
                        '${b.masuk ? '+' : '-'}${formatRupiah(b.total)}',
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Neraca
  // ---------------------------------------------------------------------------

  Widget _buildNeracaTab() {
    final laporan = _neraca;
    final diag = _diagnostik;
    if (laporan == null) {
      return const _KosongPesan(pesan: 'Neraca belum tersedia.');
    }
    final seimbang = laporan.selisih == 0;

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _tanggalNeracaC,
                  decoration: const InputDecoration(
                    labelText: 'Posisi per tanggal (YYYY-MM-DD)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Muat neraca',
                onPressed: _muat,
                icon: const Icon(Icons.refresh),
              ),
              OutlinedButton.icon(
                onPressed: () => _ekspor(
                  'neraca_${laporan.tanggal}.csv',
                  buildNeracaCsv(laporan),
                ),
                icon: const Icon(Icons.download, size: 18),
                label: const Text('Ekspor CSV'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              _BagianNeraca(
                judul: 'Aset',
                baris: laporan.aset,
                total: laporan.totalAset,
              ),
              _BagianNeraca(
                judul: 'Kewajiban',
                baris: laporan.kewajiban,
                total: laporan.totalKewajiban,
              ),
              _BagianNeraca(
                judul: 'Ekuitas',
                baris: laporan.ekuitas,
                total: laporan.totalEkuitas,
              ),
              Card(
                color: seimbang
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    seimbang
                        ? 'Seimbang: aset = kewajiban + ekuitas'
                        : 'Selisih neraca: ${formatRupiah(laporan.selisih)}. '
                            'Ada jurnal tidak seimbang atau data rusak; '
                            'ekspor final diblokir.',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (diag != null) ...<Widget>[
                const SizedBox(height: 8),
                Text('Diagnostik subledger',
                    style: Theme.of(context).textTheme.titleSmall),
                Text(
                  diag.perluRekonsiliasi
                      ? 'Perlu rekonsiliasi subledger (selisih di atas ambang '
                          'materialitas ${formatRupiah(diag.ambangMaterialitas)})'
                      : 'Semua selisih dalam ambang materialitas '
                          '(${formatRupiah(diag.ambangMaterialitas)})',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                for (final b in diag.baris)
                  ListTile(
                    dense: true,
                    title: Text(b.nama),
                    subtitle: Text(
                      'Jurnal ${formatRupiah(b.nilaiJurnal)} vs subledger '
                      '${formatRupiah(b.nilaiSubledger)} | selisih '
                      '${formatRupiah(b.selisih)}',
                    ),
                    trailing: Icon(
                      b.dalamAmbang ? Icons.check_circle : Icons.warning,
                      size: 18,
                      color: b.dalamAmbang
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (diag.batchTanpaBiaya.jumlahBatch > 0)
                  ListTile(
                    dense: true,
                    title: Text(
                      'HPP belum tersedia: ${diag.batchTanpaBiaya.jumlahBatch} '
                      'batch, qty ${diag.batchTanpaBiaya.totalQty}',
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _KartuNilai extends StatelessWidget {
  const _KartuNilai({required this.label, required this.nilai});

  final String label;
  final String nilai;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            Text(nilai, style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
      ),
    );
  }
}

class _BagianNeraca extends StatelessWidget {
  const _BagianNeraca({
    required this.judul,
    required this.baris,
    required this.total,
  });

  final String judul;
  final List<BarisNeraca> baris;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(judul, style: Theme.of(context).textTheme.titleSmall),
        if (baris.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Text('Belum ada saldo.'),
          )
        else
          for (final b in baris)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: <Widget>[
                  Expanded(child: Text('${b.kode} - ${b.nama}')),
                  Text(formatRupiah(b.saldo)),
                ],
              ),
            ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Total $judul',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                formatRupiah(total),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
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
