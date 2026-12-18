import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/akuntansi_repository.dart';
import '../../../data/repositories/akun_kas_repository.dart';
import '../../../data/repositories/buku_kas_repository.dart';
import '../../../data/repositories/keuangan_repository.dart';
import '../../../data/repositories/kpi_repository.dart';
import '../../../data/repositories/laporan_repository.dart';
import '../../../data/repositories/tutup_buku_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/shift_repository.dart';
import '../../../data/repositories/sync_repository.dart';
import '../../../data/repositories/transaksi_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/enums/kasir_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/keuangan.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/transaksi.dart';
import '../../../domain/utils/esc_pos_encoder.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../services/thermal_printer_service.dart';
import '../../../services/register_npp_export_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import '../sync_reconciliation_screen.dart';
import 'akun_kas_screen.dart';
import 'buku_kas_screen.dart';
import 'jurnal_manual_screen.dart';
import 'keuangan_widgets.dart';
import 'kpi_screen.dart';
import 'laporan_screen.dart';
import 'saldo_awal_screen.dart';
import 'tutup_buku_screen.dart';

class KeuanganHubScreen extends StatefulWidget {
  const KeuanganHubScreen({
    super.key,
    required this.keuanganRepository,
    required this.transaksiRepository,
    this.pengaturanRepository,
    this.shiftRepository,
    this.penggunaRepository,
    this.laporanAktif = true,
    this.akuntansiRepository,
    this.laporanRepository,
    this.kpiRepository,
    this.tutupBukuRepository,
    this.akunKasRepository,
    this.bukuKasRepository,
    this.syncRepository,
    this.thermalPrinterService,
    this.csvExporter,
    this.clock,
    this.refreshSignal,
    this.onDataMutated,
  });

  final KeuanganRepository keuanganRepository;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository? pengaturanRepository;
  final ShiftRepository? shiftRepository;
  final PenggunaRepository? penggunaRepository;
  final bool laporanAktif;
  final AkuntansiRepository? akuntansiRepository;
  final LaporanRepository? laporanRepository;
  final KpiRepository? kpiRepository;
  final TutupBukuRepository? tutupBukuRepository;
  final AkunKasRepository? akunKasRepository;
  final BukuKasRepository? bukuKasRepository;
  final SyncRepository? syncRepository;
  final ThermalPrinterService? thermalPrinterService;
  final RegisterNppExporter? csvExporter;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;

  @override
  State<KeuanganHubScreen> createState() => _KeuanganHubScreenState();
}

class _KeuanganHubScreenState extends State<KeuanganHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  bool _loading = true;
  String? _error;
  bool _hanyaBelumLunas = true;
  StatusPiutang? _statusPiutangFilter;
  String _statusPiutangValue = '';
  List<UtangPbfSummary> _utang = const <UtangPbfSummary>[];
  List<PiutangDetail> _piutang = const <PiutangDetail>[];
  List<Pengguna> _apotekerBerwenang = const <Pengguna>[];

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 9, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) setState(() {});
    });
    widget.refreshSignal?.addListener(_loadData);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant KeuanganHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_loadData);
      widget.refreshSignal?.addListener(_loadData);
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_loadData);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final utang = await widget.keuanganRepository.listUtangPbf(
        tanggalAcuan: _now(),
        hanyaBelumLunas: _hanyaBelumLunas,
      );
      final piutang = await widget.keuanganRepository.listPiutang(
        statusFilter: _statusPiutangFilter,
      );
      final penggunaRepo = widget.penggunaRepository;
      final apoteker = penggunaRepo == null
          ? const <Pengguna>[]
          : (await penggunaRepo.listPengguna(hanyaAktif: true))
              .where((u) => u.peran.isApoteker)
              .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _utang = utang;
        _piutang = piutang;
        _apotekerBerwenang = apoteker;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat buku besar keuangan: $e';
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

  String _formatWaktu(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '-';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.isUtc ? dt.toLocal() : dt;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year}';
  }

  Future<void> _openUtangDetail(UtangPbfSummary summary) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Utang ${summary.pembelian.nomorFaktur}'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: _UtangDetailView(summary: summary),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
          if (!summary.isLunas)
            OutlinedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openPotonganReturDialog(summary);
              },
              child: const Text('Potongan Retur'),
            ),
          if (!summary.isLunas)
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openPembayaranUtangDialog(summary);
              },
              child: const Text('Pembayaran'),
            ),
        ],
      ),
    );
  }

  Future<void> _openPembayaranUtangDialog(UtangPbfSummary summary) async {
    final nominalCtrl = TextEditingController();
    final referensiCtrl = TextEditingController();
    final apjCtrl = TextEditingController();
    final catatanCtrl = TextEditingController();
    var metode = MetodeBayar.tunai;
    var submitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          nominalCtrl.dispose();
          referensiCtrl.dispose();
          apjCtrl.dispose();
          catatanCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<bool>(
          canPop: !submitting,
          child: AlertDialog(
            title: Text('Pembayaran Utang ${summary.pembelian.nomorFaktur}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'Sisa utang saat ini: ${formatRupiah(summary.sisaUtang)}. '
                    'Pembayaran hanya menambah baris baru; nominal faktur tidak diubah.',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nominalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nominal cicilan (Rupiah)',
                      prefixText: 'Rp ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<MetodeBayar>(
                    initialValue: metode,
                    decoration: const InputDecoration(labelText: 'Metode'),
                    items: MetodeBayar.metodeUangMasuk
                        .map(
                          (m) => DropdownMenuItem<MetodeBayar>(
                            value: m,
                            child: Text(m.label),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: submitting
                        ? null
                        : (v) {
                            if (v == null) return;
                            setDlgState(() => metode = v);
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: referensiCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nomor referensi transfer/QRIS (opsional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: apjCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama APJ pencatat',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: catatanCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (opsional)',
                    ),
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
                onPressed: submitting
                    ? null
                    : () async {
                        setDlgState(() => submitting = true);
                        try {
                          final nominal = parseRupiahInput(
                            nominalCtrl.text,
                            fieldName: 'Nominal pembayaran',
                          );
                          final namaApj = apjCtrl.text.trim();
                          if (namaApj.isEmpty) {
                            throw const DomainValidationException(
                              'Nama APJ wajib dicatat pada pembayaran utang PBF.',
                            );
                          }
                          if (nominal > summary.sisaUtang) {
                            throw DomainValidationException(
                              'Nominal melebihi sisa utang ${formatRupiah(summary.sisaUtang)}.',
                            );
                          }
                          await widget.keuanganRepository.catatPembayaranUtangPbf(
                            pembelianId: summary.pembelian.id,
                            tanggalInput: _formatDateOnly(_now()),
                            nominal: nominal,
                            metode: metode,
                            nomorReferensi: referensiCtrl.text.trim().isEmpty
                                ? null
                                : referensiCtrl.text.trim(),
                            catatan: catatanCtrl.text.trim().isEmpty
                                ? null
                                : catatanCtrl.text.trim(),
                            namaApjManual: namaApj,
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: const Text('Simpan Pembayaran'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
      _showSnack('Pembayaran utang PBF tersimpan.');
    }
  }

  Future<void> _openPotonganReturDialog(UtangPbfSummary summary) async {
    final nominalCtrl = TextEditingController();
    final baCtrl = TextEditingController();
    final apjCtrl = TextEditingController();
    final catatanCtrl = TextEditingController();
    var submitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          nominalCtrl.dispose();
          baCtrl.dispose();
          apjCtrl.dispose();
          catatanCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<bool>(
          canPop: !submitting,
          child: AlertDialog(
            title: Text('Potongan Retur ${summary.pembelian.nomorFaktur}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Text(
                    'Potongan retur mengurangi sisa utang tanpa mengedit nominal faktur. '
                    'Nomor BA retur dan nama APJ wajib diisi.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nominalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nilai retur (Rupiah)',
                      prefixText: 'Rp ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: baCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nomor BA retur / dokumen serah terima',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: apjCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama APJ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: catatanCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (opsional)',
                    ),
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
                onPressed: submitting
                    ? null
                    : () async {
                        setDlgState(() => submitting = true);
                        try {
                          final nominal = parseRupiahInput(
                            nominalCtrl.text,
                            fieldName: 'Nilai retur',
                          );
                          if (nominal > summary.sisaUtang) {
                            throw DomainValidationException(
                              'Nilai retur melebihi sisa utang ${formatRupiah(summary.sisaUtang)}.',
                            );
                          }
                          await widget.keuanganRepository
                              .catatPotonganReturUtangPbf(
                            pembelianId: summary.pembelian.id,
                            tanggalInput: _formatDateOnly(_now()),
                            nominal: nominal,
                            nomorBaRetur: baCtrl.text.trim(),
                            namaApj: apjCtrl.text.trim(),
                            catatan: catatanCtrl.text.trim().isEmpty
                                ? null
                                : catatanCtrl.text.trim(),
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: const Text('Simpan Potongan'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
      _showSnack('Potongan retur PBF tersimpan.');
    }
  }

  Future<void> _openBuatPiutangDialog() async {
    if (widget.penggunaRepository != null && _apotekerBerwenang.isEmpty) {
      _showSnack(
        'Hanya APJ atau Apoteker Pendamping yang dapat membuat piutang baru. '
        'TTK/Kasir hanya melihat piutang dan menerima pelunasan.',
      );
      return;
    }
    List<TransaksiSummary> transaksi;
    try {
      final semua = await widget.transaksiRepository.listTransaksiSummaries(
        statusFilterIn: const <StatusTransaksi>{
          StatusTransaksi.selesai,
          StatusTransaksi.returSebagian,
        },
      );
      transaksi = semua
          .where(
            (t) =>
                t.transaksi.metodeBayar == MetodeBayar.tempo &&
                t.transaksi.sisaPiutangEfektif > 0,
          )
          .toList(growable: false);
    } catch (e) {
      _showSnack('Gagal memuat transaksi: $e');
      return;
    }
    if (!mounted) return;
    if (transaksi.isEmpty) {
      _showSnack(
        'Belum ada transaksi bermetode Tempo yang dapat dijadikan piutang.',
      );
      return;
    }

    String selectedId = transaksi.first.transaksi.id;
    final shiftRepo = widget.shiftRepository;
    final shiftAktif = shiftRepo == null ? null : await shiftRepo.getShiftAktif();
    if (!mounted) return;
    String? selectedAktorId;
    if (_apotekerBerwenang.isNotEmpty) {
      selectedAktorId = _apotekerBerwenang.any(
        (u) => u.id == shiftAktif?.penggunaId,
      )
          ? shiftAktif!.penggunaId
          : _apotekerBerwenang.first.id;
    }
    final namaCtrl = TextEditingController();
    final hpCtrl = TextEditingController();
    final alamatCtrl = TextEditingController();
    final jatuhTempoCtrl = TextEditingController(
      text: _formatDateOnly(_now().add(const Duration(days: 30))),
    );
    final catatanCtrl = TextEditingController();
    var submitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          namaCtrl.dispose();
          hpCtrl.dispose();
          alamatCtrl.dispose();
          jatuhTempoCtrl.dispose();
          catatanCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<bool>(
          canPop: !submitting,
          child: AlertDialog(
            title: const Text('Catat Piutang Pasien'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const Text(
                      'Piutang hanya dari transaksi bermetode Tempo. Pilih APJ/Apoteker Pendamping '
                      'sebagai pembuat piutang; identitas dan jatuh tempo wajib diisi.',
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: selectedId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Transaksi Tempo (belum lunas)',
                      ),
                      items: transaksi
                          .take(80)
                          .map(
                            (t) => DropdownMenuItem<String>(
                              value: t.transaksi.id,
                              child: Text(
                                '${t.transaksi.nomorNota} · '
                                '${formatRupiah(t.transaksi.totalBayar)} · '
                                '${_formatWaktu(t.transaksi.waktuTransaksi)}'
                                '${t.namaPasien == null ? '' : ' · ${t.namaPasien}'}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: submitting
                          ? null
                          : (v) {
                              if (v == null) return;
                              setDlgState(() => selectedId = v);
                            },
                    ),
                    const SizedBox(height: 10),
                    if (_apotekerBerwenang.isNotEmpty) ...<Widget>[
                      DropdownButtonFormField<String>(
                        initialValue: selectedAktorId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Dibuat oleh (APJ / Apoteker Pendamping)',
                        ),
                        items: _apotekerBerwenang
                            .map(
                              (u) => DropdownMenuItem<String>(
                                value: u.id,
                                child: Text(
                                  '${u.nama} (${u.peran.label})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: submitting
                            ? null
                            : (v) {
                                if (v == null) return;
                                setDlgState(() => selectedAktorId = v);
                              },
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: namaCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nama pasien debitur',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: hpCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'No. HP'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: alamatCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Alamat'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: jatuhTempoCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Jatuh tempo (YYYY-MM-DD)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: catatanCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Catatan (opsional)',
                      ),
                    ),
                  ],
                ),
              ),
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
                        setDlgState(() => submitting = true);
                        try {
                          await widget.keuanganRepository.buatPiutangDariTransaksi(
                            transaksiId: selectedId,
                            namaDebitur: namaCtrl.text,
                            noHpDebitur: hpCtrl.text,
                            alamatDebitur: alamatCtrl.text,
                            jatuhTempoInput: jatuhTempoCtrl.text,
                            apotekerId: selectedAktorId,
                            catatan: catatanCtrl.text.trim().isEmpty
                                ? null
                                : catatanCtrl.text.trim(),
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: const Text('Simpan Piutang'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
      _showSnack('Piutang pasien tercatat.');
    }
  }

  Future<void> _openPembayaranPiutangDialog(PiutangDetail detail) async {
    final nominalCtrl = TextEditingController();
    final referensiCtrl = TextEditingController();
    final catatanCtrl = TextEditingController();
    var metode = MetodeBayar.tunai;
    var submitting = false;
    final shiftRepo = widget.shiftRepository;
    final shiftAktif = shiftRepo == null ? null : await shiftRepo.getShiftAktif();
    if (!mounted) return;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          nominalCtrl.dispose();
          referensiCtrl.dispose();
          catatanCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<bool>(
          canPop: !submitting,
          child: AlertDialog(
            title: Text('Pembayaran Piutang ${detail.piutang.nomorPiutang}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'Sisa piutang: ${formatRupiah(detail.piutang.sisaPiutang)}. '
                    'Pembayaran sebagian dicatat append-only; kelebihan bayar ditolak.',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nominalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nominal pembayaran (Rupiah)',
                      prefixText: 'Rp ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<MetodeBayar>(
                    initialValue: metode,
                    decoration: const InputDecoration(labelText: 'Metode'),
                    items: MetodeBayar.metodeUangMasuk
                        .map(
                          (m) => DropdownMenuItem<MetodeBayar>(
                            value: m,
                            child: Text(m.label),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: submitting
                        ? null
                        : (v) {
                            if (v == null) return;
                            setDlgState(() => metode = v);
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: referensiCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nomor referensi (opsional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: catatanCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (opsional)',
                    ),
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
                onPressed: submitting
                    ? null
                    : () async {
                        setDlgState(() => submitting = true);
                        try {
                          final nominal = parseRupiahInput(
                            nominalCtrl.text,
                            fieldName: 'Nominal pembayaran piutang',
                          );
                          await widget.keuanganRepository.catatPembayaranPiutang(
                            piutangId: detail.piutang.id,
                            tanggalInput: _formatDateOnly(_now()),
                            nominal: nominal,
                            metode: metode,
                            nomorReferensi: referensiCtrl.text.trim().isEmpty
                                ? null
                                : referensiCtrl.text.trim(),
                            catatan: catatanCtrl.text.trim().isEmpty
                                ? null
                                : catatanCtrl.text.trim(),
                            kasirId: shiftAktif?.penggunaId,
                            shiftId: shiftAktif?.id,
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: const Text('Simpan Pembayaran'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
      _showSnack('Pembayaran piutang tersimpan.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabIdx = _tabController.index;
    final syncRepo = widget.syncRepository;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Keuangan'),
        actions: <Widget>[
          if (syncRepo != null)
            IconButton(
              tooltip: 'Rekonsiliasi Sync',
              icon: const Icon(Icons.fact_check_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => SyncReconciliationScreen(
                    syncRepository: syncRepo,
                    onReconciled: widget.onDataMutated,
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: const <Tab>[
            Tab(text: 'Utang PBF'),
            Tab(text: 'Piutang Pelanggan'),
            Tab(text: 'Saldo Awal'),
            Tab(text: 'Jurnal Manual'),
            Tab(text: 'Laporan'),
            Tab(text: 'Tutup Buku'),
            Tab(text: 'Akun Kas'),
            Tab(text: 'Buku Kas'),
            Tab(text: 'KPI'),
          ],
        ),
      ),
      floatingActionButton: tabIdx == 1 &&
              (widget.penggunaRepository == null || _apotekerBerwenang.isNotEmpty)
          ? FloatingActionButton.extended(
              heroTag: 'fab_keuangan_hub',
              onPressed: _openBuatPiutangDialog,
              icon: const Icon(Icons.add),
              label: const Text('Catat Piutang'),
            )
          : null,
      body: Column(
        children: <Widget>[
          if (tabIdx <= 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: PanelKeuangan(
                children: <Widget>[
                  if (tabIdx == 0)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Hanya faktur belum lunas'),
                      value: _hanyaBelumLunas,
                      onChanged: (v) {
                        setState(() => _hanyaBelumLunas = v);
                        _loadData();
                      },
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: ValueKey<String>(_statusPiutangValue),
                      initialValue: _statusPiutangValue,
                      decoration: const InputDecoration(
                        labelText: 'Filter status piutang',
                      ),
                      items: <DropdownMenuItem<String>>[
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('Semua status'),
                        ),
                        ...StatusPiutang.values.map(
                          (s) => DropdownMenuItem<String>(
                            value: s.dbValue,
                            child: Text(s.label),
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _statusPiutangValue = v ?? '';
                          _statusPiutangFilter = v == null || v.isEmpty
                              ? null
                              : StatusPiutang.fromDb(v);
                        });
                        _loadData();
                      },
                    ),
                  if (tabIdx == 0 && !_loading && _error == null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${_utang.where((u) => !u.isLunas).length} faktur '
                        'belum lunas · total sisa '
                        '${formatRupiah(_utang.fold<int>(0, (a, u) => a + u.sisaUtang))}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text(
                          'Memuat buku besar keuangan...',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  )
                : _error != null
                    ? SingleChildScrollView(
                        padding: keuanganPadding,
                        child: StatusKeuangan(
                          pesan: _error!,
                          galat: true,
                          onRetry: _loadData,
                        ),
                      )
                    : TabBarView(
                        controller: _tabController,
                        children: <Widget>[
                          _buildUtangTab(),
                          _buildPiutangTab(),
                          _buildSaldoAwalTab(),
                          _buildJurnalManualTab(),
                          _buildLaporanTab(),
                          _buildTutupBukuTab(),
                          _buildAkunKasTab(),
                          _buildBukuKasTab(),
                          _buildKpiTab(),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildAkunKasTab() {
    final repo = widget.akunKasRepository;
    if (repo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Modul akun kas belum terhubung pada sesi ini.',
      );
    }
    return AkunKasScreen(
      akunKasRepository: repo,
      penggunaRepository: widget.penggunaRepository,
    );
  }

  Widget _buildKpiTab() {
    if (!widget.laporanAktif || _tabController.index != 8) {
      return const SizedBox.shrink();
    }
    final repo = widget.kpiRepository;
    if (repo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Dashboard KPI belum terhubung pada sesi ini.',
      );
    }
    return KpiScreen(
      repository: repo,
      penggunaRepository: widget.penggunaRepository,
      clock: widget.clock,
    );
  }

  Widget _buildBukuKasTab() {
    final repo = widget.bukuKasRepository;
    if (repo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Modul buku kas belum terhubung pada sesi ini.',
      );
    }
    return BukuKasScreen(
      bukuKasRepository: repo,
      penggunaRepository: widget.penggunaRepository,
      csvExporter: widget.csvExporter,
      clock: widget.clock,
    );
  }

  Widget _buildTutupBukuTab() {
    final tutupRepo = widget.tutupBukuRepository;
    if (tutupRepo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Modul tutup buku belum terhubung pada sesi ini.',
      );
    }
    return TutupBukuScreen(
      tutupBukuRepository: tutupRepo,
      penggunaRepository: widget.penggunaRepository,
      clock: widget.clock,
    );
  }

  Widget _buildLaporanTab() {
    final laporanRepo = widget.laporanRepository;
    if (laporanRepo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Modul laporan belum terhubung pada sesi ini.',
      );
    }
    return LaporanScreen(
      laporanRepository: laporanRepo,
      penggunaRepository: widget.penggunaRepository,
      csvExporter: widget.csvExporter,
      clock: widget.clock,
    );
  }

  Widget _buildSaldoAwalTab() {
    final akuntansiRepo = widget.akuntansiRepository;
    if (akuntansiRepo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Modul saldo awal belum terhubung pada sesi ini.',
      );
    }
    return SaldoAwalScreen(
      akuntansiRepository: akuntansiRepo,
      penggunaRepository: widget.penggunaRepository,
      clock: widget.clock,
      onDataMutated: widget.onDataMutated,
    );
  }

  Widget _buildJurnalManualTab() {
    final akuntansiRepo = widget.akuntansiRepository;
    if (akuntansiRepo == null) {
      return const _ModulBelumTerhubung(
        pesan: 'Modul jurnal manual belum terhubung pada sesi ini.',
      );
    }
    return JurnalManualScreen(
      akuntansiRepository: akuntansiRepo,
      penggunaRepository: widget.penggunaRepository,
      clock: widget.clock,
      onDataMutated: widget.onDataMutated,
    );
  }

  Widget _buildUtangTab() {
    if (_utang.isEmpty) {
      return ListView(
        padding: keuanganPadding,
        children: const <Widget>[
          StatusKeuangan(
            pesan:
                'Tidak ada utang PBF tempo. Faktur tempo yang sudah diposting akan muncul di sini.',
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _utang.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final u = _utang[index];
        final pb = u.pembelian;
        return Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openUtangDetail(u),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${pb.nomorFaktur} · ${u.namaSupplier}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        label: Text(u.isLunas ? 'Lunas' : u.agingBucket.label),
                        visualDensity: VisualDensity.compact,
                        backgroundColor:
                            u.agingBucket == AgingBucketUtang.lebihDari90Hari
                                ? AppTheme.warningBg
                                : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sisa ${formatRupiah(u.sisaUtang)}',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AppTheme.brandBlueDark,
                        ),
                  ),
                  Text(
                    'Terima ${_formatWaktu(pb.tanggalTerima)} · Jatuh tempo '
                    '${_formatWaktu(pb.tanggalJatuhTempo)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  Text(
                    'Total ${formatRupiah(pb.totalFaktur)} · Dibayar '
                    '${formatRupiah(u.totalDibayar)} · Potongan '
                    '${formatRupiah(u.totalPotonganRetur)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPiutangTab() {
    if (_piutang.isEmpty) {
      return ListView(
        padding: keuanganPadding,
        children: const <Widget>[
          StatusKeuangan(
            pesan:
                'Belum ada piutang pelanggan. Piutang dibuat dari transaksi bermetode Tempo oleh APJ/Apoteker Pendamping dengan identitas pasien yang lengkap.',
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: _piutang.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final d = _piutang[index];
        final p = d.piutang;
        return Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openPiutangDetail(d),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${p.nomorPiutang} · ${p.namaDebitur}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        label: Text(p.status.label),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sisa ${formatRupiah(p.sisaPiutang)}',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AppTheme.brandBlueDark,
                        ),
                  ),
                  Text(
                    'Nota ${d.nomorNota} · Jatuh tempo '
                    '${_formatWaktu(p.jatuhTempo)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  Text(
                    'Total ${formatRupiah(p.totalPiutang)} · Dibayar '
                    '${formatRupiah(d.totalDibayar)} · No. HP ${p.noHpDebitur}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openPiutangDetail(PiutangDetail detail) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Piutang ${detail.piutang.nomorPiutang}'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: _PiutangDetailView(
              detail: detail,
              onCetakKuitansi: _cetakKuitansiPiutang,
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
          if (detail.piutang.status == StatusPiutang.aktif)
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openPembayaranPiutangDialog(detail);
              },
              child: const Text('Pembayaran'),
            ),
        ],
      ),
    );
  }

  Future<void> _cetakKuitansiPiutang(
    PiutangDetail detail,
    PiutangPembayaran pembayaran,
  ) async {
    final printer = widget.thermalPrinterService;
    final pengaturanRepo = widget.pengaturanRepository;
    if (printer == null || pengaturanRepo == null) return;
    try {
      final pengaturan = await pengaturanRepo.getPengaturan();
      final mac = pengaturan.printerMacAddress?.trim() ?? '';
      if (mac.isEmpty) {
        _showSnack(
          'Printer Bluetooth belum dipilih di tab Pengaturan. Kuitansi belum dicetak.',
        );
        return;
      }
      final bytes = EscPosEncoder.encodeKuitansiPiutang(
        detail: detail,
        pembayaran: pembayaran,
        pengaturan: pengaturan,
      );
      await printer.printBytes(address: mac, bytes: bytes);
      _showSnack('Kuitansi pelunasan dikirim ke printer.');
    } catch (e) {
      _showSnack('Gagal mencetak kuitansi: $e');
    }
  }
}

String _formatDateOnly(DateTime d) {
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}

class _UtangDetailView extends StatelessWidget {
  const _UtangDetailView({required this.summary});

  final UtangPbfSummary summary;

  @override
  Widget build(BuildContext context) {
    final pb = summary.pembelian;
    Widget row(String label, String value, {bool bold = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              flex: 3,
              child: Text(
                label,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ),
            Expanded(
              flex: 4,
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        row('Supplier', summary.namaSupplier),
        if (summary.nomorSp != null) row('Nomor SP', summary.nomorSp!),
        row('Nomor penerimaan', pb.nomorPenerimaan),
        row('Tanggal terima', pb.tanggalTerima),
        row('Jatuh tempo', pb.tanggalJatuhTempo ?? '-'),
        const Divider(height: 16),
        row('Total faktur', formatRupiah(pb.totalFaktur)),
        row('Total dibayar', formatRupiah(summary.totalDibayar)),
        row('Potongan retur', formatRupiah(summary.totalPotonganRetur)),
        row('Sisa utang', formatRupiah(summary.sisaUtang), bold: true),
        row('Umur', '${summary.umurHari} hari (${summary.agingBucket.label})'),
        const SizedBox(height: 12),
        Text('Riwayat', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        if (summary.riwayat.isEmpty)
          const Text('Belum ada pembayaran atau potongan retur.')
        else
          ...summary.riwayat.map(
            (r) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                r.jenisEntri == JenisEntriUtangPbf.potonganRetur
                    ? Icons.assignment_return_outlined
                    : Icons.payments_outlined,
              ),
              title: Text(
                '${r.jenisEntri.label} · ${formatRupiah(r.nominal)}',
              ),
              subtitle: Text(
                '${r.tanggal} · ${r.metode.label}'
                '${r.nomorReferensi == null ? '' : ' · ${r.nomorReferensi}'}'
                '${r.nomorBaRetur == null ? '' : ' · BA ${r.nomorBaRetur}'}'
                '${r.namaApjSnapshot == null ? '' : ' · APJ ${r.namaApjSnapshot}'}',
              ),
            ),
          ),
      ],
    );
  }
}

class _PiutangDetailView extends StatelessWidget {
  const _PiutangDetailView({
    required this.detail,
    this.onCetakKuitansi,
  });

  final PiutangDetail detail;
  final Future<void> Function(PiutangDetail, PiutangPembayaran)? onCetakKuitansi;

  @override
  Widget build(BuildContext context) {
    final p = detail.piutang;
    Widget row(String label, String value, {bool bold = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              flex: 3,
              child: Text(
                label,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ),
            Expanded(
              flex: 4,
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        row('Debitur', p.namaDebitur),
        row('No. HP', p.noHpDebitur),
        row('Alamat', p.alamatDebitur),
        row('Nota', detail.nomorNota),
        row('Tanggal piutang', p.tanggalPiutang),
        row('Jatuh tempo', p.jatuhTempo),
        row('Status', p.status.label),
        const Divider(height: 16),
        row('Total piutang', formatRupiah(p.totalPiutang)),
        row('Total dibayar', formatRupiah(detail.totalDibayar)),
        row('Sisa', formatRupiah(p.sisaPiutang), bold: true),
        const SizedBox(height: 12),
        Text('Riwayat Pembayaran', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        if (detail.riwayat.isEmpty)
          const Text('Belum ada pembayaran.')
        else
          ...detail.riwayat.map(
            (r) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.payments_outlined),
              title: Text(formatRupiah(r.nominal)),
              subtitle: Text(
                '${r.tanggal} · ${r.metode.label} · Bukti ${r.kodeBukti}'
                '${r.nomorReferensi == null ? '' : ' · ${r.nomorReferensi}'}',
              ),
              trailing: onCetakKuitansi == null
                  ? null
                  : IconButton(
                      tooltip: 'Cetak kuitansi pelunasan',
                      icon: const Icon(Icons.print_outlined, size: 20),
                      onPressed: () => onCetakKuitansi!(detail, r),
                    ),
            ),
          ),
      ],
    );
  }
}

class _ModulBelumTerhubung extends StatelessWidget {
  const _ModulBelumTerhubung({required this.pesan});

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
