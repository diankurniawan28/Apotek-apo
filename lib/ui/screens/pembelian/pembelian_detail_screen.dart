import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../domain/enums/pembelian_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pembelian.dart';
import '../../../domain/utils/pembelian_rules.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'pembelian_form_screen.dart';

class PembelianDetailScreen extends StatefulWidget {
  const PembelianDetailScreen({
    super.key,
    required this.pembelianId,
    required this.pembelianRepository,
    required this.supplierRepository,
    required this.obatRepository,
    required this.pengaturanRepository,
    this.clock,
  });

  final String pembelianId;
  final PembelianRepository pembelianRepository;
  final SupplierRepository supplierRepository;
  final ObatRepository obatRepository;
  final PengaturanRepository pengaturanRepository;
  final DateTime Function()? clock;

  @override
  State<PembelianDetailScreen> createState() => _PembelianDetailScreenState();
}

class _PembelianDetailScreenState extends State<PembelianDetailScreen> {
  bool _loading = true;
  bool _mutated = false;
  String? _error;
  PembelianDetail? _detail;
  PembelianReversalEligibility? _reversalEligibility;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.pembelianRepository.getPembelianDetail(
        widget.pembelianId,
      );
      PembelianReversalEligibility? elig;
      if (d != null && d.pembelian.statusFaktur == StatusFaktur.diposting) {
        elig = await widget.pembelianRepository.canBatalkanPembelian(
          widget.pembelianId,
        );
      }
      if (!mounted) return;
      setState(() {
        _detail = d;
        _reversalEligibility = elig;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat detail faktur: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openEditDraft() async {
    final d = _detail;
    if (d == null) return;
    final updated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PembelianFormScreen(
          pembelianRepository: widget.pembelianRepository,
          supplierRepository: widget.supplierRepository,
          obatRepository: widget.obatRepository,
          pengaturanRepository: widget.pengaturanRepository,
          existing: d,
          clock: widget.clock,
        ),
      ),
    );
    if (updated == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _postingDraft() async {
    final d = _detail;
    if (d == null) return;
    try {
      await widget.pembelianRepository.postingPembelian(d.pembelian.id);
      _mutated = true;
      await _loadData();
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } on BatchStatusException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _hapusDraft() async {
    final d = _detail;
    if (d == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Draft Faktur?'),
        content: Text(
          'Draft faktur "${d.pembelian.nomorFaktur}" (${d.pembelian.nomorPenerimaan}) akan dihapus permanen.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.dangerRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus Draft'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.pembelianRepository.hapusDraftPembelian(d.pembelian.id);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus draft faktur: $e')),
      );
    }
  }

  Future<void> _openBatalReversalDialog() async {
    final d = _detail;
    if (d == null) return;
    final reasonCtrl = TextEditingController();
    String? dlgErr;
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: reasonCtrl.dispose,
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            title: const Text('Batal / Reversal Faktur PBF'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const InfoBannerBox(
                  isWarning: true,
                  text:
                      'Reversal akan mencatat mutasi balik append-only dan memulihkan progres Surat Pesanan terkait.',
                ),
                if (dlgErr != null) ...<Widget>[
                  const SizedBox(height: 8),
                  InfoBannerBox(isWarning: true, text: dlgErr!),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Alasan Pembatalan *',
                  ),
                ),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Tutup'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed),
                onPressed: () {
                  final trimmed = reasonCtrl.text.trim();
                  if (trimmed.isEmpty) {
                    setDlgState(() => dlgErr = 'Alasan pembatalan wajib diisi.');
                    return;
                  }
                  Navigator.of(ctx).pop(trimmed);
                },
                child: const Text('Konfirmasi Reversal'),
              ),
            ],
          ),
        ),
      ),
    );
    if (reason == null || !mounted) return;

    try {
      await widget.pembelianRepository.batalkanPembelian(
        pembelianId: d.pembelian.id,
        alasanBatal: reason,
      );
      _mutated = true;
      await _loadData();
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Color _statusColor(StatusFaktur status) {
    switch (status) {
      case StatusFaktur.draft:
        return AppTheme.textSecondary;
      case StatusFaktur.diposting:
        return const Color(0xFF1B7F3A);
      case StatusFaktur.dibatalkan:
        return AppTheme.dangerRed;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_mutated);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_detail?.pembelian.nomorPenerimaan ?? 'Detail Faktur PBF'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_mutated),
          ),
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _detail == null) {
      return Center(child: Text(_error ?? 'Faktur tidak ditemukan.'));
    }

    final d = _detail!;
    final p = d.pembelian;
    final elig = _reversalEligibility;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        p.nomorFaktur,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    StatusPill(
                      text: p.statusFaktur.label,
                      color: _statusColor(p.statusFaktur),
                      filled: p.statusFaktur == StatusFaktur.dibatalkan,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${p.nomorPenerimaan} | ${d.supplier.namaSupplier}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const Divider(height: 18),
                Text('Tanggal Faktur: ${formatTanggalId(p.tanggalFaktur)}'),
                Text('Tanggal Terima: ${formatTanggalId(p.tanggalTerima)}'),
                Text(
                  'Pembayaran: ${p.metodePembayaran.label} (${p.statusPembayaran.label})${p.tanggalJatuhTempo != null ? ' | Tempo ${formatTanggalId(p.tanggalJatuhTempo!)}' : ''}',
                ),
                if ((p.nomorSpReferensi ?? '').isNotEmpty)
                  Text('Referensi SP: ${p.nomorSpReferensi}'),
                if (p.adaItemCcp)
                  Text(
                    'Cold Chain: ${formatSuhuPersepuluh(p.suhuTerimaCSepuluh)} | Coolbox: ${p.kondisiCoolboxIcepack?.label ?? '-'} | VVM: ${p.statusVvm?.dbValue ?? '-'}',
                  ),
                const Divider(height: 18),
                Text('Subtotal Bruto: ${formatRupiah(p.subtotalBruto)}'),
                if (p.totalDiskonItem > 0)
                  Text('Diskon Item: -${formatRupiah(p.totalDiskonItem)}'),
                if (p.totalPpnMasukan > 0)
                  Text('PPN Masukan: +${formatRupiah(p.totalPpnMasukan)}'),
                if (p.diskonFaktur > 0)
                  Text('Diskon Faktur: -${formatRupiah(p.diskonFaktur)}'),
                Text(
                  'Total Faktur: ${formatRupiah(p.totalFaktur)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppTheme.brandBlue,
                  ),
                ),
                if (p.statusFaktur == StatusFaktur.dibatalkan) ...<Widget>[
                  const SizedBox(height: 10),
                  InfoBannerBox(
                    isWarning: true,
                    text:
                        'Dibatalkan pada ${p.dibatalkanPada ?? '-'} (${p.dibatalkanOleh ?? '-'})\nAlasan: ${p.alasanBatal ?? '-'}',
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (p.statusFaktur == StatusFaktur.draft) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _openEditDraft,
                  child: const Text('Edit Draft'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.submitTeal,
                  ),
                  onPressed: _postingDraft,
                  child: const Text('Posting ke Stok'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.dangerRed,
              side: const BorderSide(color: AppTheme.dangerRed),
            ),
            onPressed: _hapusDraft,
            child: const Text('Hapus Draft'),
          ),
          const SizedBox(height: 12),
        ],
        if (p.statusFaktur == StatusFaktur.diposting && elig != null) ...<Widget>[
          if (elig.allowed)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.dangerRed,
                side: const BorderSide(color: AppTheme.dangerRed),
              ),
              onPressed: _openBatalReversalDialog,
              icon: const Icon(Icons.undo),
              label: const Text('Batal / Reversal Faktur'),
            )
          else
            InfoBannerBox(
              isWarning: true,
              text: elig.blockingReason ??
                  'Faktur tidak dapat di-reversal karena sebagian stok sudah bermutasi.',
            ),
          const SizedBox(height: 12),
        ],
        const Text(
          'Rincian Item & HPP',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppTheme.brandBlue,
          ),
        ),
        const SizedBox(height: 8),
        ...d.items.map((item) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.namaObatSnapshot,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Batch ${item.nomorBatch} | ED ${formatTanggalId(item.tanggalEd)}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Text(
                      'Beli ${item.qtyBeliInput}${item.qtyBonusInput > 0 ? ' + Bonus ${item.qtyBonusInput}' : ''} ${item.satuanNamaSnapshot} (${item.qtyTotalDasar} unit dasar)',
                    ),
                    Text(
                      'Total item: ${formatRupiah(item.totalBiayaItem)} | HPP/unit dasar: ${formatRupiah(item.hppSatuanDasar)}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}
