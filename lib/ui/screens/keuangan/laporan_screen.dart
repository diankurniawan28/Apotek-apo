import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/laporan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/models/laporan.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/laporan_csv.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../services/register_npp_export_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'keuangan_widgets.dart';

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
    _tabController = TabController(length: 3, vsync: this)
      ..addListener(() {
        if (!_tabController.indexIsChanging) setState(() {});
      });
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
    final laporan = _labaRugi;
    if (laporan == null) return;
    final awal = laporan.tanggalAwal;
    final akhir = laporan.tanggalAkhir;
    final future = widget.laporanRepository.drilldownJurnal(
      akunKode: baris.akunKode,
      tanggalAwal: awal,
      tanggalAkhir: akhir,
      aktorId: _aktorId,
    );
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
            maxWidth: 640,
          ),
          child: FutureBuilder<List<BarisDrilldownJurnal>>(
            future: future,
            builder: (ctx, snapshot) {
              final rows = snapshot.data;
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: <Widget>[
                  Text(
                    '${baris.label} - ${formatRupiah(baris.nilai)}',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'Akun ${baris.akunKode} · $awal s.d. $akhir',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  if (snapshot.hasError)
                    StatusKeuangan(
                      pesan: 'Drilldown gagal dimuat: ${snapshot.error}',
                      galat: true,
                    )
                  else if (rows == null)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('Belum ada jurnal pada rentang ini.'),
                    )
                  else
                    for (final j in rows)
                      PanelKeuangan(
                        children: <Widget>[
                          Text(
                            '${j.tanggal} ${j.nomorJurnal}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${j.tipeSumber} · ${j.kodeAkun} ${j.namaAkun}',
                            style:
                                const TextStyle(color: AppTheme.textSecondary),
                          ),
                          if (j.memo != null)
                            Text(
                              j.memo!,
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          if (j.noBukti != null)
                            Text(
                              'Bukti: ${j.noBukti}',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              j.debit > 0
                                  ? 'Debit ${formatRupiah(j.debit)}'
                                  : 'Kredit ${formatRupiah(j.kredit)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.brandBlueDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              'Menyusun laporan dari jurnal...',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return SingleChildScrollView(
        padding: keuanganPadding,
        child: StatusKeuangan(pesan: _error!, galat: true, onRetry: _muat),
      );
    }
    final label = _label;
    final parsial = label?.parsial ?? false;

    return ListView(
      key: const ValueKey('laporan-scroll'),
      padding: keuanganPadding,
      children: <Widget>[
        _periodeCard(),
        const SizedBox(height: 8),
        PanelKeuangan(
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  parsial ? Icons.info_outline : Icons.verified_outlined,
                  size: 20,
                  color: parsial ? AppTheme.warningText : AppTheme.submitTeal,
                ),
                const SizedBox(width: 8),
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
        const SizedBox(height: 12),
        TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: AppTheme.brandBlueDark,
          unselectedLabelColor: AppTheme.textSecondary,
          indicatorColor: AppTheme.brandBlue,
          tabs: const <Tab>[
            Tab(text: 'Laba Rugi'),
            Tab(text: 'Arus Kas'),
            Tab(text: 'Neraca'),
          ],
        ),
        const SizedBox(height: 12),
        switch (_tabController.index) {
          0 => _labaRugiContent(),
          1 => _arusKasContent(),
          _ => _neracaContent(),
        },
      ],
    );
  }

  Widget _periodeCard() {
    return PanelKeuangan(
      judul: 'Periode',
      children: <Widget>[
        LayoutBuilder(
          builder: (context, c) {
            final dari = TextField(
              controller: _tanggalAwalC,
              decoration: const InputDecoration(
                labelText: 'Dari (YYYY-MM-DD)',
                isDense: true,
              ),
            );
            final sampai = TextField(
              controller: _tanggalAkhirC,
              decoration: const InputDecoration(
                labelText: 'Sampai (YYYY-MM-DD)',
                isDense: true,
              ),
            );
            if (c.maxWidth < 400) {
              return Column(
                children: <Widget>[dari, const SizedBox(height: 8), sampai],
              );
            }
            return Row(
              children: <Widget>[
                Expanded(child: dari),
                const SizedBox(width: 8),
                Expanded(child: sampai),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _muat,
            icon: const Icon(Icons.refresh),
            label: const Text('Muat laporan'),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Laba Rugi
  // ---------------------------------------------------------------------------

  Widget _labaRugiContent() {
    final laporan = _labaRugi;
    if (laporan == null || laporan.baris.isEmpty) {
      return const StatusKeuangan(
        pesan: 'Belum ada jurnal pada rentang ini. Isi saldo awal atau catat '
            'transaksi terlebih dahulu.',
      );
    }
    final labaBersih = laporan.labaBersih;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        PanelKeuangan(
          children: <Widget>[
            const Text(
              'Laba bersih periode',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            Text(
              formatRupiah(labaBersih),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppTheme.brandBlueDark,
                  ),
            ),
            const SizedBox(height: 10),
            _tombolEkspor(
              onPressed: () => _ekspor(
                'laba_rugi_${laporan.tanggalAwal}_${laporan.tanggalAkhir}.csv',
                buildLabaRugiCsv(laporan),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        PanelKeuangan(
          judul: 'Rincian',
          children: <Widget>[
            for (final b in laporan.baris)
              BarisNilaiKeuangan(
                label: b.label,
                nilai: formatRupiah(b.nilai),
                utama: b.penanda,
                onTap: b.akunKode.isEmpty ? null : () => _drilldown(b),
              ),
            if (laporan.baris.any((b) => b.akunKode.isNotEmpty))
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Ketuk baris untuk melihat jurnal sumber.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tombolEkspor({required VoidCallback onPressed}) => SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('Ekspor CSV'),
        ),
      );

  // ---------------------------------------------------------------------------
  // Arus Kas
  // ---------------------------------------------------------------------------

  Widget _arusKasContent() {
    final laporan = _arusKas;
    if (laporan == null) {
      return const StatusKeuangan(pesan: 'Belum ada arus kas pada rentang ini.');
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
    final namaKategori = <String, String>{
      'operasi': 'Operasi',
      'investasi': 'Investasi',
      'pendanaan': 'Pendanaan',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        PanelKeuangan(
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: <Widget>[
                for (final (value, label) in const <(int, String)>[
                  (0, 'Tunai'),
                  (1, 'Non-tunai'),
                  (2, 'Total'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _kasView == value,
                    onSelected: (_) => setState(() => _kasView = value),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            PasanganKolomKeuangan(
              kiri: _KartuSaldo(
                label: 'Saldo awal',
                nilai: formatRupiah(saldoAwal),
              ),
              kanan: _KartuSaldo(
                label: 'Saldo akhir',
                nilai: formatRupiah(saldoAkhir),
                utama: true,
              ),
            ),
            const SizedBox(height: 10),
            _tombolEkspor(
              onPressed: () => _ekspor(
                'arus_kas_${laporan.tanggalAwal}_${laporan.tanggalAkhir}.csv',
                buildArusKasCsv(laporan),
              ),
            ),
          ],
        ),
        if (tampilkanBank && laporan.setoranBankDitahan > 0) ...[
          const SizedBox(height: 8),
          InfoBannerBox(
            isWarning: true,
            text: 'Menunggu rekonsiliasi. Setoran konsinyasi '
                '${formatRupiah(laporan.setoranBankDitahan)} masih ditahan '
                'di luar pengeluaran dan saldo bank periode ini.',
          ),
        ],
        const SizedBox(height: 8),
        if (barisTampil.isEmpty)
          const StatusKeuangan(
            pesan: 'Belum ada arus kas pada rentang ini. Arus kas terbentuk '
                'dari jurnal yang menyentuh kas atau bank.',
          )
        else
          PanelKeuangan(
            judul: 'Arus per kategori',
            children: <Widget>[
              for (final b in barisTampil)
                BarisNilaiKeuangan(
                  label: '${b.masuk ? 'Arus masuk' : 'Arus keluar'} '
                      '${namaKategori[b.kategori] ?? b.kategori}',
                  nilai: '${b.masuk ? '+' : '-'}${formatRupiah(b.total)}',
                ),
            ],
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Neraca
  // ---------------------------------------------------------------------------

  Widget _neracaContent() {
    final laporan = _neraca;
    final diag = _diagnostik;
    if (laporan == null) {
      return const StatusKeuangan(pesan: 'Neraca belum tersedia.');
    }
    final seimbang = laporan.selisih == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        PanelKeuangan(
          children: <Widget>[
            TextField(
              controller: _tanggalNeracaC,
              decoration: const InputDecoration(
                labelText: 'Posisi per tanggal (YYYY-MM-DD)',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            PasanganKolomKeuangan(
              kiri: OutlinedButton.icon(
                onPressed: _muat,
                icon: const Icon(Icons.refresh),
                label: const Text('Muat neraca'),
              ),
              kanan: _tombolEkspor(
                onPressed: () => _ekspor(
                  'neraca_${laporan.tanggal}.csv',
                  buildNeracaCsv(laporan),
                ),
              ),
            ),
            const SizedBox(height: 10),
            _RingkasanSeimbang(
              seimbang: seimbang,
              selisih: laporan.selisih,
              totalAset: laporan.totalAset,
            ),
          ],
        ),
        const SizedBox(height: 8),
        _BagianNeraca(
          judul: 'Aset',
          baris: laporan.aset,
          total: laporan.totalAset,
        ),
        const SizedBox(height: 8),
        _BagianNeraca(
          judul: 'Kewajiban',
          baris: laporan.kewajiban,
          total: laporan.totalKewajiban,
        ),
        const SizedBox(height: 8),
        _BagianNeraca(
          judul: 'Ekuitas',
          baris: laporan.ekuitas,
          total: laporan.totalEkuitas,
        ),
        if (diag != null) ...[
          const SizedBox(height: 8),
          PanelKeuangan(
            judul: 'Diagnostik subledger',
            children: <Widget>[
              Text(
                diag.perluRekonsiliasi
                    ? 'Perlu rekonsiliasi subledger (selisih di atas ambang '
                        'materialitas ${formatRupiah(diag.ambangMaterialitas)})'
                    : 'Semua selisih dalam ambang materialitas '
                        '(${formatRupiah(diag.ambangMaterialitas)})',
                style: TextStyle(
                  color: diag.perluRekonsiliasi
                      ? AppTheme.dangerRed
                      : AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              for (final b in diag.baris)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        b.dalamAmbang ? Icons.check_circle : Icons.warning,
                        size: 18,
                        color: b.dalamAmbang
                            ? AppTheme.submitTeal
                            : AppTheme.dangerRed,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(b.nama),
                            Text(
                              'Jurnal ${formatRupiah(b.nilaiJurnal)} vs '
                              'subledger ${formatRupiah(b.nilaiSubledger)} | '
                              'selisih ${formatRupiah(b.selisih)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (diag.batchTanpaBiaya.jumlahBatch > 0)
                Text(
                  'HPP belum tersedia: ${diag.batchTanpaBiaya.jumlahBatch} '
                  'batch, qty ${diag.batchTanpaBiaya.totalQty}',
                  style: const TextStyle(color: AppTheme.warningText),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _KartuSaldo extends StatelessWidget {
  const _KartuSaldo({
    required this.label,
    required this.nilai,
    this.utama = false,
  });

  final String label;
  final String nilai;
  final bool utama;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: utama ? AppTheme.infoBg : AppTheme.fieldFill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(
            nilai,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: utama ? AppTheme.infoText : AppTheme.textPrimary,
                ),
          ),
        ],
      ),
    );
  }
}

class _RingkasanSeimbang extends StatelessWidget {
  const _RingkasanSeimbang({
    required this.seimbang,
    required this.selisih,
    required this.totalAset,
  });

  final bool seimbang;
  final int selisih;
  final int totalAset;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: seimbang ? AppTheme.infoBg : AppTheme.warningBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: seimbang ? AppTheme.borderSubtle : AppTheme.warningBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                seimbang ? Icons.balance : Icons.warning_amber_rounded,
                size: 18,
                color: seimbang ? AppTheme.infoText : AppTheme.warningText,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  seimbang ? 'Neraca seimbang' : 'Selisih neraca',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: seimbang ? AppTheme.infoText : AppTheme.warningText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            seimbang
                ? 'Total aset ${formatRupiah(totalAset)} = kewajiban + ekuitas.'
                : '${formatRupiah(selisih)}. Ada jurnal tidak seimbang atau '
                    'data rusak; ekspor final diblokir.',
            style: TextStyle(
              color: seimbang ? AppTheme.infoText : AppTheme.warningText,
            ),
          ),
        ],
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
    return PanelKeuangan(
      judul: judul,
      children: <Widget>[
        if (baris.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Text(
              'Belum ada saldo.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          )
        else
          for (final b in baris)
            BarisNilaiKeuangan(
              label: '${b.kode} - ${b.nama}',
              nilai: formatRupiah(b.saldo),
            ),
        const Divider(height: 16),
        BarisNilaiKeuangan(
          label: 'Total $judul',
          nilai: formatRupiah(total),
          utama: true,
        ),
      ],
    );
  }
}
