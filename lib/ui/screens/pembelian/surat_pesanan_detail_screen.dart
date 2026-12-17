import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../data/repositories/sync_repository.dart';
import '../../../domain/enums/farmasi_enums.dart';
import '../../../domain/enums/pembelian_enums.dart';
import '../../../domain/enums/sync_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/surat_pesanan.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../domain/utils/terbilang.dart';
import '../../../services/document_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'pembelian_form_screen.dart';
import 'surat_pesanan_form_screen.dart';

class SuratPesananDetailScreen extends StatefulWidget {
  const SuratPesananDetailScreen({
    super.key,
    required this.suratPesananId,
    required this.pembelianRepository,
    required this.supplierRepository,
    required this.obatRepository,
    required this.pengaturanRepository,
    this.syncRepository,
    this.documentPrinterService,
    this.clock,
  });

  final String suratPesananId;
  final PembelianRepository pembelianRepository;
  final SupplierRepository supplierRepository;
  final ObatRepository obatRepository;
  final PengaturanRepository pengaturanRepository;
  final SyncRepository? syncRepository;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;

  @override
  State<SuratPesananDetailScreen> createState() =>
      _SuratPesananDetailScreenState();
}

class _SuratPesananDetailScreenState extends State<SuratPesananDetailScreen> {
  bool _loading = true;
  bool _submitting = false;
  bool _mutated = false;
  bool _companionLocked = false;
  String? _error;
  String? _printError;
  String? _printStatus;
  bool _printing = false;
  SuratPesananDetail? _detail;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.pembelianRepository.getSuratPesananDetail(
        widget.suratPesananId,
      );
      var companionLocked = false;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        final syncState = await syncRepo.getSyncState();
        companionLocked = syncState.deviceRole == DeviceRole.pendamping &&
            syncState.batasiTerkendaliUtama;
      }
      if (!mounted) return;
      setState(() {
        _detail = d;
        _companionLocked = companionLocked;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat detail SP: $e';
        _loading = false;
      });
    }
  }

  Future<void> _printSp() async {
    if (_printing) return;
    final d = _detail;
    if (d == null) return;
    setState(() {
      _printing = true;
      _printError = null;
      _printStatus = null;
    });
    final sp = d.suratPesanan;
    final supplier = d.supplier;
    final lines = <DocumentPrintLine>[
      const DocumentPrintLine(text: 'SURAT PESANAN OBAT', bold: true, sizeSp: 18, align: 'center'),
      DocumentPrintLine(text: 'Nomor: ${sp.nomorSp}', bold: true),
      if (sp.statusSp == StatusSp.draft)
        const DocumentPrintLine(text: '*** DRAFT, BELUM DIKIRIM ***', bold: true, align: 'center'),
      DocumentPrintLine(text: 'Jenis: ${sp.jenisSp.label}'),
      DocumentPrintLine(text: 'Tanggal: ${formatTanggalId(sp.tanggalSp)}'),
      DocumentPrintLine(text: 'Supplier: ${supplier.namaSupplier}', bold: true),
      if ((supplier.alamat ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Alamat: ${supplier.alamat!.trim()}'),
      if ((supplier.telepon ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'Telp: ${supplier.telepon!.trim()}'),
      if ((supplier.npwp ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'NPWP: ${supplier.npwp!.trim()}'),
      if ((supplier.noIzinPbf ?? '').trim().isNotEmpty)
        DocumentPrintLine(text: 'No. Izin PBF: ${supplier.noIzinPbf!.trim()}'),
      if ((supplier.noSertifikatCdob ?? '').trim().isNotEmpty)
        DocumentPrintLine(
          text: 'CDOB: ${supplier.noSertifikatCdob!.trim()}'
              '${supplier.tglBerlakuCdob == null ? '' : ' s.d. ${formatTanggalId(supplier.tglBerlakuCdob!)}'}',
        ),
      DocumentPrintLine(text: 'Apoteker: ${sp.namaApoteker ?? '-'}  SIPA: ${sp.nomorSipa ?? '-'}'),
      const DocumentPrintLine(text: '', divider: true),
      const DocumentPrintLine(text: 'RINCIAN PESANAN', bold: true),
      for (final item in d.items)
        DocumentPrintLine(
          text:
              '${item.qtyPesanInput} ${item.satuanNamaSnapshot} | ${item.namaObatSnapshot} | ${item.qtyPesanDasar} unit dasar'
              '${sp.jenisSp == JenisSp.narkotika ? ' | Terbilang: ${terbilangIndonesia(item.qtyPesanInput)} ${item.satuanNamaSnapshot}' : ''}',
        ),
      if ((sp.catatan ?? '').trim().isNotEmpty) DocumentPrintLine(text: 'Catatan: ${sp.catatan!.trim()}'),
      const DocumentPrintLine(text: '', divider: true),
      DocumentPrintLine(text: 'Apoteker Penanggung Jawab: ${sp.namaApoteker ?? '-'}'),
      const DocumentPrintLine(text: 'Tanda tangan: ____________________'),
      const DocumentPrintLine(text: '', divider: true),
      const DocumentPrintLine(text: 'Dokumen dicetak dari Apotek Pribadi', align: 'center'),
    ];
    try {
      final status = await (widget.documentPrinterService ??
              MethodChannelDocumentPrinterService())
          .printDocument(
        jobName: 'Surat Pesanan ${sp.nomorSp}',
        pageWidthMm: 210,
        pageHeightMm: 297,
        lines: lines,
      );
      if (mounted) {
        setState(() {
          _printStatus = status == 'dialog_dibuka'
              ? 'Dialog cetak dibuka. Pilih printer dan konfirmasi cetak.'
              : 'Status cetak: $status';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _printError = 'Gagal membuka dialog cetak: $e');
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _kirimSp() async {
    final d = _detail;
    if (d == null || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.pembelianRepository.kirimSuratPesanan(d.suratPesanan.id);
      _mutated = true;
      if (!mounted) return;
      await _loadData();
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengirim Surat Pesanan: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openEditDraft() async {
    final d = _detail;
    if (d == null) return;
    final updated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SuratPesananFormScreen(
          pembelianRepository: widget.pembelianRepository,
          supplierRepository: widget.supplierRepository,
          obatRepository: widget.obatRepository,
          pengaturanRepository: widget.pengaturanRepository,
          syncRepository: widget.syncRepository,
          existing: d,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (updated == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _openTerimaBarang() async {
    final d = _detail;
    if (d == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PembelianFormScreen(
          pembelianRepository: widget.pembelianRepository,
          supplierRepository: widget.supplierRepository,
          obatRepository: widget.obatRepository,
          pengaturanRepository: widget.pengaturanRepository,
          initialSp: d,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      _mutated = true;
      await _loadData();
    }
  }

  Future<void> _openBatalkanOrTutupDialog({required bool isTutupManual}) async {
    final d = _detail;
    if (d == null || _submitting) return;
    final reasonCtrl = TextEditingController();
    String? dlgErr;
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: reasonCtrl.dispose,
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            title: Text(
              isTutupManual ? 'Tutup Manual SP' : 'Batalkan Surat Pesanan',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (dlgErr != null) ...<Widget>[
                  InfoBannerBox(isWarning: true, text: dlgErr!),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: isTutupManual
                        ? 'Alasan Penutupan Manual *'
                        : 'Alasan Pembatalan *',
                  ),
                ),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Batal'),
              ),
              ElevatedButton(
                onPressed: () {
                  final trimmed = reasonCtrl.text.trim();
                  if (trimmed.isEmpty) {
                    setDlgState(() => dlgErr = 'Alasan wajib diisi.');
                    return;
                  }
                  Navigator.of(ctx).pop(trimmed);
                },
                child: const Text('Konfirmasi'),
              ),
            ],
          ),
        ),
      ),
    );
    if (reason == null || !mounted) return;
    setState(() => _submitting = true);
    try {
      if (isTutupManual) {
        await widget.pembelianRepository.tutupManualSuratPesanan(
          suratPesananId: d.suratPesanan.id,
          alasanTutup: reason,
        );
      } else {
        await widget.pembelianRepository.batalkanSuratPesanan(
          suratPesananId: d.suratPesanan.id,
          alasanBatal: reason,
        );
      }
      _mutated = true;
      if (!mounted) return;
      await _loadData();
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memperbarui status SP: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Color _statusColor(StatusSp status) {
    switch (status) {
      case StatusSp.draft:
        return const Color(0xFFB45309);
      case StatusSp.dikirim:
        return AppTheme.brandBlue;
      case StatusSp.parsial:
        return const Color(0xFFB45309);
      case StatusSp.selesai:
        return const Color(0xFF1B7F3A);
      case StatusSp.dibatalkan:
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
          title: Text(_detail?.suratPesanan.nomorSp ?? 'Detail Surat Pesanan'),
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
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              'Memuat rincian Surat Pesanan...',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_error != null || _detail == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  InfoBannerBox(
                    isWarning: true,
                    icon: Icons.error_outline,
                    text: _error ?? 'Surat Pesanan tidak ditemukan.',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _loadData,
                    child: const Text('Coba Lagi'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final d = _detail!;
    final sp = d.suratPesanan;
    final hasReceivedAny = d.items.any((i) => i.qtyDiterimaDasar > 0);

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
                        sp.nomorSp,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    StatusPill(
                      text: sp.statusSp.label,
                      color: _statusColor(sp.statusSp),
                      filled: sp.statusSp == StatusSp.dibatalkan,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    StatusPill(
                      text: 'SP ${sp.jenisSp.label}',
                      color: AppTheme.brandBlue,
                    ),
                    if (sp.isAutoDariFaktur)
                      const StatusPill(
                        text: 'Auto-Arsip Faktur',
                        color: AppTheme.submitTeal,
                      ),
                  ],
                ),
                const Divider(height: 18),
                Text('Supplier: ${d.supplier.namaSupplier}'),
                Text('Tanggal SP: ${formatTanggalId(sp.tanggalSp)}'),
                if ((sp.namaApoteker ?? '').isNotEmpty)
                  Text('Apoteker: ${sp.namaApoteker} (SIPA: ${sp.nomorSipa ?? '-'})'),
                if ((sp.catatan ?? '').trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text('Catatan: ${sp.catatan!.trim()}'),
                ],
                if ((sp.alasanBatal ?? '').isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  InfoBannerBox(
                    isWarning: true,
                    text: 'Alasan Batal: ${sp.alasanBatal}',
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_printStatus != null) ...<Widget>[
          InfoBannerBox(icon: Icons.print_outlined, text: _printStatus!),
          const SizedBox(height: 8),
        ],
        if (_printError != null) ...<Widget>[
          InfoBannerBox(isWarning: true, icon: Icons.print_disabled_outlined, text: _printError!),
          TextButton(onPressed: _printing ? null : _printSp, child: const Text('Coba lagi')),
          const SizedBox(height: 8),
        ],
        if (sp.statusSp != StatusSp.draft && sp.statusSp != StatusSp.dibatalkan)
          OutlinedButton.icon(
            onPressed: _printing ? null : _printSp,
            icon: const Icon(Icons.description_outlined),
            label: Text(_printing ? 'Membuka dialog cetak...' : 'Cetak Dokumen A4'),
          ),
        const SizedBox(height: 12),
        if (_companionLocked && sp.jenisSp != JenisSp.reguler) ...<Widget>[
          const InfoBannerBox(
            key: ValueKey<String>('sp_detail_companion_lock_banner'),
            isWarning: true,
            icon: Icons.lock_outline,
            text:
                'Kunci Perangkat Pendamping aktif: pengiriman SP Terkendali diblokir di perangkat ini. Kirim melalui Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
          ),
          const SizedBox(height: 10),
        ],
        if (sp.statusSp == StatusSp.draft) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _submitting ? null : _openEditDraft,
                  child: const Text('Edit Draft'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.submitTeal,
                  ),
                  onPressed: (_submitting ||
                          (_companionLocked && sp.jenisSp != JenisSp.reguler))
                      ? null
                      : _kirimSp,
                  child: const Text('Kirim SP'),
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
            onPressed: _submitting
                ? null
                : () => _openBatalkanOrTutupDialog(isTutupManual: false),
            child: const Text('Batalkan SP'),
          ),
          const SizedBox(height: 12),
        ],
        if (sp.statusSp.canReceiveFaktur) ...<Widget>[
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.submitTeal,
            ),
            onPressed: _submitting ? null : _openTerimaBarang,
            icon: const Icon(Icons.local_shipping_outlined),
            label: const Text('Terima Barang (Buat Faktur)'),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: _submitting
                      ? null
                      : () => _openBatalkanOrTutupDialog(
                            isTutupManual: true,
                          ),
                  child: const Text('Tutup Manual'),
                ),
              ),
              if (!hasReceivedAny) ...<Widget>[
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.dangerRed,
                      side: const BorderSide(color: AppTheme.dangerRed),
                    ),
                    onPressed: _submitting
                        ? null
                        : () => _openBatalkanOrTutupDialog(
                              isTutupManual: false,
                            ),
                    child: const Text('Batalkan SP'),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
        ],
        const Text(
          'Rincian Item Pesanan',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppTheme.brandBlue,
          ),
        ),
        const SizedBox(height: 8),
        ...d.items.map((item) {
          final isNarkotika = sp.jenisSp == JenisSp.narkotika;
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
                    const SizedBox(height: 4),
                    Text(
                      'Pesan: ${item.qtyPesanInput} ${item.satuanNamaSnapshot} (${item.qtyPesanDasar} unit dasar)',
                    ),
                    if (isNarkotika)
                      Text(
                        'Terbilang: ${item.qtyPesanInput} (${terbilangIndonesia(item.qtyPesanInput)}) ${item.satuanNamaSnapshot}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandBlue,
                        ),
                      ),
                    Text(
                      'Diterima: ${item.qtyDiterimaDasar} / ${item.qtyPesanDasar} unit dasar (sisa ${item.sisaBelumDiterimaDasar})',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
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
